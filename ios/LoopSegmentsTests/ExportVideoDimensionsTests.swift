import AVFoundation
import CoreMedia
import XCTest
@testable import LoopSegments

/// The `_3D_<n>K` part of archive names, read from small video files.
final class ExportVideoDimensionsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// A movie file with one frame of this size. The frame is 16 zero bytes marked as JPEG and is never decoded:
    /// the simulator cannot encode video ("Cannot Encode"), and only the track's size matters here.
    private func makeVideo(_ name: String, width: Int32, height: Int32, transform: CGAffineTransform = .identity) async throws -> URL {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: kCMVideoCodecType_JPEG, width: width, height: height,
            extensions: nil, formatDescriptionOut: &format
        )
        var size = 16
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: try XCTUnwrap(block), offsetIntoDestination: 0, dataLength: size)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero, decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        )

        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        input.transform = transform
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        guard writer.startWriting() else { throw try XCTUnwrap(writer.error) }
        writer.startSession(atSourceTime: .zero)
        guard input.append(try XCTUnwrap(sample)) else { throw try XCTUnwrap(writer.error) }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    func testLabelFromFile() async throws {
        let uhd = try await makeVideo("uhd.mov", width: 3840, height: 2160)
        let hd = try await makeVideo("hd.mov", width: 1920, height: 1080)
        let uhdLabel = await ExportVideoDimensions.probeNKLabelForRetention(from: [uhd])
        let hdLabel = await ExportVideoDimensions.probeNKLabelForRetention(from: [hd])
        XCTAssertEqual(uhdLabel, "4K")
        XCTAssertNil(hdLabel, "below 3K")
    }

    /// 2880x1440 is 3K either way up; the size has to come through the rotation, not as 0 or negative.
    func testRotatedVideo() async throws {
        let rotated = try await makeVideo("rotated.mov", width: 2880, height: 1440, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let label = await ExportVideoDimensions.probeNKLabelForRetention(from: [rotated])
        XCTAssertEqual(label, "3K")
    }

    /// Stop archives from the cancelled export task; the archive name must keep its tier.
    func testLabelInCancelledTask() async throws {
        let uhd = try await makeVideo("uhd.mov", width: 3840, height: 2160)
        let task = Task { () -> String? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await ExportVideoDimensions.probeNKLabelForRetention(from: [uhd])
        }
        let label = await task.value
        XCTAssertEqual(label, "4K")
    }

    func testUnreadableAndMissingFilesAreSkipped() async throws {
        let broken = folder.appendingPathComponent("_working.mp4")
        try Data("not a video".utf8).write(to: broken)
        let missing = folder.appendingPathComponent("missing.mp4")
        let uhd = try await makeVideo("uhd.mov", width: 3840, height: 2160)
        let label = await ExportVideoDimensions.probeNKLabelForRetention(from: [missing, broken, uhd])
        let none = await ExportVideoDimensions.probeNKLabelForRetention(from: [missing, broken])
        XCTAssertEqual(label, "4K")
        XCTAssertNil(none)
    }
}
