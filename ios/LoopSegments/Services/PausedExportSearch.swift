import Foundation

/// Finds unfinished exports by name for the Browse search, without the network. A folder walk can miss them:
/// exports start without listing their folder, so it need not be in the search cache, and the walk is short.
enum PausedExportSearch {
    struct Hit: Equatable {
        /// What Browse opens: the link for a direct-link export (it keeps the checkpoint), else the pCloud file.
        var item: WebDAVItem
        /// The same file as a folder listing gives it; nil when its pCloud folder is not known.
        var listedHref: String?
    }

    /// Newest first. Skips rows marked unavailable (the file has moved). `linkFolder` gives the pCloud folder of
    /// a direct link; without one ("Export from URL" on the LAN page) the row is matched by name only.
    static func hits(
        for query: String,
        in entries: [ResumeEntry],
        linkFolder: (_ href: String) -> String?
    ) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return entries
            .filter { $0.exportInProgress && !$0.isSourceUnavailable }
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { entry -> Hit? in
                let href = entry.href?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = entry.resolvedDisplayName
                guard !href.isEmpty, !name.isEmpty else { return nil }
                var listedHref: String? = href
                var searchedPath = href
                if href.lowercased().hasPrefix("http") {
                    let folder = linkFolder(href)
                    listedHref = folder.flatMap { WebDAVURLBuilder.fileHref(name: name, inFolder: $0) }
                    searchedPath = folder ?? ""
                }
                guard "\(searchedPath)/\(name)".lowercased().contains(needle) else { return nil }
                let item = WebDAVItem(href: href, name: name, isDirectory: false, contentLength: nil)
                return Hit(item: item, listedHref: listedHref)
            }
    }

    @MainActor
    static func hits(for query: String) -> [Hit] {
        hits(for: query, in: ResumeStore.shared.snapshotEntries()) { href in
            ExportLinkStore.link(forHref: href)?.folderPath
        }
    }

    /// pCloud folders this phone knows, for finding a file by name: earlier exports, bookmarks, recent search hits.
    static func knownFolders(entries: [ResumeEntry], bookmarks: [String], recent: [String], limit: Int = 40) -> [String] {
        let exported = entries
            .filter { $0.href?.lowercased().hasPrefix("http") != true }
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap(\.folderPath)
        var seen = Set<String>()
        let folders = (bookmarks + exported + recent)
            .map { WebDAVURLBuilder.directoryListingPath($0) }
            .filter { $0 != "/" && seen.insert($0).inserted }
        return Array(folders.prefix(limit))
    }

    /// The file `name` in the first of `folders` that has it: one quick check per folder, no listing.
    /// `progress` gets the folders being checked now, and how many are done of how many.
    @MainActor
    static func findFile(
        named name: String, in folders: [String], credentials: WebDAVCredentials,
        progress: (_ checking: [String], _ done: Int, _ total: Int) -> Void
    ) async throws -> WebDAVItem? {
        let client = WebDAVClient(credentials: credentials)
        for start in stride(from: 0, to: folders.count, by: 4) {
            let batch = Array(folders[start ..< min(start + 4, folders.count)])
            progress(batch, start, folders.count)
            let found = try await withThrowingTaskGroup(of: (Int, WebDAVItem?).self) { group in
                for (index, folder) in batch.enumerated() {
                    group.addTask { (index, try await client.file(named: name, inFolder: folder)) }
                }
                var hits: [(Int, WebDAVItem)] = []
                for try await (index, item) in group {
                    if let item { hits.append((index, item)) }
                }
                return hits.min { $0.0 < $1.0 }?.1
            }
            if let found { return found }
        }
        return nil
    }

    /// Unfinished exports first, then what the search found, each file once.
    static func merge(_ hits: [Hit], with found: [WebDAVItem]) -> [WebDAVItem] {
        guard !hits.isEmpty else { return found }
        let byHref = Dictionary(found.map { ($0.href, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = Set(hits.flatMap { [$0.item.href, $0.listedHref].compactMap { $0 } })
        // The listed item is preferred when it is the same one: it has the file size.
        return hits.map { byHref[$0.item.href] ?? $0.item } + found.filter { !shown.contains($0.href) }
    }
}
