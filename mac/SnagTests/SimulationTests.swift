import XCTest
@testable import Snag

@MainActor
final class SimulationTests: XCTestCase {

    private var folder: URL!
    private var sent: [(message: SimulationMessage, clientKey: String)] = []
    private let phone = MockRule.Target(bundleId: "com.shop", deviceId: "D1", appName: "Shop", deviceName: "Phone")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snag-sessions-\(UUID().uuidString)")
        sent = []
    }

    override func tearDown() async throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func makeStore() -> SimulationStore {
        SimulationStore(files: SessionFiles(folder: folder)) { [unowned self] message, key in sent.append((message, key)) }
    }

    private func call(
        _ url: String, method: RequestMethod = .get, request: String? = nil, status: String? = "200", type: String = "application/json",
        body: Data = Data("{}".utf8), headers: [String: String] = [:], truncated: Bool? = nil, mockId: String? = nil
    ) -> RunComparison.Call {
        RunComparison.Call(id: url, info: SnagRequestInfo(
            url: url, requestBody: request.map { Data($0.utf8).base64EncodedString() }, requestMethod: method,
            responseHeaders: headers.merging(["Content-Type": type]) { $1 }, responseData: body.base64EncodedString(), statusCode: status,
            startDate: Date(), endDate: status == nil ? nil : Date(), responseBodyTruncated: truncated, mockId: mockId))
    }

    private func session(_ calls: [RunComparison.Call]) throws -> SavedSession {
        try SavedSession(name: "Checkout", app: "Shop", bundleId: "com.shop", calls: calls)
    }

    // MARK: - Conditions

    func testBadDayAndReplayAreSentTogetherAndNothingIsSentTwice() throws {
        let store = makeStore()
        let day = BadDay(lostPercent: 20)
        try store.setBadDay(day, for: phone)
        try store.setBadDay(day, for: phone)
        XCTAssertEqual(sent.count, 1, "the same setting must not restart a replay")
        let saved = try session([call("https://a.test/cart")])
        store.setReplay(.init(session: saved, asksServer: true), for: phone)
        XCTAssertEqual(sent.last?.message, SimulationMessage(
            badDay: day, replay: ReplayMessage(id: saved.info.id, entries: saved.entries, asksServer: true)))

        sent = []
        store.appConnected(clientKey: "d2|com.shop")
        XCTAssertTrue(sent.isEmpty)
        store.appConnected(clientKey: "d1|com.shop")
        XCTAssertEqual(sent.map(\.clientKey), ["d1|com.shop"])

        store.turnAllOff()
        XCTAssertEqual(sent.last?.message, SimulationMessage())
        XCTAssertTrue(store.active.isEmpty)
        sent = []
        store.setReplay(nil, for: phone)
        XCTAssertTrue(sent.isEmpty)
    }

    func testBadDayRefusesSettingsThatCannotWork() {
        func message(_ day: BadDay) -> String? {
            do { try day.validate(); return nil } catch { return error.message }
        }
        XCTAssertNil(message(BadDay(url: "*/cart", lostPercent: 50, errorPercent: 50, statusCodes: [429])))
        XCTAssertNotNil(message(BadDay()))
        XCTAssertNotNil(message(BadDay(errorPercent: 10)))
        XCTAssertNotNil(message(BadDay(lostPercent: 60, errorPercent: 50, statusCodes: [500])))
        XCTAssertNotNil(message(BadDay(errorPercent: 10, statusCodes: [200])))
        XCTAssertNotNil(message(BadDay(url: "/cart", lostPercent: 10)))
    }

    // MARK: - Sessions

    func testASessionKeepsCompleteResponsesInOrder() throws {
        let saved = try session([
            call("https://a.test/pic.png", type: "image/png", body: Data([1, 2])),
            call("https://a.test/add", method: .post, request: "one", headers: ["Content-Encoding": "gzip", "X-Id": "7"]),
            call("https://a.test/cut", truncated: true), call("https://a.test/open", status: nil), call("https://a.test/lost", status: "ERR"),
            call("https://a.test/mock", mockId: "m"),
            call("https://a.test/graphql", method: .post, request: #"{"operationName":"Cart","query":"query Cart { id }"}"#),
        ])
        XCTAssertEqual(saved.entries.map(\.url), ["https://a.test/pic.png", "https://a.test/add", "https://a.test/graphql"])
        XCTAssertEqual(saved.info.skipped, 3)
        XCTAssertEqual(saved.entries[1].requestHash, "7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed")
        XCTAssertEqual(saved.entries[1].headers, ["Content-Type": "application/json", "X-Id": "7"])
        XCTAssertNil(saved.entries[0].requestHash)
        XCTAssertEqual(saved.entries.map(\.operation), [nil, nil, "Cart"])
        XCTAssertThrowsError(try session([call("https://a.test/open", status: nil)]))
    }

    func testMediaGivesWayWhenASessionIsTooLarge() throws {
        let big = Data(count: SavedSession.maxBodyBytes - 1)
        let saved = try session([call("https://a.test/a.png", type: "image/png", body: big), call("https://a.test/cart")])
        XCTAssertEqual(saved.entries.map(\.url), ["https://a.test/cart"])
        XCTAssertEqual(saved.info.skipped, 1)
        XCTAssertThrowsError(try session([call("https://a.test/1", body: big), call("https://a.test/2", body: big)]))
    }

    func testSessionsArePrivateOutliveARestartAndEndTheirReplayWhenDeleted() throws {
        let saved = try session([call("https://a.test/cart")])
        try SessionFiles(folder: folder).write(saved)
        let store = makeStore()
        XCTAssertEqual(store.sessions, [saved.info])
        XCTAssertEqual(try store.files.entries(of: saved.info.id), saved.entries)
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let path = folder.appendingPathComponent(file).path
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
        }
        store.setReplay(.init(session: saved, asksServer: false), for: phone)
        try store.removeSession(id: saved.info.id)
        XCTAssertEqual(sent.last?.message, SimulationMessage())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    // MARK: - Queries

    private func parse(_ json: String) throws -> SimulationQuery? { try SimulationQuery.parse(Data(json.utf8), now: Date()) }

    func testQueriesAreRead() throws {
        let app = SimulationQuery.App(bundle: "com.shop", device: nil)
        XCTAssertEqual(
            try parse(#"{"command":"bad_day","bundle":"com.shop","errorPercent":50,"statusCodes":[429],"delayMs":10}"#),
            .badDay(app, BadDay(errorPercent: 50, statusCodes: [429], delayMs: 10)))
        XCTAssertEqual(try parse(#"{"command":"bad_day","bundle":"com.shop","on":false}"#), .badDay(app, nil))
        XCTAssertEqual(try parse(#"{"command":"replay","bundle":"com.shop","session":"S"}"#), .replay(app, session: "S", asksServer: false))
        XCTAssertNil(try parse(#"{"command":"requests"}"#))
        for bad in [#"{"command":"bad_day","delayMs":10}"#, #"{"command":"bad_day","bundle":"a"}"#, #"{"command":"replay","bundle":"a"}"#,
                    #"{"command":"bad_day","bundle":"a","errorPercent":5,"statusCodes":["500"]}"#, #"{"command":"session_remove"}"#] {
            XCTAssertThrowsError(try parse(bad), bad)
        }
    }

    func testAnAppWithAnOldSDKIsRefused() throws {
        func runner(_ supported: Bool?) -> SimulationQueryRunner {
            SimulationQueryRunner(store: makeStore(), clients: MockQueryRunner(
                store: .shared, clients: [.init(target: phone, supportsMocks: true, supportsSimulation: supported)],
                packet: { _ in nil }, secrets: SecretRules()))
        }
        let app = SimulationQuery.App(bundle: "com.shop", device: nil)
        XCTAssertThrowsError(try runner(false).set(BadDay(lostPercent: 5), for: app)) {
            XCTAssertTrue($0.localizedDescription.contains("Update its Snag SDK"))
        }
        XCTAssertEqual(try runner(true).set(BadDay(lostPercent: 5), for: app).on.map(\.badDaySummary), ["5% lost"])
        XCTAssertNoThrow(try runner(false).set(nil, for: app), "an app that went back to an old SDK can still be turned off")
        XCTAssertEqual(try runner(nil).set(BadDay(lostPercent: 5), for: app).on.map(\.appSeen), [false])
    }
}
