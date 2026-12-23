import Foundation

/// Timed pCloud WAN download (random video, ~30 s of Range GETs) → Mbps for the LAN page.
/// Uses its own fast-fail URLSession (`WebDAVMediaSession.Profile.probe`, cellular allowed), never the
/// export session: export's 180 s / wait-for-connectivity / 8-retry requests could hold a probe for many minutes.
/// The whole run (listing + download) is capped at `overallTimeoutSeconds`. Temp bytes are discarded.
/// When the folder listing stalls or fails, it downloads a known file instead: one of its last 10 successful files
/// (`WanProbeRecentFiles`), else a big video from the search cache (`SearchLocationCache`).
/// A run given a `DirectLink` (the PC companion's fresh pCloud link, build 496) skips WebDAV entirely: no listing,
/// no WebDAV login, just the timed Range GETs on that link.
enum WanSpeedProbe {
    /// A signed pCloud content-server link (getfilelink) the PC companion checked, with its file size.
    struct DirectLink: Sendable {
        var url: URL
        var displayName: String?
        var contentLength: Int64?
        /// Where it came from, shown as the folder on the LAN page (e.g. "direct link: /p_cld_media").
        var label: String?
    }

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
    static func runBlocking(folderPath: String? = nil, direct: DirectLink? = nil) -> ResultSnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let box = OutcomeBox()
        Task.detached {
            box.value = await run(folderPath: folderPath, direct: direct)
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

    static func run(folderPath: String? = nil, direct: DirectLink? = nil) async -> ResultSnapshot {
        // Nil when this call starts the test.
        let busy = lock.withLock { () -> ResultSnapshot? in
            if inFlight { return lastResult }
            inFlight = true
            var runningSnap = ResultSnapshot.idle
            runningSnap.running = true
            runningSnap.ok = nil
            runningSnap.checkedAt = Date()
            lastResult = runningSnap
            currentStep = "starting"
            return nil
        }
        if var copy = busy {
            copy.running = true
            copy.error = copy.error ?? "WAN speed test already running"
            return copy
        }

        let started = Date()
        let finished: ResultSnapshot
        do {
            finished = try await withDeadline(overallTimeoutSeconds) {
                if let direct {
                    return try await measureDirect(direct)
                }
                return try await measureOnce(folderPath: folderPath)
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
                folderPath: direct.map { $0.label ?? "direct link" } ?? folderPath,
                error: message,
                measureMethod: measureMethod
            )
        }

        lock.withLock {
            inFlight = false
            lastResult = finished
        }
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

    /// Timed download of a link the PC companion sent: no WebDAV listing or login (works while WebDAV is down).
    private static func measureDirect(_ direct: DirectLink) async throws -> ResultSnapshot {
        let name = direct.displayName ?? direct.url.lastPathComponent
        let item = WebDAVItem(
            href: direct.url.absoluteString,
            name: name.isEmpty ? "direct link" : name,
            isDirectory: false,
            contentLength: direct.contentLength
        )
        ExportRuntimeLog.mirror(
            "WAN probe: direct link from the PC companion — \(item.name) (\(direct.url.host ?? "?"), no WebDAV)"
        )
        let auth = WebDAVAuth.providerForExternalURL(direct.url)
        var result = try await download(
            item,
            remoteURL: direct.url,
            authorization: auth,
            folderPath: direct.label ?? "direct link"
        )
        result.sourcePath = direct.url.redactedForLog
        return result
    }

    private static func measureOnce(folderPath: String?) async throws -> ResultSnapshot {
        guard let credentials = CredentialStore().load() else {
            throw ProbeError.notSignedIn
        }
        WebDAVMediaSession.setActiveCredentials(credentials)

        let pick = try await pickVideo(folderPath: folderPath, credentials: credentials)
        var lastError: Error = ProbeError.noVideos
        for item in pick.candidates {
            if Task.isCancelled { throw ProbeError.cancelled }
            let label = pick.labels[item.href] ?? pick.folderPath
            do {
                let result = try await download(
                    item,
                    remoteURL: item.mediaURL(credentials: credentials),
                    authorization: WebDAVAuth.provider(fallback: credentials),
                    folderPath: label
                )
                WanProbeRecentFiles.remember(item, account: credentials.email)
                return result
            } catch let WebDAVResourceLoaderError.httpStatus(code, _) where pick.fromPool && (code == 404 || code == 410) {
                // A remembered or cached file was moved or deleted since: drop it and try the next one.
                ExportRuntimeLog.mirror("WAN probe: \(label) file gone (HTTP \(code)), dropping \(item.name)")
                WanProbeRecentFiles.forget(item, account: credentials.email)
                SearchLocationCache.removeStaleFile(name: item.name, href: item.href)
                lastError = WebDAVResourceLoaderError.httpStatus(code)
            }
        }
        throw lastError
    }

    /// ~30 s of Range GETs on `remoteURL` over the probe's session.
    private static func download(
        _ item: WebDAVItem,
        remoteURL: URL,
        authorization auth: WebDAVAuthorizationProvider,
        folderPath: String
    ) async throws -> ResultSnapshot {
        // The item comes from a listing made seconds ago, a recent successful download or a link the companion
        // just checked: no HEAD / rename repair.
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
            folderPath: folderPath,
            error: nil,
            measureMethod: measureMethod
        )
    }

    /// Files to try in order, and where they came from (`labels[href]`, else `folderPath`).
    private struct Pick: Sendable {
        var candidates: [WebDAVItem]
        var folderPath: String
        var fromPool: Bool
        var labels: [String: String] = [:]
    }

    /// Label on the page / in `folderPath` when the file came from `WanProbeRecentFiles`.
    static let recentPoolLabel = "recent downloads"
    /// Label when the file came from the in-app search cache (`SearchLocationCache`).
    static let searchCacheLabel = "search cache"
    /// pCloud's WebDAV host can sit on a folder listing for a minute while single-file reads still work: after this
    /// long without a listing, the probe downloads a known file instead.
    static let poolFallbackDelay: TimeInterval = 8

    /// Known large files, no listing needed: recent successful downloads first (shuffled), then the search cache's
    /// big videos (shuffled). The search cache comes from listings, not downloads, so it may hold files gone since.
    private static func fallbackPick(credentials: WebDAVCredentials) -> Pick {
        let recent = WanProbeRecentFiles.items(account: credentials.email).shuffled()
        var seen = Set(recent.map(\.href))
        let cached = SearchLocationCache.videos(atLeast: minCandidateBytes)
            .shuffled()
            .filter { seen.insert($0.href).inserted }
        var labels: [String: String] = [:]
        for item in recent { labels[item.href] = recentPoolLabel }
        for item in cached { labels[item.href] = searchCacheLabel }
        return Pick(candidates: recent + cached, folderPath: recentPoolLabel, fromPool: true, labels: labels)
    }

    private enum PickEvent: Sendable {
        case listed(Result<Pick, Error>)
        case poolDue
    }

    /// Lists the folder (or bookmarks) as before. When the listing fails, or has not answered after
    /// `poolFallbackDelay`, and a known large file exists (`fallbackPick`), uses those instead.
    private static func pickVideo(folderPath: String?, credentials: WebDAVCredentials) async throws -> Pick {
        let fallback = fallbackPick(credentials: credentials)
        if fallback.candidates.isEmpty {
            return try await pickFromListing(folderPath: folderPath, credentials: credentials)
        }

        let outcome: Result<Pick, Error>? = await withTaskGroup(of: PickEvent.self) { group in
            group.addTask {
                do {
                    return .listed(.success(try await pickFromListing(folderPath: folderPath, credentials: credentials)))
                } catch {
                    return .listed(.failure(error))
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(poolFallbackDelay * 1_000_000_000))
                return .poolDue
            }
            defer { group.cancelAll() }
            while let event = await group.next() {
                switch event {
                case .listed(let result): return result
                case .poolDue: return nil
                }
            }
            return nil
        }

        if Task.isCancelled { throw ProbeError.cancelled }
        let reason: String
        switch outcome {
        case .success(let listed)?:
            return listed
        case .failure(let error)?:
            if case ProbeError.cancelled = error { throw error }
            reason = "listing failed (\(error.localizedDescription))"
        case nil:
            reason = "no listing after \(Int(poolFallbackDelay)) s"
        }
        let recentCount = fallback.labels.values.filter { $0 == recentPoolLabel }.count
        let cachedCount = fallback.candidates.count - recentCount
        ExportRuntimeLog.mirror(
            "WAN probe: \(reason), using \(recentCount) recent download(s) and \(cachedCount) search-cache video(s)"
        )
        setStep("using a known file (\(reason))")
        return fallback
    }

    private static func pickFromListing(folderPath: String?, credentials: WebDAVCredentials) async throws -> Pick {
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
        return Pick(candidates: [picked], folderPath: usedFolder, fromPool: false)
    }

    private static func listVideos(in folder: String, credentials: WebDAVCredentials) async throws -> [WebDAVItem] {
        try await AlternateExportFilePicker.listVideos(in: folder, credentials: credentials, context: .wanProbe)
    }
}

/// The last `capacity` large files (≥ `minCandidateBytes`) a WAN speed test or an export downloaded successfully over
/// WebDAV, newest first, per account.
/// Used when a folder listing stalls: pCloud's WebDAV answers single-file reads long after listings stop.
enum WanProbeRecentFiles {
    static let capacity = 10
    private static let defaultsKey = "wan_probe_recent_files_v1"
    private static let lock = NSLock()

