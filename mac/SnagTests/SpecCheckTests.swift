import XCTest
@testable import Snag

final class SpecCheckTests: XCTestCase {

    private func spec(_ schema: String, servers: String = "[{url: 'https://api.test/v1'}]", more: String = "") throws -> OpenAPISpec {
        let yaml = """
        openapi: 3.0.0
        info: {title: Shop, version: '1'}
        servers: \(servers)
        paths:
          /items/{id}:
            get:
              responses:
                200: {$ref: '#/components/responses/Item'}
          /items/top:
            get:
              responses:
                '200':
                  content: {application/json: {schema: {type: array}}}
        components:
          responses:
            Item:
              content: {application/json: {schema: {$ref: '#/components/schemas/Item'}}}
          schemas:
            Item: \(schema)
            Photo: {type: object, properties: {url: {type: string}}}
            Tree: {type: object, properties: {name: {type: string}, children: {type: array, items: {$ref: '#/components/schemas/Tree'}}}}
        \(more)
        """
        return try OpenAPISpec(data: Data(yaml.utf8))
    }

    private func call(_ body: String, url: String = "https://api.test/v1/items/7", method: RequestMethod = .get, status: String = "200") -> RunComparison.Call {
        RunComparison.Call(id: UUID().uuidString, info: SnagRequestInfo(
            url: url, requestMethod: method, responseHeaders: ["Content-Type": "application/json; charset=utf-8"],
            responseData: Data(body.utf8).base64EncodedString(), statusCode: status, startDate: Date(), endDate: Date()))
    }

    private func found(_ body: String, _ schema: String) throws -> [String] {
        let check = SpecCheck([call(body)], spec: try spec(schema))
        XCTAssertEqual(check.checked, 1)
        return check.findings.map { "\($0.mismatch.kind.rawValue) \($0.mismatch.path)" }
    }

    func testReportsTypesNullsMissingValuesAndExtraFieldsOnce() throws {
        let schema = "{type: object, required: [price, name], properties: {price: {type: integer}, name: {type: string}, "
            + "state: {type: string, enum: [new, 'on']}, tags: {type: array, items: {type: object, properties: {id: {type: integer}}}}}}"
        XCTAssertEqual(try found(#"{"price": 1.5, "state": "old", "tags": [{"id": "a"}, {"id": "b"}, {"id": null, "x": 1}]}"#, schema), [
            "type $.price", "type $.tags[].id", "null $.tags[].id", "missing $.name", "value $.state", "extra $.tags[].x",
        ])
        XCTAssertEqual(try found(#"{"price": 2.0, "name": "", "state": "on", "tags": []}"#, schema), [])
    }

    func testNullableCountsBesideRefAndAllOf() throws {
        let photo = "$ref: '#/components/schemas/Photo'"
        let schema = "{type: object, properties: {a: {\(photo)}, b: {nullable: true, allOf: [{\(photo)}]}, c: {\(photo), nullable: true}, d: {}}}"
        XCTAssertEqual(try found(#"{"a": null, "b": null, "c": null, "d": null}"#, schema), ["null $.a"])
    }

    func testAllOfKnowsTheFieldsOfEveryPart() throws {
        let schema = "{allOf: [{$ref: '#/components/schemas/Photo'}, {type: object, properties: {size: {type: integer}}}]}"
        XCTAssertEqual(try found(#"{"url": 1, "size": 2, "alt": ""}"#, schema), ["type $.url", "extra $.alt"])
    }

    func testOneOfNeedsOneFittingOptionAndMapsCheckTheirValues() throws {
        let schema = "{type: object, properties: {v: {oneOf: [{type: string}, {type: integer}]}, map: {type: object, additionalProperties: {type: integer}}}}"
        XCTAssertEqual(try found(#"{"v": 1, "map": {"a": 1}}"#, schema), [])
        XCTAssertEqual(try found(#"{"v": true, "map": {"a": "1"}}"#, schema), ["type $.map.{key}", "type $.v"])
    }

    func testRecursiveSchemasEnd() throws {
        XCTAssertEqual(try found(#"{"children": [{"children": [{"name": 1}]}]}"#, "{$ref: '#/components/schemas/Tree'}"), ["type $.children[].children[].name"])
        XCTAssertEqual(try found("{}", "{allOf: [{$ref: '#/components/schemas/Item'}]}"), [])
    }

    func testMatchesFixedPathsBeforeParametersAndReportsWhatTheSpecLacks() throws {
        let check = SpecCheck([
            call("[]", url: "https://api.test/v1/items/top?page=1"), call("{}", url: "https://api.test/v1/carts/7"),
            call("{}", method: .delete), call("{}", status: "404"), call("{}", status: "502"),
            call("{}", url: "https://events.test/v1/carts"), call("[]", url: "http://localhost:3000/v1/items/7"),
        ], spec: try spec("{type: object}"))
        XCTAssertEqual(check.requests, 6)
        XCTAssertEqual(check.checked, 2)
        XCTAssertEqual(check.findings.map { "\($0.endpoint.method) \($0.endpoint.server)\($0.endpoint.path) \($0.mismatch.kind)" }, [
            "GET api.test/v1/carts/{id} endpoint", "DELETE api.test/v1/items/{id} endpoint",
            "GET api.test/v1/items/{id} status", "GET localhost:3000/v1/items/{id} type",
        ])
    }

    func testRefusesFilesItCannotCheckAgainst() {
        func problem(_ text: String) -> OpenAPISpec.Problem? {
            do { _ = try OpenAPISpec(data: Data(text.utf8)); return nil } catch { return error as? OpenAPISpec.Problem }
        }
        XCTAssertEqual(problem("hello"), .notAnObject)
        XCTAssertEqual(problem(#"{"swagger": "2.0", "paths": {}}"#), .notOpenAPI)
        XCTAssertEqual(problem("{openapi: 3.0.0, paths: {}}"), .noPaths)
        XCTAssertEqual(problem("{openapi: 3.0.0, paths: {/a: {$ref: './a.yaml'}}}"), .otherFile("./a.yaml"))
        XCTAssertEqual(problem("{openapi: 3.0.0, paths: {/a: {$ref: '#/x/y'}}}"), .unresolved("#/x/y"))
    }
}
