import AVFoundation
import XCTest
@testable import LoopSegments

/// The `_3D_<n>K` part of archive names, read from real (one-frame) video files.
final class ExportVideoDimensionsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func makeVideo(_ name: String, width: Int, height: Int, transform: CGAffineTransform = .identity) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        XCTAssertTrue(adaptor.append(try XCTUnwrap(buffer), withPresentationTime: .zero))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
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