    private struct Entry: Codable, Equatable {
        var account: String
        var href: String
        var name: String
        var size: Int64
    }

    static func items(account: String) -> [WebDAVItem] {
        let key = normalized(account)
        return load()
            .filter { $0.account == key }
            .map { WebDAVItem(href: $0.href, name: $0.name, isDirectory: false, contentLength: $0.size) }
    }

    static func remember(_ item: WebDAVItem, account: String) {
        guard let size = item.contentLength, size >= WanSpeedProbe.minCandidateBytes else { return }
        let entry = Entry(account: normalized(account), href: item.href, name: item.name, size: size)
        update { entries in
            entries.removeAll { $0.account == entry.account && $0.href == entry.href }
            entries.insert(entry, at: 0)
            var kept = 0
            entries.removeAll { candidate in
                guard candidate.account == entry.account else { return false }
                kept += 1
                return kept > capacity
            }
        }
    }

    static func forget(_ item: WebDAVItem, account: String) {
        let key = normalized(account)
        update { entries in entries.removeAll { $0.account == key && $0.href == item.href } }
    }

    private static func normalized(_ account: String) -> String {
        account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func load() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return decode()
    }

    private static func update(_ change: (inout [Entry]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var entries = decode()
        change(&entries)
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private static func decode() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }
}
