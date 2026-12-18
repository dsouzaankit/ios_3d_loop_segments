import XCTest
@testable import LoopSegments

/// An outage must not be mistaken for a missing file (which marks the export as unavailable).
final class PCloudOutageTests: XCTestCase {
    func testNetworkErrorsAndServerErrorsAreOutages() {
        XCTAssertTrue(WebDAVMediaSession.isPCloudUnreachable(URLError(.timedOut)))
        XCTAssertTrue(WebDAVMediaSession.isPCloudUnreachable(URLError(.secureConnectionFailed)))
        XCTAssertTrue(WebDAVMediaSession.isPCloudUnreachable(WebDAVError.httpStatus(503)))
    }

    func testMissingFileLoginAndCancelAreNotOutages() {
        XCTAssertFalse(WebDAVMediaSession.isPCloudUnreachable(WebDAVError.httpStatus(404)))
        XCTAssertFalse(WebDAVMediaSession.isPCloudUnreachable(WebDAVError.httpStatus(401)))
        XCTAssertFalse(WebDAVMediaSession.isPCloudUnreachable(URLError(.cancelled)))
    }
}
