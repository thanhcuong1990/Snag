import XCTest
@testable import Snag

final class FlowCheckTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func call(_ id: String, _ url: String, status: String? = "200", at seconds: Double = 0) -> RunComparison.Call {
        RunComparison.Call(id: id, info: SnagRequestInfo(
            url: url, requestMethod: .get, statusCode: status, startDate: start.addingTimeInterval(seconds),
            endDate: status == nil ? nil : start.addingTimeInterval(seconds + 0.1)))
    }

    private func track(_ id: String, _ events: String, status: String = "200") -> RunComparison.Call {
        RunComparison.Call(id: id, info: SnagRequestInfo(
            url: "https://api.segment.io/v1/batch", requestBody: Data(#"{"batch":[\#(events)]}"#.utf8).base64EncodedString(),
            requestMethod: .post, statusCode: status, startDate: start, endDate: start.addingTimeInterval(0.1)))
    }

    private func event(_ name: String, _ properties: String) -> String {
        #"{"type":"track","event":"\#(name)","properties":{\#(properties)}}"#
    }

    private func statuses(_ check: FlowCheck) -> [FlowCheck.Step.Kind: FlowCheck.Status] {
        Dictionary(uniqueKeysWithValues: check.steps.map { ($0.kind, $0.status) })
    }

    // MARK: - Flow check

    func testWhatWasNotCheckedNeverCountsAsPassed() {
        let check = FlowCheck([call("r", "https://api.test/a")], rules: SecretRules(), spec: .none, changes: nil)
        XCTAssertEqual(statuses(check), [.requests: .passed, .spec: .skipped, .changes: .skipped, .tracking: .skipped, .traffic: .passed])
        XCTAssertTrue(check.passed)
        XCTAssertFalse(FlowCheck([call("r", "https://api.test/a")], rules: SecretRules(), spec: .unreadable("gone"), changes: []).passed)
    }

    func testFailsOnFailedRequestsLostEventsAndMissingExpectations() {
        let calls = [call("bad", "https://api.test/a", status: "500"), track("t", event("Tap", #""id":1"#), status: "503")]
        let check = FlowCheck(
            calls, rules: SecretRules(), spec: .none, changes: [],
            expecting: .init(events: ["Tap", "tap"], urls: ["/A", "/cart"]))
        XCTAssertEqual(check.steps.filter { $0.status == .failed }.map(\.kind), [.expected, .requests, .tracking])
        XCTAssertEqual(check.steps[0].lines.map(\.message), ["No event named “tap”", "No request to a URL with “/cart”"])
        XCTAssertEqual(check.steps[1].lines.first?.requestId, "bad")
    }

    func testAPendingRequestIsNotAPass() {
        let check = FlowCheck([call("r", "https://api.test/a", status: nil)], rules: SecretRules(), spec: .none, changes: nil)
        XCTAssertEqual(statuses(check)[.requests], .note)
    }

    func testCountsOnlyBreakingChangesOfThisRun() {
        func change(_ kind: APIChange.Kind, _ id: String) -> APIChange {
            APIChange(id: UUID(), kind: kind, bundleId: "app", app: nil, endpoint: .init(call(id, "https://api.test/a").info),
                      path: "$.a", before: "number", after: "string", requestId: id, time: start)
        }
        func status(_ changes: [APIChange]) -> FlowCheck.Status? {
            statuses(FlowCheck([call("r", "https://api.test/a")], rules: SecretRules(), spec: .none, changes: changes))[.changes]
        }
        XCTAssertEqual(status([change(.type, "earlier"), change(.added, "r")]), .passed)
        XCTAssertEqual(status([change(.type, "r")]), .failed)
    }

    // MARK: - Event comparison

    private func compare(_ a: [RunComparison.Call], _ b: [RunComparison.Call], showsIgnored: Bool = false) -> EventComparison {
        let rules = SecretRules()
        return EventComparison(
            a: AnalyticsEvent.events(in: a, rules: rules), b: AnalyticsEvent.events(in: b, rules: rules),
            rules: rules, showsIgnored: showsIgnored)
    }

    private func text(_ differences: [RequestComparison.Difference]) -> [String] {
        differences.map { "\($0.path) \($0.a ?? "-") \($0.b ?? "-")" }
    }

    func testReportsMissingEventsCountsAndPropertyTypes() {
        let result = compare(
            [track("a", [event("View", #""id":7,"list":"home""#), event("Old", ""), event("Tap", "")].joined(separator: ","))],
            [track("b", [event("View", #""id":"7","path":"/""#), event("Tap", ""), event("Tap", #""n":1"#)].joined(separator: ","))])
        XCTAssertEqual(result.onlyInA.map(\.name), ["Old"])
        XCTAssertEqual(result.differentCounts.map { [$0.a.count, $0.b.count] }, [[1, 2]])
        XCTAssertEqual(result.changed.map(\.name), ["View"], "the tap without properties pairs with its equal")
        XCTAssertEqual(text(result.changed[0].differences), [#"id 7 "7""#, #"list "home" -"#, #"path - "/""#])
    }

    func testLeavesOutChangingValuesUnlessTheirTypeChanged() {
        let (one, other) = (UUID().uuidString, UUID().uuidString)
        let a = [track("a", event("View", #""key":"\#(one)","at":1800000000,"sent":1800000000,"token":"a""#))]
        let b = [track("b", event("View", #""key":"\#(other)","at":1800000100,"sent":"1800000100","token":"b""#))]
        let result = compare(a, b)
        XCTAssertEqual(result.changed.flatMap { $0.differences.map(\.path) }, ["sent"])
        XCTAssertEqual(compare(a, b, showsIgnored: true).changed.first?.differences.map(\.path), ["at", "key", "sent"])
    }

    func testListsADifferenceOfEveryEventOnce() {
        let events = { (platform: String) in ["A", "B", "C"].map { self.event($0, #""os":"\#(platform)""#) }.joined(separator: ",") }
        let result = compare([track("a", events("ios"))], [track("b", events("iOS"))])
        XCTAssertEqual(result.repeated.map(\.events), [3])
        XCTAssertTrue(result.changed.isEmpty)
        XCTAssertFalse(result.isIdentical)
    }

    func testSaysWhenSnagMayNotSeeTheEventsOfOneRun() {
        let sent = [track("a", event("View", ""))]
        XCTAssertEqual(compare(sent, []).runWithoutEvents, "B")
        XCTAssertEqual(compare([], sent).runWithoutEvents, "A")
        XCTAssertNil(compare([], []).runWithoutEvents)
        XCTAssertNil(compare(sent, sent).runWithoutEvents)
    }

    func testAnIdWithTheTimeAddedIsAChangingValue() {
        func ids(_ suffix: String, _ other: String) -> [EventComparison.Pair] {
            compare([track("a", event("View", #""key":"\#(UUID().uuidString)\#(suffix)""#))],
                    [track("b", event("View", #""key":"\#(UUID().uuidString)\#(other)""#))]).changed
        }
        XCTAssertTrue(ids("-1798007801071", "-1798007922063").isEmpty)
        XCTAssertEqual(ids("-home", "-cart").count, 1)
    }

    // MARK: - Server logs

    func testFindsTheIdTheServerLogs() {
        func id(_ request: [String: String], _ response: [String: String] = [:], rules: SecretRules? = nil) -> String? {
            ServerLog.requestId(of: SnagRequestInfo(requestHeaders: request, responseHeaders: response), rules: rules)
        }
        XCTAssertEqual(id(["X-Request-Id": "app"], ["x-request-id": "server"]), "server")
        XCTAssertEqual(id(["X-Request-Id": "app"], ["x-request-id": " "]), "app")
        let trace = "4bf92f3577b34da6a3ce929d0e0e4736"
        XCTAssertEqual(id(["traceparent": "00-\(trace)-00f067aa0ba902b7-01"]), trace)
        XCTAssertNil(id(["traceparent": "broken"]))
        XCTAssertNil(id(["X-Request-Id": "app"], rules: SecretRules(extraNames: ["x-request-id"])))
    }

    func testOpensOnlyWebAddressesAndEscapesTheId() {
        XCTAssertEqual(
            ServerLog.url(template: "https://logs.test/s?q={id}", id: "a&b=1#c")?.absoluteString, "https://logs.test/s?q=a%26b%3D1%23c")
        for template in ["https://logs.test/s", "file:///tmp/{id}", "logs.test/{id}"] {
            XCTAssertNil(ServerLog.url(template: template, id: "a"), template)
        }
    }
}
