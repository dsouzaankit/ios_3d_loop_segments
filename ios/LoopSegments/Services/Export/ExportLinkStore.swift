import Foundation

/// A signed pCloud CDN link for a queued export, with the pCloud path to use when the link does not work.
struct ExportLink: Codable, Equatable {
    /// Same id as the `PendingExportItem` / trigger it belongs to.
    var id: String
    var url: String
    /// Unix seconds; nil when the PC did not know it (the link check decides then).
    var expiresAt: Double?
    /// Internet IP the link was signed for (pCloud `getip` on the PC's route).
    var wanIP: String?
    var folderPath: String?
    var displayName: String

    enum Verdict: Equatable {
        case tryIt
        case expired
        case ipUnknown
        case ipDiffers
    }

    /// Whether the link is worth trying from `currentIP`. pCloud's own answer still decides.
    func verdict(currentIP: String?, now: Date = Date()) -> Verdict {
        if let expiresAt, now.timeIntervalSince1970 > expiresAt - 60 { return .expired }
        guard let signed = Self.normalizedIP(wanIP), let current = Self.normalizedIP(currentIP) else {
            return .ipUnknown
        }
        return signed == current ? .tryIt : .ipDiffers
    }

    static func normalizedIP(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Links by queue item id. Kept in UserDefaults, not in `export_pending_queue.json`: that file is in the
/// LAN-served folder, and a signed link needs no login.
@MainActor
enum ExportLinkStore {
    private nonisolated static let key = "exportLinkStore"
    private static let maxLinks = 200

    private nonisolated static func load() -> [ExportLink] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ExportLink].self, from: data)) ?? []
    }

    private static func save(_ links: [ExportLink]) {
        guard let data = try? JSONEncoder().encode(Array(links.suffix(maxLinks))) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func add(_ new: [ExportLink]) {
        guard !new.isEmpty else { return }
        let ids = Set(new.map(\.id))
        save(load().filter { !ids.contains($0.id) } + new)
    }

    static func remove(id: String) {
        let links = load()
        let kept = links.filter { $0.id != id }
        if kept.count != links.count { save(kept) }
    }

    /// A web link, not a pCloud path.
    nonisolated static func isLink(href: String?) -> Bool {
        href?.lowercased().hasPrefix("http") == true
    }

    static func link(forHref href: String?) -> ExportLink? {
        guard isLink(href: href) else { return nil }
        return load().last { $0.url == href }
    }

    /// A paused export of a link that is not stored here ("Export from URL"): its pCloud folder is not known, and
    /// the row's `folderPath` is only a piece of the link.
    static func isUnstoredLink(href: String?) -> Bool {
        isLink(href: href) && link(forHref: href) == nil
    }

    /// Stored links by queue item id (LAN callbacks are not on the main actor).
    nonisolated static func urlsById() -> [String: String] {
        Dictionary(load().map { ($0.id, $0.url) }, uniquingKeysWith: { _, last in last })
    }

    static func hasLink(id: String) -> Bool {
        load().contains { $0.id == id }
    }

    /// The export item for this trigger's link; `item` is nil when the pCloud path must be used. A link that
    /// fails a check is forgotten, so the item goes on by path only, from `checkpointMs` if the link export
    /// had already got somewhere.
    static func usableItem(
        forId id: String?,
        region: PCloudRegion
    ) async -> (item: WebDAVItem?, checkpointMs: Int64?) {
        guard let id, let link = load().last(where: { $0.id == id }) else { return (nil, nil) }
        var reason: String?
        // The IP lookup is skipped for a link that has already expired.
        if link.verdict(currentIP: link.wanIP) == .expired {
            reason = "link expired"
        } else {
            switch link.verdict(currentIP: await currentWANIP(region: region)) {
            case .tryIt: reason = await refusal(of: link.url)
            case .expired: reason = "link expired"
            case .ipUnknown: reason = "internet IP could not be compared"
            case .ipDiffers: reason = "link was signed for another internet IP"
            }
        }
        guard reason == nil,
              let url = URL(string: link.url),
              let name = URLMediaDownload.sanitizeSaveFileName(link.displayName, sourceURL: url) else {
            let checkpointMs = forget(link)
            ExportRuntimeLog.mirror(
                "Direct link not used for \(link.displayName) (\(reason ?? "invalid link")) — using the pCloud path "
                    + "from \(ResumeTimeFormat.formatMs(checkpointMs ?? 0))"
            )
            return (nil, checkpointMs)
        }
        return (WebDAVItem(href: link.url, name: name, isDirectory: false, contentLength: nil), nil)
    }

    /// Drop the link and the paused row / parked media of an export that ran from it: the path export is a new
    /// one. Returns the media time that export had reached, for the path export to start at.
    @discardableResult
    static func forget(_ link: ExportLink) -> Int64? {
        remove(id: link.id)
        guard let entry = ResumeStore.shared.snapshotEntries().first(where: { $0.href == link.url }) else {
            return nil
        }
        let checkpointMs = pathStartMs(after: entry)
        ResumeStore.shared.dismissPausedExport(entry)
        return checkpointMs
    }

    /// Where the path export takes over from an unfinished link export; nil means from the start.
    /// A checkpoint at the very end is not used: the exporter rejects a seek past the end.
    nonisolated static func pathStartMs(after entry: ResumeEntry) -> Int64? {
        guard entry.exportInProgress else { return nil }
        let ms = entry.effectiveResumeSeekMs
        guard ms > 0 else { return nil }
        if let durationMs = entry.sourceDurationMs, durationMs > 0, ms >= durationMs - 1000 { return nil }
        return ms
    }

    // MARK: - Network

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config)
    }()

    /// pCloud `getip` (no login): the internet IP pCloud sees for this phone now.
    private static func currentWANIP(region: PCloudRegion) async -> String? {
        let url = region.apiBaseURL.appendingPathComponent("getip")
        guard let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["ip"] as? String
    }

    /// Nil when pCloud serves the file; else why not. Reads the headers only.
    static func refusal(of link: String) async -> String? {
        guard let url = URL(string: link) else { return "invalid link" }
        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            bytes.task.cancel()
            guard let http = response as? HTTPURLResponse else { return "no HTTP answer" }
            guard http.statusCode == 200 || http.statusCode == 206 else { return "pCloud answered HTTP \(http.statusCode)" }
            let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            return type.contains("text/html") || type.contains("json") ? "pCloud sent an error page" : nil
        } catch {
            return error.localizedDescription
        }
    }
}
