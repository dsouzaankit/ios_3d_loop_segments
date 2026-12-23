import XCTest
@testable import LoopSegments

final class DirectFileHrefTests: XCTestCase {
    private let base = URL(string: "https://webdav.pcloud.com/")!

    /// Same href as a listing = same `fileKey`, so resume data and Paused rows still match.
    func testMatchesTheHrefAListingGives() {
        let cases: [(folder: String, name: String, listed: String)] = [
            ("/media/clips/", "a_01.mp4", "/media/clips/a_01.mp4"),
            ("/media/50-58 mbps", "My clip (2) & more.mp4", "/media/50-58%20mbps/My%20clip%20(2)%20%26%20more.mp4"),
            ("/media/été/", "Zoë #1+2.mp4", "/media/%C3%A9t%C3%A9/Zo%C3%AB%20%231%2B2.mp4"),
            ("/", "root.mp4", "/root.mp4"),
        ]
        for (folder, name, listed) in cases {
            let listingURL = WebDAVURLBuilder.fileURL(href: folder, baseURL: base)
            let fromListing = WebDAVURLBuilder.resolveHref(listed, relativeTo: listingURL)
            let direct = WebDAVURLBuilder.fileHref(name: name, inFolder: folder)
            XCTAssertEqual(direct, fromListing)
            XCTAssertEqual(direct.map { Data($0.utf8) }, Data(fromListing.utf8))
        }
    }

    func testAmbiguousNamesUseTheListing() {
        XCTAssertNil(WebDAVURLBuilder.fileHref(name: "100% real.mp4", inFolder: "/media/"))
        XCTAssertNil(WebDAVURLBuilder.fileHref(name: "why?.mp4", inFolder: "/media/"))
        XCTAssertNil(WebDAVURLBuilder.fileHref(name: "a.mp4", inFolder: "/50%20mbps/"))
        XCTAssertNil(WebDAVURLBuilder.fileHref(name: "../a.mp4", inFolder: "/media/"))
        XCTAssertNil(WebDAVURLBuilder.fileHref(name: "", inFolder: "/media/"))
    }

    func testFolderStackReachesTheRoot() {
        XCTAssertEqual(WebDAVURLBuilder.folderStack(forListingPath: "/a/b c/"), ["/", "/a/", "/a/b c/"])
        XCTAssertEqual(WebDAVURLBuilder.folderStack(forListingPath: "/"), ["/"])
    }

    func testSubfoldersOnTheWayToKnownFolders() {
        let seen = ["/m/vr/50-58 mbps/", "/m/vr/", "/m/2D/", "/other/x/"]
        XCTAssertEqual(WebDAVURLBuilder.subfolders(of: "/", onTheWayTo: seen), ["/m/", "/other/"])
        XCTAssertEqual(WebDAVURLBuilder.subfolders(of: "/m/", onTheWayTo: seen), ["/m/2D/", "/m/vr/"])
        XCTAssertEqual(WebDAVURLBuilder.subfolders(of: "/m/vr/50-58 mbps/", onTheWayTo: seen), [])
    }
}
