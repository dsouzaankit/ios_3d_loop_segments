import UIKit
import UserNotifications

/// Tells the user that an export paused because free storage is under the target, and how to avoid it.
/// Exports also start without the Export screen (companion, pCloud inbox, queue), so the pop-up is shown over
/// whatever screen or sheet is open. In the background a notification is sent instead, if allowed, and the
/// pop-up waits: RootView calls `presentIfNeeded` when the app becomes active.
@MainActor
enum LowStorageNotice {
    private static let title = "Export paused: low storage"
    private static let notificationId = "export-low-storage"
    private static var pending: String?
    private static weak var shown: UIAlertController?
    private static var presenter: Task<Void, Never>?

    /// Asks once; iOS remembers the answer.
    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(itemName: String, error: SegmentExporterError) {
        let text = message(
            itemName: itemName,
            error: error,
            targetGB: ExportStorageSettings.targetFreeGB,
            autoClear: ExportStorageSettings.isAutoClearEnabled
        )
        pending = text
        shown?.message = text
        if UIApplication.shared.applicationState != .active {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = text
            content.sound = .default
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: notificationId, content: content, trigger: nil)
            )
        }
        presentIfNeeded()
    }

    /// An export is running again: the notice is out of date.
    static func clear() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationId])
        guard pending != nil else { return }
        pending = nil
        shown?.dismiss(animated: true)
        shown = nil
    }

    /// Repeats until answered: UIKit drops a pop-up when another screen is opening or closing.
    static func presentIfNeeded() {
        presenter?.cancel()
        presenter = Task { @MainActor in
            while !Task.isCancelled, let text = pending {
                let state = UIApplication.shared.applicationState
                // The next activation presents it.
                if state == .background { return }
                if state == .active, shown?.presentingViewController == nil { present(text) }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private static func present(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        guard !top.isBeingPresented, !top.isBeingDismissed else { return }
        let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel) { _ in
            pending = nil
            shown = nil
            // Now that it matters: the next one can also reach a locked phone.
            requestNotificationPermission()
        })
        shown = alert
        top.present(alert, animated: true)
    }

    nonisolated static func message(
        itemName: String,
        error: SegmentExporterError,
        targetGB: Int,
        autoClear: Bool
    ) -> String {
        var space = ""
        if case .insufficientDiskSpace(let needed, let available) = error {
            space = " \(ExportDiskSpace.sizeText(available)) is free; it needs \(ExportDiskSpace.sizeText(needed)) "
                + "to go on (your free-space target is \(targetGB) GB)."
        }
        let advice = autoClear
            ? "Automatic clearing is on, but the old exports it may delete do not free enough."
                + " To avoid this, free space in Settings → General → iPhone Storage, or lower the target in Export → Storage."
            : "To avoid this, turn on “Clear oldest exports automatically” in Export → Storage, lower the target there,"
                + " or free space in Settings → General → iPhone Storage."
        return "“\(itemName)” is paused; its checkpoint is kept.\(space)\n\n\(advice)\n\n"
            + "Then resume it from Paused. Queued exports wait until then."
    }
}
