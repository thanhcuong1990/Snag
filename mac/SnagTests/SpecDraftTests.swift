import XCTest
@testable import Snag

final class SpecDraftTests: XCTestCase {

    private func call(
        _ url: String, _ method: RequestMethod = .get, sent: String? = nil, sentType: String = "application/json",
        headers: [String: String] = [:], got: String = "", type: String = "application/json; charset=utf-8", status: String = "200"
    ) -> RunComparison.Call {
        RunComparison.Call(id: UUID().uuidString, info: SnagRequestInfo(
            url: url, requestHeaders: headers.merging(["Content-Type": sentType]) { $1 }, requestBody: sent.map { Data($0.utf8).base64EncodedString() },
            requestMethod: method, responseHeaders: ["Content-Type": type],
            responseData: Data(got.utf8).base64EncodedString(), statusCode: status, startDate: Date(), endDate: Date()))
    }

    private func problems(_ calls: [RunComparison.Call], in draft: SpecDraft) throws -> [String] {
        SpecCheck(calls, spec: try OpenAPISpec(data: Data(draft.yaml.utf8))).findings.map { "\($0.endpoint.path) \($0.mismatch.kind.rawValue) \($0.mismatch.path)" }
    }

    func testEveryResponseFitsTheDraftMadeFromIt() throws {
        let calls = [
            call("https://a.test/v1/users/7?page=1", got: #"{"id": 7, "tags": [], "name": "Ann", "score": 1, "odd": 1}"#),
            call("https://a.test/v1/users/8?page=x", got: #"{"id": 5000000000, "tags": [{"a": null}, {"a": 1.5, "b": true}], "name": null, "odd": "x"}"#),
            call("https://a.test/v1/users/9", got: #"{"error": "none"}"#, status: "404"),
            call("https://a.test/v1/users/9", .delete, status: "204"),
            call("https://a.test/v1/list", got: #"[null, [1, "2"], {"yes": 1, "a: b #\"\n": 2, "null": {}}]"#),
            call("https://b.test/health", got: "\"ok\""),
        ]
        let draft = SpecDraft(calls, title: "Shop: \"1\" # test")
        XCTAssertEqual(draft.endpoints.map { "\($0.method) \($0.path) \($0.requests)" },
                       ["GET /health 1", "GET /v1/list 1", "DELETE /v1/users/{id} 1", "GET /v1/users/{id} 3"])
        XCTAssertEqual(try problems(calls, in: draft), [])
        XCTAssertEqual(try OpenAPISpec(data: Data(draft.yaml.utf8)).title, "Shop: \"1\" # test")
        let changed = call("https://a.test/v1/users/7", got: #"{"id": "7", "name": 1}"#)
        XCTAssertEqual(try problems([changed], in: draft), ["/v1/users/{id} type $.id", "/v1/users/{id} type $.name"])
    }

    func testAFieldIsRequiredOnlyAfterEnoughObjectsHadIt() throws {
        let few = SpecDraft([call("https://a.test/a", got: #"[{"x": 1}, {"x": 1}, {"x": 1}, {"x": 1}]"#)], title: "")
        XCTAssertFalse(few.yaml.contains("required:"))
        let many = SpecDraft([call("https://a.test/a", got: #"[{"x": 1}, {"x": 1}, {"x": 1}, {"x": null, "y": 1}, {"x": 1}]"#)], title: "")
        XCTAssertEqual(try problems([call("https://a.test/a", got: "[{}]")], in: many), ["/a missing $[].x"])
    }

    func testHoldsNoValues() {
        let secret = "s3cr3t"
        let id = "0f8fad5b-d9cb-469f-a165-70867728950e"
        let draft = SpecDraft([
            call("https://a.test/users/\(id)?token=\(secret)", .post, sent: "user=\(secret)&n=1", sentType: "application/x-www-form-urlencoded",
                 headers: ["authorization": "Bearer \(secret)"], got: #"{"token": "s3cr3t", "at": "2026-01-02T03:04:05Z", "by": {"64f1c0ffee12ab34cd56ef78": 1}}"#),
        ], title: "A")
        for value in [secret, id, "64f1c0ffee12ab34cd56ef78", "2026-01-02"] { XCTAssertFalse(draft.yaml.contains(value), value) }
        for name in ["bearerAuth", "name: token", "user:", "additionalProperties:", "date-time", "uuid"] {
            XCTAssertTrue(draft.yaml.contains(name), name)
        }
    }

    func testRecognisesDatesOnlyWhenAllOfThemAre() {
        func format(_ values: String...) -> String? {
            let yaml = SpecDraft(values.map { call("https://a.test/a", got: "\"\($0)\"") }, title: "").yaml
            return yaml.firstMatch(of: /format: (.+)/).map { String($0.1) }
        }
        XCTAssertEqual(format("2026-01-02T03:04:05Z", "2026-01-02T03:04:05.123456+07:00", "2026-01-02T03:04:05-08:00"), "date-time")
        XCTAssertEqual(format("2026-01-02"), "date")
        XCTAssertEqual(format("https://a.test/x.png"), "uri")
        XCTAssertNil(format("2026-01-02", "soon"))
        XCTAssertNil(format("2026-01-02T03:04:05"))
        XCTAssertNil(format("2026-01-02T03:04:05.Z"))
        XCTAssertNil(format(""))
    }

    func testNamesPathParameters() {
        func path(_ text: String) -> String { SpecDraft.template(text.split(separator: "/").map(String.init)).text }
        XCTAssertEqual(path("users/7"), "/users/{id}")
        XCTAssertEqual(path("users/7/order-lines/9"), "/users/{userId}/order-lines/{orderLineId}")
        XCTAssertEqual(path("1/2/3"), "/{id}/{id2}/{id3}")
        XCTAssertEqual(path("companies/1/companies/2"), "/companies/{companyId}/companies/{companyId2}")
        XCTAssertEqual(path("items/64f1c0ffee12ab34cd56ef78"), "/items/{id}")
        XCTAssertEqual(path("posts/how-to-fold-a-shirt-2024"), "/posts/how-to-fold-a-shirt-2024")
        XCTAssertEqual(path("a{b/c d"), "/a%7Bb/c%20d")
    }

    func testDraftsOnlyWhatTheSpecLacks() throws {
        let spec = try OpenAPISpec(data: Data("""
        openapi: 3.0.0
        info: {title: Shop, version: '1'}
        servers: [{url: 'https://a.test/v1'}]
        paths: {/items: {get: {responses: {'200': {description: ok}}}}}
        """.utf8))
        let calls = [call("https://a.test/v1/items", got: "[]"), call("https://a.test/v1/items", .post, sent: "{}", status: "201"),
                     call("https://a.test/v1/new", got: "{}"), call("https://ads.test/v1/other", got: "{}"),
                     call("https://a.test/v1/graphql", .post, sent: "{}", got: "{}")]
        let draft = SpecDraft(calls, title: "Shop", missingFrom: spec)
        XCTAssertEqual(draft.endpoints.map { "\($0.method) \($0.path)" }, ["POST /items", "GET /new"])
        XCTAssertEqual(draft.graphQL, 1)
        XCTAssertTrue(draft.yaml.contains("url: \"https://a.test/v1\""))
        XCTAssertEqual(SpecDraft([calls[0]], title: "", missingFrom: spec).yaml, "")
    }

    func testLargeBodiesAreQuick() {
        let item = #"{"id": 1, "name": "abc", "url": "https://a.test/x", "at": "2026-01-02T03:04:05Z", "price": {"value": 1.5, "unit": null}, "tags": ["a", "b"]}"#
        let body = "[" + Array(repeating: item, count: 7_000).joined(separator: ",") + "]"
        let calls = (0..<10).map { _ in call("https://a.test/a", got: body) }
        let start = ContinuousClock.now
        _ = SpecDraft(calls, title: "")
        let time = ContinuousClock.now - start
        print("SpecDraft of 10 MB: \(time)")
        XCTAssertLessThan(time, .seconds(20))
    }
}
