import XCTest
@testable import Snag

final class JSONTextTests: XCTestCase {

    private func pretty(_ json: String) -> String? { JSONText.pretty(Data(json.utf8)) }

    func testKeysKeepTheServersOrderAndNumbersTheirDigits() {
        XCTAssertEqual(pretty(#"{"z":1.10,"a":[12345678901234567890,true,{}],"m":[ ],"b":null}"#), """
        {
          "z": 1.10,
          "a": [
            12345678901234567890,
            true,
            {}
          ],
          "m": [],
          "b": null
        }
        """)
    }

    func testPunctuationInsideStringsIsNotLayout() {
        XCTAssertEqual(pretty(#"{"a{,:":"x: [1,2] \"q\" \\"}"#), """
        {
          "a{,:": "x: [1,2] \\"q\\" \\\\"
        }
        """)
    }

    func testEscapesBecomeReadableOnlyWhenTheTextStaysValidJSON() throws {
        let source = #"["https:\/\/a.com","caf\u00e9 \ud83d\ude00","\u0022 \u005c \u000a \ud800"]"#
        let text = try XCTUnwrap(pretty(#"["https:\/\/a.com","caf\u00e9 \ud83d\ude00","\u0022 \u005c \u000a"]"#))
        XCTAssertTrue(text.contains("https://a.com"))
        XCTAssertTrue(text.contains("café 😀"))
        XCTAssertTrue(text.contains(#"\u0022 \u005c \u000a"#))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(text.utf8)))
        if let lone = pretty(source) { XCTAssertTrue(lone.contains(#"\ud800"#)) }
    }

    func testOtherEncodingsAreReadAndPlainTextIsRefused() throws {
        let utf16 = try XCTUnwrap(#"{"a":1}"#.data(using: .utf16))
        XCTAssertEqual(JSONText.pretty(utf16), "{\n  \"a\": 1\n}")
        XCTAssertEqual(JSONText.pretty(Data([0xEF, 0xBB, 0xBF]) + Data("[]".utf8)), "[]")
        XCTAssertNil(pretty("<html>{}</html>"))
        XCTAssertNil(pretty(#"{"a":"#))
    }

    @MainActor
    func testCurlShowsTheDotsOfAHiddenQueryValue() throws {
        let info = SnagRequestInfo(url: "https://a.com/x?token=supersecretvalue1&q=a%20b").masked(SecretRules())
        let curl = try XCTUnwrap(info.toCurlCommand())
        XCTAssertTrue(curl.contains("token=••••••••lue1&q=a%20b"), curl)
    }

    func testUTF16WithoutAByteOrderMarkIsReadAsCharacters() throws {
        // “∀” is 0x2200, so its bytes hold an ASCII quote.
        let data = try XCTUnwrap("[\"\u{2200}}}}\"]".data(using: .utf16LittleEndian))
        XCTAssertEqual(JSONText.pretty(data), "[\n  \"\u{2200}}}}\"\n]")
    }
}
