import Foundation

/// URLSession tuned for large pCloud WebDAV reads over cellular (export).
enum WebDAVMediaSession {
    private final class SessionDelegate: NSObject, URLSessionTaskDelegate {
        var credentials: WebDAVCredentials?

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
                  let credentials else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            let credential = URLCredential(
                user: credentials.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                password: credentials.password,
                persistence: .forSession
            )
            completionHandler(.useCredential, credential)
        }
    }

    private static let sessionDelegate = SessionDelegate()

    enum Profile {
        case export
        case signIn
        /// WAN speed probe: never queues behind export connections, never waits for connectivity,
        /// a few quick retries (the probe's own 60 s cap bounds the total).
        case probe
        /// Folder listings: must fail when pCloud is down. The export session's `waitsForConnectivity`
        /// can hold one attempt for its whole resource timeout (1 h), leaving the app on "Starting…".
        case listing
    }

    static let probeRequestTimeout: TimeInterval = 15
    /// pCloud's WebDAV hosts can drop TLS handshakes for a while; ride through a couple without hanging.
    static let probeMaxAttempts = 3
    /// 3 tries of 20 s plus pauses = about 63 s, inside the companion's 90 s ack wait.
    static let listingRequestTimeout: TimeInterval = 20
    static let listingMaxAttempts = 3

    static let shared: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 60 * 60
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }()

    /// Fast-fail probes for Sign in — export session retries/waits can exceed a UI timeout.
    private static let signIn: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }()

    /// Own connection pool (ephemeral: no shared keep-alive connections with export), fast-fail.
    private static let probe: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = probeRequestTimeout
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }()

    private static let listing: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = listingRequestTimeout
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }()

    private static func session(for profile: Profile) -> URLSession {
        switch profile {
        case .export: return shared
        case .signIn: return signIn
        case .probe: return probe
        case .listing: return listing
        }
    }

    static func setActiveCredentials(_ credentials: WebDAVCredentials?) {
        sessionDelegate.credentials = credentials
    }

    /// Retries transient cellular drops (connection lost, timeout, etc.).
    static func data(
        for request: URLRequest,
        log: ((String) -> Void)? = nil,
        maxAttempts: Int = 8,
        profile: Profile = .export
    ) async throws -> (Data, URLResponse) {
        let session = session(for: profile)
        let attempts: Int
        switch profile {
        case .export: attempts = max(1, maxAttempts)
        case .signIn: attempts = 1
        case .probe: attempts = probeMaxAttempts
        case .listing: attempts = listingMaxAttempts
        }
        var lastError: Error?
        for attempt in 1 ... attempts {
            do {
                return try await session.data(for: request)
            } catch {
                lastError = error
                guard isRetriable(error), attempt < attempts, !Task.isCancelled else { throw error }
                // Probe / listing: 1 s, 2 s; export: 3 s, 6 s, … up to 30 s.
                let delaySec = (profile == .probe || profile == .listing) ? attempt : min(30, attempt * 3)
                let line = "pCloud retry \(attempt + 1)/\(attempts) in \(delaySec)s: \(error.localizedDescription)"
                log?(line)
                if profile == .probe { ExportRuntimeLog.mirror("WAN probe: \(line)") }
                if profile == .listing { SearchDebugLog.log("Folder listing: \(line)") }
                try await Task.sleep(nanoseconds: UInt64(delaySec) * 1_000_000_000)
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    /// pCloud could not be reached or is failing (network error, HTTP 5xx): says nothing about whether the file exists.
    static func isPCloudUnreachable(_ error: Error) -> Bool {
        if case WebDAVError.httpStatus(let code, _) = error { return code >= 500 }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code != NSURLErrorCancelled
    }

    static func isRetriable(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorSecureConnectionFailed,
                 NSURLErrorDataNotAllowed:
                return true
            default:
                break
            }
        }
        let text = error.localizedDescription.lowercased()
        return text.contains("interrupted")
            || text.contains("connection was lost")
            || text.contains("network connection lost")
    }

    static func friendlyMessage(for error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNetworkConnectionLost:
                return """
                Network connection lost while reading pCloud (common on cellular). Keep the app open — \
                retries run automatically. Try seek 0 min, stronger signal, or Wi‑Fi for export.
                """
            case NSURLErrorTimedOut:
                return """
                Timed out loading from pCloud (often at 10+ min seek on cellular). Try seek 0 min, \
                stronger signal, or Wi‑Fi. See export log for retry lines.
                """
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
                return "No internet for pCloud. Check cellular/Wi‑Fi and Settings → Cellular → Loop Segments."
            default:
                break
            }
        }
        if ns.localizedDescription.localizedCaseInsensitiveContains("connection was lost")
            || ns.localizedDescription.localizedCaseInsensitiveContains("network connection lost") {
            return friendlyMessage(for: URLError(.networkConnectionLost))
        }
        if ns.localizedDescription.contains("timed out") {
            return friendlyMessage(for: URLError(.timedOut))
        }
        return error.localizedDescription
    }
}
