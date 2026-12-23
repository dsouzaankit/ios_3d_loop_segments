import XCTest
@testable import LoopSegments

/// Browse search finds unfinished exports without listing a folder.
final class PausedExportSearchTests: XCTestCase {
    private let linkURL = "https://example.pcloud.com/x/clip.mp4"

    private func entry(
        _ name: String, href: String?, age: TimeInterval = 0, paused: Bool = true, unavailable: Bool? = nil
    ) -> ResumeEntry {
        ResumeEntry(
            fileKey: name, displayName: name, href: href, lastSeekMs: 0,
            updatedAt: Date(timeIntervalSince1970: 1_000_000 - age),
            exportInProgress: paused, sourceUnavailable: unavailable
        )
    }

    private func hits(_ query: String, _ entries: [ResumeEntry], linkFolder: String? = "/media/trips") -> [PausedExportSearch.Hit] {
        PausedExportSearch.hits(for: query, in: entries) { _ in linkFolder }
    }

    func testFindsPausedExportsByNameOrFolderNewestFirst() {
        let entries = [
            entry("Old Clip.mp4", href: "/media/Old Clip.mp4", age: 60),
            entry("New clip.mkv", href: "/media/New clip.mkv"),
            entry("Done clip.mp4", href: "/media/Done clip.mp4", paused: false),
            entry("Moved clip.mp4", href: "/media/Moved clip.mp4", unavailable: true),
            entry("No href clip.mp4", href: nil),
        ]
        XCTAssertEqual(hits(" CLIP ", entries).map(\.item.name), ["New clip.mkv", "Old Clip.mp4"])
        XCTAssertEqual(hits("media", entries).count, 2)
        XCTAssertTrue(hits("other", entries).isEmpty)
        XCTAssertTrue(hits("  ", entries).isEmpty)
    }

    func testDirectLinkExportOpensItsLinkAndHidesTheListedCopy() {
        let found = hits("trips", [entry("clip.mp4", href: linkURL)])
        XCTAssertEqual(found.map(\.item.href), [linkURL])
        XCTAssertEqual(found.map(\.listedHref), ["/media/trips/clip.mp4"])
        // The host of the link is not something to search by.
        XCTAssertTrue(hits("pcloud.com", [entry("clip.mp4", href: linkURL)]).isEmpty)

        let listed = WebDAVItem(href: "/media/trips/clip.mp4", name: "clip.mp4", isDirectory: false, contentLength: 5)
        let other = WebDAVItem(href: "/media/clip.mp4", name: "clip.mp4", isDirectory: false, contentLength: 6)
        XCTAssertEqual(PausedExportSearch.merge(found, with: [listed, other]).map(\.href), [linkURL, other.href])
    }

    func testExportFromURLWithoutAKnownFolderIsFoundByName() {
        let found = hits("clip", [entry("clip.mp4", href: linkURL)], linkFolder: nil)
        XCTAssertEqual(found.map(\.item.href), [linkURL])
        XCTAssertNil(found.first?.listedHref)
        XCTAssertTrue(hits("trips", [entry("clip.mp4", href: linkURL)], linkFolder: nil).isEmpty)
    }

    func testMergeShowsAPathExportOnceWithItsSize() {
        let found = hits("clip", [entry("clip.mp4", href: "/media/clip.mp4")])
        let listed = WebDAVItem(href: "/media/clip.mp4", name: "clip.mp4", isDirectory: false, contentLength: 5)
        XCTAssertEqual(PausedExportSearch.merge(found, with: [listed]), [listed])
        XCTAssertEqual(PausedExportSearch.merge(found, with: []).map(\.href), ["/media/clip.mp4"])
        XCTAssertEqual(PausedExportSearch.merge([], with: [listed]), [listed])
    }
}
