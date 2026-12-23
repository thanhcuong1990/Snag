import XCTest
@testable import Snag

final class RunComparisonTests: XCTestCase {

    private func call(
        _ id: String, _ url: String = "https://api.test/cart", method: RequestMethod = .get, body: String? = nil,
        headers: [String: String] = [:], status: String? = "200"
    ) -> RunComparison.Call {
        RunComparison.Call(id: id, info: SnagRequestInfo(
            url: url, requestHeaders: headers, requestBody: body.map { Data($0.utf8).base64EncodedString() },
            requestMethod: method, statusCode: status, endDate: status == nil ? nil : Date(timeIntervalSince1970: 1)))
    }

    private func compare(
        _ a: [RunComparison.Call], _ b: [RunComparison.Call], showsIgnored: Bool = false, reveal: Bool = false
    ) -> RunComparison {
        RunComparison(a: a, b: b, rules: SecretRules(), reveal: reveal, showsIgnored: showsIgnored)
    }

    private func pairs(_ result: RunComparison) -> [String] {
        result.changed.map { "\($0.a)-\($0.b) " + $0.differences.map(\.difference.path).joined(separator: ",") }
    }

    func testReportsMissingExtraAndRepeatedCalls() {
        let result = compare(
            [call("a1"), call("a2", "https://api.test/items/1"), call("a3", "https://api.test/items/2"), call("a4", "https://api.test/old")],
            [call("b1", "https://api.test/items/2"), call("b2"), call("b3"), call("b4", "https://api.test/items/1"), call("b5", method: .post)])
        XCTAssertEqual(result.onlyInA.map(\.endpoint.path), ["/old"])
        XCTAssertEqual(result.onlyInB.map(\.endpoint.method), ["POST"])
        XCTAssertEqual(result.differentCounts.map { [$0.a.count, $0.b.count] }, [[1, 2]])
        XCTAssertEqual(pairs(result), [], "the same items requested in another order match")
        XCTAssertEqual(result.matching, 3)
    }

