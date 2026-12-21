import XCTest
@testable import Snag

final class SecretMaskingTests: XCTestCase {

    private let rules = SecretRules()
    private let longToken = "eyJhbGciOiJIUzI1NiJ9.payload.a1b2"

    func testNamesMatchAcrossSpellingsWithoutCatchingLookalikes() {
        for name in ["Authorization", "X-Api-Key", "apiKey", "access_token", "refreshToken", "Set-Cookie", "client_secret"] {
            XCTAssertTrue(rules.isSecret(name), name)
        }
        for name in ["Access-Control-Allow-Credentials", "Content-Type", "author", "keyword", ""] {
            XCTAssertFalse(rules.isSecret(name), name)
        }
        XCTAssertFalse(rules.isSecret("X-Device-Id"))
        XCTAssertTrue(SecretRules(extraNames: ["x_device_id", " "]).isSecret("X-Device-Id"))
    }

    func testValueKeepsSchemeAndOnlyALongValuesLastCharacters() {
        XCTAssertEqual(SecretMasking.maskValue("Bearer \(longToken)"), "Bearer ••••••••a1b2")
        XCTAssertEqual(SecretMasking.maskValue("Basic dXNlcjpwYXNz"), "Basic ••••••••")
        XCTAssertEqual(SecretMasking.maskValue("abc"), "••••••••")
        XCTAssertEqual(SecretMasking.maskValue(""), "")
    }

    func testCookiesKeepNamesAndAttributesAcrossJoinedSetCookieValues() {
        XCTAssertEqual(SecretMasking.maskCookies("sid=abc123; theme=dark"), "sid=••••••••; theme=••••••••")
        let joined = "sid=abc; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly, refresh=xyz; Path=/"
        XCTAssertEqual(
            SecretMasking.maskCookies(joined),
            "sid=••••••••; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly, refresh=••••••••; Path=/")
    }

    func testURLMasksPasswordQueryAndFragmentSecretsOnly() {
        XCTAssertEqual(
            SecretMasking.maskURL("https://me:hunter2@x.com/a?page=2&api_key=k1#access_token=t1&state=s", rules: rules),
            "https://me:••••••••@x.com/a?page=2&api_key=••••••••#access_token=••••••••&state=s")
        XCTAssertEqual(SecretMasking.maskURL("https://x.com/a?q=token", rules: rules), "https://x.com/a?q=token")
    }

    func testJSONMasksSecretScalarsAndKeepsLayoutAndOtherValues() {
        let json = """
        {
          "user": {"name": "An", "password": "hunter2", "pin": 1234},
          "access_token": "\(longToken)",
          "has_password": true,
          "note": "a \\"password\\": \\"x\\" b",
          "secret": "line\\nbreak"
        }
        """
        let expected = """
        {
          "user": {"name": "An", "password": "••••••••", "pin": "••••••••"},
          "access_token": "••••••••a1b2",
          "has_password": true,
          "note": "a \\"password\\": \\"x\\" b",
          "secret": "••••••••"
        }
        """
        XCTAssertEqual(SecretMasking.maskJSON(json, rules: rules), expected)
    }

    func testBodyMasksJSONAndFormsAndLeavesOtherBodiesAsCaptured() {
        func body(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
        func text(_ base64: String?) -> String? { base64.flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) } }

        XCTAssertEqual(
            text(SecretMasking.maskBody(body("user=an&password=hunter2"), contentType: "application/x-www-form-urlencoded", rules: rules)),
            "user=an&password=••••••••")
        XCTAssertEqual(
            text(SecretMasking.maskBody(body(#"{"token":"t"}"#), contentType: nil, rules: rules)),
            #"{"token":"••••••••"}"#)
        let plain = body("password=hunter2")
        XCTAssertEqual(SecretMasking.maskBody(plain, contentType: "text/plain", rules: rules), plain)
        let binary = Data([0xFF, 0xFE, 0x00]).base64EncodedString()
        XCTAssertEqual(SecretMasking.maskBody(binary, contentType: "application/json", rules: rules), binary)
    }

    func testMaskedCopyKeepsCapturedByteCounts() {
        let info = SnagRequestInfo(
            url: "https://x.com/login",
            requestHeaders: ["Content-Type": "application/json"],
            requestBody: Data(#"{"password":"hunter2"}"#.utf8).base64EncodedString(),
            requestMethod: .post)
        let masked = info.masked(rules)
        XCTAssertEqual(masked.requestBodyByteCount, info.requestBodyByteCount)
        XCTAssertNotEqual(masked.requestBody, info.requestBody)
    }
}
