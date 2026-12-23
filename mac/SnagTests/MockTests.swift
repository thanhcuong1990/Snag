import XCTest
@testable import Snag

@MainActor
final class MockTests: XCTestCase {

    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("mocks.json") }
    private var sent: [(rules: [MockRuleMessage], clientKey: String)] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snag-mocks-\(UUID().uuidString)")
        sent = []
    }

    override func tearDown() async throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func makeStore() -> MockStore {
        MockStore(fileURL: file) { [unowned self] rules, key in sent.append((rules, key)) }
    }

    private let phone = MockRule.Target(bundleId: "com.shop", deviceId: "D1", appName: "Shop", deviceName: "Phone")
    private let tablet = MockRule.Target(bundleId: "com.shop", deviceId: "D2", appName: "Shop", deviceName: "Tablet")

    private func packet(
        status: String? = "200", headers: [String: String] = ["Content-Type": "application/json"],
        body: String = #"{"items":[1]}"#, truncated: Bool? = nil
    ) -> SnagPacket {
        let project = SnagProjectModel()
        project.bundleId = "com.shop"
        let device = SnagDeviceModel()
        device.deviceId = "D1"
        let info = SnagRequestInfo(
            url: "https://api.test/cart?page=1", requestMethod: .post, responseHeaders: headers,
            responseData: Data(body.utf8).base64EncodedString(), statusCode: status, responseBodyTruncated: truncated)
        return SnagPacket(id: "R1", requestInfo: info, project: project, device: device, receivedAt: Date())
    }

    private func run(
        _ json: String, store: MockStore, packet: SnagPacket? = nil, supported: Bool? = true, both: Bool = false
    ) throws -> [MockRow] {
        let parsed = try MockQuery.parse(Data(json.utf8))
        let query = try XCTUnwrap(parsed)
        let clients = (both ? [phone, tablet] : [phone]).map {
            MockQueryRunner.Client(target: $0, supportsMocks: supported)
        }
        return try MockQueryRunner(
            store: store, clients: clients, packet: { $0 == packet?.id ? packet : nil }, secrets: SecretVisibility.shared.rules
        ).run(query)
    }

    private func message(_ work: () throws -> Void) -> String? {
        do { try work(); return nil } catch { return error.localizedDescription }
    }

    // MARK: - Store

    func testEachAppGetsOnlyItsOwnRulesAndRemovedOnesAreWithdrawn() throws {
        let store = makeStore()
        let rule = try store.save(MockRule(target: phone, url: "https://api.test/a"))
        try store.save(MockRule(target: tablet, url: "https://api.test/b"))
        XCTAssertEqual(sent.map(\.clientKey), ["d1|com.shop", "d2|com.shop"])
        XCTAssertEqual(sent[0].rules.map(\.url), ["https://api.test/a"])

        store.setOn(false, id: rule.id)
        XCTAssertEqual(sent.last?.clientKey, "d1|com.shop")
        XCTAssertEqual(sent.last?.rules, [])
        XCTAssertEqual(store.onCount, 1)

        sent = []
        store.appConnected(clientKey: "d1|com.shop")
        XCTAssertTrue(sent.isEmpty)
        store.appConnected(clientKey: "d2|com.shop")
        XCTAssertEqual(sent.map(\.rules.count), [1])
    }

    func testSavedRulesComeBackTurnedOff() throws {
        try makeStore().save(MockRule(target: phone, url: "https://api.test/a", statusCode: 500, body: Data("x".utf8)))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let rule = try XCTUnwrap(makeStore().rules.first)
        XCTAssertEqual(rule.statusCode, 500)
        XCTAssertEqual(rule.body, Data("x".utf8))
        XCTAssertFalse(rule.isOn)
    }

    func testAFileThatCannotBeReadIsReportedAndKept() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let store = makeStore()
        XCTAssertNotNil(store.problem)
        try store.save(MockRule(target: phone, url: "https://api.test/a"))
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8))
    }

    // MARK: - Queries

    func testAddFromARequestCopiesItsResponseAndAppliesOverrides() throws {
        let store = makeStore()
        let source = packet(headers: ["Content-Type": "application/json", "Content-Encoding": "gzip", "content-length": "9"])
        let row = try run(#"{"command":"mock_add","from":"R1","statusCode":503,"delayMs":20}"#, store: store, packet: source)
        let rule = try XCTUnwrap(store.rules.first)
        XCTAssertEqual(row.first?.id, rule.id)
        XCTAssertEqual(rule.statusCode, 503)
        XCTAssertEqual(rule.method, "POST")
        XCTAssertEqual(rule.url, "https://api.test/cart?page=1")
        XCTAssertEqual(rule.headers, ["Content-Type": "application/json"])
        XCTAssertEqual(rule.body, Data(#"{"items":[1]}"#.utf8))

        let again = try run(#"{"command":"mock_add","from":"R1","body":"[]"}"#, store: store, packet: source)
        XCTAssertEqual(again.first?.id, rule.id)
        XCTAssertEqual(store.rules.count, 1)
    }

    func testAddRefusesAResponseItCannotCopy() {
        let store = makeStore()
        let add = #"{"command":"mock_add","from":"R1"}"#
        XCTAssertTrue(message { _ = try run(add, store: store, packet: packet(status: "---")) }?.contains("no response") == true)
        XCTAssertTrue(message { _ = try run(add, store: store, packet: packet(truncated: true)) }?.contains("did not capture all") == true)
        let bodyLeftOut = packet(headers: ["Content-Length": "13"], body: "")
        XCTAssertTrue(message { _ = try run(add, store: store, packet: bodyLeftOut) }?.contains("did not capture all") == true)
        XCTAssertTrue(message { _ = try run(add, store: store, packet: packet(), supported: false) }?.contains("Update its Snag SDK") == true)
        XCTAssertTrue(store.rules.isEmpty)
    }

    func testAddAsksForTheDeviceWhenTheAppIsOnTwo() throws {
        let store = makeStore()
        let add = #"{"command":"mock_add","bundle":"com.shop","url":"*/cart","body":"{}""#
        XCTAssertTrue(message { _ = try run(add + "}", store: store, both: true) }?.contains("more than one device") == true)
        let row = try run(add + #","device":"Tablet"}"#, store: store, both: true)
        XCTAssertEqual(row.first?.deviceId, "D2")
        XCTAssertEqual(store.rules.first?.headers, ["Content-Type": "application/json"])
    }

    func testQueriesNameWhatIsWrong() {
        let store = makeStore()
        let cases = [
            (#"{"command":"mock_add","url":"*/a"}"#, "bundle"),
            (#"{"command":"mock_add","bundle":"com.shop","url":"api.test/a"}"#, "must start with"),
            (#"{"command":"mock_add","bundle":"com.shop","url":"*/a","statusCode":99}"#, "between 200 and 599"),
            (#"{"command":"mock_add","bundle":"com.shop","url":"*/a","headers":{"X":"é"}}"#, "header"),
            (#"{"command":"mock_add","bundle":"com.shop","url":"*/a","status":"500"}"#, "status"),
            (#"{"command":"mock_set","id":"nope","on":true}"#, "No mock has id"),
            (#"{"command":"mock_remove"}"#, "needs the mock’s"),
        ]
        for (json, expected) in cases {
            let text = message { _ = try run(json, store: store) }
            XCTAssertTrue(text?.contains(expected) == true, "\(json): \(text ?? "no error")")
        }
    }

    // MARK: - Editing

    func testEditingKeepsJSONValuesAndKeyOrder() throws {
        let body = #"{"b":1.10,"a":["x, {y}","\"q\""],"e":{},"n":12345678901234567890}"#
        let rule = MockRule(target: phone, url: "*/a", headers: ["Content-Type": "application/json"], body: Data(body.utf8))
        let draft = MockRuleDraft(rule)
        XCTAssertTrue(draft.body.hasPrefix("{\n  \"b\": 1.10,\n  \"a\": [\n    \"x, {y}\","))
        XCTAssertTrue(draft.body.contains("\"e\": {}"))
        XCTAssertTrue(draft.body.contains("12345678901234567890"))
        var edited = draft
        edited.headers = "X-Test"
        XCTAssertTrue(message { _ = try edited.makeRule() }?.contains("no colon") == true)
    }

    @MainActor func testABodyWhoseStringStartsWithACombiningMarkOpensInTheEditor() {
        let rule = MockRule(
            target: .init(bundleId: "a", deviceId: "b"), url: "https://a.com", statusCode: 200, headers: [:],
            body: Data("{\"a\":\"\u{0301}}}}\"}".utf8), delayMs: 0)
        XCTAssertEqual(Array(MockRuleDraft(rule).body.unicodeScalars), Array("{\n  \"a\": \"\u{0301}}}}\"\n}".unicodeScalars))
    }
}
