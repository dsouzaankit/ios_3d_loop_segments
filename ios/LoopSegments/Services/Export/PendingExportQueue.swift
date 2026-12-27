import Foundation

/// Not-yet-started companion / LAN export jobs (FIFO). Separate from Paused (`ResumeStore`).
struct PendingExportItem: Codable, Identifiable, Equatable {
    var id: String
    var folderPath: String?
    var displayName: String
    var seekMs: Int64?
    /// The companion request it came in with; a preempted export goes back right behind the new request.
    var batchId: String?

    init(
        id: String = UUID().uuidString,
        folderPath: String?,
        displayName: String,
        seekMs: Int64? = nil,
        batchId: String? = nil
    ) {
        self.id = id.isEmpty ? UUID().uuidString : id
        self.folderPath = folderPath
        self.displayName = displayName
        self.seekMs = seekMs
        self.batchId = batchId
    }
}

enum PendingExportEnqueueMode: String, Codable {
    case append
    case prepend
    case replace
}

@MainActor
final class PendingExportQueue: ObservableObject {
    static let shared = PendingExportQueue()

    static let maxItems = 50
    /// Readable off the main actor (LAN `status.json`).
    nonisolated static let relativePath = "pcld_ios_media/scripts/export_pending_queue.json"

    @Published private(set) var items: [PendingExportItem] = []
    @Published private(set) var revision: Int = 0
    /// Set when paused checkpoints are moved onto the FIFO — next `drainIfIdle` clears user Pause hold.
    private var pauseHoldReleaseRequested = false
    /// Last item handed to the trigger file, so a pCloud outage can put it back.
    private var lastPopped: PendingExportItem?
    /// No automatic starts before this (pCloud was unreachable, or the app signed out); a direct start is not held.
    private var drainHoldUntil: Date?
    static let outageHoldSeconds: TimeInterval = 120

    private init() {
        loadFromDisk()
    }

    var count: Int { items.count }

    func snapshot() -> [PendingExportItem] { items }

    func requestPauseHoldRelease() {
        pauseHoldReleaseRequested = true
    }

    @discardableResult
    func consumePauseHoldReleaseRequest() -> Bool {
        guard pauseHoldReleaseRequested else { return false }
        pauseHoldReleaseRequested = false
        return true
    }

    @discardableResult
    func enqueue(_ newItems: [PendingExportItem], mode: PendingExportEnqueueMode) -> [PendingExportItem] {
        let cleaned = newItems
            .map { item -> PendingExportItem in
                var copy = item
                let name = copy.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.displayName = name
                if let folder = copy.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !folder.isEmpty {
                    copy.folderPath = WebDAVURLBuilder.directoryListingPath(folder)
                } else {
                    copy.folderPath = nil
                }
                if copy.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    copy.id = UUID().uuidString
                }
                return copy
            }
            .filter { !$0.displayName.isEmpty }

