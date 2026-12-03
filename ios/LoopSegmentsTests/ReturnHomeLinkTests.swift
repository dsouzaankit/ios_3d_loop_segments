import XCTest
@testable import LoopSegments

/// Hotspot shortcuts opened with "thenHome" call back loopsegments://home when they end.
final class ReturnHomeLinkTests: XCTestCase {
    func testCallbackLinkWrapsTheShortcut() throws {
        let plain = try XCTUnwrap(URL(string: "shortcuts://run-shortcut?name=Hotspot%20Off"))
        let link = try XCTUnwrap(ReturnHomeLink.callbackLink(for: plain))
        XCTAssertEqual(
            link.absoluteString,
            "shortcuts://x-callback-url/run-shortcut?name=Hotspot%20Off"
                + "&x-success=loopsegments%3A%2F%2Fhome&x-cancel=loopsegments%3A%2F%2Fhome&x-error=loopsegments%3A%2F%2Fhome"
        )
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "name" })?.value, "Hotspot Off")
        XCTAssertEqual(items.first(where: { $0.name == "x-success" })?.value, "loopsegments://home")
    }

    func testNoNameNoCallbackLink() throws {
        XCTAssertNil(ReturnHomeLink.callbackLink(for: try XCTUnwrap(URL(string: "shortcuts://run-shortcut"))))
    }

    func testReturnHomeURL() throws {
        XCTAssertTrue(ReturnHomeLink.isReturnHome(try XCTUnwrap(URL(string: "loopsegments://home"))))
        XCTAssertTrue(ReturnHomeLink.isReturnHome(try XCTUnwrap(URL(string: "LoopSegments://HOME"))))
        XCTAssertFalse(ReturnHomeLink.isReturnHome(try XCTUnwrap(URL(string: "loopsegments://export/x.mp4"))))
        XCTAssertFalse(ReturnHomeLink.isReturnHome(try XCTUnwrap(URL(string: "shortcuts://home"))))
    }
}
