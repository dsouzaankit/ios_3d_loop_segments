import Foundation
import Network
import UIKit

/// `POST /open_url.json` — the running app opens a Hotspot shortcut link (build 467+).
///
/// Over USB the PC can bring an app to the front but cannot open a link. Before this route it
/// relaunched Loop Segments with `-openURL <link>` (LaunchURLOpener), which killed the running app,
/// export included. Now the PC brings the running app to the front without restarting it (DVT launch,
/// `--no-kill-existing`), then posts the link here over the USB cable (usbmux to the phone's own
/// :8765), so a running export carries on and the app keeps running.
///
/// Body: `{ "url": "shortcuts://run-shortcut?name=Hotspot%20Off%20Unless%20Held", "waitSeconds": 10, "thenHome": true }`.
/// `thenHome` (build 470+): open it in its x-callback form, so Shortcuts reopens this app when the
/// shortcut ends and the app goes to the Home Screen by itself (ReturnHomeLink): the PC's Home press
/// over USB fails after a Hotspot change. The reply then carries `"thenHome": true`.
/// Only `shortcuts://run-shortcut` links whose shortcut name starts with "Hotspot" are opened: the LAN
/// login is also used on the Wi‑Fi LAN, and it should not run any other shortcut on the phone.
/// iOS opens links only from the front app, so the route waits up to `waitSeconds` (default 10,
/// max 30) for the app to be active. Needs the LAN login (a loopback peer too).
extension ExportLANServer {
    static let openURLShortcutPrefix = "hotspot"

    /// The link to open, if it is a `shortcuts://run-shortcut?name=Hotspot…` link.
    static func allowedOpenURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "shortcuts",
              url.host?.lowercased() == "run-shortcut",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let name = comps.queryItems?.first(where: { $0.name == "name" })?.value,
              name.lowercased().hasPrefix(openURLShortcutPrefix) else {
            return nil
        }
        return url
    }

    static func handleOpenURLPOST(
        requestHeaders: String,
        bodyPrefix: Data,
        connection: NWConnection,
        done: @escaping () -> Void
    ) {
        receiveRequestBody(
            on: connection,
            requestHeaders: requestHeaders,
            bodyPrefix: bodyPrefix,
            maxBytes: 4_096
        ) { result in
            var raw = ""
            var waitSeconds: Double = 10
            var thenHome = false
            switch result {
            case .failure(.missingContentLength):
                break
            case .failure(.payloadTooLarge):
                sendResponse(connection: connection, status: 413, contentType: "text/plain", body: Data("Body too large".utf8), done: done)
                return
            case .failure(.readFailed):
                connection.cancel()
                done()
                return
            case .success(let body):
                if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    raw = (object["url"] as? String) ?? ""
                    thenHome = (object["thenHome"] as? Bool) ?? false
                    if let n = object["waitSeconds"] as? Double {
                        waitSeconds = n
                    } else if let n = object["waitSeconds"] as? Int {
                        waitSeconds = Double(n)
                    }
                }
            }
            guard let plain = allowedOpenURL(raw) else {
                sendJSONPayload(
                    [
                        "ok": false,
                        "error": "url must be shortcuts://run-shortcut?name=Hotspot…",
                    ],
                    connection: connection,
                    done: done,
                    status: 403
                )
                return
            }
            let callback = thenHome ? ReturnHomeLink.callbackLink(for: plain) : nil
            let url = callback ?? plain
            let wait = min(max(waitSeconds, 0), 30)
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(wait)
                while UIApplication.shared.applicationState != .active, Date() < deadline {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                guard UIApplication.shared.applicationState == .active else {
                    SearchDebugLog.log("LAN open link: app not in front after \(Int(wait)) s - not opened")
                    sendJSONPayload(
                        ["ok": false, "opened": false, "error": "app_not_in_front"],
                        connection: connection,
                        done: done,
                        status: 409
                    )
                    return
                }
                SearchDebugLog.log("LAN open link: opening shortcuts://run-shortcut\(callback != nil ? " (then Home)" : "")")
                UIApplication.shared.open(url, options: [:]) { opened in
                    SearchDebugLog.log("LAN open link: \(opened ? "opened" : "not opened (Shortcuts missing?)")")
                    sendJSONPayload(
                        ["ok": opened, "opened": opened, "thenHome": opened && callback != nil],
                        connection: connection,
                        done: done,
                        status: 200
                    )
                }
            }
        }
    }
}
