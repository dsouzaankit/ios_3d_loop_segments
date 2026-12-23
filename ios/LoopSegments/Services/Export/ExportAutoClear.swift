import Foundation

/// Deletes the oldest kept exports when free space is under the target (Export → Storage, on by default).
/// Called from the export's own threads; every deletion is written to the export log.
enum ExportAutoClear {
    private static let stateLock = NSLock()
    private static var protectedFileKey: String?
    /// One clean-up at a time: the monitor and a download can both ask for room.
    private static let workLock = NSLock()

    /// The running export: its partial media is never deleted.
    static func protect(fileKey: String?) {
        stateLock.lock()
        protectedFileKey = fileKey
        stateLock.unlock()
    }

    private static func currentProtectedFileKey() -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return protectedFileKey
    }

    /// The oldest exports that together bring free space to `needed`; empty when all of them would not be
    /// enough, so nothing is deleted for an export that has to pause anyway.
    static func plan(_ exports: [ReclaimableExport], freeBytes: Int64, neededBytes: Int64) -> [ReclaimableExport] {
        var free = freeBytes
        var chosen: [ReclaimableExport] = []
        for export in exports.sorted(by: { $0.date < $1.date }) where export.bytes > 0 {
            if free >= neededBytes { break }
            chosen.append(export)
            free += export.bytes
        }
        return free >= neededBytes ? chosen : []
    }

    /// True when at least `neededBytes` are free afterwards.
    static func makeRoom(neededBytes: Int64) -> Bool {
        workLock.lock()
        defer { workLock.unlock() }
        guard let free = ExportDiskSpace.freeBytes() else { return false }
        // Another thread made room while this one waited.
        if free >= neededBytes { return true }
        let log = ExportRuntimeLog.mirror
        let size = ExportDiskSpace.sizeText

        let keepKey = currentProtectedFileKey()
        let candidates = ReclaimableExport.allOnDisk().filter { export in
            if case .partial(let fileKey) = export.kind, fileKey == keepKey { return false }
            return !export.files.contains { LANFileUse.isInUse($0) }
        }
        let chosen = plan(candidates, freeBytes: free, neededBytes: neededBytes)
        guard !chosen.isEmpty else {
            let total = candidates.reduce(Int64(0)) { $0 + $1.bytes }
            log(
                "Storage: \(size(free)) free, \(size(neededBytes)) needed — old exports hold only \(size(total)), "
                    + "so nothing was deleted"
            )
            return false
        }
        log("Storage: \(size(free)) free, \(size(neededBytes)) needed — clearing the oldest exports")
        for export in chosen {
            // Paused or stopped meanwhile.
            guard !Task.isCancelled else { return false }
            let before = ExportDiskSpace.freeBytes() ?? 0
            guard export.deleteMedia(log: { log("Storage: \($0)") }) else {
                log("Storage: could not delete \(export.summary)")
                return false
            }
            // Free space can take a moment to update. Never delete the next one on an old reading.
            var after = ExportDiskSpace.freeBytes() ?? 0
            for _ in 0 ..< 100 where after < neededBytes && after - before < export.bytes / 2 {
                Thread.sleep(forTimeInterval: 0.1)
                after = ExportDiskSpace.freeBytes() ?? 0
            }
            log("Storage: deleted oldest export \(export.summary); \(size(after)) free now")
            if after >= neededBytes { return true }
            guard after - before >= export.bytes / 2 else {
                log("Storage: that did not free the expected space — not deleting more")
                return false
            }
        }
        return (ExportDiskSpace.freeBytes() ?? 0) >= neededBytes
    }
}

/// Files the LAN server is sending or sent a short while ago: someone may be watching them.
enum LANFileUse {
    static let recentSeconds: TimeInterval = 10 * 60

    private static let lock = NSLock()
    private static var active: [String: Int] = [:]
    private static var lastUsed: [String: Date] = [:]

    /// `/var` and `/private/var` name the same folder.
    private static func pathKey(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    static func begin(_ url: URL) {
        let key = pathKey(url)
        lock.lock()
        defer { lock.unlock() }
        active[key, default: 0] += 1
        lastUsed[key] = Date()
    }

    static func end(_ url: URL) {
        let key = pathKey(url)
        lock.lock()
        defer { lock.unlock() }
        let count = (active[key] ?? 1) - 1
        active[key] = count > 0 ? count : nil
        lastUsed[key] = Date()
    }

    static func isInUse(_ url: URL) -> Bool { isInUse(url, now: Date()) }

    static func isInUse(_ url: URL, now: Date) -> Bool {
        let key = pathKey(url)
        lock.lock()
        defer { lock.unlock() }
        if active[key] != nil { return true }
        guard let used = lastUsed[key] else { return false }
        return now.timeIntervalSince(used) < recentSeconds
    }
}
