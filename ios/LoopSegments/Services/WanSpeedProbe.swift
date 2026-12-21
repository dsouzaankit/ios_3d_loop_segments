import Foundation

/// Timed pCloud WAN download (random video, ~30 s of Range GETs) → Mbps for the LAN page.
/// Uses its own fast-fail URLSession (`WebDAVMediaSession.Profile.probe`, cellular allowed), never the
/// export session: export's 180 s / wait-for-connectivity / 8-retry requests could hold a probe for many minutes.
/// The whole run (listing + download) is capped at `overallTimeoutSeconds`. Temp bytes are discarded.
/// A slow WebDAV folder listing gets a pCloud API `listfolder` beside it (`listVideos`); the download stays on WebDAV.
enum WanSpeedProbe {
    static let durationSeconds: TimeInterval = 30
    /// Hard cap for one run: bookmark listing + download. Ends a stuck run with an error and clears `running`.
    /// Listing (up to 45 s, `WebDAVMediaSession.listingTimeout`) + 30 s download; below the companion's 120 s POST wait.
    static let overallTimeoutSeconds: TimeInterval = 90
    /// Ceiling bandwidth used when sizing candidates: 100 Mbps × 30 s ≈ 375 MB.
    static let designMaxMbps: Double = 100
    /// Larger chunks so per-request latency does not cap the reading well below fast links (200+ Mbps).
    private static let chunkBytes: Int64 = 8 * 1024 * 1024
    /// Must sustain a full `durationSeconds` at `designMaxMbps` (375 MiB ≈ 100 Mbps × 30 s + slack).
    static let minCandidateBytes: Int64 = 375 * 1024 * 1024
    private static let measureMethod = "http-wan-page"

    private static let lock = NSLock()
    private static var lastResult: ResultSnapshot = .idle
    private static var inFlight = false
    private static var currentStep = "starting"

    /// Records where the run is (shown on timeout / failure); `log` also mirrors it to the export runtime log.
    private static func setStep(_ step: String, log: Bool = true) {
        lock.lock()
        currentStep = step
        lock.unlock()
        if log { ExportRuntimeLog.mirror("WAN probe: \(step)") }
    }

    private static func stepNow() -> String {
        lock.lock()
        defer { lock.unlock() }
        return currentStep
    }

    /// Resumes a continuation once: the probe or the deadline, whichever comes first.
    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false

