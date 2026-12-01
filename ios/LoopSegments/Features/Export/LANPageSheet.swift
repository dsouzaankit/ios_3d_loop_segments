import SwiftUI
import WebKit

/// The LAN page (`http://localhost:8765/`) inside the app: nothing lands in Safari's history or
/// iCloud-synced tabs (non-persistent data store), and Loop Segments stays in the foreground, so
/// iOS doesn't suspend the server while you watch a running export.
struct LANPageSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var reloadToken = 0

    var body: some View {
        NavigationStack {
            LANPageWebView(url: url, reloadToken: reloadToken)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("LAN page")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            reloadToken += 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Reload")
                    }
                }
        }
    }
}

private struct LANPageWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // No cookies, cache or history kept after the sheet closes.
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastReloadToken != reloadToken else { return }
        context.coordinator.lastReloadToken = reloadToken
        webView.reload()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var lastReloadToken = 0

        /// Fallback when the server still asks for the login (the loopback skip relies on
        /// `Sec-Fetch-Site`): answer with the app's own LAN login, only for the phone itself.
        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            let host = space.host.lowercased()
            guard space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
                  host == "localhost" || host == "127.0.0.1",
                  challenge.previousFailureCount == 0
            else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            completionHandler(
                .useCredential,
                URLCredential(
                    user: ExportLANServer.lanWebDAVUsername,
                    password: ExportLANServer.lanWebDAVPassword,
                    persistence: .forSession
                )
            )
        }

        /// `target="_blank"` links open in the same view instead of doing nothing.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
