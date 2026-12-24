import XCTest
@testable import Snag

final class FlowBaselineTests: XCTestCase {

    private func call(
        _ url: String, method: RequestMethod = .get, body: String? = nil, response: String? = nil,
        headers: [String: String] = [:], status: String = "200", mockId: String? = nil
    ) -> RunComparison.Call {
        RunComparison.Call(id: UUID().uuidString, info: SnagRequestInfo(
            url: url, requestHeaders: headers, requestBody: body.map { Data($0.utf8).base64EncodedString() }, requestMethod: method,
            responseHeaders: ["Content-Type": "application/json"], responseData: response.map { Data($0.utf8).base64EncodedString() },
            statusCode: status, startDate: Date(timeIntervalSince1970: 1), endDate: Date(timeIntervalSince1970: 2), mockId: mockId))
    }

    private func track(_ name: String, _ properties: String, host: String = "api.segment.io") -> RunComparison.Call {
        call("https://\(host)/v1/batch", method: .post, body: #"{"batch":[{"type":"track","event":"\#(name)","properties":{\#(properties)}}]}"#)
    }

    private func check(_ calls: [RunComparison.Call], against baseline: FlowBaseline) -> (failures: [String], notes: [String]) {
        let check = BaselineCheck(calls, baseline: baseline)
        return (check.failures.map(\.message), check.notes.map(\.message))
    }

    /// Through the file, as it is used.
    private func baseline(_ calls: [RunComparison.Call], url: String? = nil) throws -> FlowBaseline {
        let baseline = try FlowBaseline(calls, name: "Flow", url: url)
        let read = try FlowBaseline(data: baseline.data())
        XCTAssertEqual(read, baseline)
        return read
    }

    func testTheSameFlowWithOtherDataFits() throws {
        let old = try baseline([
            call("https://staging.test/items/1?page=1", response: #"{"items":[{"id":1,"sale":2.5}]}"#),
            call("https://staging.test/cart", method: .post, body: #"{"id":1,"note":"a"}"#), track("Add", #""id":1"#)])
        let result = check([
            call("https://api.test/cart", method: .post, body: #"{"id":2,"note":"b"}"#), track("Add", #""id":7"#),
            call("https://api.test/items/2?page=9", response: #"{"items":[]}"#)], against: old)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.notes, [])
    }

    func testReportsWhatTheAppNoLongerSends() throws {
        let old = try baseline([
            call("https://api.test/items?page=1&sort=new", headers: ["X-App": "1", "User-Agent": "a"]), call("https://api.test/config"),
            call("https://api.test/cart", method: .post, body: #"{"id":1,"lines":[{"qty":1,"sku":"a"}]}"#),
            call("https://api.test/old", method: .post, body: "{}"), track("Add", #""id":1,"list":"home""#), track("View", "")])
        let result = check([
            call("https://api.test/items?page=1"),
            call("https://api.test/cart", method: .post, body: #"{"id":"1","lines":[{"qty":1,"sku":"a"},{"qty":2}]}"#),
            call("https://api.test/old", method: .post), track("Add", #""id":"1""#)], against: old)
        XCTAssertEqual(Set(result.failures), [
            "GET api.test/config: Not called, was called 1×",
            "GET api.test/items: No longer sends the parameter “sort”",
            "GET api.test/items: No longer sends the header “x-app”",
            "POST api.test/cart: Sends $.id as string, was number",
            "POST api.test/cart: No longer sends $.lines[].sku",
            "POST api.test/old: No longer sends a JSON body",
            "Event “Add”: Sends id as string, was number",
            "Event “Add”: No longer sends list",
            "Event “View”: Not sent, was sent 1×",
        ])
        XCTAssertEqual(result.notes, [])
    }

    func testNewThingsAndServerDataAreOnlyNotes() throws {
        let old = try baseline([call("https://api.test/item", response: #"{"price":1,"sale":2,"name":"a"}"#)])
        let result = check([
            call("https://api.test/item?lang=en", response: #"{"price":"1","sale":null}"#), call("https://api.test/item"),
            call("https://api.test/new"), track("Tap", "")], against: old)
        XCTAssertEqual(result.failures, ["GET api.test/item: Response field $.price is string, was number"])
        XCTAssertEqual(Set(result.notes), [
            "GET api.test/item: Response field $.name is missing", "GET api.test/item: Response field $.sale is null, was number",
            "GET api.test/item: Now also sends the parameter “lang”", "GET api.test/item: Called 2×, was 1×",
            "GET api.test/new: New, called 1×", "Event “Tap”: New, sent 1×",
        ])
    }

    func testAnAnswerFromAMockOrAFailureSaysNothingAboutTheServer() throws {
        let old = try baseline([call("https://api.test/item", response: #"{"price":1}"#)])
        XCTAssertEqual(check([call("https://api.test/item", response: #"{"price":"x"}"#, mockId: "m")], against: old).failures, [])
        XCTAssertEqual(check([call("https://api.test/item", response: #"{"price":"x"}"#, status: "500")], against: old).failures, [])
    }

    func testANameLostInOneOfSeveralCallsIsMissing() throws {
        let old = try baseline([call("https://api.test/a?page=1"), call("https://api.test/a?page=2")])
        XCTAssertEqual(check([call("https://api.test/a?page=1"), call("https://api.test/a")], against: old).failures,
                       ["GET api.test/a: No longer sends the parameter “page”"])
    }

    func testAHeaderLostEverywhereIsListedOnce() throws {
        let urls = ["a", "b", "c"].map { "https://api.test/\($0)" }
        let old = try baseline(urls.map { call($0, headers: ["X-Session": "1"]) })
        XCTAssertEqual(check(urls.map { call($0) }, against: old).failures, ["The header “x-session” is no longer sent to 3 endpoints"])
    }

    func testAURLFilterLeavesOutOtherRequestsButNotEvents() throws {
        let run = [call("https://api.test/a"), call("https://other.test/b"), track("Add", "")]
        let old = try baseline(run, url: "api.test")
        XCTAssertEqual(old.requests.map(\.path), ["/a"])
        XCTAssertEqual(old.events.map(\.name), ["Add"])
        XCTAssertEqual(check(run, against: old).notes, [])
    }

    func testOptionalEntriesMayBeMissingAndSurviveANewVersion() throws {
        var old = try baseline([
            call("https://api.test/a", method: .post, body: #"{"id":1,"coupon":"x"}"#), call("https://api.test/config"), track("Hint", "")])
        old.requests[1].optional = true
        old.requests[0].body?["$.coupon"]?.isOptional = true
        old.events[0].optional = true
        let run = [call("https://api.test/a", method: .post, body: #"{"id":1}"#)]
        XCTAssertEqual(check(run, against: old).failures, [])
        let new = try baseline(run).keepingOptional(of: old)
        XCTAssertEqual(new.requests.map(\.path), ["/a", "/config"])
        XCTAssertEqual(check(run, against: new).failures, [])
        XCTAssertEqual(check([], against: new).failures, ["POST api.test/a: Not called, was called 1×"])
    }

    func testTheFileHoldsNoValues() throws {
        let secret = "s3cr3t-value"
        let run = [
            call("https://api.test/login?key=\(secret)", method: .post, body: #"{"password":"\#(secret)"}"#,
                 response: #"{"token":"\#(secret)"}"#, headers: ["Authorization": secret]),
            track("Login", #""email":"\#(secret)""#),
        ]
        let text = String(decoding: try FlowBaseline(run, name: "Login").data(), as: UTF8.self)
        XCTAssertFalse(text.contains(secret), text)
        XCTAssertTrue(text.contains(#""$.password" : "string""#), text)
    }

    func testRefusesFilesItCannotCheckAgainst() {
        func problem(_ text: String) -> FlowBaseline.Problem? {
            do { _ = try FlowBaseline(data: Data(text.utf8)); return nil } catch { return error as? FlowBaseline.Problem }
        }
        XCTAssertEqual(problem(#"{"snagBaseline":2}"#), .version(2))
        XCTAssertEqual(problem(#"{"openapi":"3.0.0"}"#), .unreadable("“snagBaseline” is missing."))
        let field = #"{"snagBaseline":1,"name":"a","requests":[],"events":[{"name":"b","service":"c","count":1,"properties":{"d":"text"}}]}"#
        XCTAssertEqual(problem(field), .unreadable("“text” is not a type. (events.[0].properties.d)"))
        XCTAssertThrowsError(try FlowBaseline([], name: "Empty")) { XCTAssertEqual($0 as? FlowBaseline.Problem, .empty) }
    }

    func testFlowCheckFailsOnlyWhenSomethingIsLost() throws {
        let run = [call("https://api.test/a")]
        func status(_ calls: [RunComparison.Call], _ baseline: FlowBaseline) -> FlowCheck.Status? {
            FlowCheck(calls, rules: SecretRules(), spec: .none, changes: nil, baseline: .checked(BaselineCheck(calls, baseline: baseline)))
                .steps.first { $0.kind == .baseline }?.status
        }
        let old = try baseline(run)
        XCTAssertEqual(status(run, old), .passed)
        XCTAssertEqual(status(run + [call("https://api.test/b")], old), .note)
        XCTAssertEqual(status([call("https://api.test/b")], old), .failed)
    }
}
