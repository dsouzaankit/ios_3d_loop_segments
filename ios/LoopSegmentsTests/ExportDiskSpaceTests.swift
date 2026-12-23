import AVFoundation
import XCTest
@testable import LoopSegments

final class ExportDiskSpaceTests: XCTestCase {
    private let mb: Int64 = 1024 * 1024
    private let gb: Int64 = 1024 * 1024 * 1024

    func testWholeFileRoutesNeedEveryMissingByte() {
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 10 * gb, wholeFile: true),
            10 * gb + ExportDiskSpace.startMarginBytes
        )
    }

    func testPerMinuteExportsNeedOnlyAWorkingSet() {
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 10 * gb, wholeFile: false),
            ExportDiskSpace.perMinuteWorkingSetBytes + ExportDiskSpace.startMarginBytes
        )
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 5 * mb, wholeFile: false),
            5 * mb + ExportDiskSpace.startMarginBytes
        )
    }

    func testMissingBytesLeavesOutWhatIsOnDisk() {
        XCTAssertEqual(ExportDiskSpace.missingBytes(totalLength: 100, filledRanges: []), 100)
        XCTAssertEqual(ExportDiskSpace.missingBytes(totalLength: 100, filledRanges: [0 ... 9, 50 ... 99]), 40)
        XCTAssertEqual(ExportDiskSpace.missingBytes(totalLength: 100, filledRanges: [0 ... 99]), 0)
    }

    func testRunningExportKeepsTheFloorFree() {
        let floor = ExportDiskSpace.runningFloorBytes
        XCTAssertTrue(ExportDiskSpace.canWrite(2 * mb, freeBytes: floor + 2 * mb))
        XCTAssertFalse(ExportDiskSpace.canWrite(2 * mb, freeBytes: floor + 2 * mb - 1))
    }

    func testStorageFullIsRecognisedThroughWrappers() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let av = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.diskFull.rawValue)
        let wrapped = NSError(domain: AVFoundationErrorDomain, code: -11800, userInfo: [NSUnderlyingErrorKey: posix])
        for error in [posix, cocoa, av, wrapped] {
            XCTAssertTrue(ExportDiskSpace.isStorageFull(error), "\(error)")
            let writer = SegmentExporterError.writerFailed(error)
            XCTAssertTrue(ExportDiskSpace.isStorageFull(writer), "\(error)")
            XCTAssertFalse(SegmentExporter.shouldSkipMinuteAndContinue(after: writer), "\(error)")
            XCTAssertFalse(SegmentExporter.shouldStreamFallback(after: writer), "\(error)")
            XCTAssertFalse(SegmentExporter.shouldTryExportSessionAfterHTTPSManualFailure(writer), "\(error)")
        }
        XCTAssertFalse(ExportDiskSpace.isStorageFull(SegmentExporterError.writerBackpressure))
        XCTAssertFalse(ExportDiskSpace.isStorageFull(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    }

    func testStorageErrorAfterAnotherError() {
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertNil(ExportDiskSpace.storageError(after: timeout, freeBytes: 5 * gb))
        XCTAssertNil(ExportDiskSpace.storageError(after: timeout, freeBytes: nil))
        XCTAssertNotNil(ExportDiskSpace.storageError(after: timeout, freeBytes: 50 * mb))

        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        guard case .insufficientDiskSpace(let needed, let available)? =
            ExportDiskSpace.storageError(after: full, freeBytes: 2 * gb) else {
            return XCTFail("expected a storage error")
        }
        XCTAssertEqual(available, 2 * gb)
        XCTAssertGreaterThan(needed, available)
    }

    func testPopUpNamesTheExportAndTheSpace() {
        let error = SegmentExporterError.insufficientDiskSpace(needed: 1084 * mb, available: 90 * mb)
        let text = StorageFullAlert.message(itemName: "Clip.mp4", error: error, candidate: nil)
        XCTAssertTrue(text.contains("Clip.mp4"))
        XCTAssertTrue(text.contains("1084 MB"))
        XCTAssertTrue(text.contains("90 MB"))
    }

    private func export(_ kind: ReclaimableExport.Kind, daysAgo: Double, bytes: Int64) -> ReclaimableExport {
        ReclaimableExport(kind: kind, name: "Old.mp4", date: Date(timeIntervalSinceNow: -daysAgo * 86_400), bytes: bytes)
    }

    func testPopUpDescribesWhatItWouldDelete() {
        let error = SegmentExporterError.insufficientDiskSpace(needed: 3 * gb, available: 1 * gb)
        let archived = StorageFullAlert.message(
            itemName: "Clip.mp4", error: error,
            candidate: export(.archived(stampSuffix: "_x"), daysAgo: 3, bytes: 2 * gb)
        )
        XCTAssertTrue(archived.contains("Old.mp4"))
        XCTAssertTrue(archived.contains("2.0 GB"))
        XCTAssertFalse(archived.contains("Paused list"))
        XCTAssertFalse(archived.contains("may not free enough"))

        let partial = StorageFullAlert.message(
            itemName: "Clip.mp4", error: error,
            candidate: export(.partial(fileKey: "a"), daysAgo: 3, bytes: 500 * mb)
        )
        XCTAssertTrue(partial.contains("Paused list"))
        XCTAssertTrue(partial.contains("may not free enough"))
    }

    func testOldestReclaimableSkipsTheStoppedExportAndEmptyOnes() {
        let own = export(.partial(fileKey: "own"), daysAgo: 9, bytes: gb)
        let empty = export(.partial(fileKey: "empty"), daysAgo: 8, bytes: 0)
        let partial = export(.partial(fileKey: "other"), daysAgo: 5, bytes: gb)
        let archived = export(.archived(stampSuffix: "_x"), daysAgo: 2, bytes: gb)
        let all = [archived, own, partial, empty]
        XCTAssertEqual(ReclaimableExport.oldest(in: all, excludingFileKeys: ["own"]), partial)
        XCTAssertEqual(ReclaimableExport.oldest(in: all, excludingFileKeys: ["own", "other"]), archived)
        XCTAssertNil(ReclaimableExport.oldest(in: [own], excludingFileKeys: ["own"]))
    }

    func testArchiveNameWithoutItsStamp() {
        XCTAssertEqual(
            ExportMediaArchive.unstampedFileName("MyMovie_3D_4K_2026-05-22_14-30-52.mp4"),
            "MyMovie_3D_4K.mp4"
        )
        XCTAssertEqual(ExportMediaArchive.unstampedFileName("MyMovie.mp4"), "MyMovie.mp4")
    }
}
