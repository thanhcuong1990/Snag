import XCTest
@testable import Snag

/// Starts tasks the way `SnagController` does, without a desktop app.
private final class Starter: SnagSessionInjectorDelegate {
    func sessionInjector(_ injector: SnagSessionInjector, startOf task: URLSessionTask) -> SnagSimulator.Start {
        SnagSimulator.shared.start(task)
    }
    func sessionInjector(_ injector: SnagSessionInjector, didStart dataTask: URLSessionTask) {}
    func sessionInjector(_ injector: SnagSessionInjector, didReceiveResponse dataTask: URLSessionTask, response: URLResponse) {}
    func sessionInjector(_ injector: SnagSessionInjector, didReceiveData dataTask: URLSessionTask, data: Data) {}
    func sessionInjector(_ injector: SnagSessionInjector, didFinish dataTask: URLSessionTask, error: String?) {}
}

final class SnagSimulatorTests: XCTestCase {

    private static let starter = Starter()
    private static let injector = SnagSessionInjector(delegate: starter)
    private static let installed: Void = {
        SnagMockURLProtocol.install()
        injector.install()
    }()
    private let source = NSObject()
    private var simulator: SnagSimulator { .shared }

    override func setUp() { _ = Self.installed }
    override func tearDown() { simulator.removeAll(from: ObjectIdentifier(source)) }

    private func set(_ badDay: SnagBadDay) {
        simulator.set(SnagSimulation(badDay: badDay), from: ObjectIdentifier(source))
    }

    private func replay(_ entries: [SnagReplay.Entry], asksServer: Bool = false) {
        simulator.set(SnagSimulation(replay: SnagReplay(id: "s", entries: entries, asksServer: asksServer)), from: ObjectIdentifier(source))
    }

    private func entry(
        _ status: Int, _ url: String, _ method: String = "GET", hash: String? = nil, operation: String? = nil, body: String = "", delayMs: Int = 0
    ) -> SnagReplay.Entry {
        SnagReplay.Entry(
            method: method, url: url, operation: operation, requestHash: hash, statusCode: status, headers: [:], body: Data(body.utf8), delayMs: delayMs)
    }

