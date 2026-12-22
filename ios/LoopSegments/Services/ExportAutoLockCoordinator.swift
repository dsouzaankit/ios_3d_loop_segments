import UIKit

/// Idle-timer policy for Loop Segments.
/// - Foreground, **not** exporting: keep the screen on (`isIdleTimerDisabled = true`).
/// - Foreground, **export running**: allow system Auto-Lock / screen timeout so Keep Alive can
///   continue under a locked screen (export already holds the audio session).
/// System Auto-Lock delay cannot be read or set by the app; deep links often fail on iOS 18+.
@MainActor
enum ExportAutoLockCoordinator {
    private static var exportPageVisible = false
    private static var appIsActiveState = false
    private static var exportRunning = false

    static func setExportPageVisible(_ visible: Bool) {
        exportPageVisible = visible
        applyIdleTimer()
    }

    static func setAppActive(_ active: Bool) {
        appIsActiveState = active
        applyIdleTimer()
    }

    static func exportDidStart() {
        exportRunning = true
        applyIdleTimer()
    }

    static func exportDidEnd() {
        exportRunning = false
        applyIdleTimer()
    }

    private static func applyIdleTimer() {
        // Allow dim/lock while export runs; Keep Alive covers background work after lock.
        UIApplication.shared.isIdleTimerDisabled = appIsActiveState && !exportRunning
    }

    private static func openURL(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { accepted in
                continuation.resume(returning: accepted)
            }
        }
    }
}