        switch mode {
        case .replace:
            items = Array(cleaned.prefix(Self.maxItems))
        case .append:
            items.append(contentsOf: cleaned)
            if items.count > Self.maxItems {
                items = Array(items.suffix(Self.maxItems))
            }
        case .prepend:
            items = cleaned + items
            if items.count > Self.maxItems {
                items = Array(items.prefix(Self.maxItems))
            }
        }
        persist()
        return cleaned
    }

    @discardableResult
    func popFront() -> PendingExportItem? {
        guard !items.isEmpty else { return nil }
        let first = items.removeFirst()
        lastPopped = first
        persist()
        return first
    }

    /// pCloud was unreachable (or the app signed out) while resolving `triggerId`: pause the FIFO `outageHoldSeconds`, and put the item
    /// back at the front if it came from here. `fallback` is a direct click (never queued): since build 489 it
    /// joins the front of the queue the same way and starts by itself once pCloud answers, unless the same file
    /// is already queued. Returns false only when there is nothing to retry.
    func holdForPCloudOutage(triggerId: String?, fallback: PendingExportItem? = nil) -> Bool {
        drainHoldUntil = Date().addingTimeInterval(Self.outageHoldSeconds)
        if var item = lastPopped, item.id == triggerId {
            lastPopped = nil
            // New id: the app ignores a trigger id it has already handled.
            item.id = UUID().uuidString
            // The checkpoint of a direct link that was dropped while resolving.
            item.seekMs = fallback?.seekMs ?? item.seekMs
            enqueue([item], mode: .prepend)
            return true
        }
        guard var single = fallback else { return false }
        let folder = single.folderPath.map { WebDAVURLBuilder.directoryListingPath($0) }
        let alreadyQueued = items.contains { queued in
            queued.displayName == single.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                && queued.folderPath == folder
        }
        if alreadyQueued { return true }
        single.id = UUID().uuidString
        enqueue([single], mode: .prepend)
        return true
    }

    /// A direct-link export was paused for a new request: queue it again right behind that request's files.
    func requeuePreempted(_ item: PendingExportItem) {
        let newRequest = lastPopped
        // The new request is the same file: one export is enough.
        if let newRequest, newRequest.displayName == item.displayName { return }
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.insert(item, at: Self.insertIndex(in: items, behindBatch: newRequest?.batchId))
        if items.count > Self.maxItems { items = Array(items.prefix(Self.maxItems)) }
        persist()
    }

    nonisolated static func insertIndex(in items: [PendingExportItem], behindBatch batchId: String?) -> Int {
        guard let batchId else { return 0 }
        return items.firstIndex { $0.batchId != batchId } ?? items.count
    }

    /// Hand the front item to the trigger file so the runner starts it (soft-pauses a running export).
    @discardableResult
    func startFront() -> (httpStatus: Int, payload: [String: Any])? {
        guard let first = popFront() else { return nil }
        return Self.writeTrigger(for: first)
    }

    private static func writeTrigger(for item: PendingExportItem) -> (httpStatus: Int, payload: [String: Any]) {
        LANExportTriggerControl.queueStartExportFromFolder(
            folderPath: item.folderPath ?? "",
            displayName: item.displayName,
            seekMs: item.seekMs,
            triggerId: item.id
        )
    }

    func remove(id: String) {
        let before = items.count
        items.removeAll { $0.id == id }
        if items.count != before { persist() }
    }

    @discardableResult
    func removeReturningChanged(id: String) -> Bool {
        let before = items.count
        items.removeAll { $0.id == id }
        let changed = items.count != before
        if changed { persist() }
        return changed
    }

    func clear() {
        guard !items.isEmpty else { return }
        items = []
        persist()
    }

    /// REST manage: `action=remove` (needs `id`) or `action=clear`.
    static func manageFromREST(action: String, id: String?) -> (httpStatus: Int, payload: [String: Any]) {
        let act = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch act {
        case "clear":
            let before = shared.count
            shared.clear()
            return (
                200,
                [
                    "status": "ok",
                    "action": "clear",
                    "removed": before,
                    "pendingCount": shared.count,
                    "message": before == 0 ? "Queue already empty" : "Cleared \(before) queued item(s)",
                ]
            )
        case "remove":
            let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                return (
                    400,
                    [
                        "status": "rejected",
                        "action": "remove",
                        "message": "id required",
                    ]
                )
            }
            let changed = shared.removeReturningChanged(id: trimmed)
            return (
                changed ? 200 : 404,
                [
                    "status": changed ? "ok" : "not_found",
                    "action": "remove",
                    "id": trimmed,
                    "pendingCount": shared.count,
                    "message": changed ? "Removed from queue" : "No queued item with that id",
                ]
            )
        default:
            return (
                400,
                [
                    "status": "rejected",
                    "message": "Unknown action — use remove (with id) or clear",
                ]
            )
        }
    }

    /// Start next pending job when idle. Skips while user/auto Pause is held or an export is active.
    /// Soft-paused checkpoints (Paused tab) must NOT block drain — only `userRequestedExportPause`.
    func drainIfIdle(session: AppSession) {
        if consumePauseHoldReleaseRequest() {
            session.releaseExportPauseHoldForPendingQueue()
        }
        guard !session.isExportRunning, !session.isExportCoordinatorBusy else { return }
        guard !session.userRequestedExportPause else { return }
        // Avoid overwriting an unconsumed trigger (e.g. startFirst just wrote one).
        if LANExportTriggerControl.hasPendingTriggerFile { return }
        // Folder resolve / startExport handoff still idle — do not pop the rest of a companion batch.
        if LANExportResolveState.shared.blocksPendingDrain { return }
        if let hold = drainHoldUntil {
            if Date() < hold {
                // pCloud WebDAV is down or the app signed out, but a direct link does not need it. A link that fails its check is
                // forgotten, so the same item cannot come round again here.
                guard let index = items.firstIndex(where: { ExportLinkStore.hasLink(id: $0.id) }) else { return }
                let linked = items.remove(at: index)
                items.insert(linked, at: 0)
            } else {
                drainHoldUntil = nil
            }
        }
        guard let next = popFront() else { return }
        let queued = Self.writeTrigger(for: next)
        SearchDebugLog.log(
            "Pending queue drain → \(next.displayName) status=\(queued.httpStatus)"
        )
        ExportRuntimeLog.mirror("Pending queue: starting \(next.displayName)")
    }

    /// REST: enqueue items; optionally start the first immediately (soft-pauses a running export).
    static func queueFromREST(
        items: [PendingExportItem],
        mode: PendingExportEnqueueMode,
        startFirst: Bool,
        sessionIsBusy: Bool
    ) -> (httpStatus: Int, payload: [String: Any]) {
        guard !items.isEmpty else {
            return (
                400,
                [
                    "status": "rejected",
                    "message": "items[] required — each needs displayName (or saveName)",
                ]
            )
        }
        let accepted = shared.enqueue(items, mode: mode)
        guard !accepted.isEmpty else {
            return (
                400,
                [
                    "status": "rejected",
                    "message": "No valid items (displayName required)",
                ]
            )
        }

        var payload: [String: Any] = [
            "status": "queued",
            "mode": mode.rawValue,
            "accepted": accepted.count,
            "pendingCount": shared.count,
            "pending": shared.items.prefix(20).map { item -> [String: Any] in
                var row: [String: Any] = [
                    "id": item.id,
                    "displayName": item.displayName,
                ]
                if let folder = item.folderPath { row["folderPath"] = folder }
                if let seek = item.seekMs { row["seekMs"] = seek }
                return row
            },
            "message": "Pending export queue updated",
        ]

        if startFirst {
            // Pop front and write export_trigger so Runner starts it (soft-pauses if busy).
            if let started = shared.startFront() {
                payload["started"] = started.payload
                payload["pendingCount"] = shared.count
                payload["message"] = sessionIsBusy
                    ? "Prepended queue; starting first item (soft-pauses current export)"
                    : "Queue accepted; starting first item"
                return (202, payload)
            }
        }

        return (202, payload)
    }

    /// Whether `entry` is the paused checkpoint of an export that is also waiting in the queue: its row stays
    /// off Paused until the queued copy starts or is removed. `linkURLs` is `ExportLinkStore.urlsById()`.
    /// Only the same export counts; the same clip under a newer direct link is another one.
    nonisolated static func isQueued(
        _ entry: ResumeEntry, in items: [PendingExportItem], linkURLs: [String: String]
    ) -> Bool {
        guard !entry.isSourceUnavailable, let href = entry.href, !href.isEmpty else { return false }
        return items.contains { item in
            if let url = linkURLs[item.id] { return url == href }
            guard let folder = item.folderPath else { return false }
            return WebDAVURLBuilder.fileHref(name: item.displayName, inFolder: folder) == href
        }
    }

    /// The queue as last saved, for callers off the main actor.
    nonisolated static func storedItems() -> [PendingExportItem] {
        guard let url = ExportPaths.urlForLANWritableMedia(relativePath: relativePath),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PendingExportItem].self, from: data)) ?? []
    }

    private func persist() {
        revision += 1
        guard let url = ExportPaths.urlForLANWritableMedia(relativePath: Self.relativePath) else { return }
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: url, options: .atomic)
        } catch {
            SearchDebugLog.log("PendingExportQueue persist failed: \(error.localizedDescription)")
        }
    }

    private func loadFromDisk() {
        items = Array(Self.storedItems().prefix(Self.maxItems))
    }
}
