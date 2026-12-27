import Foundation

extension Notification.Name {
    static let lanExportTriggerDidQueue = Notification.Name("lanExportTriggerDidQueue")
}

struct LANExportTrigger: Codable {
    enum Command: String, Codable {
        case startExport = "start_export"
        case startExportRandom = "start_export_random"
        case resumeExport = "resume_export"
        case pauseExport = "pause_export"
        case stopExport = "stop_export"
        case clearMedia = "clear_media"
        case trimMedia = "trim_media"
        case downloadURL = "download_url"
    }

    enum RandomPool: String, Codable {
        case sameFolder = "same_folder"
        case bookmarks
    }

    var version: Int?
    var command: Command
    var href: String?
    var displayName: String?
    var seekMs: Int64?
    /// Idempotency token — same `id` is not processed twice.
    var id: String?
    var pool: RandomPool?
    /// pCloud folder listing path for `start_export_random` / `start_export` (one-level resolve).
    var folderPath: String?
    /// HTTP(S) URL for `download_url`.
    var url: String?
    /// Display name / basename for the export (same as browse Export display name).
    /// Also accepted as the filename for `start_export` with `folderPath` (alias of `displayName`).
    var saveName: String?
}

struct LANExportTriggerAck: Codable {
    var receivedAt: String
    var command: String
    var status: String
    var message: String
    var triggerId: String?
    /// The video the trigger was for, when known (shown on the LAN page).
    var displayName: String?
}

/// Blocks pending-FIFO drain while a LAN/companion start is still resolving or handing off to `startExport`.
/// Also drives the orange “Starting…” banner before `isExportRunning` flips on.
@MainActor
final class LANExportResolveState: ObservableObject {
    static let shared = LANExportResolveState()

    @Published private(set) var displayName: String?
    private(set) var blocksPendingDrain = false

    func begin(displayName: String?) {
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.displayName = trimmed.isEmpty ? "file" : trimmed
        blocksPendingDrain = true
        SearchDebugLog.log(
            "LAN trigger: resolving “\(self.displayName ?? "file")” — pending FIFO waits until export starts"
        )
    }

    func finishWithoutStarting() {
        displayName = nil
        blocksPendingDrain = false
    }

    func finishStartAttempt() {
        displayName = nil
        blocksPendingDrain = false
    }
}

enum LANExportTriggerControl {
    static let triggerRelativePath = "\(ExportPaths.mediaExportFolderName)/scripts/export_trigger.json"
    static let ackRelativePath = "\(ExportPaths.mediaExportFolderName)/scripts/export_trigger.ack.json"
    private static let enabledKey = "lanExportTriggerEnabled"
    private static let lastHandledIdKey = "lanExportTriggerLastHandledId"
    /// Unconsumed `export_trigger.json` older than this is dropped instead of run.
    static let maxUnconsumedTriggerAgeSeconds: TimeInterval = 300

    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var triggerURL: URL? {
        ExportPaths.urlForLANWritableMedia(relativePath: triggerRelativePath)
    }

