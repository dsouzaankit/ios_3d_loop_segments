import Foundation

enum MainTab: Hashable {
    case browse
    case queued
    case paused
}

@MainActor
final class AppSession: ObservableObject {
    @Published var credentials: WebDAVCredentials?
    @Published var isExportRunning = false
    /// Published so Browse/export UI refresh when coordinator busy toggles without `isExportRunning`.
    @Published private(set) var isExportSessionActive = false
    /// WebDAV folder path stack for the browser (survives Export push/pop on the NavigationStack).
    @Published var browserPathStack: [String] = ["/"]
    /// Root tab selection (Browse / Queued / Paused).
    @Published var selectedMainTab: MainTab = .browse
    /// When set from the Paused tab, Browse applies this as the search field and switches focus.
    @Published var pendingBrowseSearch: String?

    private let credentialStore = CredentialStore()
    private(set) var userRequestedExportCancel = false
    private(set) var userRequestedExportPause = false
    /// Created on first export (lazy init for export stack).
    private lazy var exportCoordinator = ExportCoordinator()
    var isExportCoordinatorBusy: Bool { exportCoordinator.isBusy }
    @Published private(set) var activeExportItem: WebDAVItem?
    /// Bumped on each new export start / cancel so stale async unwinds cannot clobber state.
    private var exportGeneration = 0
    /// Survives leaving Export screen — must not be tied to `ExportView` lifetime.
    private var exportUITask: Task<Void, Never>?
    private var exportAutoPauseTask: Task<Void, Never>?

    /// File key for the export in flight (survives brief `activeExportItem` nil while coordinator winds down).
    var activeExportFileKey: String? {
        if let activeExportItem { return activeExportItem.fileKey }
        guard isExportSessionActive else { return nil }
        return ResumeStore.shared.interruptedEntries().first?.fileKey
    }

    /// Item for sticky export banner / navigation (falls back to paused-in-progress resume entry).
    var activeExportDisplayItem: WebDAVItem? {
        if let activeExportItem { return activeExportItem }
        guard isExportSessionActive else { return nil }
        return Self.webDAVItem(from: ResumeStore.shared.interruptedEntries().first)
    }

    /// True while this file is the export currently running (not merely another paused queue row).
    func isExportActive(for item: WebDAVItem) -> Bool {
        guard isExportSessionActive else { return false }
        if let active = activeExportItem {
            return active.fileKey == item.fileKey
        }
        // Brief window while coordinator is busy but `activeExportItem` is cleared — match newest in-progress only.
        return ResumeStore.shared.interruptedEntries().first?.fileKey == item.fileKey
    }

    private func syncExportSessionActive() {
        isExportSessionActive = isExportRunning || exportCoordinator.isBusy
    }

