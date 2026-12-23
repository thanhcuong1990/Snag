import XCTest
@testable import Snag

@MainActor
final class BreakTests: XCTestCase {

    private var served: [MockRule?] = []
    private var run: BreakRun!
    private let app = "d1|com.shop"

    override func setUp() async throws {
        served = []
        run = BreakRun { [unowned self] rule, _ in served.append(rule) }
    }

    private func json(_ text: String) throws -> JSONValue { try XCTUnwrap(JSONValue(data: Data(text.utf8))) }

    private func packet(
        _ id: String = "R1", url: String = "https://api.test/cart?page=1", body: String? = nil, mockId: String? = nil,
        ended: Bool = true, truncated: Bool? = nil
    ) -> SnagPacket {
        let project = SnagProjectModel(), device = SnagDeviceModel()
        project.bundleId = "com.shop"
        device.deviceId = "D1"
        let info = SnagRequestInfo(
            url: url, requestMethod: .get, responseHeaders: ["Content-Type": "application/json"],
            responseData: body.map { Data($0.utf8).base64EncodedString() }, statusCode: ended ? "200" : nil,
            startDate: Date(), endDate: ended ? Date() : nil, responseBodyTruncated: truncated, mockId: mockId)
        return SnagPacket(id: id, requestInfo: info, project: project, device: device, receivedAt: Date())
    }