        @discardableResult
        func resume(
            _ continuation: CheckedContinuation<ResultSnapshot, Error>,
            with result: Result<ResultSnapshot, Error>
        ) -> Bool {
            lock.lock()
            if resumed {
                lock.unlock()
                return false
            }
            resumed = true
            lock.unlock()
            continuation.resume(with: result)
            return true
        }
    }

    private final class OutcomeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ResultSnapshot?
        var value: ResultSnapshot? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }

    struct ResultSnapshot: Sendable {
        var ok: Bool?
        var running: Bool
        var checkedAt: Date?
        var measuredMbps: Double?
        var transferredBytes: Int64?
        var elapsedSeconds: Double?
        var displayName: String?
        var sourcePath: String?
        var folderPath: String?
        var error: String?
        var measureMethod: String

        static let idle = ResultSnapshot(
            ok: nil,
            running: false,
            checkedAt: nil,
            measuredMbps: nil,
            transferredBytes: nil,
            elapsedSeconds: nil,
            displayName: nil,
            sourcePath: nil,
            folderPath: nil,
            error: nil,
            measureMethod: WanSpeedProbe.measureMethod
        )

        func statusJSON() -> [String: Any] {
            var payload: [String: Any] = [
                "running": running,
                "measureMethod": measureMethod,
                "durationSeconds": WanSpeedProbe.durationSeconds,
                "minCandidateBytes": WanSpeedProbe.minCandidateBytes,
                "designMaxMbps": WanSpeedProbe.designMaxMbps,
            ]
            if let ok {
                payload["ok"] = ok
            } else {
                payload["ok"] = NSNull()
            }
            if let checkedAt {
                payload["checkedAt"] = ISO8601DateFormatter().string(from: checkedAt)
            }
            if let measuredMbps {
                payload["measuredMbps"] = (measuredMbps * 100).rounded() / 100
            }
            if let transferredBytes {
                payload["transferredBytes"] = transferredBytes
            }
            if let elapsedSeconds {
                payload["elapsedSeconds"] = (elapsedSeconds * 1000).rounded() / 1000
            }
            if let displayName {
                payload["displayName"] = displayName
            }
            if let sourcePath {
                payload["sourcePath"] = sourcePath
            }
            if let folderPath {
                payload["folderPath"] = folderPath
            }
            if let error {
                payload["error"] = error
            }
            return payload
        }
    }

    static func currentSnapshot() -> ResultSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return lastResult
    }

    /// Blocks the calling thread (LAN POST handler). Safe to call from a background queue.
    @discardableResult
    static func runBlocking(folderPath: String? = nil) -> ResultSnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let box = OutcomeBox()
        Task.detached {
            box.value = await run(folderPath: folderPath)
            semaphore.signal()
        }
        // `run` ends itself at `overallTimeoutSeconds`; the slack covers scheduling only.
        if semaphore.wait(timeout: .now() + overallTimeoutSeconds + 10) == .timedOut {
            // Report the live state (running: true) instead of a blank idle snapshot.
            var snap = currentSnapshot()
            snap.error = snap.error ?? "WAN speed test still running (\(stepNow()))"
            return snap
        }
        return box.value ?? currentSnapshot()
    }

    static func run(folderPath: String? = nil) async -> ResultSnapshot {
        lock.lock()
        if inFlight {
            let busy = lastResult
            lock.unlock()
            var copy = busy
            copy.running = true
            copy.error = copy.error ?? "WAN speed test already running"
            return copy
        }
        inFlight = true
        var runningSnap = ResultSnapshot.idle
        runningSnap.running = true
        runningSnap.ok = nil
        runningSnap.checkedAt = Date()
        lastResult = runningSnap
        currentStep = "starting"
        lock.unlock()

        let started = Date()
        let finished: ResultSnapshot
        do {
            finished = try await withDeadline(overallTimeoutSeconds) {
                try await measureOnce(folderPath: folderPath)
            }
            ExportRuntimeLog.mirror("WAN probe: done \(String(format: "%.1f", finished.measuredMbps ?? 0)) Mbps")
        } catch {
            let step = stepNow()
            let message: String
            if error is ProbeError {
                message = error.localizedDescription
            } else {
                message = "\(error.localizedDescription) (while \(step))"
            }
            ExportRuntimeLog.mirror("WAN probe: FAIL after \(Int(Date().timeIntervalSince(started))) s — \(message)")
            finished = ResultSnapshot(
                ok: false,
                running: false,
                checkedAt: Date(),
                measuredMbps: nil,
                transferredBytes: nil,
                elapsedSeconds: nil,
                displayName: nil,
                sourcePath: nil,
                folderPath: folderPath,
                error: message,
                measureMethod: measureMethod
            )
        }

        lock.lock()
        inFlight = false
        lastResult = finished
        lock.unlock()
        return finished
    }

    /// Runs `operation`, but returns (throws `.timedOut`) after `seconds` even if the operation is stuck in a
    /// call that ignores cancellation; the operation is cancelled and its late result is dropped.
    private static func withDeadline(
        _ seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> ResultSnapshot
    ) async throws -> ResultSnapshot {
        let gate = ResumeGate()
        return try await withCheckedThrowingContinuation { continuation in
            let work = Task {
                do {
                    let value = try await operation()
                    gate.resume(continuation, with: .success(value))
                } catch {
                    gate.resume(continuation, with: .failure(error))
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if gate.resume(continuation, with: .failure(ProbeError.timedOut(step: stepNow()))) {
                    work.cancel()
                }
            }
        }
    }

    private enum ProbeError: LocalizedError {
        case notSignedIn
        case noVideos
        case tooSmall
        case cancelled
        case timedOut(step: String)

        var errorDescription: String? {
            switch self {
            case .notSignedIn:
                return "Not signed in to pCloud on the phone."
            case .noVideos:
                let mb = WanSpeedProbe.minCandidateBytes / (1024 * 1024)
                return "No videos ≥ \(mb) MB (need \(Int(WanSpeedProbe.durationSeconds))s at \(Int(WanSpeedProbe.designMaxMbps)) Mbps) in bookmarks or the chosen folder."
            case .tooSmall:
                return "Downloaded too little in \(Int(WanSpeedProbe.durationSeconds))s to measure."
            case .cancelled:
                return "WAN speed test cancelled."
            case .timedOut(let step):
                return "WAN speed test timed out after \(Int(WanSpeedProbe.overallTimeoutSeconds)) s while \(step)."
            }
        }
    }

    private static func measureOnce(folderPath: String?) async throws -> ResultSnapshot {
        guard let credentials = CredentialStore().load() else {
            throw ProbeError.notSignedIn
        }
        WebDAVMediaSession.setActiveCredentials(credentials)

        let pick = try await pickRandomVideo(folderPath: folderPath, credentials: credentials)
        let auth = WebDAVAuth.provider(fallback: credentials)
        // The item comes from a listing made seconds ago: no HEAD / rename repair (export session) needed.
        let item = pick.item
        let remoteURL = item.mediaURL(credentials: credentials)
        let sizeText = item.contentLength.map { String($0 / (1024 * 1024)) + " MB" } ?? "size ?"
        setStep("downloading \(item.name) (\(sizeText))")

        let totalLength = item.contentLength ?? 0
        let deadline = Date().addingTimeInterval(durationSeconds)
        let started = Date()
        var offset: Int64 = 0
        var transferred: Int64 = 0

        while Date() < deadline {
            if Task.isCancelled { throw ProbeError.cancelled }
            let remainingWindow = deadline.timeIntervalSinceNow
            if remainingWindow <= 0 { break }

            let end: Int64
            if totalLength > 0 {
                if offset >= totalLength { break }
                end = min(offset + chunkBytes - 1, totalLength - 1)
            } else {
                end = offset + chunkBytes - 1
            }
            if end < offset { break }

            setStep("downloading chunk at \(offset / (1024 * 1024)) MB", log: false)
            let data = try await WebDAVTempFileDownload.fetchRemoteRange(
                remoteURL: remoteURL,
                authorization: auth(),
                offset: offset,
                endInclusive: end,
                log: nil,
                profile: .probe
            )
            let n = Int64(data.count)
            if n <= 0 { break }
            transferred += n
            offset += n
            if totalLength > 0, offset >= totalLength { break }
            // Full-file GET without length: stop after one large chunk burst window.
            if totalLength <= 0, transferred >= chunkBytes * 8 { break }
        }

        let elapsed = max(Date().timeIntervalSince(started), 0.001)
        guard transferred >= 256 * 1024 else { throw ProbeError.tooSmall }
        let mbps = (Double(transferred) * 8.0) / (elapsed * 1_000_000.0)

        return ResultSnapshot(
            ok: true,
            running: false,
            checkedAt: Date(),
            measuredMbps: mbps,
            transferredBytes: transferred,
            elapsedSeconds: elapsed,
            displayName: item.name,
            sourcePath: item.href,
            folderPath: pick.folderPath,
            error: nil,
            measureMethod: measureMethod
        )
    }

    /// pCloud's WebDAV host can sit on a PROPFIND for a minute while its JSON API answers in about 1 s.
    /// The WebDAV listing starts first; when it has not answered after `apiFallbackDelay`, a `listfolder` call on
    /// the API starts beside it. First answer wins; both failing throws the WebDAV error.
    static let apiFallbackDelay: TimeInterval = 8

    private enum ListingSource: Sendable {
        case webDAV
        case api
    }

    private static func listVideos(in folder: String, credentials: WebDAVCredentials) async throws -> [WebDAVItem] {
        try await withThrowingTaskGroup(of: (ListingSource, Result<[WebDAVItem], Error>).self) { group in
            group.addTask {
                do {
                    let videos = try await AlternateExportFilePicker.listVideos(
                        in: folder,
                        credentials: credentials,
                        context: .wanProbe
                    )
                    return (.webDAV, .success(videos))
                } catch {
                    return (.webDAV, .failure(error))
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(apiFallbackDelay * 1_000_000_000))
                ExportRuntimeLog.mirror("WAN probe: no WebDAV listing after \(Int(apiFallbackDelay)) s, also listing via pCloud API")
                do {
                    return (.api, .success(try await apiListVideos(in: folder, credentials: credentials)))
                } catch {
                    ExportRuntimeLog.mirror("WAN probe: API listing failed: \(error.localizedDescription)")
                    return (.api, .failure(error))
                }
            }
            defer { group.cancelAll() }

            var webDAVError: Error?
            var apiError: Error?
            while let (source, result) = try await group.next() {
                switch result {
                case .success(let videos):
                    if source == .api {
                        ExportRuntimeLog.mirror("WAN probe: listed via pCloud API (\(videos.count) videos)")
                    }
                    return videos
                case .failure(let error):
                    if source == .webDAV {
                        webDAVError = error
                    } else {
                        apiError = error
                    }
                }
            }
            throw webDAVError ?? apiError ?? URLError(.timedOut)
        }
    }

    /// Same items a WebDAV listing of `folder` gives (href, name, size), from pCloud `listfolder`.
    private static func apiListVideos(in folder: String, credentials: WebDAVCredentials) async throws -> [WebDAVItem] {
        let listingPath = WebDAVURLBuilder.directoryListingPath(folder)
        // `remote.php/dav/...` WebDAV paths do not map one-to-one onto pCloud paths.
        guard !listingPath.lowercased().contains("remote.php") else { throw URLError(.unsupportedURL) }
        let decoded = listingPath.removingPercentEncoding ?? listingPath
        let apiPath = decoded == "/" ? "/" : String(decoded.dropLast())
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = WebDAVMediaSession.probeRequestTimeout
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let rows = try await PCloudAPIClient(credentials: credentials, session: session)
            .listFolderContents(apiPath: apiPath)
        return rows.compactMap { row -> WebDAVItem? in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            let isFolder = (row["isfolder"] as? Bool) ?? ((row["isfolder"] as? NSNumber)?.boolValue ?? false)
            guard !isFolder else { return nil }
            let size = (row["size"] as? NSNumber)?.int64Value
            let item = WebDAVItem(
                href: WebDAVURLBuilder.encodedFileHref(name: name, inFolder: listingPath),
                name: name,
                isDirectory: false,
                contentLength: size
            )
            return item.isVideo ? item : nil
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func pickRandomVideo(
        folderPath: String?,
        credentials: WebDAVCredentials
    ) async throws -> (item: WebDAVItem, folderPath: String) {
        var candidates: [WebDAVItem] = []
        var usedFolder = "/"

        if let raw = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let folder = WebDAVURLBuilder.directoryListingPath(raw)
            usedFolder = folder
            setStep("listing \(folder)")
            candidates = try await listVideos(in: folder, credentials: credentials)
        } else {
            setStep("reading bookmarks")
            let bookmarks = await MainActor.run { FolderBookmarkStore.shared.bookmarks() }
            if !bookmarks.isEmpty {
                var seen = Set<String>()
                for (index, bookmark) in bookmarks.enumerated() {
                    if Task.isCancelled { throw ProbeError.cancelled }
                    setStep("listing bookmark \(index + 1)/\(bookmarks.count)")
                    let videos = try await listVideos(in: bookmark.listingPath, credentials: credentials)
                    for video in videos where seen.insert(video.fileKey).inserted {
                        candidates.append(video)
                    }
                }
                usedFolder = "bookmarks"
            } else {
                usedFolder = "/"
                setStep("listing /")
                candidates = try await listVideos(in: "/", credentials: credentials)
            }
        }

        // Do not fall back to smaller files — a short file ends the probe early and under-reads Mbps.
        let eligible = candidates.filter { ($0.contentLength ?? 0) >= minCandidateBytes }
        guard let picked = eligible.randomElement() else { throw ProbeError.noVideos }
        return (picked, usedFolder)
    }
}