    /// True when `export_trigger.json` exists and has not been consumed yet.
    static var hasPendingTriggerFile: Bool {
        guard let url = triggerURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static var ackURL: URL? {
        ExportPaths.urlForLANWritableMedia(relativePath: ackRelativePath)
    }

    /// Writes `export_trigger.json` for LAN REST / scripts (polled ~2s while app is active).
    @discardableResult
    static func queueTrigger(_ trigger: LANExportTrigger) -> Bool {
        guard let url = triggerURL else { return false }
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(trigger)
            try data.write(to: url, options: .atomic)
            writeAck(
                command: trigger.command.rawValue,
                status: "queued",
                message: "Trigger written — waiting for app poller to consume",
                triggerId: trigger.id
            )
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .lanExportTriggerDidQueue, object: nil)
            }
            return true
        } catch {
            return false
        }
    }

    /// REST helper: queue `download_url` (same as browse **Export from URL**).
    static func queueDownloadURLExport(
        urlString: String,
        saveName: String?,
        triggerId: String?
    ) -> (httpStatus: Int, payload: [String: Any]) {
        let rawURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let remoteURL = URL(string: rawURL),
              let scheme = remoteURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (
                400,
                [
                    "status": "rejected",
                    "command": LANExportTrigger.Command.downloadURL.rawValue,
                    "message": "url must be a valid http(s) URL",
                ]
            )
        }
        let requestedName = saveName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallback = remoteURL.lastPathComponent.isEmpty ? "download" : remoteURL.lastPathComponent
        guard let name = URLMediaDownload.sanitizeSaveFileName(
            requestedName.isEmpty ? fallback : requestedName,
            sourceURL: remoteURL
        ) else {
            return (
                400,
                [
                    "status": "rejected",
                    "command": LANExportTrigger.Command.downloadURL.rawValue,
                    "message": "saveName is invalid",
                ]
            )
        }
        let trimmedId = triggerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let id = trimmedId.isEmpty ? UUID().uuidString : trimmedId
        let trigger = LANExportTrigger(
            version: 1,
            command: .downloadURL,
            href: nil,
            displayName: nil,
            seekMs: nil,
            id: id,
            pool: nil,
            folderPath: nil,
            url: remoteURL.absoluteString,
            saveName: name
        )
        guard queueTrigger(trigger) else {
            return (
                500,
                [
                    "status": "error",
                    "command": LANExportTrigger.Command.downloadURL.rawValue,
                    "message": "Could not write export_trigger.json",
                    "triggerId": id,
                ]
            )
        }
        return (
            202,
            [
                "status": "queued",
                "command": LANExportTrigger.Command.downloadURL.rawValue,
                "message": "Export from URL queued — keep Loop Segments open (foreground, exporting, or Keep Alive)",
                "triggerId": id,
                "url": remoteURL.absoluteString,
                "saveName": name,
                "ack": "/\(ackRelativePath)",
            ]
        )
    }

    /// REST helper: queue `start_export` with optional `folderPath` + filename.
    /// Empty `folderPath` → phone resolves by WebDAV filename walk only.
    static func queueStartExportFromFolder(
        folderPath: String,
        displayName: String,
        seekMs: Int64?,
        triggerId: String?
    ) -> (httpStatus: Int, payload: [String: Any]) {
        let folder = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return (
                400,
                [
                    "status": "rejected",
                    "command": LANExportTrigger.Command.startExport.rawValue,
                    "message": "displayName (or saveName) is required — video filename",
                ]
            )
        }
        let trimmedId = triggerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let id = trimmedId.isEmpty ? UUID().uuidString : trimmedId
        let normalizedFolder: String? = folder.isEmpty
            ? nil
            : WebDAVURLBuilder.directoryListingPath(folder)
        let trigger = LANExportTrigger(
            version: 1,
            command: .startExport,
            href: nil,
            displayName: name,
            seekMs: seekMs,
            id: id,
            pool: nil,
            folderPath: normalizedFolder,
            url: nil,
            saveName: name
        )
        guard queueTrigger(trigger) else {
            return (
                500,
                [
                    "status": "error",
                    "command": LANExportTrigger.Command.startExport.rawValue,
                    "message": "Could not write export_trigger.json",
                    "triggerId": id,
                ]
            )
        }
        var payload: [String: Any] = [
            "status": "queued",
            "command": LANExportTrigger.Command.startExport.rawValue,
            "triggerId": id,
            "displayName": name,
            "ack": "/\(ackRelativePath)",
        ]
        if let normalizedFolder {
            payload["folderPath"] = normalizedFolder
            payload["message"] =
                "Export from folder queued — phone lists folderPath once, then WebDAV walk on failure"
        } else {
            payload["folderPath"] = NSNull()
            payload["message"] =
                "Export by filename queued — phone WebDAV walk (no folderPath; bookmark parents / open folder in Browse)"
        }
        return (202, payload)
    }

    @MainActor
    static func pollAndConsume(
        credentials: WebDAVCredentials?,
        currentItem: WebDAVItem,
        isExportRunning: Bool,
        isExportCoordinatorBusy: Bool,
        prepareForFreshStart: @escaping () async -> Void,
        pauseRunningForResolve: @escaping () async -> Void,
        resumeAfterFailedResolve: @escaping (String) -> Void,
        onStartExport: @escaping (WebDAVItem, Int64) -> Void,
        onPause: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onClearMedia: @escaping () -> Int,
        onTrimMedia: @escaping () -> Int
    ) async -> String? {
        guard isEnabled else { return nil }
        guard let url = triggerURL, FileManager.default.fileExists(atPath: url.path) else { return nil }

        // A click the app never consumed (poller stopped) must not start an export minutes later.
        if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) > maxUnconsumedTriggerAgeSeconds {
            let stale = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LANExportTrigger.self, from: $0) }
            try? FileManager.default.removeItem(at: url)
            let age = Int(Date().timeIntervalSince(modified))
            writeAck(
                command: stale?.command.rawValue ?? "unknown",
                status: "expired",
                message: "Dropped trigger left unconsumed for \(age) s — click again",
                triggerId: stale?.id
            )
            ExportRuntimeLog.mirror(
                "LAN trigger expired (\(age) s old, \(stale?.command.rawValue ?? "?") \(stale?.displayName ?? "")) — not started"
            )
            return "Trigger expired"
        }

        guard let data = try? Data(contentsOf: url) else { return nil }

        let trigger: LANExportTrigger
        do {
            trigger = try JSONDecoder().decode(LANExportTrigger.self, from: data)
        } catch {
            try? FileManager.default.removeItem(at: url)
            writeAck(command: "parse_error", status: "rejected", message: error.localizedDescription, triggerId: nil)
            return "Trigger rejected — invalid JSON"
        }
        // Take ownership now so a later POST can write a new trigger while this one resolves.
        // Pending FIFO drain is blocked until this start is running (or rejected) — a 2s poll
        // tick must not pop the rest of a companion batch during folder resolve.
        try? FileManager.default.removeItem(at: url)
        writeAck(
            command: trigger.command.rawValue,
            status: "resolving",
            message: "App consumed trigger — resolving \(trigger.displayName ?? trigger.saveName ?? trigger.command.rawValue)",
            triggerId: trigger.id
        )

        let startLike: Bool = {
            switch trigger.command {
            case .startExport, .startExportRandom, .resumeExport, .downloadURL:
                return true
            case .pauseExport, .stopExport, .clearMedia, .trimMedia:
                return false
            }
        }()
        var didScheduleStart = false
        if startLike {
            LANExportResolveState.shared.begin(displayName: trigger.displayName ?? trigger.saveName)
        }
        defer {
            if startLike, !didScheduleStart {
                LANExportResolveState.shared.finishWithoutStarting()
            }
        }
        func scheduleStart(_ item: WebDAVItem, _ seekMs: Int64) {
            didScheduleStart = true
            onStartExport(item, seekMs)
        }

        if let triggerId = trigger.id?.trimmingCharacters(in: .whitespacesAndNewlines), !triggerId.isEmpty {
            let last = UserDefaults.standard.string(forKey: lastHandledIdKey)
            if last == triggerId {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "ignored",
                    message: "Duplicate trigger id",
                    triggerId: triggerId
                )
                return "Ignored duplicate trigger"
            }
            UserDefaults.standard.set(triggerId, forKey: lastHandledIdKey)
        }

        switch trigger.command {
        case .startExport:
            // Soft-pause only — do not archive until resolve succeeds (failed walk must not kill the current run).
            if isExportRunning || isExportCoordinatorBusy {
                await pauseRunningForResolve()
            }
            let item: WebDAVItem
            var resolveNote = ""
            let fileName = startExportFileName(from: trigger)
            let folderRaw = trigger.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hrefItem = webDAVItem(from: trigger)
            var startSeekMs = trigger.seekMs
            // A link needs no pCloud login.
            let link = await ExportLinkStore.usableItem(
                forId: trigger.id,
                region: credentials?.region ?? .lastSignedIn
            )
            startSeekMs = link.checkpointMs ?? startSeekMs
            if let linkItem = link.item {
                item = linkItem
                resolveNote = "direct link"
            } else if let fileName, !folderRaw.isEmpty {
                guard let credentials else {
                    // Keep it: the companion has already deleted its copy of the request.
                    _ = PendingExportQueue.shared.holdForPCloudOutage(
                        triggerId: trigger.id,
                        fallback: PendingExportItem(
                            folderPath: folderRaw,
                            displayName: fileName,
                            seekMs: startSeekMs
                        )
                    )
                    let message = "Not signed in to pCloud, and no usable direct link — kept in the queue until you sign in"
                    ExportRuntimeLog.mirror("Export not started: \(fileName): \(message)")
                    writeAck(
                        command: trigger.command.rawValue,
                        status: "rejected",
                        message: message,
                        triggerId: trigger.id,
                        displayName: fileName
                    )
                    resumeAfterFailedResolve("not signed in")
                    return "Trigger rejected — \(message)"
                }
                do {
                    item = try await AlternateExportFilePicker.findVideo(
                        named: fileName,
                        in: folderRaw,
                        credentials: credentials
                    )
                    resolveNote = "folder list"
                    PCloudInbox.shared.noteWebDAVWorks()
                } catch {
                    let folderError = error.localizedDescription
                    PCloudInbox.shared.noteWebDAVFailure(error)
                    if WebDAVMediaSession.isPCloudUnreachable(error) {
                        let kept = PendingExportQueue.shared.holdForPCloudOutage(
                            triggerId: trigger.id,
                            fallback: PendingExportItem(
                                folderPath: folderRaw,
                                displayName: fileName,
                                seekMs: startSeekMs
                            )
                        )
                        let next = kept ? "kept in the queue, next try in 2 min" : "try again later"
                        let message = "pCloud WebDAV is not responding (\(folderError)) — \(next)"
                        SearchDebugLog.log("start_export \"\(fileName)\": \(message)")
                        ExportRuntimeLog.mirror("Export not started: \(message)")
                        writeAck(
                            command: trigger.command.rawValue,
                            status: "rejected",
                            message: message,
                            triggerId: trigger.id,
                            displayName: fileName
                        )
                        // No resume of the export this request paused: it reads from the same WebDAV,
                        // so it would only hang at its file check. It stays paused at its checkpoint.
                        return "Trigger rejected — \(message)"
                    }
                    SearchDebugLog.log(
                        "start_export folder resolve failed (\(folderError)) — not walking; source unavailable for \"\(fileName)\""
                    )
                    ResumeStore.shared.markPCloudSourceUnavailable(
                        displayName: fileName,
                        href: hrefItem?.href,
                        folderPath: folderRaw
                    )
                    let message = "\(folderError) — \(ResumeStore.pCloudSourceUnavailableMessage)"
                    writeAck(
                        command: trigger.command.rawValue,
                        status: "rejected",
                        message: message,
                        triggerId: trigger.id,
                        displayName: fileName
                    )
                    resumeAfterFailedResolve("file not found")
                    return "Trigger rejected — \(message)"
                }
            } else if let hrefItem {
                // LAN Browse "Export 0:00" sends href + displayName — prefer href (do not walk by name).
                item = hrefItem
                resolveNote = "href"
            } else if let fileName {
                guard let credentials else {
                    writeAck(
                        command: trigger.command.rawValue,
                        status: "rejected",
                        message: "Not signed in to pCloud",
                        triggerId: trigger.id
                    )
                    return "Not signed in"
                }
                SearchDebugLog.log("start_export: no folderPath/href — WebDAV walk for \"\(fileName)\"")
                switch await resolveViaWebDAVWalk(
                    fileName: fileName,
                    credentials: credentials,
                    currentItem: currentItem,
                    folderErrorPrefix: nil
                ) {
                case .success(let walked, let note):
                    item = walked
                    resolveNote = note
                case .failure(let message):
                    writeAck(
                        command: trigger.command.rawValue,
                        status: "rejected",
                        message: message,
                        triggerId: trigger.id
                    )
                    return "Trigger rejected — \(message)"
                }
            } else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "start_export requires displayName/saveName (optional folderPath), or href+displayName",
                    triggerId: trigger.id
                )
                return "Trigger rejected — missing folderPath/name or href/name"
            }
            if let paused = ResumeStore.mostRecentPausedExport(),
               paused.fileKey == item.fileKey,
               let pausedItem = webDAVItem(from: paused) {
                let seekMs = paused.effectiveResumeSeekMs
                writeAck(
                    command: trigger.command.rawValue,
                    status: "accepted",
                    message: "Resuming paused \(pausedItem.name) at \(ResumeTimeFormat.formatMs(seekMs))",
                    triggerId: trigger.id
                )
                scheduleStart(pausedItem, seekMs)
                return "LAN trigger — resume paused \(pausedItem.name)"
            }
            await prepareForFreshStart()
            let seek = ResumeSeek.clampMs(max(0, startSeekMs ?? 0), sourceDurationMs: nil)
            let via = resolveNote.isEmpty ? "" : " via \(resolveNote)"
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: "Starting \(item.name) at \(ResumeTimeFormat.formatMs(seek))\(via)",
                triggerId: trigger.id
            )
            scheduleStart(item, seek)
            return "LAN trigger — export \(item.name)"

        case .startExportRandom:
            guard let credentials else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "Not signed in to pCloud",
                    triggerId: trigger.id
                )
                return "Not signed in"
            }
            if isExportRunning || isExportCoordinatorBusy {
                await pauseRunningForResolve()
            }
            let pool = mapPool(trigger.pool)
            do {
                let picked: WebDAVItem
                if let folderRaw = trigger.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !folderRaw.isEmpty {
                    let folder = WebDAVURLBuilder.directoryListingPath(folderRaw)
                    picked = try await AlternateExportFilePicker.pickRandom(
                        excluding: nil,
                        folderPath: folder,
                        credentials: credentials
                    )
                } else if pool == .sameFolder, currentItem.isDirectory {
                    let folder = WebDAVURLBuilder.directoryListingPath(currentItem.href)
                    picked = try await AlternateExportFilePicker.pickRandom(
                        excluding: nil,
                        folderPath: folder,
                        credentials: credentials
                    )
                } else {
                    picked = try await AlternateExportFilePicker.pickRandom(
                        excluding: currentItem.isDirectory ? nil : currentItem.fileKey,
                        source: pool,
                        currentItem: currentItem,
                        credentials: credentials
                    )
                }
                writeAck(
                    command: trigger.command.rawValue,
                    status: "accepted",
                    message: "Starting random: \(picked.name)",
                    triggerId: trigger.id
                )
                await prepareForFreshStart()
                scheduleStart(picked, max(0, trigger.seekMs ?? 0))
                return "LAN trigger — random \(picked.name)"
            } catch {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: error.localizedDescription,
                    triggerId: trigger.id
                )
                return error.localizedDescription
            }

        case .resumeExport:
            if isExportRunning {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "Export already running",
                    triggerId: trigger.id
                )
                return "Export already running"
            }
            guard let entry = ResumeStore.mostRecentPausedExport() else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "No paused export",
                    triggerId: trigger.id
                )
                return "No paused export"
            }
            guard let item = webDAVItem(from: entry) else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "Paused export missing href",
                    triggerId: trigger.id
                )
                return "Paused export missing href"
            }
            let seekMs = entry.effectiveResumeSeekMs
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: "Resuming \(item.name) at \(ResumeTimeFormat.formatMs(seekMs))",
                triggerId: trigger.id
            )
            scheduleStart(item, seekMs)
            return "LAN trigger — resume \(item.name)"

        case .pauseExport:
            guard isExportRunning else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "No export running",
                    triggerId: trigger.id
                )
                return "Nothing to pause"
            }
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: "Pause requested",
                triggerId: trigger.id
            )
            onPause()
            return "LAN trigger — paused"

        case .stopExport:
            let hasPausedExport = ResumeStore.mostRecentPausedExport() != nil
            guard isExportRunning || hasPausedExport || ExportMediaArchive.hasActiveExportMediaOnDisk() else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "No export to stop",
                    triggerId: trigger.id
                )
                return "Nothing to stop"
            }
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: "Stop requested — loop/ removed, working copies archived",
                triggerId: trigger.id
            )
            onStop()
            return "LAN trigger — stopped"

        case .clearMedia:
            guard !isExportRunning, !isExportCoordinatorBusy else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "Export running — stop first",
                    triggerId: trigger.id
                )
                return "Clear media rejected — export running"
            }
            let cleared = onClearMedia()
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: cleared > 0
                    ? "Cleared \(cleared) media file(s) (active + archive/ + downloads/)"
                    : "No media files to clear",
                triggerId: trigger.id
            )
            return cleared > 0 ? "LAN trigger — cleared \(cleared) file(s)" : "LAN trigger — no media to clear"

        case .trimMedia:
            guard !isExportRunning, !isExportCoordinatorBusy else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "Export running — stop first",
                    triggerId: trigger.id
                )
                return "Trim media rejected — export running"
            }
            let trimmed = onTrimMedia()
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: trimmed > 0
                    ? "Trimmed archive/ — removed \(trimmed) file(s) (kept last \(ExportMediaArchive.manualKeepCount) batches)"
                    : "Nothing to trim (at or below \(ExportMediaArchive.manualKeepCount) batches)",
                triggerId: trigger.id
            )
            return trimmed > 0 ? "LAN trigger — trimmed \(trimmed) file(s)" : "LAN trigger — nothing to trim"

        case .downloadURL:
            let rawURL = trigger.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let remoteURL = URL(string: rawURL),
                  let scheme = remoteURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "download_url requires a valid http(s) url",
                    triggerId: trigger.id
                )
                return "Trigger rejected — invalid url"
            }
            let requestedName = trigger.saveName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let saveName = URLMediaDownload.sanitizeSaveFileName(
                requestedName.isEmpty ? (remoteURL.lastPathComponent.isEmpty ? "download" : remoteURL.lastPathComponent) : requestedName,
                sourceURL: remoteURL
            ) else {
                writeAck(
                    command: trigger.command.rawValue,
                    status: "rejected",
                    message: "download_url requires a valid saveName",
                    triggerId: trigger.id
                )
                return "Trigger rejected — invalid saveName"
            }
            if isExportRunning || isExportCoordinatorBusy {
                await pauseRunningForResolve()
            }
            let item = WebDAVItem(
                href: remoteURL.absoluteString,
                name: saveName,
                isDirectory: false,
                contentLength: nil
            )
            writeAck(
                command: trigger.command.rawValue,
                status: "accepted",
                message: "Starting export \(saveName) from URL (60 s segments if the link allows byte ranges, else vanilla → segments)",
                triggerId: trigger.id
            )
            await prepareForFreshStart()
            scheduleStart(item, 0)
            return "LAN trigger — URL export \(saveName)"
        }
    }

    private static func mapPool(_ pool: LANExportTrigger.RandomPool?) -> AlternateExportFileSource {
        switch pool {
        case .bookmarks: return .bookmarks
        case .sameFolder, .none: return .sameFolder
        }
    }

    /// Filename for `start_export` with `folderPath` — `displayName` or `saveName`.
    private static func startExportFileName(from trigger: LANExportTrigger) -> String? {
        for raw in [trigger.displayName, trigger.saveName] {
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// Browse / bookmark roots for filename walk fallback (current folder when known).
    private static func startExportBrowsePaths(currentItem: WebDAVItem) -> [String] {
        if currentItem.isDirectory {
            return [WebDAVURLBuilder.directoryListingPath(currentItem.href)]
        }
        if let parent = AlternateExportFilePicker.parentFolderPath(for: currentItem) {
            return [parent]
        }
        return ["/"]
    }

    private enum WalkResolveResult {
        case success(WebDAVItem, note: String)
        case failure(String)
    }

    private static func resolveViaWebDAVWalk(
        fileName: String,
        credentials: WebDAVCredentials,
        currentItem: WebDAVItem,
        folderErrorPrefix: String?
    ) async -> WalkResolveResult {
        let browsePaths = startExportBrowsePaths(currentItem: currentItem)
        do {
            if let walked = try await PCloudSearchService.findVideoByDisplayName(
                displayName: fileName,
                credentials: credentials,
                browsePaths: browsePaths,
                status: { note in SearchDebugLog.log("start_export walk: \(note)") }
            ) {
                let note: String
                if let folderErrorPrefix {
                    note = "WebDAV walk (folderPath failed: \(folderErrorPrefix))"
                } else {
                    note = "WebDAV walk (no folderPath)"
                }
                return .success(walked, note: note)
            }
            let miss = "WebDAV walk found no unique match for “\(fileName)” (bookmark parent folders / open folder in Browse)"
            if let folderErrorPrefix {
                return .failure("\(folderErrorPrefix) — \(miss)")
            }
            return .failure(miss)
        } catch {
            if let folderErrorPrefix {
                return .failure("\(folderErrorPrefix) — walk failed: \(error.localizedDescription)")
            }
            return .failure("WebDAV walk failed: \(error.localizedDescription)")
        }
    }

    private static func webDAVItem(from trigger: LANExportTrigger) -> WebDAVItem? {
        guard let href = trigger.href?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty else {
            return nil
        }
        let name = trigger.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if let name, !name.isEmpty {
            resolvedName = name
        } else {
            resolvedName = WebDAVURLBuilder.displayName(fromHref: href)
        }
        guard !resolvedName.isEmpty else { return nil }
        return WebDAVItem(href: href, name: resolvedName, isDirectory: false, contentLength: nil)
    }

    private static func webDAVItem(from entry: ResumeEntry) -> WebDAVItem? {
        guard let href = entry.href?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty else {
            return nil
        }
        let name = entry.resolvedDisplayName
        guard !name.isEmpty else { return nil }
        return WebDAVItem(href: href, name: name, isDirectory: false, contentLength: nil)
    }

    private static func writeAck(
        command: String,
        status: String,
        message: String,
        triggerId: String?,
        displayName: String? = nil
    ) {
        guard let url = ackURL else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ack = LANExportTriggerAck(
            receivedAt: ISO8601DateFormatter().string(from: Date()),
            command: command,
            status: status,
            message: message,
            triggerId: triggerId,
            displayName: displayName
        )
        guard let data = try? JSONEncoder().encode(ack) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
