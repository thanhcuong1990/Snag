import XCTest
@testable import Snag

final class FlowTestTests: XCTestCase {

    private func call(
        _ url: String, _ method: RequestMethod = .get, got: String = "{}", type: String = "application/json", status: String? = "200",
        headers: [String: String] = [:]
    ) -> RunComparison.Call {
        RunComparison.Call(id: UUID().uuidString, info: SnagRequestInfo(
            url: url, requestMethod: method, responseHeaders: headers.merging(["Content-Type": type]) { $1 },
            responseData: Data(got.utf8).base64EncodedString(), statusCode: status, startDate: Date(), endDate: Date()))
    }

    private func text(_ test: FlowTest, _ path: String) throws -> String {
        String(decoding: try XCTUnwrap(test.files.first { $0.path == path }).data, as: UTF8.self)
    }

    func testHidesSecretsAndLetsTheirValuesDiffer() throws {
        let calls = [call("https://a.test/login?access_token=s3cr3tvalue&page=2", got: #"{"access_token": "s3cr3tvalue", "name": "Ann"}"#,
                          headers: ["Set-Cookie": "sid=s3cr3tvalue", "X-Total-Count": "4"])]
        for language in FlowTest.Language.allCases {
            let test = try FlowTest(calls, language: language, rules: SecretRules())
            for file in test.files { XCTAssertFalse(String(decoding: file.data, as: UTF8.self).contains("s3cr3tvalue"), file.path) }
        }
        let code = try text(FlowTest(calls, language: .swift, rules: SecretRules()), "RecordedFlowTests.swift")
        XCTAssertTrue(code.contains(#".init("GET", "/login", query: ["access_token": nil, "page": "2"], status: 200, headers: ["Content-Type": "application/json", "X-Total-Count": "4"], file: "001-get-login.json"),"#), code)
    }

    func testWritesTextThatTheLanguageReadsBack() throws {
        let calls = [call("https://a.test/a%22b%5C%24%7Bx%7D%0A?q=%24y", got: "", status: "204")]
        XCTAssertTrue(try text(FlowTest(calls, language: .swift, rules: SecretRules()), "RecordedFlowTests.swift")
            .contains(#".init("GET", "/a\"b\\${x}\u{a}", query: ["q": "$y"], status: 204"#))
        XCTAssertTrue(try text(FlowTest(calls, language: .kotlin, rules: SecretRules()), "RecordedFlowTest.kt")
            .contains(#"RecordedFlow.Call("GET", "/a\"b\\\${x}\u000a", query = mapOf("q" to "\$y"), status = 204"#))
    }

    func testCountsWhatItLeavesOutAndRefusesNothingOrTooMuch() throws {
        let test = try FlowTest([call("https://a.test/a"), call("https://a.test/b", status: nil), call("https://a.test/c.png", type: "image/png")],
                                language: .swift, rules: SecretRules())
        XCTAssertEqual([test.calls, test.skipped], [1, 1])
        XCTAssertThrowsError(try FlowTest([call("https://a.test/b", status: nil)], language: .swift, rules: SecretRules())) {
            XCTAssertEqual($0 as? FlowTest.Problem, .empty)
        }
        XCTAssertThrowsError(try FlowTest((0...FlowTest.maxCalls).map { call("https://a.test/\($0)") }, language: .kotlin, rules: SecretRules())) {
            XCTAssertEqual($0 as? FlowTest.Problem, .tooMany(FlowTest.maxCalls + 1))
        }
    }

    func testNeverWritesIntoAFolderThatExists() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let test = try FlowTest([call("https://a.test/a")], language: .kotlin, rules: SecretRules())
        try test.write(to: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("resources/recorded-flow/001-get-a.json").path))
        XCTAssertThrowsError(try test.write(to: folder))
    }
}
