import Foundation

final class ExportCoordinator {
    private let exporter = SegmentExporter()
    private let lock = NSLock()
    private var active = false
    var userRequestedCancel = false
    var userRequestedPause = false

    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    /// Set when free storage fell under the target and could not be raised: the run ends as a pause.
    private var storageStop: SegmentExporterError?

    private func currentStorageStop() -> SegmentExporterError? {
        lock.lock()
        defer { lock.unlock() }
        return storageStop
    }

    private func setStorageStop(_ error: SegmentExporterError?) {
        lock.lock()
        storageStop = error
        lock.unlock()
    }

    /// Checks free storage against the target while an export runs, on every download route.
    private func startStorageMonitor() -> Task<Void, Never> {
        Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ExportDiskSpace.targetCheckSeconds * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                do {
                    try ExportDiskSpace.requireTarget()
                } catch {
                    // The run ended while old exports were being cleared.
                    guard !Task.isCancelled, let storageError = error as? SegmentExporterError else { return }
                    self.setStorageStop(storageError)
                    self.exporter.cancel()
                    return
                }
            }
        }
    }

    private func finishPausedForStorage(_ error: SegmentExporterError, logWriter: ExportLogWriter) {
        logWriter.log("Export paused: low storage — \(error.localizedDescription) Checkpoint and media kept.")
        if !ExportStorageSettings.isAutoClearEnabled {
            logWriter.log("To avoid this: turn on “Clear oldest exports automatically” in Export → Storage, or lower the target there.")
        }
        logWriter.finish(status: "paused")
    }

    /// Ends the start-of-export file check (HEAD) early; set only while that check runs.
    private var abortFileCheck: (() -> Void)?

    /// The start-of-export file check (HEAD, plus a folder re-list after a rename) gives up after this long.
    /// The export network session waits up to an hour per try, so without this cap a pCloud WebDAV outage
    /// left the export silent at "Verifying file access (HEAD)…" and blocked every later start.
    static let fileCheckDeadline: TimeInterval = 60

    func cancel() {
        lock.lock()
        let abort = abortFileCheck
        lock.unlock()
        abort?()
        exporter.cancel()
    }

    private enum FileCheckError: LocalizedError {
        case noAnswer(seconds: Int)

        var errorDescription: String? {
            switch self {
            case .noAnswer(let seconds):
                return "pCloud WebDAV is not responding (no answer to the file check in \(seconds) s)"
            }
        }
    }

    private final class FileCheckGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false

        @discardableResult
        func resume(
            _ continuation: CheckedContinuation<(URL, WebDAVItem), Error>,
            with result: Result<(URL, WebDAVItem), Error>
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

    /// `WebDAVAccessProbe.resolveMediaURL`, ended by `fileCheckDeadline` or by Pause / Stop (`cancel()`),
    /// even while the request is still waiting on pCloud.
    private func resolveMediaURLWithDeadline(
        for item: WebDAVItem,
        credentials: WebDAVCredentials,
        authorization: @escaping WebDAVAuthorizationProvider,
        log: @escaping (String) -> Void
    ) async throws -> (URL, WebDAVItem) {
        let gate = FileCheckGate()
        let deadline = Self.fileCheckDeadline
        defer { lock.withLock { abortFileCheck = nil } }
        return try await withCheckedThrowingContinuation { continuation in
            let work = Task {
                do {
                    let value = try await WebDAVAccessProbe.resolveMediaURL(
                        for: item,
                        credentials: credentials,
                        authorization: authorization,
                        log: log
                    )
                    gate.resume(continuation, with: .success(value))
                } catch {
                    gate.resume(continuation, with: .failure(error))
                }
            }
            let timer = Task {
                try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if gate.resume(continuation, with: .failure(FileCheckError.noAnswer(seconds: Int(deadline)))) {
                    work.cancel()
                }
            }
            let abort = {
                if gate.resume(continuation, with: .failure(CancellationError())) {
                    work.cancel()
                    timer.cancel()
                }
            }
            lock.lock()
            abortFileCheck = abort
            lock.unlock()
            // Pause / Stop that landed before the hook was set.
            if userRequestedPause || userRequestedCancel {
                abort()
            }
        }
    }

    func run(
        item: WebDAVItem,
        credentials: WebDAVCredentials,
        seekMs: Int64,
        continueLANExport: Bool = false,
        resumeCursorMs: Int64? = nil,
        onMediaProgress: (@Sendable (Int64) -> Void)? = nil
    ) async throws -> SegmentExportResult {
        let claimed = lock.withLock { () -> Bool in
            guard !active else { return false }
            active = true
            return true
        }
        guard claimed else { throw ExportError.jobAlreadyActive }
        defer { lock.withLock { active = false } }

        var archivedPriorMediaFiles = 0
        let priorRetentionSource = ExportRetentionSourceCatalog.read()?.sourceFileName
        let skipRetentionArchive = !ExportMediaArchive.shouldArchivePriorMediaBeforeNewExport(
            continueLANExport: continueLANExport,
            item: item
        )
        if !skipRetentionArchive, ExportMediaArchive.hasActiveExportMediaOnDisk() {
            let timestamp = ExportMediaArchive.newRetentionTimestamp()
            archivedPriorMediaFiles = ExportMediaArchive.archiveActiveMedia(
                timestamp: timestamp,
                threeDNKLabel: await ExportMediaArchive.activeRootNKLabel(),
                sourceFileName: priorRetentionSource
            )
            if archivedPriorMediaFiles > 0 {
                _ = ExportMediaArchive.pruneRetainedMedia(keepCount: ExportMediaArchive.retentionCount)
            }
        }
        if !continueLANExport {
            _ = ExportParkedMedia.removePark(forFileKey: item.fileKey)
        }
        // On resume, the park restore below still needs the *prior* export's catalog (its name and
        // already-archived root slots) to retire leftover root media correctly — save after it.
        if !continueLANExport {
            ExportRetentionSourceCatalog.save(sourceFileName: item.name, fileKey: item.fileKey)
        }

        if continueLANExport {
            ExportPaths.ensureExportDirectories()
        } else {
            ExportPaths.clearLogsForNewExport()
        }
        let logWriter = try ExportLogWriter(
            itemName: item.name,
            seekMs: seekMs,
            href: item.href,
            appendResumeMarker: continueLANExport
        )

        let logHandler: (String) -> Void = { line in
            logWriter.log(line)
        }
        ExportRuntimeLog.setMirror(logHandler)
        defer { ExportRuntimeLog.setMirror(nil) }

        if continueLANExport {
            _ = await ExportParkedMedia.restoreToRootIfNeeded(fileKey: item.fileKey, log: logHandler)
            ExportRetentionSourceCatalog.save(sourceFileName: item.name, fileKey: item.fileKey)
        }

        setStorageStop(nil)
        ExportAutoClear.protect(fileKey: item.fileKey)
        defer { ExportAutoClear.protect(fileKey: nil) }

        BackgroundTaskKeeper.begin()
        defer { BackgroundTaskKeeper.end() }

        ExportLANServer.ensureRunning(log: logHandler)

        if continueLANExport {
            logHandler("Export resumed — kept pcld_ios_media media and checkpoint on disk")
        } else if skipRetentionArchive, ExportMediaArchive.hasActiveExportMediaOnDisk() {
            logHandler(
                "Export started — kept pcld_ios_media/ as-is (LAN resume; same checkpoint and on-disk media)"
            )
        } else if archivedPriorMediaFiles > 0 {
            logHandler(
                "Export started — archived \(archivedPriorMediaFiles) prior file(s) to pcld_ios_media/archive/ " +
                    "(pCloud basename[_3D_<n>K]_<local-time>; keeping last \(ExportMediaArchive.retentionCount) batches; loop/ ignored)"
            )
        } else {
            logHandler(
                "Export started — cleared export_latest.txt / export_progress.txt " +
                    "(kept logs/export_*.txt history, last \(ExportPaths.exportLogRetentionCount) runs)"
            )
        }
        logHandler(
            "Logs: export_latest.txt (live), \(logWriter.historyLogFileName) (this run, kept), export_progress.txt"
        )
        logHandler(
            "Storage: \(ExportDiskSpace.freeBytes().map(formatBytes) ?? "unknown") free, "
                + "target \(ExportStorageSettings.targetFreeGB) GB, "
                + "automatic clearing \(ExportStorageSettings.isAutoClearEnabled ? "on" : "off")"
        )
        do {
            try ExportDiskSpace.requireTarget()
        } catch let error as SegmentExporterError {
            finishPausedForStorage(error, logWriter: logWriter)
            throw error
        }
        logHandler("pCloud region: \(credentials.region.displayName) (\(credentials.region.webDAVHost))")
        let isExternal = item.isExternalHTTPMedia(credentials: credentials)
        let authProvider: WebDAVAuthorizationProvider
        if isExternal {
            let absolute = item.mediaURL(credentials: credentials)
            authProvider = WebDAVAuth.providerForExternalURL(absolute)
            logHandler("External HTTP(S) export source — \(absolute.redactedForLog)")
        } else {
            authProvider = WebDAVAuth.provider(fallback: credentials)
        }
        logHandler("Verifying file access (HEAD)…")
        let resolvedURL: URL
        let resolvedItem: WebDAVItem
        do {
            (resolvedURL, resolvedItem) = try await resolveMediaURLWithDeadline(
                for: item,
                credentials: credentials,
                authorization: authProvider,
                log: logHandler
            )
        } catch is CancellationError where userRequestedPause {
            logHandler("Export paused during the file check — checkpoint and pcld_ios_media media kept")
            logWriter.finish(status: "paused")
            throw SegmentExporterError.paused
        } catch is CancellationError where userRequestedCancel {
            logHandler("Export stopped during the file check")
            await SegmentCleanup.performStopCleanup(log: logHandler)
            logWriter.finish(status: "cancelled")
            throw SegmentExporterError.cancelled
        } catch {
            logHandler("Export not started — \(error.localizedDescription); checkpoint and pcld_ios_media media kept")
            logWriter.finish(status: "failed", error: error)
            throw error
        }
        logHandler("Media URL: \(resolvedURL.redactedForLog)")
        if resolvedItem.fileKey != item.fileKey || resolvedItem.href != item.href {
            logHandler("pCloud path updated after rename — exporting \(resolvedItem.name)")
        }

        if PhotosSegmentPublisher.isEnabled {
            logHandler("Requesting Photos access…")
            if await PhotosSegmentPublisher.ensureAccess(log: logHandler) {
                logHandler("Photos access granted — each 60s chunk saves to Photos library")
            } else {
                logHandler("Photos: export will write to Exports only until access is allowed")
            }
        }

        let storageMonitor = startStorageMonitor()
        defer { storageMonitor.cancel() }

        do {
            // Export must not run on @MainActor — AVAssetReader + resource loader deadlock/crash the UI thread.
            let result = try await withTaskCancellationHandler {
                try await Task.detached(priority: .userInitiated) {
                    try await self.exporter.run(
                        item: resolvedItem,
                        inputURL: resolvedURL,
                        credentials: credentials,
                        catalogContentLength: resolvedItem.contentLength,
                        seekMs: seekMs,
                        continueLANExport: continueLANExport,
                        resumeCursorMs: resumeCursorMs,
                        authorizationProvider: authProvider,
                        logHandler: logHandler,
                        onMediaProgress: onMediaProgress
                    )
                }.value
            } onCancel: {
                self.exporter.cancel()
            }
            // WebDAV served this file: the WAN speed test can read it when a folder listing stalls.
            if !resolvedItem.isExternalHTTPMedia(credentials: credentials) {
                WanProbeRecentFiles.remember(resolvedItem, account: credentials.email)
            }
            if result.reachedEnd {
                WorkingSourceSparseCatalog.clearLANPlaybackStartHintAfterExportFinished(
                    fileURL: ExportPaths.workingSourceURL
                )
            }
            let archivedOnFinish = await SegmentCleanup.archiveFinishedExportMedia(log: logHandler)
            if result.lanPreloadOnly {
                if archivedOnFinish > 0 {
                    logHandler(
                        "LAN preload finished — copied \(archivedOnFinish) file(s) to pcld_ios_media/archive/ " +
                            "(root _working* / _vanilla_* kept on LAN; no op_*.mp4)"
                    )
                } else {
                    logHandler(
                        "LAN preload finished — no root media to archive (no op_*.mp4; below bitrate cutoff)"
                    )
                }
            } else if archivedOnFinish > 0 {
                logHandler(
                    "Export finished — copied \(archivedOnFinish) root file(s) to pcld_ios_media/archive/ " +
                        "(root media left on LAN; loop/op_*.mp4 kept; " +
                        "last \(ExportMediaArchive.retentionCount) archive batches)"
                )
            } else {
                logHandler("Export finished — loop/op_*.mp4 on LAN (no root media to archive)")
            }
            logHandler(ExportPaths.describeExportMediaOnDisk())
            logHandler("Logs: http://<phone-ip>:8765/pcld_ios_media/logs/export_latest.txt (or legacy /export_latest.txt; on the phone itself use http://localhost:8765/…)")
            if PhotosSegmentPublisher.isEnabled, !result.lanPreloadOnly {
                logHandler("Photos: syncing finished segments to library…")
                await PhotosSegmentPublisher.publishAllSegmentsFromExports(log: logHandler)
            }
            if result.skippedSegmentCount > 0 {
                let suffix = result.reachedEnd ? "end of file" : "stopped"
                logHandler(
                    "Failsafe: \(result.skippedSegmentCount) minute(s) skipped; " +
                        "\(suffix); partial op_*.mp4 on LAN/USB"
                )
                logWriter.finish(
                    status: result.reachedEnd
                        ? "completed (\(result.skippedSegmentCount) minutes skipped)"
                        : "stopped (\(result.skippedSegmentCount) minutes skipped)"
                )
            } else {
                logWriter.finish(status: result.reachedEnd ? "completed (end of file)" : "stopped")
            }
            return result
        } catch SegmentExporterError.cancelled, is CancellationError {
            if userRequestedPause {
                // Paused, not failed: WebDAV served this file too.
                if !resolvedItem.isExternalHTTPMedia(credentials: credentials) {
                    WanProbeRecentFiles.remember(resolvedItem, account: credentials.email)
                }
                logHandler("Export paused — checkpoint saved; pcld_ios_media/loop/op_*.mp4 and _working.mp4 kept on device")
                logWriter.finish(status: "paused")
                throw SegmentExporterError.paused
            }
            if userRequestedCancel {
                await SegmentCleanup.performStopCleanup(log: logHandler)
                logWriter.finish(status: "cancelled")
                throw SegmentExporterError.cancelled
            }
            if let storageError = currentStorageStop() {
                finishPausedForStorage(storageError, logWriter: logWriter)
                throw storageError
            }
            logHandler(
                "Export interrupted (not Stop) — Wi‑Fi / reader cancelled mid-run; " +
                    "if this was not intentional, enable Keep Alive, stay on Wi‑Fi, then Start export to resume"
            )
            logWriter.finish(status: "interrupted", error: SegmentExporterError.cancelled)
            throw SegmentExporterError.readerInterrupted
        } catch {
            if let storageError = currentStorageStop()
                ?? (ExportDiskSpace.isStorageFull(error) ? ExportDiskSpace.storageError(after: error) : nil) {
                finishPausedForStorage(storageError, logWriter: logWriter)
                throw storageError
            }
            logHandler("Export failed — partial segment files kept for USB/Photos sync")
            logHandler(ExportPaths.describeExportMediaOnDisk())
            logWriter.finish(status: "failed", error: error)
            throw error
        }
    }
}
