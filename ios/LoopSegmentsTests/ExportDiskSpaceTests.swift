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
}