    func testRepeatedCallsPairWithTheMostSimilarOne() {
        let result = compare(
            [call("a1", method: .post, body: #"{"event":"view","at":1800000000}"#),
             call("a2", method: .post, body: #"{"event":"add","qty":1,"at":1800000001}"#)],
            [call("b1", method: .post, body: #"{"event":"add","qty":2,"at":1800000091}"#),
             call("b2", method: .post, body: #"{"event":"view","at":1800000092}"#)])
        XCTAssertEqual(pairs(result), ["a2-b1 $.qty"])
        XCTAssertEqual(result.ignored, 2)
    }

    func testLargeGroupsPairByAddressThenOrder() {
        let pages = (1...20).map { "https://api.test/list?page=\($0)" }
        let a = pages.enumerated().map { call("a\($0.offset)", $0.element) }
        let b = pages.dropFirst().reversed().enumerated().map { call("b\($0.offset)", $0.element) }
        let result = compare(a, b)
        XCTAssertEqual(pairs(result), [])
        XCTAssertEqual(result.matching, 19)
        XCTAssertEqual(result.differentCounts.map { [$0.a.count, $0.b.count] }, [[20, 19]])
    }

    func testValuesThatChangeOnEveryRunAreLeftOutButMissingOnesAreNot() {
        func run(_ id: String, _ uuid: String, at time: String, token: String, extra: [String: String]) -> [RunComparison.Call] {
            [call(id, "https://api.test/o/\(uuid)?at=\(time)&page=1", method: .post,
                  body: #"{"id":"\#(uuid)","token":"\#(token)","user":{"when":"\#(time)"}}"#,
                  headers: ["Authorization": "Bearer \(token)", "User-Agent": id].merging(extra) { $1 })]
        }
        let a = run("a", "7B0C1B0E-6C5E-4E0A-9B52-0B7A4D3E2F10", at: "2026-12-23T01:00:00Z", token: "one", extra: ["X-Session-Id": "s1"])
        let b = run("b", "0D5E7A52-91C4-4E67-8C0B-6B0F2D5C9A11", at: "2026-12-23T01:05:00.250Z", token: "two", extra: [:])
        let result = compare(a, b)
        XCTAssertEqual(pairs(result), ["a-b X-Session-Id"], "a header one app does not send is a real difference")
        XCTAssertEqual(result.ignored, 7)
        XCTAssertEqual(compare(a, b, showsIgnored: true).changed.first?.differences.count, 8)
    }

    func testOrdinaryNumbersAndDistantDatesAreNotMistakenForChangingValues() {
        let result = compare(
            [call("a", method: .post, body: #"{"price":1290,"from":"2026-01-01T00:00:00Z","sku":"10422"}"#)],
            [call("b", method: .post, body: #"{"price":1390,"from":"2026-06-01T00:00:00Z","sku":"10423"}"#)])
        XCTAssertEqual(pairs(result), ["a-b $.from,$.price,$.sku"])
    }

    func testHeaderWithANewValueInEveryCallIsLeftOut() {
        func run(_ prefix: String, _ locale: String) -> [RunComparison.Call] {
            (1...3).map { call("\(prefix)\($0)", "https://api.test/p\($0)", headers: ["X-Trace": "\(prefix)-\($0)", "Locale": locale]) }
        }
        let result = compare(run("a", "en"), run("b", "zh"))
        XCTAssertEqual(result.repeated.map(\.item.difference.path), ["Locale"])
        XCTAssertEqual(result.ignored, 3)
    }

    func testADifferenceInManyCallsIsListedOnce() {
        let paths = ["a", "b", "c"].map { "https://api.test/\($0)" }
        let a = paths.enumerated().map { call("a\($0.offset)", $0.element, headers: ["X-App-Version": "1.\($0.offset)"]) }
        var b = paths.enumerated().map { call("b\($0.offset)", $0.element) }
        b[1] = call("b1", paths[1], status: "500")
        let result = compare(a, b)
        XCTAssertEqual(result.repeated.map(\.calls), [3])
        XCTAssertEqual(pairs(result), ["a1-b1 status"])
        XCTAssertEqual(result.matching, 2)
    }

    func testSamePathOnAnotherServerIsTheSameEndpoint() {
        let result = compare(
            [call("a", "https://staging.test/cart"), call("a2", "https://one.test/")],
            [call("b", "https://api.test/cart"), call("b2", "https://two.test/")])
        XCTAssertEqual(pairs(result), ["a-b server"])
        XCTAssertEqual(result.onlyInA.map(\.endpoint.server), ["one.test"], "the root path says nothing about the endpoint")
    }

    func testNamesTheOtherVersionOfAnEndpoint() {
        let result = compare(
            [call("a1", "https://api.test/v1/cart"), call("a2", "https://api.test/v1/old"), call("a3", "https://api.test/v1/add")],
            [call("b1", "https://api.test/v2/cart"), call("b2", "https://api.test/v2/add", method: .post)])
        XCTAssertEqual(result.onlyInA.map(\.otherVersion), ["/v2/cart", nil, nil])
        XCTAssertEqual(result.onlyInB.map(\.otherVersion), ["/v1/cart", nil])
    }

    func testGraphQLOperationsAreSeparateEndpoints() {
        func graph(_ id: String, _ body: String) -> RunComparison.Call { call(id, "https://api.test/graphql", method: .post, body: body) }
        let result = compare(
            [graph("a1", #"{"operationName":"Cart","query":"query Cart { id }"}"#), graph("a2", #"{"query":"mutation AddItem($id: ID) { id }"}"#)],
            [graph("b1", #"{"operationName":"Cart","query":"query Cart { id }"}"#)])
        XCTAssertEqual(result.onlyInA.map(\.endpoint.operation), ["AddItem"])
        XCTAssertEqual(result.matching, 1)
    }

    func testAPendingRequestHasNoStatusDifference() {
        XCTAssertTrue(compare([call("a")], [call("b", status: nil)]).isIdentical)
        XCTAssertFalse(compare([call("a")], [call("b", status: "404")]).isIdentical)
    }

    func testSecretsStayMaskedInTheReportUnlessRevealed() {
        let a = [call("a", "https://api.test/cart?token=abc", headers: ["Cookie": "sid=qwe"])]
        let report = compare(a, [call("b")]).markdown(a: .init(source: "Old", requests: 1), b: .init(source: "New", requests: 1))
        XCTAssertTrue(report.contains("only in A"), report)
        XCTAssertFalse(report.contains("abc") || report.contains("qwe"), report)
        XCTAssertEqual(compare(a, [call("b")], reveal: true).changed.first?.differences.map(\.difference.a), ["abc", "sid=qwe"])
    }

    // MARK: - Runs

    func testAPauseSplitsRunsAndTheNewestStaysOpen() {
        let times = [0.0, 20, 75, 136, 140].map { Date(timeIntervalSince1970: $0) }
        let runs = RunRange.runs(in: times.shuffled())
        XCTAssertEqual(runs, [RunRange(start: times[3]), RunRange(start: times[0], end: times[2])])
        XCTAssertTrue(runs[0].contains(times[4].addingTimeInterval(500)))
        XCTAssertFalse(runs[1].contains(times[3]))
        XCTAssertEqual(RunRange.runs(in: []), [])
    }

    func testFilterLeavesOutMediaAndResentRequests() {
        let image = SnagRequestInfo(url: "https://img.test/a.png?w=2", responseHeaders: ["Content-Type": "text/html"], statusCode: "404")
        let resent = SnagRequestInfo(url: "https://api.test/cart", statusCode: "200", resentFrom: "x")
        XCTAssertFalse(RunFilter().includes(image))
        XCTAssertTrue(RunFilter(apiOnly: false).includes(image))
        XCTAssertFalse(RunFilter(apiOnly: false).includes(resent))
        XCTAssertFalse(RunFilter(url: "/items").includes(call("a").info))
    }

    // MARK: - Query

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func query(_ json: String) throws -> [String: Any] {
        func packet(_ call: RunComparison.Call, _ bundle: String, _ secondsAgo: Double) -> QuerySnapshot.Packet {
            QuerySnapshot.Packet(id: call.id, receivedAt: now.addingTimeInterval(-secondsAgo), app: nil, bundleId: bundle, info: call.info, curl: nil)
        }
        let one = QuerySnapshot.Device(id: "d1", name: "iPhone", packets: [
            packet(call("old1"), "com.old", 100), packet(call("old2", "https://api.test/extra"), "com.old", 10),
            packet(call("new1"), "com.new", 5),
        ], logs: [])
        let two = QuerySnapshot.Device(id: "d2", name: "Pixel", packets: [packet(call("new2"), "com.new", 5)], logs: [])
        let engine = QueryEngine(snapshot: QuerySnapshot(takenAt: now, appVersion: nil, devices: [one, two], secrets: SecretRules()))
        let query = try RunQuery.parse(Data(json.utf8), now: now)
        let parsed = try XCTUnwrap(query)
        let reply = try JSONSerialization.jsonObject(with: engine.reply(to: parsed)) as? [String: Any]
        return try XCTUnwrap(reply?["result"] as? [String: Any])
    }

    func testQueryComparesTwoAppsOrOneAppAtTwoTimes() throws {
        let apps = try query(#"{"command":"compare_runs","bundleA":"com.old","bundleB":"com.new","deviceB":"iphone","sinceA":"1m"}"#
            .replacingOccurrences(of: "iphone", with: "D1"))
        XCTAssertEqual((apps["a"] as? [String: Any])?["requests"] as? Int, 1)
        XCTAssertEqual(apps["identical"] as? Bool, false)
        let times = try query(#"{"command":"compare_runs","bundleA":"com.old","untilA":"50s","sinceB":"50s"}"#)
        XCTAssertEqual((times["b"] as? [String: Any])?["bundleId"] as? String, "com.old")
    }

    func testQueryRefusesAmbiguousEmptyAndIdenticalRuns() {
        func error(_ fields: String) -> String? {
            do { _ = try query(#"{"command":"compare_runs",\#(fields)}"#); return nil } catch { return (error as? QueryError)?.localizedDescription }
        }
        XCTAssertEqual(error(#""bundleA":"com.old","bundleB":"com.new""#),
                       "Run B matches several apps. Pass “bundleB” and “deviceB” for one of: com.new on Pixel [d2]; com.new on iPhone [d1].")
        XCTAssertEqual(error(#""bundleA":"com.old""#)?.contains("same requests"), true)
        XCTAssertEqual(error(#""bundleB":"com.old""#)?.contains("bundleA"), true)
        XCTAssertEqual(error(#""bundleA":"com.old","bundleB":"com.none""#)?.contains("Run B matches no app"), true)
        XCTAssertEqual(error(#""bundleA":"com.old","sinceB":"1s""#)?.contains("Run B has no requests"), true)
        XCTAssertEqual(error(#""bundleA":"com.old","sinceA":"1m","untilA":"2m""#)?.contains("is later than"), true)
    }
}