    private func request(_ url: String, _ method: String = "GET", body: String? = nil, timeout: TimeInterval = 60) throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)), timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body.map { Data($0.utf8) }
        return request
    }

    private func outcome(_ url: String, _ method: String = "GET", body: String? = nil) throws -> String {
        switch simulator.plan(for: try request(url, method, body: body), roll: { 99 })?.outcome {
        case .recorded(let entry): String(entry.statusCode)
        case .some(let other): "\(other)"
        case nil: "server"
        }
    }

    // MARK: - The Android SDK runs the same cases

    func testBadDaySplitsRequestsByPercent() throws {
        set(SnagBadDay(url: "*/v1/*", lostPercent: 10, errorPercent: 20, statusCodes: [503], delayMs: 40))
        let cart = try request("https://a.test/v1/cart?x=1")
        XCTAssertEqual(simulator.plan(for: cart) { 9 }, SnagPlan(delayMs: 40, outcome: .lost))
        XCTAssertEqual(simulator.plan(for: cart) { 10 }, SnagPlan(delayMs: 40, outcome: .status(503)))
        XCTAssertEqual(simulator.plan(for: cart) { 29 }, SnagPlan(delayMs: 40, outcome: .status(503)))
        XCTAssertEqual(simulator.plan(for: cart) { 30 }, SnagPlan(delayMs: 40, outcome: .server))
        XCTAssertNil(simulator.plan(for: try request("https://a.test/v2/cart")) { 0 })
        XCTAssertNil(simulator.plan(for: try request("http://localhost:8081/v1/index")) { 0 }, "the development server must keep working")
    }

    func testReplayAnswersInOrderThenRepeatsTheLast() throws {
        replay([entry(200, "https://a.test/cart?b=2&a=1"), entry(201, "https://a.test/cart?a=1&b=2"), entry(500, "https://a.test/cart")])
        let url = "https://a.test/cart?a=1&b=2#top"
        XCTAssertEqual(try (0..<3).map { _ in try outcome(url) }, ["200", "201", "201"])
        XCTAssertEqual(try outcome("https://a.test/cart"), "500")
        XCTAssertEqual(try outcome(url, "DELETE"), "notRecorded")
        XCTAssertEqual(try outcome("https://a.test/other"), "notRecorded")
    }

    func testReplayPrefersTheSameBody() throws {
        // SHA-256 of "one"
        let one = "7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed"
        replay([entry(200, "https://a.test/add", "POST", hash: "other"), entry(201, "https://a.test/add", "POST", hash: one)])
        XCTAssertEqual(try outcome("https://a.test/add", "POST", body: "one"), "201")
        XCTAssertEqual(try outcome("https://a.test/add", "POST", body: "new time 5"), "200")
    }

    func testReplayKeepsGraphQLOperationsApart() throws {
        let url = "https://a.test/graphql"
        replay([entry(200, url, "POST", operation: "Cart"), entry(201, url, "POST", operation: "CartItems")])
        XCTAssertEqual(try outcome(url, "POST", body: #"{"query":"query CartItems { id }"}"#), "201")
        XCTAssertEqual(try outcome(url, "POST", body: #"{"operationName":"Cart"}"#), "200")
        XCTAssertEqual(try outcome(url, "POST", body: #"{"operationName":"Wishlist"}"#), "notRecorded")
    }

    // MARK: - Real tasks

    private static func load(_ request: URLRequest) async throws -> (body: String, status: Int, seconds: Double) {
        let started = Date()
        let (data, response) = try await URLSession(configuration: .default).data(for: request)
        return (String(decoding: data, as: UTF8.self), try XCTUnwrap(response as? HTTPURLResponse).statusCode, Date().timeIntervalSince(started))
    }

    private static func failure(_ request: URLRequest) async -> URLError.Code? {
        do {
            _ = try await load(request)
            return nil
        } catch {
            return (error as? URLError)?.code
        }
    }

    func testTasksFollowTheReplayAfterItsDelay() async throws {
        replay([entry(200, "https://mock.invalid/a", body: "first", delayMs: 300), entry(404, "https://mock.invalid/a", body: "second")])
        let first = try await Self.load(request("https://mock.invalid/a"))
        XCTAssertEqual(first.body, "first")
        XCTAssertGreaterThanOrEqual(first.seconds, 0.3)
        let second = try await Self.load(request("https://mock.invalid/a"))
        XCTAssertEqual(second.status, 404)
        let missing = await Self.failure(try request("https://mock.invalid/b"))
        XCTAssertEqual(missing, .resourceUnavailable)
    }

    func testTasksLoseTheirConnectionTimeOutAndGetErrors() async throws {
        set(SnagBadDay(lostPercent: 100, errorPercent: 0, statusCodes: [], delayMs: 0))
        let lost = await Self.failure(try request("https://mock.invalid/a"))
        XCTAssertEqual(lost, .networkConnectionLost)
        set(SnagBadDay(lostPercent: 0, errorPercent: 0, statusCodes: [], delayMs: 5_000))
        let slow = await Self.failure(try request("https://mock.invalid/a", timeout: 0.3))
        XCTAssertEqual(slow, .timedOut)
        set(SnagBadDay(lostPercent: 0, errorPercent: 100, statusCodes: [429], delayMs: 0))
        let limited = try await Self.load(request("https://mock.invalid/a"))
        XCTAssertEqual(limited.status, 429)
    }

    func testATaskSuspendedDuringItsDelayStillStarts() async throws {
        replay([entry(200, "https://mock.invalid/a", delayMs: 300)])
        let finished = expectation(description: "The request has finished")
        let task = URLSession(configuration: .default).dataTask(with: try request("https://mock.invalid/a")) { _, _, _ in finished.fulfill() }
        task.resume()
        task.suspend()
        task.resume()
        await fulfillment(of: [finished], timeout: 5)
    }

    /// The system sends these from another process, so no condition reaches them.
    func testBackgroundTasksFollowNoCondition() throws {
        set(SnagBadDay(lostPercent: 100, errorPercent: 0, statusCodes: [], delayMs: 40))
        let session = URLSession(configuration: .background(withIdentifier: UUID().uuidString))
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: try request("https://mock.invalid/a"))
        SnagTaskRequest.capture(task)
        XCTAssertEqual(simulator.start(task), .now)
        XCTAssertNil(SnagSimulator.plan(of: task))
    }

    func testCancellingEndsTheDelay() async throws {
        set(SnagBadDay(lostPercent: 0, errorPercent: 0, statusCodes: [], delayMs: 20_000))
        let url = try request("https://mock.invalid/a")
        let started = Date()
        let load: @Sendable () async -> URLError.Code? = { await SnagSimulatorTests.failure(url) }
        let task = Task(operation: load)
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let code = await task.value
        XCTAssertEqual(code, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testARequestWithoutAUsableTimeoutKeepsItsPlan() throws {
        set(SnagBadDay(lostPercent: 100, errorPercent: 0, statusCodes: [], delayMs: 40))
        for timeout in [TimeInterval.nan, -.infinity, .infinity] {
            XCTAssertEqual(simulator.plan(for: try request("https://a.test/a", timeout: timeout)), SnagPlan(delayMs: 40, outcome: .lost))
        }
    }
}
