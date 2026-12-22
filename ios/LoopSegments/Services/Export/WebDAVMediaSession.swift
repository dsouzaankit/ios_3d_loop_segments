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
        /// a few quick retries (the probe's own cap, `WanSpeedProbe.overallTimeoutSeconds`, bounds the total).
        case probe
    }

    static let probeRequestTimeout: TimeInterval = 15
    /// pCloud's WebDAV hosts can drop TLS handshakes for a while; ride through a couple without hanging.
    static let probeMaxAttempts = 3
    /// Listings: pCloud often needs 10+ s (36 s seen) for a PROPFIND, so a try is never dropped to start the next
    /// one: a new one starts every `listingStagger` while the older ones stay open.
    /// The whole listing ends within `listingTimeout`, inside the companion's 90 s ack wait.
    static let listingStagger: TimeInterval = 8
    static let listingTimeout: TimeInterval = 45
    static let listingMaxAttempts = 3
    /// Single-file check before an export; a listing follows if it fails, so both must fit the 90 s ack wait.
    static let fileCheckStagger: TimeInterval = 3
    static let fileCheckTimeout: TimeInterval = 10
    static let smallRequestTimeout: TimeInterval = 15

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

    /// Own connection pool (ephemeral: no shared keep-alive connections with export), fast-fail. Used by the
    /// WAN probe, folder listings and file checks.
    private static func makeFastFailSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = listingTimeout // Range requests pin `probeRequestTimeout` themselves.
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }

    private static let probeLock = NSLock()
    private static var probeSession: URLSession?

    private static var probe: URLSession {
        probeLock.lock()
        defer { probeLock.unlock() }
        if let probeSession { return probeSession }
        let session = makeFastFailSession()
        probeSession = session
        return session
    }

    /// Later probe requests (the timed download) go on over the connection that answered the listing.
    private static func adoptProbeSession(_ session: URLSession) {
        probeLock.lock()
        let old = probeSession
        probeSession = session
        probeLock.unlock()
        old?.invalidateAndCancel()
    }

    private enum ListingLog: Sendable {
        case wanProbe
        case folder

        func write(_ line: String) {
            switch self {
            case .wanProbe: ExportRuntimeLog.mirror("WAN probe: \(line)")
            case .folder: SearchDebugLog.log("Folder listing: \(line)")
            }
        }
    }

    /// Logs where a listing try spent its time (also for failed and cancelled tries).
    private final class ListingMetricsLogger: NSObject, URLSessionTaskDelegate {
        private let attempt: Int
        private let log: ListingLog

        init(attempt: Int, log: ListingLog) {
            self.attempt = attempt
            self.log = log
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            // A search lists many folders: only slow ones are worth a line there.
            if log == .folder, attempt == 1, metrics.taskInterval.duration < listingStagger { return }
            guard let last = metrics.transactionMetrics.last else { return }
            func span(_ from: Date?, _ to: Date?) -> String {
                guard let from else { return "-" }
                guard let to else { return "no end" }
                return String(format: "%.1fs", to.timeIntervalSince(from))
            }
            let parts = [
                "dns \(span(last.domainLookupStartDate, last.domainLookupEndDate))",
                "connect \(span(last.connectStartDate, last.connectEndDate))",
                "tls \(span(last.secureConnectionStartDate, last.secureConnectionEndDate))",
                "answer \(span(last.requestStartDate, last.responseStartDate))",
                "total \(String(format: "%.1fs", metrics.taskInterval.duration))",
                "ip \(last.remoteAddress ?? "-")",
            ]
            log.write("listing try \(attempt): \(parts.joined(separator: ", "))")
        }
    }

    private enum TryEvent<T: Sendable>: Sendable {
        case result(T)
        case failed(Error)
        case startDue(Int)
    }

    /// Runs up to `maxAttempts` overlapping tries: a new one starts every `stagger` seconds while the older ones
    /// stay open, or after `retryPause` when every open try has failed. First result wins, the rest are cancelled.
    /// A non-retriable error ends it at once; otherwise the last error is thrown when no try is left.
    static func overlappingTries<T: Sendable>(
        maxAttempts: Int,
        stagger: TimeInterval,
        retryPause: TimeInterval = 1,
        operation: @escaping @Sendable (Int) async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: TryEvent<T>.self) { group in
            func start(_ attempt: Int) {
                group.addTask {
                    do {
                        return .result(try await operation(attempt))
                    } catch {
                        guard isRetriable(error), !Task.isCancelled else { throw error }
                        return .failed(error)
                    }
                }
            }
            func schedule(_ attempt: Int, after delay: TimeInterval) {
                guard attempt <= maxAttempts else { return }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    return .startDue(attempt)
                }
            }

            var started = 1
            var open = 1
            start(1)
            schedule(2, after: stagger)
            defer { group.cancelAll() }
            while let event = try await group.next() {
                switch event {
                case .result(let value):
                    return value
                case .startDue(let attempt):
                    // Both the stagger and the retry timer can name the same try; only the first one counts.
                    guard attempt == started + 1 else { continue }
                    started = attempt
                    open += 1
                    start(attempt)
                    schedule(attempt + 1, after: stagger)
                case .failed(let error):
                    open -= 1
                    guard open == 0 else { continue }
                    guard started < maxAttempts else { throw error }
                    schedule(started + 1, after: retryPause)
                }
            }
            throw URLError(.timedOut)
        }
    }

    /// One listing try; the limit counts from the first try, so the whole listing ends within `listingTimeout`.
    private static func listingTry(
        _ attempt: Int,
        request: URLRequest,
        session: URLSession,
        startedAt: Date,
        log: ListingLog
    ) async throws -> (Data, URLResponse) {
        if attempt > 1 { log.write("no listing yet, starting try \(attempt)/\(listingMaxAttempts)") }
        var timed = request
        timed.timeoutInterval = max(5, listingTimeout - Date().timeIntervalSince(startedAt))
        do {
            return try await session.data(for: timed, delegate: ListingMetricsLogger(attempt: attempt, log: log))
        } catch {
            if isRetriable(error), !Task.isCancelled {
                log.write("listing try \(attempt) failed: \(error.localizedDescription)")
            }
            throw error
        }
    }

    /// WAN probe listing: every try has its own new connection, and the download goes on over the winner's.
    static func probeListingData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        let (data, response, session) = try await overlappingTries(
            maxAttempts: listingMaxAttempts,
            stagger: listingStagger
        ) { attempt -> (Data, URLResponse, URLSession) in
            let session = makeFastFailSession()
            do {
                let (data, response) = try await listingTry(
                    attempt, request: request, session: session, startedAt: startedAt, log: .wanProbe
                )
                return (data, response, session)
            } catch {
                session.finishTasksAndInvalidate()
                throw error
            }
        }
        adoptProbeSession(session)
        return (data, response)
    }

    /// Folder listings (exports, Browse, search). The first try uses the shared listing session, so a walk over
    /// many folders keeps its connection; later tries get new ones, in case that connection is the stuck part.
    static func listingData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        return try await overlappingTries(
            maxAttempts: listingMaxAttempts,
            stagger: listingStagger
        ) { attempt -> (Data, URLResponse) in
            let session = attempt == 1 ? listing : makeFastFailSession()
            defer { if attempt > 1 { session.finishTasksAndInvalidate() } }
            return try await listingTry(
                attempt, request: request, session: session, startedAt: startedAt, log: .folder
            )
        }
    }

    /// HEAD for one file: pCloud answers in about 1 s, also while folder listings take 10-40 s.
    static func fileCheckResponse(for request: URLRequest) async throws -> URLResponse {
        let startedAt = Date()
        return try await overlappingTries(
            maxAttempts: listingMaxAttempts,
            stagger: fileCheckStagger
        ) { attempt -> URLResponse in
            let session = attempt == 1 ? listing : makeFastFailSession()
            defer { if attempt > 1 { session.finishTasksAndInvalidate() } }
            var timed = request
            timed.timeoutInterval = max(2, fileCheckTimeout - Date().timeIntervalSince(startedAt))
            return try await session.data(for: timed).1
        }
    }

    /// Small WebDAV request (inbox file GET / DELETE): fails within `smallRequestTimeout` when pCloud is down.
    static func smallRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        return try await overlappingTries(
            maxAttempts: listingMaxAttempts,
            stagger: fileCheckStagger
        ) { attempt -> (Data, URLResponse) in
            let session = attempt == 1 ? listing : makeFastFailSession()
            defer { if attempt > 1 { session.finishTasksAndInvalidate() } }
            var timed = request
            timed.timeoutInterval = max(2, smallRequestTimeout - Date().timeIntervalSince(startedAt))
            return try await session.data(for: timed)
        }
    }

    /// Fails when pCloud is down: the export session's `waitsForConnectivity` can hold one request for its whole
    /// resource timeout (1 h), leaving the app on "Starting…".
    private static let listing = makeFastFailSession()

    private static func session(for profile: Profile) -> URLSession {
        switch profile {
        case .export: return shared
        case .signIn: return signIn
        case .probe: return probe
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
        }
        var lastError: Error?
        for attempt in 1 ... attempts {
            do {
                return try await session.data(for: request)
            } catch {
                lastError = error
                guard isRetriable(error), attempt < attempts, !Task.isCancelled else { throw error }
                // Probe: 1 s, 2 s; export: 3 s, 6 s, … up to 30 s.
                let delaySec = profile == .probe ? attempt : min(30, attempt * 3)
                let line = "pCloud retry \(attempt + 1)/\(attempts) in \(delaySec)s: \(error.localizedDescription)"
                log?(line)
                if profile == .probe { ExportRuntimeLog.mirror("WAN probe: \(line)") }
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
