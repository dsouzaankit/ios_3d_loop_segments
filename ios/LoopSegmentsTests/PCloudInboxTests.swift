import XCTest
@testable import LoopSegments

/// Export requests the PC companion leaves in pCloud, and their direct links.
final class PCloudInboxTests: XCTestCase {
    private func link(expiresAt: Double? = nil, wanIP: String? = "203.0.113.5") -> ExportLink {
        ExportLink(
            id: "a", url: "https://example.pcloud.com/x/a.mp4", expiresAt: expiresAt,
            wanIP: wanIP, folderPath: "/f/", displayName: "a.mp4"
        )
    }

    func testPathExportStartsAtTheLinkExportsCheckpoint() {
        func entry(_ checkpointMs: Int64?, durationMs: Int64? = 600_000, inProgress: Bool = true) -> ResumeEntry {
            ResumeEntry(
                fileKey: "k", displayName: "a.mp4", href: "https://example.pcloud.com/x/a.mp4",
                lastSeekMs: 0, sourceDurationMs: durationMs, updatedAt: Date(),
                exportInProgress: inProgress, checkpointMediaMs: checkpointMs
            )
        }
        XCTAssertEqual(ExportLinkStore.pathStartMs(after: entry(180_000)), 180_000)
        XCTAssertEqual(ExportLinkStore.pathStartMs(after: entry(180_000, durationMs: nil)), 180_000)
        XCTAssertNil(ExportLinkStore.pathStartMs(after: entry(nil)))
        // At the end of the file a seek would be rejected; a finished export has no checkpoint to keep.
        XCTAssertNil(ExportLinkStore.pathStartMs(after: entry(600_000)))
        XCTAssertNil(ExportLinkStore.pathStartMs(after: entry(180_000, inProgress: false)))
    }

    func testLinkIsTriedOnlyFromTheIPItWasSignedFor() {
        XCTAssertEqual(link().verdict(currentIP: "203.0.113.5"), .tryIt)
        XCTAssertEqual(link(wanIP: "2001:DB8::1").verdict(currentIP: " 2001:db8::1\n"), .tryIt)
        XCTAssertEqual(link().verdict(currentIP: "203.0.113.6"), .ipDiffers)
        XCTAssertEqual(link().verdict(currentIP: nil), .ipUnknown)
        XCTAssertEqual(link(wanIP: nil).verdict(currentIP: "203.0.113.5"), .ipUnknown)
    }

    func testExpiredLinkIsNotTried() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(link(expiresAt: 1_000_030).verdict(currentIP: "203.0.113.5", now: now), .expired)
        XCTAssertEqual(link(expiresAt: 1_003_600).verdict(currentIP: "203.0.113.5", now: now), .tryIt)
    }

    func testOnlyAnUnreachablePCloudIsAnOutage() {
        XCTAssertEqual(PCloudInbox.classify(URLError(.timedOut)), .outage)
        XCTAssertEqual(PCloudInbox.classify(WebDAVError.httpStatus(503)), .outage)
        XCTAssertEqual(PCloudInbox.classify(WebDAVError.httpStatus(401)), .login)
        XCTAssertEqual(PCloudInbox.classify(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(PCloudInbox.classify(WebDAVError.httpStatus(404)), .failed)
    }

    func testNewestRequestIsAlwaysTakenAndOlderOnesOnlyWhileTheyFit() {
        XCTAssertEqual(PCloudInbox.accepted(createdAt: [1, 2, 3], counts: [5, 5, 5], queued: 0, maxItems: 50), [0, 1, 2])
        XCTAssertEqual(PCloudInbox.accepted(createdAt: [1, 2, 3], counts: [1, 30, 30], queued: 0, maxItems: 50), [2])
        XCTAssertEqual(PCloudInbox.accepted(createdAt: [1, 2], counts: [1, 5], queued: 50, maxItems: 50), [1])
    }

    func testPreemptedExportGoesBehindTheNewRequest() {
        func item(_ name: String, _ batch: String?) -> PendingExportItem {
            PendingExportItem(id: name, folderPath: nil, displayName: name, batchId: batch)
        }
        let queue = [item("n2", "new"), item("n3", "new"), item("old", "before")]
        XCTAssertEqual(PendingExportQueue.insertIndex(in: queue, behindBatch: "new"), 2)
        XCTAssertEqual(PendingExportQueue.insertIndex(in: queue, behindBatch: "gone"), 0)
        XCTAssertEqual(PendingExportQueue.insertIndex(in: queue, behindBatch: nil), 0)
        XCTAssertEqual(PendingExportQueue.insertIndex(in: [item("n2", "new")], behindBatch: "new"), 1)
    }

    func testInboxNamesCannotLeaveTheFolder() {
        XCTAssertTrue(PCloudInbox.isSafeFileName("20261222-101500-1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed.json"))
        for bad in ["../a.json", "a/b.json", ".json", "a.json.tmp", "a.txt", "a b.json"] {
            XCTAssertFalse(PCloudInbox.isSafeFileName(bad), bad)
        }
        XCTAssertTrue(PCloudInbox.isSafeFolder(PCloudInbox.defaultFolderPath))
        XCTAssertFalse(PCloudInbox.isSafeFolder("/a/../b/"))
        XCTAssertFalse(PCloudInbox.isSafeFolder("/"))
    }

    func testCompanionFileDecodes() throws {
        let json = """
        {"version":1,"inbox":true,"id":"b1","createdAt":1766400000.5,"items":[
          {"id":"i1","displayName":"a.mp4","folderPath":"/f/","url":"https://x/a","urlExpiresAt":1766420000,"urlWanIP":"203.0.113.5"},
          {"id":"i2","displayName":"b.mp4","folderPath":null}]}
        """
        let batch = try JSONDecoder().decode(PCloudInboxBatch.self, from: Data(json.utf8))
        XCTAssertEqual(batch.items.map(\.id), ["i1", "i2"])
        XCTAssertNil(batch.items[1].url)
    }

    /// Queue files saved by older builds have no `batchId`.
    func testOldQueueFileStillDecodes() throws {
        let json = #"[{"id":"1","displayName":"a.mp4","folderPath":"/f/"}]"#
        XCTAssertNil(try JSONDecoder().decode([PendingExportItem].self, from: Data(json.utf8))[0].batchId)
    }
}
