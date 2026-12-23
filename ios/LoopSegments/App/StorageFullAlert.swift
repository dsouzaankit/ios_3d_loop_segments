import UIKit

/// Pop-up for an export that stopped because iPhone storage is full. It offers to delete the oldest kept
/// export and retry. Exports also start without the Export screen (companion, pCloud inbox, queue), so it is
/// shown over whatever screen or sheet is open. In the background it waits: RootView calls `presentIfNeeded`
/// when the app becomes active. Several stopped exports are shown one after another.
@MainActor
enum StorageFullAlert {
    private struct Notice {
        var item: WebDAVItem
        var error: SegmentExporterError
    }

    /// The first one is on screen while `shown` is set.
    private static var notices: [Notice] = []
    private static weak var session: AppSession?
    private static weak var shown: UIAlertController?
    private static var shownAt = Date.distantPast
    private static var retry: Task<Void, Never>?

    /// The queue waits this long for an answer, so "Delete and retry" can run before the next queued export.
    private static let queueHoldSeconds: TimeInterval = 60

    static var holdsQueue: Bool {
        shown != nil && Date().timeIntervalSince(shownAt) < queueHoldSeconds
    }

    static func show(item: WebDAVItem, error: SegmentExporterError, session: AppSession) {
        self.session = session
        if let index = notices.firstIndex(where: { $0.item.fileKey == item.fileKey }) {
            notices[index].error = error
        } else {
            notices.append(Notice(item: item, error: error))
        }
        presentIfNeeded()
    }

    /// The export is running again: its pop-up is out of date.
    static func exportDidStart(_ item: WebDAVItem) {
        guard let index = notices.firstIndex(where: { $0.item.fileKey == item.fileKey }) else { return }
        notices.remove(at: index)
        if index == 0, let alert = shown {
            shown = nil
            alert.dismiss(animated: true)
        }
        presentLater()
    }

    static func presentIfNeeded() {
        guard shown == nil else { return }
        // Removed from Paused meanwhile: nothing left to retry.
        notices.removeAll { !ResumeStore.shared.exportWasInterrupted(for: $0.item) }
        guard let notice = notices.first else { return }
        // In the background the next activation presents it.
        guard UIApplication.shared.applicationState != .background else { return }
        guard UIApplication.shared.applicationState == .active, var top = rootViewController() else {
            presentLater()
            return
        }
        while let next = top.presentedViewController { top = next }
        // UIKit drops an alert presented while another screen is opening or closing.
        guard !top.isBeingPresented, !top.isBeingDismissed else {
            presentLater()
            return
        }
        let alert = makeAlert(for: notice)
        shown = alert
        shownAt = Date()
        top.present(alert, animated: true)
        // Still waiting without an answer (dropped, or closed along with the sheet under it): show it again.
        presentLater()
    }

    private static func makeAlert(for notice: Notice) -> UIAlertController {
        let item = notice.item
        var keep: Set<String> = [item.fileKey]
        if let session {
            keep.formUnion(session.storageRetryFileKeys)
            if let active = session.activeExportFileKey { keep.insert(active) }
        }
        let candidate = ReclaimableExport.oldestOnDisk(excludingFileKeys: keep)
        let alert = UIAlertController(
            title: "iPhone storage is full",
            message: message(itemName: item.name, error: notice.error, candidate: candidate),
            preferredStyle: .alert
        )
        guard let candidate else {
            alert.addAction(UIAlertAction(title: "OK", style: .cancel) { _ in answered(item) })
            return alert
        }
        alert.addAction(UIAlertAction(title: "Delete and retry", style: .destructive) { _ in
            answered(item)
            candidate.delete(activeFileKey: session?.activeExportFileKey)
            session?.retryAfterStorageFreed(item)
        })
        alert.addAction(UIAlertAction(title: "Not now", style: .cancel) { _ in answered(item) })
        return alert
    }

    private static func answered(_ item: WebDAVItem) {
        shown = nil
        notices.removeAll { $0.item.fileKey == item.fileKey }
        // The next stopped export, once this pop-up has closed.
        presentLater()
    }

    private static func presentLater() {
        retry?.cancel()
        retry = Task { @MainActor in
            while !Task.isCancelled, !notices.isEmpty {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                if let alert = shown, alert.presentingViewController == nil { shown = nil }
                if shown == nil {
                    // Starts its own retry when it still needs one.
                    presentIfNeeded()
                    return
                }
            }
        }
    }

    private static func rootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
    }

    // MARK: Text

    nonisolated static func message(
        itemName: String,
        error: SegmentExporterError,
        candidate: ReclaimableExport?
    ) -> String {
        guard let candidate, case .insufficientDiskSpace(let needed, let available) = error else {
            return "“\(itemName)” stopped.\n\n\(error.localizedDescription)\n\nThen start it again to continue."
        }
        let kind: String
        let effect: String
        switch candidate.kind {
        case .archived:
            kind = "Finished export, archived"
            effect = ""
        case .partial:
            kind = "Partly exported, paused"
            effect = " It also leaves the Paused list."
        }
        let when = candidate.date.formatted(date: .abbreviated, time: .shortened)
        let enough = available + candidate.bytes >= needed
            ? "" : "\n\nThis alone may not free enough. If so, you can delete the next one."
        return "“\(itemName)” stopped. It needs \(size(needed)) free; \(size(available)) is free.\n\n"
            + "Oldest export on this iPhone:\n\(candidate.name)\n\(kind) \(when)\nUses \(size(candidate.bytes))\n\n"
            + "Delete it for good and retry?\(effect)\(enough)"
    }

    nonisolated static func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}
