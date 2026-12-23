import AVFoundation
import XCTest
@testable import LoopSegments

final class ExportDiskSpaceTests: XCTestCase {
    private let mb: Int64 = 1024 * 1024
    private let gb: Int64 = 1024 * 1024 * 1024

    func testWholeFileRoutesNeedEveryMissingByte() {
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 10 * gb, wholeFile: true, targetBytes: 5 * gb),
            15 * gb
        )
    }

    func testPerMinuteExportsNeedOnlyAWorkingSet() {
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 10 * gb, wholeFile: false, targetBytes: 5 * gb),
            ExportDiskSpace.perMinuteWorkingSetBytes + 5 * gb
        )
        XCTAssertEqual(
            ExportDiskSpace.bytesNeededToStart(missingBytes: 5 * mb, wholeFile: false, targetBytes: gb),
            5 * mb + gb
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

    // MARK: Free-space target

    func testStorageSettingsDefaultsAndMinimum() {
        let defaults = UserDefaults.standard
        let keys = [ExportStorageSettings.targetFreeGBKey, ExportStorageSettings.autoClearKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        keys.forEach { defaults.removeObject(forKey: $0) }

        XCTAssertEqual(ExportStorageSettings.targetFreeGB, 5)
        XCTAssertTrue(ExportStorageSettings.isAutoClearEnabled)
        ExportStorageSettings.targetFreeGB = 0
        XCTAssertEqual(ExportStorageSettings.targetFreeGB, 1)
        ExportStorageSettings.targetFreeGB = 12
        XCTAssertEqual(ExportStorageSettings.targetFreeBytes, 12 * gb)
        ExportStorageSettings.isAutoClearEnabled = false
        XCTAssertFalse(ExportStorageSettings.isAutoClearEnabled)
    }

    func testAutoClearTakesOnlyTheOldestItNeeds() {
        func export(_ name: String, day: Double, bytes: Int64) -> ReclaimableExport {
            ReclaimableExport(
                kind: .archived(stampSuffix: name), name: name,
                date: Date(timeIntervalSince1970: day * 86_400), bytes: bytes
            )
        }
        let exports = [
            export("new", day: 3, bytes: 4 * gb), export("old", day: 1, bytes: gb),
            export("middle", day: 2, bytes: 2 * gb), export("empty", day: 0, bytes: 0),
        ]
        func names(free: Int64, needed: Int64) -> [String] {
            ExportAutoClear.plan(exports, freeBytes: free, neededBytes: needed).map(\.name)
        }
        XCTAssertEqual(names(free: 5 * gb, needed: 5 * gb), [])
        XCTAssertEqual(names(free: 4 * gb, needed: 5 * gb), ["old"])
        XCTAssertEqual(names(free: 3 * gb, needed: 5 * gb), ["old", "middle"])
        XCTAssertEqual(names(free: 0, needed: 8 * gb), [], "not enough in total: delete nothing")
    }

    func testFilesPlayedOverLANCountAsInUse() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        XCTAssertFalse(LANFileUse.isInUse(url))
        LANFileUse.begin(url)
        XCTAssertTrue(LANFileUse.isInUse(url, now: .distantFuture))
        LANFileUse.end(url)
        XCTAssertTrue(LANFileUse.isInUse(url))
        XCTAssertFalse(LANFileUse.isInUse(url, now: Date().addingTimeInterval(LANFileUse.recentSeconds + 1)))
    }

    func testLowStorageMessageSaysHowToAvoidIt() {
        let error = SegmentExporterError.insufficientDiskSpace(needed: 5 * gb, available: 3 * gb)
        let off = LowStorageNotice.message(itemName: "A.mp4", error: error, targetGB: 5, autoClear: false)
        XCTAssertTrue(off.contains("A.mp4") && off.contains("3.0 GB") && off.contains("5.0 GB"))
        XCTAssertTrue(off.contains("turn on “Clear oldest exports automatically”"))
        let on = LowStorageNotice.message(itemName: "A.mp4", error: error, targetGB: 5, autoClear: true)
        XCTAssertFalse(on.contains("turn on"))
    }
}
