import XCTest
@testable import Snag

@MainActor
final class RequestTimingTests: XCTestCase {

    private func info(timing: String?) throws -> SnagRequestInfo {
        let field = timing.map { #","timing":\#($0)"# } ?? ""
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(SnagRequestInfo.self, from: Data(
            #"{"url":"https://a.test/","requestMethod":"GET","statusCode":"200","startDate":1000,"endDate":1000.2\#(field)}"#.utf8))
    }

    private func brief(_ info: SnagRequestInfo) -> [Substring] {
        RequestBrief.markdown(
            info: info, id: "r", startedAt: Date(timeIntervalSince1970: 1_000), now: Date(), app: nil, bundleId: nil, device: nil,
            rules: SecretRules()).split(separator: "\n").filter { $0.hasPrefix("- Timing") }
    }

    func testCopiesThePhasesAndSurvivesARoundTrip() throws {
        let original = try info(timing: #"""
            [{"url":"https://u:secret@a.test/old?token=abc","phases":[{"name":"dns","start":1000,"end":1000.0125},{"name":"waiting","start":1000.0125,"end":1000.0129}]},
             {"url":"https://a.test/","reusedConnection":true,"phases":[{"name":"waiting","start":1000.02,"end":1000.14},{"name":"later","start":1000.14,"end":1000.2}]}]
            """#)
        let stored = try JSONDecoder().decode(SnagRequestInfo.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(stored.timing, original.timing)
        XCTAssertEqual(brief(original), [
            "- Timing of https://u:••••••••@a.test/old?token=••••••••: DNS 12.5 ms, waiting for the server <1 ms",
            "- Timing of https://a.test/: waiting for the server 120 ms, later 60 ms (used an open connection)",
        ])
    }

    func testAnOlderSDKSendsNoTiming() throws {
        XCTAssertNil(try info(timing: nil).timing)
        XCTAssertNil(try info(timing: "null").timing)
        XCTAssertEqual(brief(try info(timing: nil)), [])
    }

    func testRefusesTimesThatCannotBeDrawn() {
        for phase in [#"{"name":"dns","start":1001,"end":1000}"#, #"{"name":"dns","start":0,"end":1e20}"#] {
            XCTAssertThrowsError(try info(timing: #"[{"phases":[\#(phase)]}]"#), phase)
        }
    }

    // MARK: - Why a request was slow

    /// Phases one after another, in milliseconds.
    private func call(_ phases: KeyValuePairs<String, Double>?, ms: Double? = nil, status: String = "200", cached: Bool = false) -> SnagRequestInfo {
        let start = Date(timeIntervalSince1970: 1_000)
        var at = start
        let list = (phases ?? [:]).map { name, length in
            defer { at.addTimeInterval(length / 1_000) }
            return RequestTiming.Phase(name: name, start: at, end: at.addingTimeInterval(length / 1_000))
        }
        let total = ms ?? list.reduce(0) { $0 + $1.milliseconds }
        return SnagRequestInfo(
            url: "https://a.test/v1/cart", requestMethod: .get, statusCode: status, startDate: start,
            endDate: start.addingTimeInterval(total / 1_000),
            timing: phases == nil && !cached ? nil : [.init(fromCache: cached ? true : nil, phases: list)])
    }

    private var usual: [SnagRequestInfo] { [80, 100, 120].map { call(["waiting": $0, "download": 20]) } }

    func testASlowRequestNamesWhatTookTheTime() throws {
        let server = try XCTUnwrap(Slowdown(of: call(["waiting": 700, "download": 20]), earlier: usual))
        XCTAssertEqual(server.text, "6.0× slower than usual (120 ms): the server took 600 ms longer to answer")
        let connection = try XCTUnwrap(Slowdown(of: call(["dns": 60, "connect": 80, "tls": 90, "waiting": 100, "download": 20]), earlier: usual))
        XCTAssertEqual(connection.cause?.text(), "opening a new connection took 230 ms")
    }

    func testNoCauseIsNamedWhenItIsNotKnown() throws {
        let spread = try XCTUnwrap(Slowdown(of: call(["queued": 100, "connect": 100, "waiting": 200, "download": 120]), earlier: usual))
        XCTAssertNil(spread.cause)
        let unmeasured = try XCTUnwrap(Slowdown(of: call(nil, ms: 900), earlier: usual))
        XCTAssertNil(unmeasured.cause)
        XCTAssertNotNil(Slowdown(of: call(["waiting": 900]), earlier: usual.map { call(nil, ms: $0.duration! * 1_000) }))
    }

    func testAnswersFromTheCacheSayNothingAboutTheServer() {
        let cached = (0..<5).map { _ in call(nil, ms: 1, cached: true) }
        XCTAssertNil(Slowdown(of: call(["waiting": 300]), earlier: cached))
        XCTAssertNil(TimingComparison(a: cached[0], b: cached[1]))
    }

    // MARK: - Compare

    func testTwoRequestsCompareByPhase() throws {
        let timing = try XCTUnwrap(TimingComparison(
            a: call(["waiting": 100, "download": 20]), b: call(["connect": 30, "waiting": 500, "download": 20])))
        XCTAssertEqual(timing.markdown.suffix(6), [
            "- total: A 120 ms, B 550 ms", "- connect: A none, B 30 ms", "- waiting: A 100 ms, B 500 ms",
            "- download: A 20 ms, B 20 ms", "", "B was slower mostly because the server took 400 ms longer to answer.",
        ])
        let old = try XCTUnwrap(TimingComparison(a: call(nil, ms: 80), b: call(["waiting": 100])))
        XCTAssertEqual(old.rows.map(\.aMs), [80, nil])
        XCTAssertNil(old.cause)
    }

    func testRunsListOnlyEndpointsThatAreClearlySlower() throws {
        func run(_ name: String, _ infos: [SnagRequestInfo]) -> [RunComparison.Call] {
            infos.enumerated().map { .init(id: "\(name)\($0.offset)", info: $0.element) }
        }
        let slow = [700, 720, 5_000].map { call(["waiting": $0, "download": 20]) } + [call(["waiting": 9], status: "500")]
        let result = RunComparison(a: run("a", usual + [call(["waiting": 9], status: "500")]), b: run("b", slow), rules: SecretRules())
        let row = try XCTUnwrap(result.timing.first)
        XCTAssertEqual([row.aMs, row.bMs], [120, 740])
        XCTAssertEqual([row.callsA, row.callsB], [3, 3], "a failed call says nothing about the usual time")
        XCTAssertEqual(row.cause?.part, .server)
        XCTAssertTrue(result.isIdentical, "times differ on every run")
        XCTAssertTrue(result.markdown(a: .init(source: "A", requests: 4), b: .init(source: "B", requests: 4)).contains("Slower in one run"))

        let near = [100, 130, 190].map { call(["waiting": $0, "download": 20]) }
        XCTAssertEqual(RunComparison(a: run("a", usual), b: run("b", near), rules: SecretRules()).timing, [])
    }
}