    /// Runs export work on the session so navigation away from Export does not cancel it.
    /// If an export is already running, pauses + archives it before starting the new task.
    func runExportUITask(_ operation: @escaping @MainActor () async -> Void) {
        let prior = exportUITask
        exportUITask = Task { @MainActor in
            if isExportRunning || exportCoordinator.isBusy {
                await prepareForNewExportHandoff()
            }
            // Let the previous startExport unwind after pause (do not cancel mid-handoff).
            if let prior {
                _ = await prior.result
            }
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    func cancelExportUITask() {
        exportUITask?.cancel()
        exportUITask = nil
    }

    init() {
        credentials = credentialStore.load()
        WebDAVMediaSession.setActiveCredentials(credentials)
        Task { await refreshStoredAPIAccessIfNeeded() }
    }

    func signIn(region: PCloudRegion, email: String, password: String) async throws {
        let attempt = WebDAVCredentials(
            region: region,
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard !attempt.email.isEmpty, !attempt.password.isEmpty else {
            throw WebDAVError.httpStatus(401, context: .signIn)
        }

        let previous = credentials
        WebDAVMediaSession.setActiveCredentials(attempt)
        do {
            var verified = attempt
            do {
                let api = try await PCloudAuth.confirmPassword(
                    email: attempt.email,
                    password: attempt.password,
                    preferredRegion: attempt.region
                )
                verified.region = api.region
                verified.apiAuthToken = api.token
                verified.apiAuthHost = api.apiHost
            } catch {
                SearchDebugLog.log(
                    "sign-in: API not OK on \(attempt.region.rawValue) — \(error.localizedDescription); trying WebDAV"
                )
                if attempt.region == .eu {
                    verified.region = .us
                    SearchDebugLog.log("sign-in: Europe API failed — WebDAV on United States")
                }
            }
            do {
                verified = try await WebDAVSignIn.verify(credentials: verified)
                PCloudInbox.shared.noteWebDAVWorks()
                SearchDebugLog.log("sign-in: WebDAV OK — opening browser")
            } catch let webdav as WebDAVError {
                if case .httpStatus(401, _) = webdav {
                    throw webdav
                }
                PCloudInbox.shared.noteWebDAVFailure(webdav)
                SearchDebugLog.log(
                    "sign-in: WebDAV failed — \(webdav.localizedDescription); opening Browse anyway (browser GET 404 on webdav.pcloud.com is normal)"
                )
            } catch {
                PCloudInbox.shared.noteWebDAVFailure(error)
                SearchDebugLog.log(
                    "sign-in: WebDAV failed — \(error.localizedDescription); opening Browse anyway"
                )
            }
            if let start = await firstSignedInBrowsePath() {
                browserPathStack = WebDAVURLBuilder.folderStack(forListingPath: start)
            }
            PCloudWebDAVRootResolver.clearCache()
            credentialStore.save(verified)
            credentials = verified
            WebDAVMediaSession.setActiveCredentials(verified)
            UserDefaults.standard.set(verified.region.rawValue, forKey: "pcloud_region_last_sign_in")
            PCloudInbox.shared.scan()
            let snapshot = verified
            Task { @MainActor in
                await self.finishSignInAPIEnrichment(snapshot)
            }
        } catch {
            WebDAVMediaSession.setActiveCredentials(previous)
            if let urlError = error as? URLError {
                SearchDebugLog.log(
                    "sign-in: failed — \(urlError.localizedDescription) (check Wi‑Fi/cellular; turn off VPN on the phone)"
                )
            } else {
                SearchDebugLog.log("sign-in: failed — \(error.localizedDescription)")
            }
            throw error
        }
    }

    func signOut() {
        credentialStore.clear()
        credentials = nil
        browserPathStack = ["/"]
        WebDAVMediaSession.setActiveCredentials(nil)
        PCloudWebDAVRootResolver.clearCache()
    }

    /// Prefer a folder that listed yesterday over WebDAV `/` (this account 404s on `/`).
    private func firstSignedInBrowsePath() async -> String? {
        let bookmarks = FolderBookmarkStore.shared.bookmarks().map(\.listingPath)
        for path in bookmarks + SearchLocationCache.listingPaths() {
            let normalized = WebDAVURLBuilder.directoryListingPath(path)
            if normalized != "/" { return normalized }
        }
        return nil
    }

    /// Refreshes WebDAV files root before search; API token only when REST search is enabled.
    func prepareCredentialsForSearch() async throws -> WebDAVCredentials? {
        guard var stored = credentials else { return nil }
        let needsToken = stored.apiAuthToken?.isEmpty != false
        let needsRoot = !PCloudWebDAVRootResolver.isValidFilesRoot(stored.webDAVFilesRoot)
        if needsToken {
            if PCloudSearchSettings.restAPISearchEnabled {
                SearchDebugLog.log("search prepare: fetching pCloud API token (max 45s)…")
                do {
                    stored = try await ExportAsyncTimeout.run(seconds: 45, operation: "pCloud API login") {
                        try await self.enrichWithAPIAccess(stored)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    SearchDebugLog.log("search prepare: API token failed — \(error.localizedDescription)")
                }
            } else {
                SearchDebugLog.log(
                    "search prepare: REST search off — skipping API token (WebDAV search / resume)"
                )
            }
        } else if needsRoot {
            PCloudWebDAVRootResolver.clearCache()
            stored.webDAVFilesRoot = nil
            if let root = try? await PCloudWebDAVRootResolver.filesRoot(credentials: stored),
               PCloudWebDAVRootResolver.isValidFilesRoot(root) {
                stored.webDAVFilesRoot = root
                SearchDebugLog.log("search prepare: WebDAV files root=\(root)")
            }
        }
        persistCredentials(stored)
        return credentials
    }

    /// Keychain entries from before build 58 may lack API token / WebDAV root needed for search.
    private func refreshStoredAPIAccessIfNeeded() async {
        guard credentials != nil else { return }
        _ = try? await prepareCredentialsForSearch()
    }

    private func persistCredentials(_ stored: WebDAVCredentials) {
        credentialStore.save(stored)
        credentials = stored
        WebDAVMediaSession.setActiveCredentials(stored)
    }

    private func finishSignInAPIEnrichment(_ credentials: WebDAVCredentials) async {
        if credentials.apiAuthToken?.isEmpty == false {
            SearchDebugLog.log("sign-in: API token already saved during sign-in — skipping background fetch")
            return
        }
        do {
            let enriched = try await enrichWithAPIAccess(credentials, discoverFilesRoot: false)
            persistCredentials(enriched)
        } catch {
            SearchDebugLog.log("sign-in: API token background failed — \(error.localizedDescription)")
        }
    }

    private func enrichWithAPIAccess(
        _ credentials: WebDAVCredentials,
        discoverFilesRoot: Bool = true
    ) async throws -> WebDAVCredentials {
        var updated = credentials
        let auth = try await PCloudAuth.fetchAuthSession(
            email: credentials.email,
            password: credentials.password,
            preferredRegion: credentials.region
        )
        updated.region = auth.region
        updated.apiAuthToken = auth.token
        updated.apiAuthHost = auth.apiHost
        SearchDebugLog.log(
            "sign-in: API token saved len=\(auth.token.count) host=\(auth.apiHost) region=\(auth.region.rawValue)"
        )
        if discoverFilesRoot {
            if let root = try? await PCloudWebDAVRootResolver.filesRoot(credentials: updated),
               PCloudWebDAVRootResolver.isValidFilesRoot(root) {
                updated.webDAVFilesRoot = root
            } else {
                updated.webDAVFilesRoot = nil
            }
        }
        return updated
    }

    /// `keepPartial`: go on with the media already fetched for this file even when its checkpoint is still 0:00.
    func startExport(item: WebDAVItem, seekMs: Int64, keepPartial: Bool = false) async throws {
        guard let credentials else { throw ExportError.notSignedIn }
        if isExportRunning || exportCoordinator.isBusy {
            await prepareForNewExportHandoff()
        }
        for _ in 0 ..< 300 where exportCoordinator.isBusy {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !exportCoordinator.isBusy else { throw ExportError.stillStopping }
        guard !isExportRunning else { throw ExportError.jobAlreadyActive }

        itemSoftPausedForResolve = nil
        exportGeneration += 1
        let generation = exportGeneration
        // Resumed by hand from Paused while also waiting in the queue: run it once.
        let directLink = ExportLinkStore.link(forHref: item.href)
        if let directLink { PendingExportQueue.shared.remove(id: directLink.id) }

        userRequestedExportCancel = false
        userRequestedExportPause = false
        exportCoordinator.userRequestedCancel = false
        exportCoordinator.userRequestedPause = false
        activeExportItem = item
        LANExportSourceDisplay.setRunning(item.name)
        storageRetries.removeAll { $0.fileKey == item.fileKey }
        StorageFullAlert.exportDidStart(item)
        let priorResume = ResumeStore.shared.resumeStatus(for: item)
        // Paused resume (incl. timed auto-pause): keep on-disk media/logs; ignore UI seek drift.
        // Vanilla WebDAV fill can resume from partial bytes even when checkpoint/Start at is still 0:00.
        let continueLANExport = priorResume.isPaused
            && (priorResume.effectiveMs > 250 || ExportPaths.hasResumableVanillaDownload(for: item)
                || (keepPartial && Self.hasPartialMedia(for: item)))
        let seekMsForRun = continueLANExport ? priorResume.effectiveMs : seekMs
        let resumeCursorMs = continueLANExport ? priorResume.effectiveMs : nil
        ResumeStore.shared.beginExport(for: item, seekMs: seekMsForRun)
        isExportRunning = true
        syncExportSessionActive()
        LANExportResolveState.shared.finishStartAttempt()
        ExportAutoLockCoordinator.exportDidStart()
        ExportBackgroundKeepAlive.shared.beginExportSession(exportTitle: item.name)
        exportAutoPauseTask?.cancel()
        exportAutoPauseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(ExportAutoPauseSettings.timeoutSeconds * 1_000_000_000))
            guard generation == self.exportGeneration else { return }
            guard self.isExportRunning else { return }
            guard !self.userRequestedExportPause, !self.userRequestedExportCancel else { return }
            ExportRuntimeLog.mirror(ExportAutoPauseSettings.autoPauseLogLine)
            self.pauseExport()
        }
        defer {
            if generation == exportGeneration {
                exportAutoPauseTask?.cancel()
                exportAutoPauseTask = nil
                ExportBackgroundKeepAlive.shared.endExportSession()
                ExportAutoLockCoordinator.exportDidEnd()
                isExportRunning = false
                syncExportSessionActive()
                clearActiveExportItemWhenIdle(generation: generation)
            }
        }

        let onProgress: @Sendable (Int64) -> Void = { mediaMs in
            Task { @MainActor in
                ResumeStore.shared.saveCheckpoint(mediaMs: mediaMs, for: item)
            }
        }

        do {
            let result = try await exportCoordinator.run(
                item: item,
                credentials: credentials,
                seekMs: seekMsForRun,
                continueLANExport: continueLANExport,
                resumeCursorMs: resumeCursorMs,
                onMediaProgress: onProgress
            )
            let resumeMs: Int64 = result.reachedEnd ? 0 : result.lastMediaTimeMs
            ResumeStore.shared.saveSeekMs(resumeMs, for: item)
            ResumeStore.shared.finishExport(for: item, reachedEnd: result.reachedEnd)
            ResumeStore.shared.pinCompletedExportIfMediaOnDisk(for: item)
            if let directLink, result.reachedEnd { ExportLinkStore.remove(id: directLink.id) }
            if generation == exportGeneration {
                LANExportSourceDisplay.setFinished(item.name)
            }
            // Defer drain until after `isExportRunning` clears in defer {}.
            // Soft-paused leftovers must not block (see drainIfIdle); retry briefly if coordinator is still winding down.
            schedulePendingQueueDrain()
        } catch let error {
            guard generation == exportGeneration else { throw error }
            let storageError = ExportDiskSpace.isStorageFull(error)
                ? ExportDiskSpace.storageError(after: error) : nil
            if let storageError {
                // Every start comes through here, also those without an Export screen to show the error.
                StorageFullAlert.show(item: item, error: storageError, session: self)
            }
            if exportCoordinator.isBusy {
                // Task/view cancelled while coordinator still exporting — keep LAN on "running".
                LANExportSourceDisplay.setRunning(item.name)
            } else if userRequestedExportPause {
                LANExportSourceDisplay.setPaused(item.name)
            } else if userRequestedExportCancel {
                LANExportSourceDisplay.clearActive()
                // Stop may have raced ahead of coordinator idle — keep trying to start the next queued item.
                schedulePendingQueueDrain()
            } else if let directLink, pausedGeneration != generation, !(error is CancellationError),
                      storageError == nil {
                LANExportSourceDisplay.clearActive()
                queuePathExport(insteadOf: directLink, error: error)
            } else if ResumeStore.shared.exportWasInterrupted(for: item) {
                LANExportSourceDisplay.setPaused(item.name)
            } else {
                LANExportSourceDisplay.clearActive()
            }
            if userRequestedExportCancel {
                ResumeStore.shared.finishExport(for: item)
                if let directLink { ExportLinkStore.remove(id: directLink.id) }
            }
            // Pause / interrupt: checkpoint + exportInProgress stay until next Start export.
            throw storageError ?? error
        }
    }

    // MARK: Retry after freeing storage

    /// Exports to retry when the running one ends, ahead of the queue.
    private var storageRetries: [WebDAVItem] = []
    var storageRetryFileKeys: [String] { storageRetries.map(\.fileKey) }

    /// Sparse or parked media of this file from an earlier attempt.
    private static func hasPartialMedia(for item: WebDAVItem) -> Bool {
        WorkingSourceSparseCatalog.readManifest()?.fileKey == item.fileKey
            || ExportParkedMedia.resolveParkDirectory(forFileKey: item.fileKey) != nil
    }

    /// Storage pop-up → "Delete and retry". Does not interrupt an export that has started meanwhile.
    func retryAfterStorageFreed(_ item: WebDAVItem) {
        guard !isExportActive(for: item) else { return }
        if isExportRunning || exportCoordinator.isBusy
            || (LANExportTriggerControl.isEnabled && LANExportTriggerControl.hasPendingTriggerFile)
            || LANExportResolveState.shared.blocksPendingDrain {
            if !storageRetryFileKeys.contains(item.fileKey) { storageRetries.append(item) }
            ExportRuntimeLog.mirror("Storage full: “\(item.name)” retries when the current export ends")
            schedulePendingQueueDrain()
        } else {
            startStorageRetry(item)
        }
    }

    /// Called by the queue drain while idle. True when a retry was started.
    func startWaitingStorageRetry() -> Bool {
        while !storageRetries.isEmpty {
            let item = storageRetries.removeFirst()
            // Removed from Paused while it waited: do not start it.
            guard ResumeStore.shared.exportWasInterrupted(for: item) else { continue }
            startStorageRetry(item)
            return true
        }
        return false
    }

    private func startStorageRetry(_ item: WebDAVItem) {
        // Shows "Starting…" and keeps the queue from starting something else first.
        LANExportResolveState.shared.begin(displayName: item.name)
        runExportUITask {
            defer { LANExportResolveState.shared.finishStartAttempt() }
            do {
                try await self.startExport(item: item, seekMs: 0, keepPartial: true)
            } catch {
                ExportRuntimeLog.mirror("Storage full: retry of “\(item.name)” stopped: \(error.localizedDescription)")
            }
        }
    }

    /// The export that `pauseExport` last stopped: its error is a pause, not a failed link.
    private var pausedGeneration = -1

    /// A direct-link export failed part-way: export the same file from its pCloud path next, from the
    /// link export's checkpoint.
    private func queuePathExport(insteadOf link: ExportLink, error: Error) {
        let checkpointMs = ExportLinkStore.forget(link)
        ExportRuntimeLog.mirror(
            "Direct link failed for \(link.displayName) (\(error.localizedDescription)) — exporting from the pCloud path "
                + "from \(ResumeTimeFormat.formatMs(checkpointMs ?? 0))"
        )
        PendingExportQueue.shared.enqueue(
            [PendingExportItem(folderPath: link.folderPath, displayName: link.displayName, seekMs: checkpointMs)],
            mode: .prepend
        )
        schedulePendingQueueDrain()
    }

    private func clearActiveExportItemWhenIdle(generation: Int) {
        guard exportCoordinator.isBusy else {
            if generation == exportGeneration {
                activeExportItem = nil
                syncExportSessionActive()
            }
            return
        }
        Task { @MainActor in
            for _ in 0 ..< 300 where exportCoordinator.isBusy {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if generation == exportGeneration {
                activeExportItem = nil
                syncExportSessionActive()
            }
        }
    }

    private static func webDAVItem(from entry: ResumeEntry?) -> WebDAVItem? {
        guard let entry,
              let href = entry.href?.trimmingCharacters(in: .whitespacesAndNewlines),
              !href.isEmpty else { return nil }
        let name = entry.resolvedDisplayName
        guard !name.isEmpty else { return nil }
        return WebDAVItem(href: href, name: name, isDirectory: false, contentLength: nil)
    }

    /// Stop export and clear paused state (removes loop/ segments; archives root working/vanilla copies).
    func cancelExport() {
        exportAutoPauseTask?.cancel()
        exportAutoPauseTask = nil
        cancelExportUITask()
        let cleanupAfterCoordinator = isExportRunning || exportCoordinator.isBusy
        exportGeneration += 1
        userRequestedExportCancel = true
        userRequestedExportPause = false
        exportCoordinator.userRequestedCancel = true
        exportCoordinator.userRequestedPause = false
        exportCoordinator.cancel()
        isExportRunning = false
        syncExportSessionActive()
        ExportBackgroundKeepAlive.shared.endExportSession()
        if let item = activeExportItem {
            ResumeStore.shared.finishExport(for: item)
        } else if let entry = ResumeStore.mostRecentPausedExport(),
                  let href = entry.href?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !href.isEmpty {
            let name = entry.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                let item = WebDAVItem(href: href, name: name, isDirectory: false, contentLength: nil)
                ResumeStore.shared.finishExport(for: item)
            }
        }
        LANExportSourceDisplay.clearActive()
        if !cleanupAfterCoordinator {
            Task {
                await SegmentCleanup.performStopCleanup(log: { SearchDebugLog.log("Stop: \($0)") })
            }
        }
        // Stop clears the live job; continue pending FIFO once the coordinator is idle.
        // Immediate drain often no-ops while `exportCoordinator.isBusy` during Stop cleanup.
        schedulePendingQueueDrain()
    }

    /// Retry pending-FIFO drain until the next job starts, the queue is empty, or user Pause holds it.
    func schedulePendingQueueDrain() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0 ..< 24 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                PendingExportQueue.shared.drainIfIdle(session: self)
                if self.isExportRunning || self.isExportCoordinatorBusy { return }
                if self.userRequestedExportPause { return }
                if PendingExportQueue.shared.count == 0, self.storageRetries.isEmpty { return }
            }
        }
    }

