import XCTest
@testable import Snag

final class APIShapeTests: XCTestCase {

    private func shape(_ json: String) throws -> APIShape {
        APIShape(try XCTUnwrap(JSONValue(data: Data(json.utf8))))
    }

    /// What `new` changes after `count` responses like `old`.
    private func changes(_ old: String, _ new: String, count: Int = 5) throws -> [String] {
        var known = try shape(old)
        for _ in 1..<count { known.merge(try shape(old)) }
        return known.differences(in: try shape(new)).map { "\($0.kind.rawValue) \($0.path) \($0.before ?? "-") \($0.after ?? "-")" }
    }

    func testReportsTypeNullMissingAndNewFields() throws {
        XCTAssertEqual(
            try changes(#"{"items":[{"id":1,"price":12.5,"name":"a","tag":"x"}]}"#, #"{"items":[{"id":1,"price":"12.5","name":null,"new":{"a":1}}]}"#),
            ["nullable $.items[].name string null", "added $.items[].new - object",
             "type $.items[].price number string", "missing $.items[].tag string -"])
    }

    func testFewResponsesSayNothingAboutMissingOrNullButATypeChangeCounts() throws {
        XCTAssertEqual(try changes(#"{"a":1,"b":2,"c":3}"#, #"{"a":"1","b":null,"d":1}"#, count: 2), ["type $.a number string"])
    }

    func testValuesListsAndOptionalFieldsAreNotChanges() throws {
        XCTAssertEqual(try changes(#"{"items":[{"id":1},{"id":2,"sale":true}],"next":null}"#, #"{"items":[],"next":"p2"}"#), [])
        XCTAssertEqual(try changes(#"{"items":[{"id":1},{"id":2,"sale":true}]}"#, #"{"items":[{"id":3}]}"#), [])
        XCTAssertEqual(try changes(#"{"items":[]}"#, #"{"items":[{"id":3}]}"#), [], "the first item seen is not a change")
    }

    func testObjectsKeyedByIdAreMaps() throws {
        XCTAssertEqual(try changes(#"{"stock":{"101":{"n":1},"102":{"n":2}}}"#, #"{"stock":{"777":{"n":"x"}}}"#), ["type $.stock.{key}.n number string"])
        let many = "{" + (0..<100).map { "\"sku\($0)\":1" }.joined(separator: ",") + "}"
        XCTAssertLessThan(try shape(many).fields.count, 5)
    }

    func testCountsFieldsAcrossNestedLists() throws {
        let fields = try shape(#"{"rows":[{"tags":[{"n":1},{"n":"x"}]},{"tags":[]},{"tags":[{"m":null}],"7":1}]}"#).fields
        XCTAssertEqual(fields["$.rows[]"], .init(types: [.object], seen: 3, objects: 3))
        XCTAssertEqual(fields["$.rows[].tags"], .init(types: [.array], seen: 3, objects: 0))
        XCTAssertEqual(fields["$.rows[].tags[]"], .init(types: [.object], seen: 3, objects: 3))
        XCTAssertEqual(fields["$.rows[].tags[].n"], .init(types: [.number, .string], seen: 2, objects: 0))
        XCTAssertEqual(fields["$.rows[].{key}"], .init(types: [.number], seen: 1, objects: 0))
        XCTAssertEqual(fields.count, 8)
    }

    func testAMissingObjectIsReportedWithoutItsFields() throws {
        XCTAssertEqual(try changes(#"{"user":{"id":1,"name":"a"},"ok":true}"#, #"{"ok":true}"#), ["missing $.user object -"])
    }

    private func response(_ id: String, _ json: String, bundle: String = "com.app", path: String = "/items/1") -> APIShapeLibrary.Response {
        APIShapeLibrary.Response(id: id, bundleId: bundle, app: nil, info: SnagRequestInfo(
            url: "https://api.test" + path, requestMethod: .get, responseData: Data(json.utf8).base64EncodedString(), statusCode: "200"),
            time: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testAChangeIsReportedOnceAndLearnedFieldsOutliveARestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("shapes.json")
        let first = APIShapeLibrary(url: url)
        _ = try await first.load()
        _ = await first.learn(response("1", #"{"price":1,"secret":"hunter2"}"#))
        try await first.save()
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("hunter2"), "only names and types are stored")

        let second = APIShapeLibrary(url: url)
        _ = try await second.load()
        let other = await second.learn(response("2", #"{"price":"1"}"#, bundle: "com.other"))
        XCTAssertEqual(other, [], "another app may ask for another version of the API")
        let found = await second.learn(response("3", #"{"price":"1","secret":"x"}"#, path: "/items/2"))
        XCTAssertEqual(found.map(\.path), ["$.price"])
        XCTAssertEqual(found.first?.requestId, "3")
        let again = await second.learn(response("4", #"{"price":"1","secret":"x"}"#))
        XCTAssertEqual(again, [])
        try await second.save()
        let kept = try await APIShapeLibrary(url: url).load()
        XCTAssertEqual(kept, found)
    }

    func testAFileThatCannotBeReadIsNotReplaced() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("newer format".utf8).write(to: url)
        let library = APIShapeLibrary(url: url)
        do {
            _ = try await library.load()
            XCTFail("The file is not valid")
        } catch {}
        _ = await library.learn(response("1", "{}"))
        try await library.save()
        XCTAssertEqual(try Data(contentsOf: url), Data("newer format".utf8))
    }

    func testDeeplyNestedBodiesDoNotOverflowTheStack() async {
        func body(_ depth: Int, _ value: Int) -> Data {
            Data((String(repeating: "{\"a\":", count: depth) + "\(value)" + String(repeating: "}", count: depth)).utf8)
        }
        func call(_ data: Data) -> RunComparison.Call {
            RunComparison.Call(id: "1", info: SnagRequestInfo(
                url: "https://a.com/x", requestMethod: .get, responseHeaders: ["Content-Type": "application/json"],
                responseData: data.base64EncodedString(), statusCode: "200"))
        }
        for depth in [128, 510] {
            await Task.detached {
                if let value = JSONValue(data: body(depth, 1)) {
                    XCTAssertEqual(APIShape(value).responses, 1)
                    XCTAssertFalse(value.text.isEmpty)
                }
                _ = RunComparison(a: [call(body(depth, 1))], b: [call(body(depth, 2))], rules: SecretRules())
                _ = call(body(depth, 1)).info.masked(SecretRules())
                _ = JSONText.pretty(body(depth, 1))
            }.value
        }
        XCTAssertNotNil(JSONValue(data: body(128, 1)))
        XCTAssertNil(JSONValue(data: body(510, 1)))
        let brackets = String(repeating: "[", count: 300)
        XCTAssertNotNil(JSONValue(data: Data("[\"\\\"\(brackets)\"]".utf8)), "brackets inside a string are not nesting")
    }
}
