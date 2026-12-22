import XCTest
@testable import Snag

final class RequestComparisonTests: XCTestCase {

    private func info(
        url: String? = "https://api.test/items", headers: [String: String]? = nil, body: String? = nil,
        type: String = "application/json", status: String = "200"
    ) -> SnagRequestInfo {
        SnagRequestInfo(
            url: url, requestHeaders: headers, requestMethod: .get, responseHeaders: ["Content-Type": type],
            responseData: body.map { Data($0.utf8).base64EncodedString() }, statusCode: status,
            startDate: Date(timeIntervalSince1970: 0), endDate: Date(timeIntervalSince1970: 1))
    }

    private func differences(
        _ a: SnagRequestInfo, _ b: SnagRequestInfo, _ part: RequestComparison.Part, rules: SecretRules? = nil
    ) -> [String] {
        let section = RequestComparison(a: a, b: b, rules: rules).sections.first { $0.part == part }
        return (section?.differences ?? []).map { "\($0.path) \($0.a ?? "-") \($0.b ?? "-")" }
    }

    func testJSONReportsPathsAndIgnoresKeyOrder() {
        let a = info(body: #"{"id":1,"user":{"name":"An","a.b":true},"gone":null}"#)
        let b = info(body: #"{"user":{"a.b":1,"name":"An"},"id":"1"}"#)
        XCTAssertEqual(differences(a, b, .responseBody), [
            #"$.gone null -"#, #"$.id 1 "1""#, #"$.user["a.b"] true 1"#,
        ])
    }

    func testInsertedArrayItemDoesNotShiftTheRest() {
        let a = info(body: #"[{"id":1},{"id":2},{"id":3}]"#)
        let b = info(body: #"[{"id":1},{"id":9},{"id":2},{"id":3}]"#)
        XCTAssertEqual(differences(a, b, .responseBody), [#"$[1] - {"id":9}"#])
        XCTAssertEqual(differences(info(body: "[1,1]"), info(body: "[1]"), .responseBody), ["$[1] 1 -"])
    }

    func testChangedSecretsAreReportedButMasked() {
        let a = info(
            url: "https://api.test/items?token=aaa", headers: ["Authorization": "Bearer one-secret"],
            body: #"{"accessToken":"first","nested":{"password":"p1"}}"#)
        let b = info(
            url: "https://api.test/items?token=bbb", headers: ["authorization": "Bearer two-secret"],
            body: #"{"accessToken":"second"}"#)
        let rules = SecretRules()
        XCTAssertEqual(differences(a, b, .query, rules: rules), ["token •••••••• ••••••••"])
        XCTAssertEqual(differences(a, b, .requestHeaders, rules: rules).count, 1)
        let all = RequestComparison.Part.allCases.flatMap { differences(a, b, $0, rules: rules) }.joined()
        for secret in ["aaa", "bbb", "secret", "first", "second", "p1"] {
            XCTAssertFalse(all.contains(secret), "\(secret) leaked in \(all)")
        }
    }

    func testRepeatedQueryParametersAndEncodingCompareByMeaning() {
        let a = info(url: "https://api.test/items?tag=a&tag=b&q=red+sofa")
        let b = info(url: "https://api.test/items?q=red%20sofa&tag=a&tag=c")
        XCTAssertEqual(differences(a, b, .query), ["tag b c"])
    }

    func testLongValuesShowTheTextAroundTheirFirstDifference() throws {
        let shared = String(repeating: "x", count: 5_000)
        let found = differences(info(body: "\"\(shared)END1\""), info(body: "\"\(shared)END2\""), .responseBody)
        let line = try XCTUnwrap(found.first)
        XCTAssertTrue(line.contains("END1") && line.contains("END2"), line)
        XCTAssertLessThan(line.count, 200)
    }

    func testBodyKindsThatDifferAreOneDifference() {
        let json = info(body: #"{"ok":true}"#), html = info(body: "<h1>502</h1>", type: "text/html", status: "502")
        XCTAssertEqual(differences(json, html, .responseBody), [#"body {"ok":true} <h1>502</h1>"#])
        XCTAssertEqual(differences(json, info(), .responseBody), [#"body {"ok":true} -"#])
        XCTAssertEqual(differences(json, html, .summary), ["status 200 502"])
    }

    func testLimitCountsWhatItLeavesOut() throws {
        let a = info(body: "[1,2,3,4,5]"), b = info(body: "[6,7,8,9,0]")
        let section = try XCTUnwrap(RequestComparison(a: a, b: b, rules: nil, limit: 2).sections.last)
        XCTAssertEqual(section.differences.count, 2)
        XCTAssertEqual(section.omitted, 3)
    }

    func testIdenticalRequestsAndAbsentParts() {
        let comparison = RequestComparison(a: info(), b: info(), rules: nil)
        XCTAssertTrue(comparison.isIdentical)
        XCTAssertEqual(comparison.sections.first { $0.part == .requestBody }?.state, .absent)
    }
}
