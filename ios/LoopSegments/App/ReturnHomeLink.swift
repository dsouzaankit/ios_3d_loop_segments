import UIKit

/// Brings the phone back to the Home Screen after a Hotspot shortcut, with no USB step (build 470+).
///
/// The PC runs the Hotspot shortcuts (Hotspot Screen On / Hotspot Off Unless Held) through this app
/// (`POST /open_url.json`). Turning Hotspot on or off makes Windows' Apple Mobile Device Service lose
/// the phone (`usbmux list` = `[]` until the service is restarted and the phone replugged), so the
/// PC's Home press after the shortcut fails and Shortcuts stays in front (All Shortcuts; the screen
/// then auto-locks and asks for Face ID).
///
/// So, when the PC asks for it (`"thenHome": true`), the app opens the shortcut in its x-callback form
/// with `loopsegments://home` as the success / error / cancel callback: when the shortcut ends,
/// Shortcuts opens this app again, and the app sends itself to the background (like a Home press).
enum ReturnHomeLink {
    static let scheme = "loopsegments"
    static let host = "home"
    static let callback = "\(scheme)://\(host)"

    /// True for `loopsegments://home`.
    static func isReturnHome(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == host
    }

    /// `shortcuts://x-callback-url/run-shortcut?name=<name>&x-success=loopsegments://home&…` for a
    /// `shortcuts://run-shortcut?name=<name>` link; nil when the link has no shortcut name.
    static func callbackLink(for url: URL) -> URL? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let name = comps.queryItems?.first(where: { $0.name == "name" })?.value,
              !name.isEmpty else {
            return nil
        }
        var out = URLComponents()
        out.scheme = "shortcuts"
        out.host = "x-callback-url"
        out.path = "/run-shortcut"
        let back = encode(callback)
        out.percentEncodedQueryItems = [
            URLQueryItem(name: "name", value: encode(name)),
            URLQueryItem(name: "x-success", value: back),
            URLQueryItem(name: "x-cancel", value: back),
            URLQueryItem(name: "x-error", value: back),
        ]
        return out.url
    }

    /// Sends the app to the background, as the Home button would (the app keeps running).
    @MainActor
    static func goHome() {
        guard UIApplication.shared.applicationState == .active else { return }
        SearchDebugLog.log("Return home link: going to the Home Screen")
        UIControl().sendAction(#selector(URLSessionTask.suspend), to: UIApplication.shared, for: nil)
    }

    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