    /// Mirrors Export UI **Clear media** (permanent; not export logs).
    @discardableResult
    func clearExportMedia(referenceItem: WebDAVItem) -> Int {
        guard !isExportRunning, !exportCoordinator.isBusy else { return 0 }
        ResumeStore.shared.clearPinnedCompletedExports()
        ResumeStore.shared.clearPausedExports()
        PendingExportQueue.shared.clear()
        storageRetries = []
        // Drop seek/checkpoint for the file whose Export screen triggered clear (row may not have been in-progress).
        ResumeStore.shared.clearResume(for: referenceItem)
        LANExportSourceDisplay.clearActive()
        return SegmentCleanup.removeExportMedia(log: { SearchDebugLog.log("Clear media: \($0)") })
    }

    /// Mirrors Export UI **Trim media (keep last 2)**.
    @discardableResult
    func trimExportMediaArchives() -> Int {
        guard !isExportRunning, !exportCoordinator.isBusy else { return 0 }
        return SegmentCleanup.trimExportMediaArchives(log: { SearchDebugLog.log("Trim media: \($0)") })
    }

    /// Clears user/auto Pause hold so the pending FIFO can drain (e.g. after Move to queued).
    func releaseExportPauseHoldForPendingQueue() {
        guard userRequestedExportPause else { return }
        userRequestedExportPause = false
        exportCoordinator.userRequestedPause = false
        ExportRuntimeLog.mirror("Pending queue: released Pause hold after moving paused → queued")
    }