    private func start(settle: Duration = .milliseconds(20), launchId: String? = "L1") async throws {
        let source = try BreakRun.source(of: packet(body: #"{"name":"Sofa","price":9}"#))
        let cases = BreakCase.cases(for: source.value, changes: [.null], field: nil)
        XCTAssertEqual(cases.map(\.path), ["$", "$.name", "$.price"])
        try run.start(source, cases: cases, settle: settle, isConnected: true, launchId: launchId)
        try await rule(1)
    }

    /// Waits for the `count`th rule, because each body is made on another thread.
    @discardableResult
    private func rule(_ count: Int) async throws -> MockRule {
        for _ in 0..<200 where served.compactMap({ $0 }).count < count { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(served.compactMap { $0 }.last)
    }

    private func finished() async throws {
        for _ in 0..<200 where run.phase != .finished { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(run.phase, .finished)
    }

    // MARK: - Changes

    func testAChangeReachesEveryItemAndLeavesTheRestAlone() throws {
        let value = try json(#"{"items":[{"price":1,"name":"A"},{"name":"B"},{"price":3}],"total":4}"#)
        let price = BreakCase(id: 0, change: .null, steps: [.key("items"), .items, .key("price")])
        XCTAssertEqual(price.path, "$.items[].price")
        XCTAssertEqual(JSONValue(data: price.body(from: value)),
                       try json(#"{"items":[{"price":null,"name":"A"},{"name":"B"},{"price":null}],"total":4}"#))
        let missing = BreakCase(id: 0, change: .missing, steps: price.steps)
        XCTAssertEqual(JSONValue(data: missing.body(from: value)), try json(#"{"items":[{"name":"A"},{"name":"B"},{}],"total":4}"#))
        XCTAssertTrue(BreakCase(id: 0, change: .missing, steps: []).body(from: value).isEmpty)
    }

    func testOnlyChangesThatMakeADifferenceAreListed() throws {
        let value = try json(#"{"gone":null,"note":"","list":[],"count":2,"open":true}"#)
        func paths(_ change: BreakCase.Change) -> [String] { BreakCase.cases(for: value, changes: [change]).map(\.path) }
        XCTAssertEqual(paths(.null), ["$", "$.count", "$.list", "$.note", "$.open"])
        XCTAssertEqual(paths(.empty), ["$"])
        XCTAssertEqual(paths(.long), ["$.note"])
        XCTAssertEqual(paths(.negative), ["$.count"])
    }

    func testKindsTakeTurnsFromTheTopAndTheFilterKeepsNumbersInOrder() throws {
        let value = try json(#"{"a":{"deep":"x"},"b":"y"}"#)
        let all = BreakCase.cases(for: value, changes: [.null, .missing])
        XCTAssertEqual(all.map { "\($0.change.rawValue) \($0.path)" }, [
            "null $", "missing $", "null $.a", "missing $.a", "null $.b", "missing $.b", "null $.a.deep", "missing $.a.deep"])
        let some = BreakCase.cases(for: value, changes: [.null, .missing], field: "DEEP")
        XCTAssertEqual(some.map(\.id), [0, 1])
        XCTAssertEqual(some.map(\.path), ["$.a.deep", "$.a.deep"])
    }

    func testIdsUsedAsKeysDoNotEachBecomeACase() throws {
        let members = (0..<500).map { #""id\#($0)":{"price":1}"# }.joined(separator: ",")
        let cases = BreakCase.cases(for: try json("{\(members)}"), changes: [.null])
        XCTAssertEqual(cases.count, 3)
    }

    // MARK: - Source

    func testRefusesResponsesItCannotChange() {
        func problem(_ packet: SnagPacket) -> String? {
            do { _ = try BreakRun.source(of: packet) } catch { return error.message }
            return nil
        }
        XCTAssertNil(problem(packet(body: "[1]")))
        XCTAssertNotNil(problem(packet(body: "<html>")))
        XCTAssertNotNil(problem(packet(body: "[1]", truncated: true)))
        XCTAssertNotNil(problem(packet(url: "https://api.test/graphql", body: "[1]")))
    }

    // MARK: - Running

    func testServesTheNextChangeOnlyAfterTheAppGotThisOneAndKeptRunning() async throws {
        try await start()
        let first = try await rule(1)
        XCTAssertEqual(first.url, "https://api.test/cart")
        XCTAssertEqual(first.body, Data("null".utf8))
        run.record(packet("other", url: "https://api.test/user", ended: false))
        run.record(packet("late", mockId: "break-older"))
        XCTAssertEqual(run.phase, .waiting)

        run.record(packet("a", mockId: first.id))
        XCTAssertEqual(run.phase, .watching)
        let second = try await rule(2)
        XCTAssertEqual(run.results[0], .init(outcome: .survived, requests: 1, requestId: "a"))
        run.record(packet("b", mockId: second.id))
        run.record(packet("b2", mockId: second.id))
        let third = try await rule(3)
        XCTAssertEqual(run.results[1]?.requests, 2)
        run.record(packet("c", mockId: third.id))
        try await finished()
        XCTAssertEqual(served.last, .some(nil))
        XCTAssertTrue(run.problems.isEmpty)
    }

    func testACrashBeforeTheAnswerIsReportedCounts() async throws {
        try await start(settle: .seconds(20))
        run.record(packet("a", ended: false))
        run.connectionsChanged([])
        XCTAssertEqual(run.results[0]?.outcome, .stopped)
        XCTAssertEqual(run.phase, .reopen)
        try await rule(2)
        run.appConnected(clientKey: app, launchId: "L2")
        XCTAssertEqual(run.results[0]?.outcome, .crashed)
        XCTAssertEqual(run.phase, .waiting)
        XCTAssertEqual(run.current, 1)
    }

    func testACrashOnTheLastChangeIsStillConfirmed() async throws {
        try await start(settle: .seconds(20))
        run.skip()
        run.skip()
        let last = try await rule(2)
        XCTAssertEqual(last.body, Data(#"{"name":"Sofa","price":null}"#.utf8))
        run.record(packet("a", mockId: last.id))
        run.connectionsChanged([])
        XCTAssertEqual(run.phase, .finished)
        run.appConnected(clientKey: app, launchId: "L2")
        XCTAssertEqual(run.results[2]?.outcome, .crashed)
        XCTAssertEqual(run.phase, .finished)
    }

    func testACrashThatShowsOnlyAfterTheSettleTimeCountsForTheChangeBefore() async throws {
        try await start()
        run.record(packet("a", mockId: try await rule(1).id))
        try await rule(2)
        XCTAssertEqual(run.results[0]?.outcome, .survived)
        run.connectionsChanged([])
        XCTAssertEqual(run.results[0]?.outcome, .stopped)
        XCTAssertEqual(run.phase, .reopen)
        run.appConnected(clientKey: app, launchId: "L2")
        XCTAssertEqual(run.results[0]?.outcome, .crashed)
        XCTAssertEqual(run.phase, .waiting)
        XCTAssertEqual(run.current, 1)
    }

    func testALostConnectionTriesTheSameChangeAgain() async throws {
        try await start(settle: .seconds(20))
        run.record(packet("a", mockId: try await rule(1).id))
        run.connectionsChanged([])
        try await rule(2)
        run.appConnected(clientKey: app, launchId: "L1")
        let again = try await rule(3)
        XCTAssertNil(run.results[0])
        XCTAssertEqual(run.current, 0)
        XCTAssertEqual(run.phase, .waiting)
        XCTAssertEqual(again.body, Data("null".utf8))
    }

    func testClosingTheAppBeforeItAskedIsNoProblem() async throws {
        try await start()
        run.connectionsChanged([])
        XCTAssertEqual(run.phase, .reopen)
        XCTAssertTrue(run.results.isEmpty)
        run.appConnected(clientKey: app, launchId: "L2")
        XCTAssertEqual(run.phase, .waiting)
        XCTAssertEqual(run.current, 0)
    }

    func testAnOlderSDKCannotTellACrashFromALostConnection() async throws {
        try await start(settle: .seconds(20), launchId: nil)
        run.record(packet("a", ended: false))
        run.connectionsChanged([])
        run.appConnected(clientKey: app, launchId: nil)
        XCTAssertEqual(run.results[0]?.outcome, .stopped)
        XCTAssertEqual(run.current, 1)
    }

    func testANoteKeepsTheProblemWhenTheAppGoesOnRunning() async throws {
        try await start()
        XCTAssertThrowsError(try run.mark(note: "NaN"))
        run.record(packet("a", mockId: try await rule(1).id))
        try run.mark(note: "Price is | NaN")
        try await rule(2)
        XCTAssertEqual(run.results[0], .init(outcome: .wrong, requests: 1, requestId: "a", note: "Price is | NaN"))
        run.stop()
        XCTAssertEqual(served.last, .some(nil))
        XCTAssertTrue(run.markdown.contains(#"| Set the whole body to null | Looked wrong; Price is \| NaN | a |"#), run.markdown)
        XCTAssertFalse(run.markdown.contains("Sofa"))
    }

    // MARK: - Beside mocks, and as a query

    func testTheRunsRuleGoesFirstAndIsNotSaved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("snag-break-\(UUID().uuidString)/mocks.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var sent: [[String]] = []
        let store = MockStore(fileURL: file) { rules, _ in sent.append(rules.map(\.id)) }
        let target = MockRule.Target(bundleId: "com.shop", deviceId: "D1", appName: nil, deviceName: nil)
        let own = try store.save(MockRule(target: target, url: "https://api.test/cart"))
        let clientKey = try XCTUnwrap(target.clientKey)
        store.setTemporary(MockRule(id: "break", target: target, url: "https://api.test/cart"), clientKey: clientKey)
        XCTAssertEqual(sent.last, ["break", own.id])
        store.remove(id: own.id)
        store.appConnected(clientKey: clientKey)
        XCTAssertEqual(sent.last, ["break"])
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("\"break\""))
        store.setTemporary(nil, clientKey: clientKey)
        XCTAssertEqual(sent.last, [])
    }

    func testParsesQueriesAndRefusesUnknownKinds() throws {
        func parse(_ text: String) throws -> BreakQuery? { try BreakQuery.parse(Data(text.utf8)) }
        XCTAssertEqual(try parse(#"{"command":"break_start","id":"R1","changes":["null","TYPE"],"limit":5}"#),
                       .start(.init(id: "R1", changes: [.null, .type], limit: 5)))
        XCTAssertNil(try parse(#"{"command":"mocks"}"#))
        XCTAssertThrowsError(try parse(#"{"command":"break_start","id":"R1","changes":["odd"]}"#))
        XCTAssertThrowsError(try parse(#"{"command":"break_start"}"#))
        XCTAssertThrowsError(try parse(#"{"command":"break_mark","note":" "}"#))
    }
}
