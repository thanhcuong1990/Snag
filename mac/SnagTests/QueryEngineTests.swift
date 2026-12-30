import XCTest
@testable import Snag

final class QueryEngineTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func parse(_ json: String) throws -> QueryRequest {
        try QueryRequest.parse(Data(json.utf8), now: now)
    }

    private func parseError(_ json: String) -> QueryError? {
        do {
            _ = try parse(json)
            return nil
        } catch {
            return error as? QueryError
        }
    }

    private func packet(
        _ id: String, url: String, method: RequestMethod = .get, status: String?,
        ended: Bool = true, receivedSecondsAgo: Double = 0, response: Data? = nil,
        bundleId: String = "com.example.shop", type: String = "application/json"
    ) -> QuerySnapshot.Packet {
        let start = now.addingTimeInterval(-receivedSecondsAgo)
        let info = SnagRequestInfo(
            url: url,
            requestHeaders: ["Authorization": "Bearer abc"],
            requestMethod: method,
            responseHeaders: ["Content-Type": type],
            responseData: response?.base64EncodedString(),
            statusCode: status,
            startDate: start,
            endDate: ended ? start.addingTimeInterval(0.25) : nil)
        return QuerySnapshot.Packet(id: id, receivedAt: start, app: "Shop", bundleId: bundleId, info: info, curl: nil)
    }

    private func device(_ id: String, name: String, packets: [QuerySnapshot.Packet], logs: [SnagLog] = [])
        -> QuerySnapshot.Device {
        QuerySnapshot.Device(id: id, name: name, packets: packets, logs: logs)
    }

    private func result(_ request: QueryRequest, _ snapshot: QuerySnapshot) throws -> Any {
        let data = try QueryEngine(snapshot: snapshot).reply(to: request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["ok"] as? Bool, true)
        return try XCTUnwrap(object["result"])
    }

    private func ids(_ request: QueryRequest, _ snapshot: QuerySnapshot) throws -> [String] {
        let rows = try XCTUnwrap(try result(request, snapshot) as? [[String: Any]])
        return rows.compactMap { $0["id"] as? String }
    }

    // MARK: - Parsing

    func testRejectsUnknownCommandAndFields() {
        XCTAssertEqual(parseError(#"{"command":"delete"}"#)?.code, "bad_request")
        XCTAssertEqual(parseError(#"{"command":"requests","host":"x"}"#),
                       .badRequest("Unknown query field “host”."))
        XCTAssertEqual(parseError(#"{"command":"request"}"#),
                       .badRequest("“request” needs the request’s “id”."))
        XCTAssertEqual(parseError(#"["requests"]"#), .badRequest("The query must be a JSON object."))
    }

    func testRejectsOutOfRangeAndNonIntegerLimits() {
        XCTAssertNotNil(parseError(#"{"command":"requests","limit":0}"#))
        XCTAssertNotNil(parseError(#"{"command":"requests","limit":2.5}"#))
        XCTAssertNotNil(parseError(#"{"command":"requests","limit":true}"#))
        XCTAssertNotNil(parseError(#"{"command":"requests","limit":"10"}"#))
    }

    func testParsesStatusListAndRejectsUnknownStatus() throws {
        XCTAssertEqual(try parse(#"{"command":"requests","status":"4xx, 503,pending"}"#).status,
                       [.classOf("4"), .exact("503"), .pending])
        XCTAssertNotNil(parseError(#"{"command":"requests","status":"9xx"}"#))
        XCTAssertNotNil(parseError(#"{"command":"requests","status":"error"}"#))
    }

    func testParsesRelativeAndAbsoluteSince() throws {
        XCTAssertThrowsError(try QueryRequest.parseSince("infs", now: Date()))
        XCTAssertEqual(try parse(#"{"command":"logs","since":"5m"}"#).since, now.addingTimeInterval(-300))
        XCTAssertEqual(try parse(#"{"command":"logs","since":"2027-01-15T08:00:00Z"}"#).since,
                       try Date.ISO8601FormatStyle().parse("2027-01-15T08:00:00Z"))
        XCTAssertNotNil(parseError(#"{"command":"logs","since":"yesterday"}"#))
    }

    // MARK: - Waiting

    func testWaitTakesTheNewestFinishedMatchAndSkipsWhatWasThereBefore() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: nil, devices: [device("d", name: "iPhone", packets: [
            packet("old", url: "https://a.com/cart", status: "200", receivedSecondsAgo: 40),
            packet("mid", url: "https://a.com/cart", status: "500", receivedSecondsAgo: 8),
            packet("new", url: "https://a.com/cart", status: "200", receivedSecondsAgo: 5),
            packet("other", url: "https://a.com/home", status: "200", receivedSecondsAgo: 1),
            packet("open", url: "https://a.com/cart", status: nil, ended: false, receivedSecondsAgo: 2),
        ])], secrets: SecretRules())
        let engine = QueryEngine(snapshot: snapshot)
        let all = try parse(#"{"command":"wait","url":"/cart"}"#)
        XCTAssertEqual(engine.finished(matching: all, except: ["old"]), "new")
        XCTAssertNil(engine.finished(matching: all, except: engine.finishedIds()))
        let resent = QuerySnapshot.Packet(
            id: "resent", receivedAt: now, app: nil, bundleId: nil,
            info: SnagRequestInfo(url: "https://a.com/cart", statusCode: "200", endDate: now, resentFrom: "old"), curl: nil)
        XCTAssertNil(QueryEngine(snapshot: QuerySnapshot(
            takenAt: now, appVersion: nil, devices: [device("d", name: "iPhone", packets: [resent])], secrets: SecretRules()))
            .finished(matching: all, except: []), "only the app's own request answers a wait")
        XCTAssertEqual(engine.pending(matching: all), ["open"])
        let failed = try parse(#"{"command":"wait","url":"/cart","status":"5xx","since":"10s"}"#)
        XCTAssertEqual(engine.finished(matching: failed, except: []), "mid")
        XCTAssertNil(engine.finished(matching: try parse(#"{"command":"wait","url":"/cart","status":"5xx","since":"6s"}"#), except: []))
    }

    func testWaitRefusesAStatusThatNeedsNoResponse() {
        XCTAssertNotNil(parseError(#"{"command":"wait","status":"pending"}"#))
        XCTAssertNotNil(parseError(#"{"command":"wait","timeoutSeconds":500}"#))
    }

    // MARK: - Requests

    func testFiltersByStatusClassPendingAndMethod() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "iPhone 18 Pro", packets: [
                packet("ok", url: "https://api.example.com/a", status: "200"),
                packet("missing", url: "https://api.example.com/b", status: "404"),
                packet("waiting", url: "https://api.example.com/c", status: nil, ended: false),
                packet("posted", url: "https://api.example.com/d", method: .post, status: "500"),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","status":"4xx,5xx"}"#), snapshot), ["missing", "posted"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","status":"pending"}"#), snapshot), ["waiting"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","method":"post"}"#), snapshot), ["posted"])
    }

    func testTypeLeavesOutMedia() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "iPhone 18 Pro", packets: [
                packet("call", url: "https://api.example.com/v1/cart", status: "200"),
                packet("video", url: "https://cdn.example.com/0.m4s", status: "200", type: "video/mp4"),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","type":"api"}"#), snapshot), ["call"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","type":"media"}"#), snapshot), ["video"])
        XCTAssertEqual(parseError(#"{"command":"requests","type":"video"}"#)?.code, "bad_request")
    }

    func testRequestWithoutResponseTimesOutAfterSixtySeconds() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "iPhone 18 Pro", packets: [
                packet("stuck", url: "https://x/stuck", status: nil, ended: false, receivedSecondsAgo: 61),
                packet("waiting", url: "https://x/waiting", status: nil, ended: false, receivedSecondsAgo: 59),
                packet("slow", url: "https://x/slow", status: "200", receivedSecondsAgo: 120),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","status":"timeout"}"#), snapshot), ["stuck"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","status":"pending"}"#), snapshot), ["waiting"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","status":"2xx"}"#), snapshot), ["slow"])
        let rows = try XCTUnwrap(try result(parse(#"{"command":"requests"}"#), snapshot) as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["status"] as? String }, ["200", "timeout", "pending"])
        XCTAssertEqual(rows.first?["link"] as? String, "snag://request/slow")
    }

    func testDeviceMatchesIdOrExactNameOnly() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "iPhone 18 Pro", packets: [packet("a", url: "https://x/1", status: "200")]),
            device("udid-2", name: "iPhone 18 Pro Max", packets: [packet("b", url: "https://x/2", status: "200")]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","device":"iPhone 18 Pro"}"#), snapshot), ["a"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","device":"UDID-2"}"#), snapshot), ["b"])
    }

    func testMergesDevicesInArrivalOrderAndKeepsTheNewest() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "A", packets: [
                packet("old", url: "https://x/1", status: "200", receivedSecondsAgo: 30),
                packet("new", url: "https://x/2", status: "200", receivedSecondsAgo: 1),
            ]),
            device("udid-2", name: "B", packets: [
                packet("middle", url: "https://x/3", status: "200", receivedSecondsAgo: 10),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests"}"#), snapshot), ["old", "middle", "new"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","limit":2}"#), snapshot), ["middle", "new"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","since":"15s"}"#), snapshot), ["middle", "new"])
    }

    func testOrdersByDeviceStartTimeWhenABufferArrivesAtOnce() throws {
        let flushed = Date(timeIntervalSince1970: 1_800_000_100)
        func buffered(_ id: String, startedSecondsAgo: Double) -> QuerySnapshot.Packet {
            let info = SnagRequestInfo(url: "https://x/\(id)", statusCode: "200",
                                       startDate: now.addingTimeInterval(-startedSecondsAgo), endDate: now)
            return QuerySnapshot.Packet(id: id, receivedAt: flushed, app: nil, bundleId: nil, info: info, curl: nil)
        }
        let snapshot = QuerySnapshot(takenAt: now, appVersion: nil, devices: [
            device("udid-1", name: "A", packets: [buffered("later", startedSecondsAgo: 5), buffered("earlier", startedSecondsAgo: 50)]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests"}"#), snapshot), ["earlier", "later"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","since":"30s"}"#), snapshot), ["later"])
    }

    func testBundleFilterUsesEachRequestsOwnApp() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "A", packets: [
                packet("shop", url: "https://x/1", status: "200", bundleId: "com.example.shop"),
                packet("other", url: "https://x/2", status: "200", bundleId: "com.example.other"),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","bundle":"com.example.other"}"#), snapshot), ["other"])
        XCTAssertNotNil(parseError(#"{"command":"logs","bundle":"com.example.other"}"#))
    }

    func testSearchLooksInHeadersAndTextBodies() throws {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "A", packets: [
                packet("body", url: "https://x/1", status: "200", response: Data(#"{"sku":"CHAIR-42"}"#.utf8)),
                packet("plain", url: "https://x/2", status: "200"),
            ]),
        ])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","search":"chair-42"}"#), snapshot), ["body"])
        XCTAssertEqual(try ids(parse(#"{"command":"requests","search":"bearer abc"}"#), snapshot), ["body", "plain"])
    }

    // MARK: - One request

    func testUnknownRequestIdIsNotFound() {
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [])
        XCTAssertThrowsError(try QueryEngine(snapshot: snapshot).reply(to: parse(#"{"command":"request","id":"nope"}"#))) {
            XCTAssertEqual(($0 as? QueryError)?.code, "not_found")
        }
    }

    func testRepliesMaskSecretsUnlessTheQueryAsksToReveal() throws {
        let url = "https://x/1?access_token=abcdefghijklmnopqrstuvwxyz&page=2"
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [
            device("udid-1", name: "A", packets: [packet("a", url: url, status: "200")]),
        ])
        let rows = try XCTUnwrap(result(parse(#"{"command":"requests"}"#), snapshot) as? [[String: Any]])
        XCTAssertEqual(rows.first?["url"] as? String, "https://x/1?access_token=••••••••wxyz&page=2")

        let masked = try XCTUnwrap(result(parse(#"{"command":"request","id":"a"}"#), snapshot) as? [String: Any])
        XCTAssertEqual((masked["requestHeaders"] as? [String: String])?["Authorization"], "Bearer ••••••••")

        let revealed = try XCTUnwrap(
            result(parse(#"{"command":"request","id":"a","reveal":true}"#), snapshot) as? [String: Any])
        XCTAssertEqual((revealed["requestHeaders"] as? [String: String])?["Authorization"], "Bearer abc")
        XCTAssertEqual((revealed["summary"] as? [String: Any])?["url"] as? String, url)
        XCTAssertEqual(parseError(#"{"command":"request","id":"a","reveal":"yes"}"#)?.code, "bad_request")
    }

    func testFailedRequestReportsItsReasonWithSecretsMasked() throws {
        let sent = Data(#"{"statusCode":"ERR","error":"Host not found (https://x.test/?token=abc123)"}"#.utf8)
        let info = try JSONDecoder().decode(SnagRequestInfo.self, from: sent)
        let failed = QuerySnapshot.Packet(
            id: "a", receivedAt: now, app: nil, bundleId: "com.example.shop", info: info, curl: nil)
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.4.0", devices: [
            device("udid-1", name: "iPhone 18 Pro", packets: [failed]),
        ])
        func reason(_ json: String) throws -> String {
            let rows = try XCTUnwrap(result(parse(json), snapshot) as? [[String: Any]])
            return try XCTUnwrap(rows.first?["error"] as? String)
        }
        let shown = try reason(#"{"command":"requests","search":"host not found"}"#)
        XCTAssertTrue(shown.hasPrefix("Host not found"))
        XCTAssertFalse(shown.contains("abc123"))
        XCTAssertTrue(try reason(#"{"command":"requests","reveal":true}"#).contains("abc123"))
    }

    func testBodyTruncatesWithoutSplittingACharacterAndFallsBackToBase64() {
        let text = QueryBody(base64: Data("héllo".utf8).base64EncodedString(), limit: 2)
        XCTAssertEqual(text.encoding, "utf8")
        XCTAssertEqual(text.content, "h")
        XCTAssertEqual(text.byteCount, 6)
        XCTAssertTrue(text.truncated)

        let binary = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let image = QueryBody(base64: binary.base64EncodedString(), limit: 1_024)
        XCTAssertEqual(image.encoding, "base64")
        XCTAssertEqual(image.content, binary.base64EncodedString())

        let broken = QueryBody(base64: "not base64!", limit: 1_024)
        XCTAssertEqual(broken.encoding, "none")
        XCTAssertNotNil(broken.error)
    }

    // MARK: - Logs

    func testLogsFilterByLevelAndSearchInOrder() throws {
        let logs = [
            SnagLog(timestamp: now.addingTimeInterval(-3), level: "info", message: "cart loaded", tag: "Cart"),
            SnagLog(timestamp: now.addingTimeInterval(-2), level: "error", message: "payment failed", tag: "Pay"),
            SnagLog(timestamp: now.addingTimeInterval(-1), level: "error", message: "cart sync failed", tag: "Cart"),
        ]
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [device("udid-1", name: "A", packets: [], logs: logs)])
        let rows = try XCTUnwrap(try result(parse(#"{"command":"logs","level":"ERROR","search":"cart"}"#), snapshot)
            as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["message"] as? String }, ["cart sync failed"])
    }

    func testLogsMaskSecretsUnlessRevealed() throws {
        let logs = [SnagLog(timestamp: now, level: "info", message: "refresh token=abc123")]
        let snapshot = QuerySnapshot(takenAt: now, appVersion: "2.0.0", devices: [device("udid-1", name: "A", packets: [], logs: logs)])
        func messages(_ json: String) throws -> [String] {
            try XCTUnwrap(result(parse(json), snapshot) as? [[String: Any]]).compactMap { $0["message"] as? String }
        }
        XCTAssertEqual(try messages(#"{"command":"logs"}"#), ["refresh token=••••••••"])
        XCTAssertEqual(try messages(#"{"command":"logs","reveal":true}"#), ["refresh token=abc123"])
    }
}

private extension QuerySnapshot {
    init(takenAt: Date, appVersion: String?, devices: [Device]) {
        self.init(takenAt: takenAt, appVersion: appVersion, devices: devices, secrets: SecretRules())
    }
}
