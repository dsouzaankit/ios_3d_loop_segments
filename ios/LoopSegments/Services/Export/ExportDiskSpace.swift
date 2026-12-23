import AVFoundation
import Foundation

/// Free-storage rules for exports: what a start or resume needs, the floor kept while writing, and
/// which errors mean the iPhone is full. (Rules are unit-tested in ExportDiskSpaceTests.)
enum ExportDiskSpace {
    /// Per-minute exports fetch as they go, so their start check is capped at this many bytes.
    static let perMinuteWorkingSetBytes: Int64 = 700 * 1024 * 1024
    /// Last resort between two checks of the free-space target: no write may leave less than this.
    static let runningFloorBytes: Int64 = 128 * 1024 * 1024

    // MARK: Rules

    /// The free-space target plus what the export is about to download.
    static func bytesNeededToStart(
        missingBytes: Int64,
        wholeFile: Bool,
        targetBytes: Int64 = ExportStorageSettings.targetFreeBytes
    ) -> Int64 {
        let missing = max(0, missingBytes)
        return (wholeFile ? missing : min(missing, perMinuteWorkingSetBytes)) + targetBytes
    }

    static func missingBytes(totalLength: Int64, filledRanges: [ClosedRange<Int64>]) -> Int64 {
        let onDisk = filledRanges.reduce(Int64(0)) { $0 + $1.upperBound - $1.lowerBound + 1 }
        return max(0, totalLength - onDisk)
    }

    static func canWrite(_ count: Int64, freeBytes: Int64) -> Bool {
        freeBytes - count >= runningFloorBytes
    }

    /// True when `error`, or an error it wraps, says storage is full.
    static func isStorageFull(_ error: Error) -> Bool {
        if let exportError = error as? SegmentExporterError {
            switch exportError {
            case .insufficientDiskSpace:
                return true
            case .readerFailed(let underlying), .writerFailed(let underlying):
                return isStorageFull(underlying)
            default:
                return false
            }
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return true }
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return true }
        if ns.domain == AVFoundationErrorDomain, ns.code == AVError.Code.diskFull.rawValue { return true }
        guard let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isStorageFull(underlying)
    }

    /// The storage error to stop with after `error`, or nil when storage is not the cause. Free space
    /// under the floor counts too: some export errors keep only the text of what went wrong.
    static func storageError(after error: Error, freeBytes: Int64?) -> SegmentExporterError? {
        if let exportError = error as? SegmentExporterError, case .insufficientDiskSpace = exportError {
            return exportError
        }
        let belowFloor = freeBytes.map { $0 < runningFloorBytes } ?? false
        guard isStorageFull(error) || belowFloor else { return nil }
        let free = max(0, freeBytes ?? 0)
        let needed = max(ExportStorageSettings.targetFreeBytes, free + perMinuteWorkingSetBytes)
        return .insufficientDiskSpace(needed: needed, available: free)
    }

    // MARK: Checks against the phone's storage

    static func freeBytes() -> Int64? {
        let path = ExportPaths.exportDiskSpaceCheckDirectory.path
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let free = attrs[.systemFreeSize] as? NSNumber else {
            return nil
        }
        return free.int64Value
    }

    static func sizeText(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    static func storageError(after error: Error) -> SegmentExporterError? {
        storageError(after: error, freeBytes: freeBytes())
    }

    /// Before a start or resume. `wholeFile`: this route downloads everything that is missing.
    static func requireToStart(missingBytes: Int64, wholeFile: Bool) throws {
        try requireFree(bytesNeededToStart(missingBytes: missingBytes, wholeFile: wholeFile))
    }

    /// At start and resume, then every `targetCheckSeconds` while an export runs.
    static func requireTarget() throws {
        try requireFree(ExportStorageSettings.targetFreeBytes)
    }

    static let targetCheckSeconds: TimeInterval = 5

    /// Clears the oldest exports first when that is allowed.
    private static func requireFree(_ needed: Int64) throws {
        guard let free = freeBytes(), free < needed else { return }
        if ExportStorageSettings.isAutoClearEnabled, ExportAutoClear.makeRoom(neededBytes: needed) { return }
        throw SegmentExporterError.insufficientDiskSpace(needed: needed, available: max(0, freeBytes() ?? free))
    }

    /// Before each write of a running export. The error states what a resume will need.
    static func requireToWrite(
        _ count: Int,
        wholeFile: Bool,
        missingBytes: @autoclosure () -> Int64
    ) throws {
        guard let free = freeBytes(), !canWrite(Int64(count), freeBytes: free) else { return }
        throw SegmentExporterError.insufficientDiskSpace(
            needed: bytesNeededToStart(missingBytes: missingBytes(), wholeFile: wholeFile),
            available: max(0, free)
        )
    }
}