    /// Pause export: saves checkpoint, keeps export marked paused, keeps media on disk.
    func pauseExport() {
        guard isExportRunning else { return }
        pausedGeneration = exportGeneration
        exportAutoPauseTask?.cancel()
        exportAutoPauseTask = nil
        userRequestedExportPause = true
        userRequestedExportCancel = false
        exportCoordinator.userRequestedPause = true
        exportCoordinator.userRequestedCancel = false
        exportCoordinator.cancel()
        isExportRunning = false
        syncExportSessionActive()
        ExportBackgroundKeepAlive.shared.endExportSession()
        if let item = activeExportItem {
            LANExportSourceDisplay.setPaused(item.name)
        }
    }

    /// Pause only (checkpoint + media stay on root). Used while REST resolves folder/filename so a failed
    /// lookup does not archive/destroy the previous run.
    /// Soft-pause must **not** hold the pending FIFO (`drainIfIdle` keys off `userRequestedExportPause`).
    func pauseRunningExportForResolve() async {
        guard isExportRunning || exportCoordinator.isBusy else { return }
        if isExportRunning {
            itemSoftPausedForResolve = activeExportItem
            let name = activeExportItem?.name ?? "export"
            SearchDebugLog.log("Export handoff: soft-pause “\(name)” while resolving new REST target")
            ExportRuntimeLog.mirror(
                "Export handoff: pausing “\(name)” while resolving new request (media kept until start)"
            )
            pauseExport()
        } else {
            exportGeneration += 1
            userRequestedExportPause = true
            userRequestedExportCancel = false
            exportCoordinator.userRequestedPause = true
            exportCoordinator.userRequestedCancel = false
            exportCoordinator.cancel()
            isExportRunning = false
            syncExportSessionActive()
        }
        for _ in 0 ..< 300 where exportCoordinator.isBusy {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Checkpoint stays in ResumeStore / LAN "paused" line. Clear the *user Pause* hold so a
        // failed resolve (or the rest of the FIFO) can drain. startExport clears these again on success.
        userRequestedExportPause = false
        exportCoordinator.userRequestedPause = false
        // A link expires, so do not leave it on Paused: it runs again right behind the new request.
        if let item = itemSoftPausedForResolve, let link = ExportLinkStore.link(forHref: item.href) {
            itemSoftPausedForResolve = nil
            PendingExportQueue.shared.requeuePreempted(
                PendingExportItem(id: link.id, folderPath: link.folderPath, displayName: link.displayName)
            )
        }
    }

    /// The export `pauseRunningExportForResolve` paused for a new request; cleared when any export starts.
    private var itemSoftPausedForResolve: WebDAVItem?

    /// The new request could not start (e.g. pCloud WebDAV not answering): carry on with the export it paused,
    /// from its checkpoint, instead of leaving it paused behind a request that may wait a long time.
    func resumeExportSoftPausedForResolve(reason: String) {
        guard let item = itemSoftPausedForResolve else { return }
        itemSoftPausedForResolve = nil
        guard !isExportRunning, !exportCoordinator.isBusy else { return }
        SearchDebugLog.log("Export handoff: resuming “\(item.name)” — new request not started (\(reason))")
        ExportRuntimeLog.mirror("Export handoff: resuming “\(item.name)” — new request not started (\(reason))")
        runExportUITask {
            do {
                try await self.startExport(item: item, seekMs: 0)
            } catch {
                SearchDebugLog.log("Export handoff: resume of “\(item.name)” failed: \(error.localizedDescription)")
                ExportRuntimeLog.mirror("Export handoff: resume of “\(item.name)” failed: \(error.localizedDescription)")
            }
        }
    }

    /// Pause the running export (checkpoint kept), park root media under `parked/<filename>/`, then allow a fresh start.
    /// Used by LAN REST (after resolve) and in-app Start when replacing the current run.
    func prepareForNewExportHandoff() async {
        let hadRunning = isExportRunning || exportCoordinator.isBusy
        let hadRootMedia = ExportMediaArchive.hasActiveExportMediaOnDisk()
        let parkFileKey = activeExportItem?.fileKey
            ?? ExportRetentionSourceCatalog.read()?.fileKey
        let parkDisplayName = activeExportItem?.name
            ?? ExportRetentionSourceCatalog.read()?.sourceFileName
        if isExportRunning {
            let name = activeExportItem?.name ?? "export"
            SearchDebugLog.log("Export handoff: pausing “\(name)” before new request")
            ExportRuntimeLog.mirror("Export handoff: pausing “\(name)” — checkpoint kept; parking root media")
            pauseExport()
        } else if exportCoordinator.isBusy {
            exportGeneration += 1
            userRequestedExportPause = true
            userRequestedExportCancel = false
            exportCoordinator.userRequestedPause = true
            exportCoordinator.userRequestedCancel = false
            exportCoordinator.cancel()
            isExportRunning = false
            syncExportSessionActive()
        }
        for _ in 0 ..< 300 where exportCoordinator.isBusy {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Park when replacing a run (including after soft-pause left media on root).
        if (hadRunning || hadRootMedia), ExportMediaArchive.hasActiveExportMediaOnDisk() {
            if let parkFileKey, !parkFileKey.isEmpty {
                let entry = ResumeStore.shared.snapshotEntries().first { $0.fileKey == parkFileKey }
                let seekMs = max(entry?.lastSeekMs ?? 0, entry?.checkpointMediaMs ?? 0)
                let parked = ExportParkedMedia.parkActiveRootMedia(
                    fileKey: parkFileKey,
                    displayName: parkDisplayName ?? entry?.displayName,
                    href: activeExportItem?.href ?? entry?.href,
                    folderPath: entry?.folderPath,
                    seekMs: seekMs,
                    log: { ExportRuntimeLog.mirror($0) }
                )
                if parked == 0 {
                    // Fallback: timestamp archive if park moved nothing.
                    let priorName = ExportRetentionSourceCatalog.read()?.sourceFileName
                    let timestamp = ExportMediaArchive.newRetentionTimestamp()
                    let archived = ExportMediaArchive.archiveActiveMedia(
                        timestamp: timestamp,
                        sourceFileName: priorName,
                        log: { ExportRuntimeLog.mirror($0) }
                    )
                    if archived > 0 {
                        _ = ExportMediaArchive.pruneRetainedMedia(keepCount: ExportMediaArchive.retentionCount)
                        ExportRuntimeLog.mirror(
                            "Export handoff: archived \(archived) root file(s) to pcld_ios_media/archive/ (park unavailable)"
                        )
                    }
                }
            } else {
                let priorName = ExportRetentionSourceCatalog.read()?.sourceFileName
                let timestamp = ExportMediaArchive.newRetentionTimestamp()
                let archived = ExportMediaArchive.archiveActiveMedia(
                    timestamp: timestamp,
                    sourceFileName: priorName,
                    log: { ExportRuntimeLog.mirror($0) }
                )
                if archived > 0 {
                    _ = ExportMediaArchive.pruneRetainedMedia(keepCount: ExportMediaArchive.retentionCount)
                    ExportRuntimeLog.mirror(
                        "Export handoff: archived \(archived) root file(s) to pcld_ios_media/archive/ before new export"
                    )
                }
            }
        }
        // Clear pause/cancel flags so the follow-up startExport is not racing a stale request.
        userRequestedExportCancel = false
        userRequestedExportPause = false
        exportCoordinator.userRequestedCancel = false
        exportCoordinator.userRequestedPause = false
    }

    /// LAN fresh start — same pause + archive handoff as in-app Start when replacing a run.
    func prepareForLANFreshExport() async {
        await prepareForNewExportHandoff()
    }
}

enum ExportError: LocalizedError {
    case notSignedIn
    case jobAlreadyActive
    case stillStopping

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Sign in to pCloud first."
        case .jobAlreadyActive: return "An export is already running."
        case .stillStopping: return "Previous export is still stopping — wait a moment and tap Start again."
        }
    }
}
