import XCTest
@testable import Snag

final class TrafficCheckTests: XCTestCase {

    private var nextId = 0

    /// Times are seconds after a fixed moment.
    private func call(
        _ url: String, at start: Double, took: Double? = 0.1, method: RequestMethod = .get, status: String = "200",
        body: String = "{}", request: String? = nil, headers: [String: String] = [:], error: String? = nil, mockId: String? = nil
    ) -> RunComparison.Call {
        nextId += 1
        let zero = Date(timeIntervalSince1970: 1_800_000_000)
        return RunComparison.Call(id: "\(nextId)", info: SnagRequestInfo(
            url: url, requestBody: request.map { Data($0.utf8).base64EncodedString() }, requestMethod: method,
            responseHeaders: ["Content-Type": "application/json"].merging(headers) { $1 },
            responseData: Data(body.utf8).base64EncodedString(), statusCode: took == nil ? nil : status,
            startDate: zero.addingTimeInterval(start), endDate: took.map { zero.addingTimeInterval(start + $0) },
            mockId: mockId, error: error))
    }

    private func check(_ calls: [RunComparison.Call]) -> [TrafficCheck.Finding] {
        TrafficCheck(calls, rules: SecretRules()).findings
    }

    private let api = "https://api.test"

    func testOrdinaryTrafficHasNoFindings() {
        XCTAssertEqual(check([
            call(api + "/home", at: 0), call(api + "/cart", at: 0.05), call(api + "/home", at: 20),
            call(api + "/items/1", at: 30, took: nil), call("http://192.168.1.4:3000/home", at: 40),
            call("http://localhost:8081/status", at: 41),
        ]), [])
    }

    func testFailuresLeaveOutCancelledPendingAndMockedRequests() {
        let found = check([
            call(api + "/cart", at: 0, status: "500"), call(api + "/cart", at: 5), call(api + "/cart", at: 10, status: "ERR", error: "Host not found"),
            call(api + "/cart", at: 12, status: "---"), call(api + "/cart", at: 15, took: nil), call(api + "/cart", at: 20, status: "503", mockId: "m"),
            call(api + "/home", at: 25, status: "ERR", error: "cancelled (NSURLErrorDomain -999)"),
        ])
        XCTAssertEqual(found.map(\.kind), [.failing])
        XCTAssertEqual(found.first?.message { $0 }, "3 of 5 failed: 500, no response")
    }

    func testSameRequestWithinASecondIsADuplicateUnlessItsBodyDiffers() {
        let found = check([
            call(api + "/cart", at: 0, method: .post, request: "a"), call(api + "/cart", at: 0.3, method: .post, request: "b"),
            call(api + "/cart", at: 0.9, method: .post, request: "a"), call(api + "/cart", at: 3, method: .post, request: "a"),
        ])
        XCTAssertEqual(found.map(\.kind), [.duplicate])
        XCTAssertEqual(found.first?.ids, ["3"])
    }

    func testOneRequestPerItemNeedsManyItemsAtOnce() {
        let burst = (0..<6).map { call(api + "/items/\($0)", at: Double($0) * 0.1) }
        XCTAssertEqual(check(burst).map(\.kind), [.oneByOne])
        XCTAssertEqual(check((0..<6).map { call(api + "/items/\($0)", at: Double($0) * 5) }), [])
    }

    func testPollingIsReportedWithItsInterval() {
        let found = check((0..<25).map { call(api + "/status", at: Double($0) * 9) })
        XCTAssertEqual(found.map(\.kind), [.frequent])
        XCTAssertEqual(found.first?.count, 25)
        XCTAssertEqual(found.first?.milliseconds, 9_000)
    }

    func testTheSameResponseAgainCountsOnlyWhatWasDownloadedForNothing() {
        let body = String(repeating: "x", count: 2_000)
        let found = check([0, 10, 20].map { call(api + "/home", at: $0, body: body) } + [call(api + "/home", at: 30, body: "new" + body)])
        XCTAssertEqual(found.map(\.kind), [.unchanged])
        XCTAssertEqual(found.first?.bytes, 4_000)
    }

    func testRequestsThatWaitForEachOther() {
        let chain = [call(api + "/a", at: 0, took: 0.2), call(api + "/b", at: 0.21, took: 0.2), call(api + "/c", at: 0.42, took: 0.2)]
        let found = check(chain)
        XCTAssertEqual(found.map(\.kind), [.sequential])
        XCTAssertEqual(found.first?.milliseconds, 620)
        XCTAssertEqual(found.first?.path?.map(\.path), ["/a", "/b", "/c"])
        XCTAssertEqual(check(chain + [call(api + "/other", at: 0.1, took: 0.5)]), [], "something else ran at the same time")
    }

    func testSlowUsesTheMedianSoOneSlowCallIsNotReported() {
        XCTAssertEqual(check([0.2, 3, 0.2].enumerated().map { call(api + "/home", at: Double($0) * 10, took: $1) }), [])
        XCTAssertEqual(check([1.5, 3, 0.2].enumerated().map { call(api + "/home", at: Double($0) * 10, took: $1) }).map(\.milliseconds), [1_500])
    }

    func testLargeResponseCountsTheSizeTheServerSentWhenTheBodyWasCut() {
        let found = check([call(api + "/feed", at: 0, headers: ["Content-Length": "2097152"])])
        XCTAssertEqual(found.map(\.kind), [.large])
        XCTAssertEqual(found.first?.message { $0 }, "Up to 2.0 MB")
        XCTAssertEqual(check([call("https://img.test/a.png", at: 0, headers: ["Content-Type": "image/png", "Content-Length": "700000"])]), [])
    }

    func testUnsafeRequestsNameTheParameterButNotItsValue() {
        let found = check([call("http://api.test/me?access_token=abc123&page=1&device_id=9", at: 0)])
        XCTAssertEqual(found.map(\.kind), [.insecure, .secretInURL])
        XCTAssertEqual(found.last?.values, ["access_token"])
        XCTAssertFalse(TrafficCheck([call("http://api.test/me?access_token=abc123", at: 0)], rules: SecretRules()).markdown(source: "App").contains("abc123"))
    }

    func testARequestWithAnImpossibleDateIsRefused() throws {
        func decode(end: String) throws -> SnagRequestInfo {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try decoder.decode(SnagRequestInfo.self, from: Data(#"{"url":"https://a.com/x","startDate":0,"endDate":\#(end)}"#.utf8))
        }
        XCTAssertThrowsError(try decode(end: "1e300"))
        // A clock in milliseconds is wrong but must still be shown.
        let info = try decode(end: "1766480000000")
        _ = TrafficCheck([RunComparison.Call(id: "1", info: info)], rules: SecretRules())
        XCTAssertEqual(info.endDate?.timeIntervalSince1970, 1_766_480_000_000)
    }
}
