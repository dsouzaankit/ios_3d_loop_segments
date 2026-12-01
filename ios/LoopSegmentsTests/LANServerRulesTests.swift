import XCTest
@testable import LoopSegments

/// Request parsing and auth rules of the LAN server. A quiet mistake here exposes files or
/// blocks clients, so these pin the current behaviour, including its known gaps.
final class LANServerRulesTests: XCTestCase {
    private func headers(_ lines: String...) -> String {
        (["GET / HTTP/1.1"] + lines).joined(separator: "\r\n") + "\r\n"
    }

    private func basic(_ user: String, _ password: String) -> String {
        "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    // MARK: Range

    func testRangeWithStartAndEnd() {
        let r = ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=0-99"), fileSize: 1000)
        XCTAssertEqual(r?.start, 0)
        XCTAssertEqual(r?.end, 99)
    }

    func testRangeOpenEndedRunsToLastByte() {
        let r = ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=500-"), fileSize: 1000)
        XCTAssertEqual(r?.start, 500)
        XCTAssertEqual(r?.end, 999)
    }

    func testRangeSuffixAndOversizedSuffix() {
        let last = ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=-100"), fileSize: 1000)
        XCTAssertEqual(last?.start, 900)
        XCTAssertEqual(last?.end, 999)
        let all = ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=-5000"), fileSize: 1000)
        XCTAssertEqual(all?.start, 0)
        XCTAssertEqual(all?.end, 999)
    }

    func testRangeEndIsClampedToFileSize() {
        let r = ExportLANServer.parseByteRange(requestHeaders: headers("range: bytes=900-5000"), fileSize: 1000)
        XCTAssertEqual(r?.start, 900)
        XCTAssertEqual(r?.end, 999)
    }

    func testRangeUsesOnlyTheFirstOfSeveral() {
        let r = ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=0-1, 5-6"), fileSize: 1000)
        XCTAssertEqual(r?.start, 0)
        XCTAssertEqual(r?.end, 1)
    }

    func testRangeRejectsInvalidInput() {
        let cases = ["Range: bytes=999-0", "Range: items=0-1", "Range: bytes=abc-", "Range: bytes=-0", "Range: bytes="]
        for line in cases {
            XCTAssertNil(ExportLANServer.parseByteRange(requestHeaders: headers(line), fileSize: 1000), line)
        }
        XCTAssertNil(ExportLANServer.parseByteRange(requestHeaders: headers(), fileSize: 1000), "no Range header")
        XCTAssertNil(ExportLANServer.parseByteRange(requestHeaders: headers("Range: bytes=0-1"), fileSize: 0), "empty file")
    }

    // MARK: Path and query

    func testSplitPathAndQuery() {
        let r = ExportLANServer.splitPathAndQuery("xr?mode=working&x=1")
        XCTAssertEqual(r.path, "xr")
        XCTAssertEqual(r.query, ["mode": "working", "x": "1"])
        XCTAssertEqual(ExportLANServer.splitPathAndQuery("status.json").query, [:])
    }

    func testQueryValuesArePercentDecodedAndKeepLaterEquals() {
        XCTAssertEqual(ExportLANServer.splitPathAndQuery("p?name=a%20b").query["name"], "a b")
        XCTAssertEqual(ExportLANServer.splitPathAndQuery("p?k=a=b").query["k"], "a=b")
        XCTAssertEqual(ExportLANServer.splitPathAndQuery("p?flag&k=v").query, ["k": "v"], "a key with no = is dropped")
    }

    func testNormalizedGETPathDropsSlashAndQuery() {
        XCTAssertEqual(ExportLANServer.normalizedGETPath("/xr?mode=archive"), "xr")
        XCTAssertEqual(ExportLANServer.normalizedGETPath("/"), "")
    }

    // MARK: Headers and Basic auth

    func testHeaderValueIsCaseInsensitiveAndTrimmed() {
        let h = headers("authorization:   Basic abc  ", "Host: phone")
        XCTAssertEqual(ExportLANServer.headerValue(named: "Authorization", in: h), "Basic abc")
        XCTAssertNil(ExportLANServer.headerValue(named: "Range", in: h))
    }

    func testParseBasicAuthorization() {
        let parsed = ExportLANServer.parseBasicAuthorization(basic("admin", "pa:ss"))
        XCTAssertEqual(parsed?.user, "admin")
        XCTAssertEqual(parsed?.password, "pa:ss", "only the first colon splits user from password")
        let noColon = ExportLANServer.parseBasicAuthorization("basic " + Data("solo".utf8).base64EncodedString())
        XCTAssertEqual(noColon?.user, "solo")
        XCTAssertEqual(noColon?.password, "")
        XCTAssertNil(ExportLANServer.parseBasicAuthorization("Bearer abc"))
        XCTAssertNil(ExportLANServer.parseBasicAuthorization("Basic !!!not-base64"))
    }

    func testAuthorizationCheck() {
        let user = ExportLANServer.lanWebDAVUsername
        let pass = ExportLANServer.lanWebDAVPassword
        XCTAssertTrue(ExportLANServer.lanWebDAVAuthorizationOK(requestHeaders: headers("Authorization: " + basic(user, pass))))
        XCTAssertTrue(ExportLANServer.lanWebDAVAuthorizationOK(requestHeaders: headers("Authorization: " + basic(user.uppercased(), pass))),
                      "the username is compared case-insensitively")
        XCTAssertFalse(ExportLANServer.lanWebDAVAuthorizationOK(requestHeaders: headers("Authorization: " + basic(user, pass + "x"))))
        XCTAssertFalse(ExportLANServer.lanWebDAVAuthorizationOK(requestHeaders: headers("Authorization: Basic !!!")))
    }

    /// Known gap: with no Authorization header this check passes. Protected routes rely on
    /// `enforceLANWebDAVAuth`, which rejects a missing header before calling it.
    func testAuthorizationCheckPassesWhenHeaderIsMissing() {
        XCTAssertTrue(ExportLANServer.lanWebDAVAuthorizationOK(requestHeaders: headers("Host: phone")))
    }

    // MARK: Which requests need a login

    func testWriteAndDAVMethodsAlwaysNeedAuth() {
        for method in ["OPTIONS", "PROPFIND", "LOCK", "PUT", "MKCOL", "DELETE", "MOVE"] {
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: method, path: "/pcld_ios_media/archive/a.mp4", requestHeaders: headers()), method)
        }
    }

    /// Audit S9: every POST needs the login; only the /xr debug POST is refused without a login prompt.
    func testEveryPOSTNeedsAuth() {
        for path in ["/export_queue.json", "/xr_debug.json", "/xr_debug.json?x=1"] {
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "POST", path: path, requestHeaders: headers()), path)
        }
        XCTAssertTrue(ExportLANServer.refusesWithoutLoginPrompt(method: "POST", path: "/xr_debug.json"))
        XCTAssertTrue(ExportLANServer.refusesWithoutLoginPrompt(method: "POST", path: "/xr_debug.json?x=1"))
        XCTAssertFalse(ExportLANServer.refusesWithoutLoginPrompt(method: "GET", path: "/xr_debug.json"))
        XCTAssertFalse(ExportLANServer.refusesWithoutLoginPrompt(method: "POST", path: "/export_queue.json"))
    }

    /// The LAN pages need the login for everyone (audit S3: their scripts no longer carry the password).
    func testLANPagesNeedAuthForEveryone() {
        let browser = headers("User-Agent: Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36", "Accept: text/html")
        let skybox = headers("User-Agent: Skybox/1.0")
        for path in ["/", "/browse", "/browse?x=1"] {
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "GET", path: path, requestHeaders: browser), path)
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "GET", path: path, requestHeaders: skybox), path)
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "HEAD", path: path, requestHeaders: headers()), path)
        }
    }

    /// Audit #6: the /xr page, status/tunnel/debug JSON and export logs (with legacy aliases) need the login.
    func testXRStatusAndLogsNeedAuth() {
        let browser = headers("User-Agent: Mozilla/5.0", "Accept: text/html")
        let paths = [
            "/xr", "/xr?mode=archive", "/chroma", "/status.json", "/status_lists.json", "/xr_tunnel.json", "/xr_debug.json",
            "/keep_alive.json", "/wan_throughput.json", "/lan_throughput.json",
            "/export_queue.json", "/paused_exports.json",
            "/export_latest.txt", "/export_progress.txt", "/search_debug.txt", "/logs/export_1.txt",
            "/pcld_ios_media/logs/export_latest.txt", "/pcld_ios_media/logs/export_1700000000.txt"
        ]
        for path in paths {
            XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "GET", path: path, requestHeaders: browser), path)
        }
        XCTAssertTrue(ExportLANServer.requiresLANWebDAVAuth(method: "HEAD", path: "/status.json", requestHeaders: headers()))
    }

    /// Media and the /xr scripts stay open (Skybox often sends no Authorization).
    func testMediaAndXRAssetsStayOpen() {
        let skybox = headers("User-Agent: Skybox/1.0")
        for path in ["/pcld_ios_media/archive/a.mp4", "/pcld_ios_media/_working.mp4", "/xr-assets/aframe.min.js", "/wifi_www_probe.json"] {
            XCTAssertFalse(ExportLANServer.requiresLANWebDAVAuth(method: "GET", path: path, requestHeaders: skybox), path)
        }
        XCTAssertFalse(ExportLANServer.requiresLANWebDAVAuth(method: "PATCH", path: "/", requestHeaders: headers()))
    }

    /// A huge `POST /keep_alive.json` extend once overflowed the auto-stop timer and crashed the app.
    func testKeepAliveSessionSecondsAreClamped() {
        let cap = ExportKeepAliveSettings.maxSessionAutoStopSeconds
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(nil), ExportKeepAliveSettings.sessionDurationSeconds)
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(600), 600)
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(1e11), cap)
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(.greatestFiniteMagnitude), cap)
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(-50), 1)
        XCTAssertEqual(ExportKeepAliveSettings.clampedSessionSeconds(.infinity), ExportKeepAliveSettings.sessionDurationSeconds)
        // The timer's nanosecond count must fit in UInt64 for every clamped value.
        XCTAssertLessThan(cap * 1_000_000_000, Double(UInt64.max))
    }

    /// DNS rebinding: only names public DNS cannot serve, or the saved tunnel host, may reach the server.
    func testRequestHostAllowList() {
        let noTunnel: () -> String = { "" }
        for host in [
            nil, "", "10.0.100.10", "10.0.100.10:8765", "127.0.0.1:8765", "localhost", "LOCALHOST:8765",
            "[::1]:8765", "[fe80::1%en0]", "Ankits-iPhone.local", "ankits-iphone.local.:8765", "iphone", "iphone:8765",
        ] {
            XCTAssertTrue(ExportLANServer.isAllowedRequestHost(host, tunnelHost: noTunnel), host ?? "nil")
        }
        for host in [
            "evil.example", "evil.example:8765", "10.0.100.10.evil.example", "local.evil.example", "10.0.100",
            "10.0.100.10:", "10.0.100.10:80a", "[::1", "[]", ":8765",
        ] {
            XCTAssertFalse(ExportLANServer.isAllowedRequestHost(host, tunnelHost: noTunnel), host)
        }
        let tunnel: () -> String = { "abc-def.trycloudflare.com" }
        XCTAssertTrue(ExportLANServer.isAllowedRequestHost("abc-def.trycloudflare.com", tunnelHost: tunnel))
        XCTAssertTrue(ExportLANServer.isAllowedRequestHost("ABC-DEF.trycloudflare.com:443", tunnelHost: tunnel))
        XCTAssertFalse(ExportLANServer.isAllowedRequestHost("other.trycloudflare.com", tunnelHost: tunnel))
        // The tunnel file is read only for names the cheap checks refuse.
        var reads = 0
        XCTAssertTrue(ExportLANServer.isAllowedRequestHost("10.0.100.10:8765", tunnelHost: { reads += 1; return "" }))
        XCTAssertEqual(reads, 0)
    }

    func testWebDAVClientDetection() {
        XCTAssertTrue(ExportLANServer.isWebDAVClient(requestHeaders: headers("Depth: 1")))
        XCTAssertTrue(ExportLANServer.isWebDAVClient(requestHeaders: headers("User-Agent: Microsoft-WebDAV-MiniRedir/10.0")))
        XCTAssertFalse(ExportLANServer.isWebDAVClient(requestHeaders: headers("User-Agent: Mozilla/5.0 Chrome/120")))
        XCTAssertFalse(ExportLANServer.isBrowserLikeRequest(requestHeaders: headers("User-Agent: Mozilla/5.0", "Depth: 0")),
                       "a WebDAV client is never treated as a browser")
    }

    /// Only rclone (the PC's L: mount) renews Keep Alive on media GETs; direct HTTP players do not.
    func testRcloneClientDetection() {
        XCTAssertTrue(ExportLANServer.isRcloneClient(requestHeaders: headers("User-Agent: rclone/v1.68.2", "Range: bytes=0-")))
        XCTAssertTrue(ExportLANServer.isRcloneClient(requestHeaders: headers("user-agent:rclone/v1.70.0")))
        XCTAssertFalse(ExportLANServer.isRcloneClient(requestHeaders: headers("User-Agent: Mozilla/5.0 (X11; Linux x86_64) OculusBrowser/38.0")))
        XCTAssertFalse(ExportLANServer.isRcloneClient(requestHeaders: headers("User-Agent: SkyBox/1.0 okhttp/4.9")))
        XCTAssertFalse(ExportLANServer.isRcloneClient(requestHeaders: headers("Range: bytes=0-")), "no User-Agent")
        XCTAssertFalse(ExportLANServer.isRcloneClient(requestHeaders: headers("X-Via: rclone/v1.68")), "rclone outside User-Agent")
    }

    // MARK: Loopback login skip

    func testLoopbackSkipsLoginOnlyForSameOriginOrTypedRequests() {
        for site in ["same-origin", "none", "Same-Origin", " none "] {
            XCTAssertTrue(
                ExportLANServer.loopbackSkipsLogin(isLoopbackPeer: true, requestHeaders: headers("Sec-Fetch-Site: \(site)")),
                site
            )
        }
        // A web page in Safari poking localhost, or a client that sends no fetch metadata.
        for site in ["cross-site", "same-site", ""] {
            XCTAssertFalse(
                ExportLANServer.loopbackSkipsLogin(isLoopbackPeer: true, requestHeaders: headers("Sec-Fetch-Site: \(site)")),
                site
            )
        }
        XCTAssertFalse(ExportLANServer.loopbackSkipsLogin(isLoopbackPeer: true, requestHeaders: headers()), "no header")
        // LAN peers always log in, even with a same-origin header.
        XCTAssertFalse(
            ExportLANServer.loopbackSkipsLogin(isLoopbackPeer: false, requestHeaders: headers("Sec-Fetch-Site: same-origin"))
        )
    }
}
