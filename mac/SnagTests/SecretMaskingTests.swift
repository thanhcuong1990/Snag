import XCTest
@testable import Snag

final class SecretMaskingTests: XCTestCase {

    private let rules = SecretRules()
    private let longToken = "eyJhbGciOiJIUzI1NiJ9.payload.a1b2"

    func testNamesMatchAcrossSpellingsWithoutCatchingLookalikes() {
        for name in ["Authorization", "X-Api-Key", "apiKey", "access_token", "refreshToken", "Set-Cookie", "client_secret",
                     "x-session-id", "session_id", "device-id", "X-Device-Id", "deviceId"] {
            XCTAssertTrue(rules.isSecret(name), name)
        }
        for name in ["Access-Control-Allow-Credentials", "Content-Type", "author", "keyword", "device-name", "xsid", "X-Request-Id", "x-", ""] {
            XCTAssertFalse(rules.isSecret(name), name)
        }
        XCTAssertFalse(rules.isSecret("X-Customer-Id"))
        XCTAssertTrue(SecretRules(extraNames: ["x_customer_id", " "]).isSecret("X-Customer-Id"))
        XCTAssertTrue(SecretRules(extraNames: ["x_customer_id"]).isSecret("customerId"))
    }

    func testValueKeepsSchemeAndOnlyALongValuesLastCharacters() {
        XCTAssertEqual(SecretMasking.maskValue("Bearer \(longToken)"), "Bearer ••••••••a1b2")
        XCTAssertEqual(SecretMasking.maskValue("Basic dXNlcjpwYXNz"), "Basic ••••••••")
        XCTAssertEqual(SecretMasking.maskValue("correct horse"), "••••••••")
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

    func testLogTextMasksTheFormsSecretsAreLoggedIn() {
        let cases = [
            ("login password=hunter2, user=an", "login password=••••••••, user=an"),
            ("User(password=hunter2)", "User(password=••••••••)"),
            ("Authorization: Bearer abc done", "Authorization: Bearer •••••••• done"),
            (#"["Authorization": "Bearer \#(longToken)"]"#, #"["Authorization": "Bearer ••••••••a1b2"]"#),
            (#"token: Optional("abc123")"#, #"token: Optional("••••••••")"#),
            (#"body={\"password\":\"hunter2\",\"page\":2}"#, #"body={\"password\":\"••••••••\",\"page\":2}"#),
            (#"{"password":"a\"b c","pin":1234}"#, #"{"password":"••••••••","pin":••••••••}"#),
            ("GET https://me:pw@x.com/a?page=2&api_key=k1", "GET https://me:••••••••@x.com/a?page=2&api_key=••••••••"),
            ("Cookie: sid=abc; theme=dark\nnext line", "Cookie: sid=••••••••; theme=••••••••\nnext line"),
            ("got \(longToken) back", "got ••••••••a1b2 back"),
            ("sent Bearer abc12345", "sent Bearer ••••••••"),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(SecretMasking.maskText(text, rules: rules), expected)
        }
    }

    func testLogTextMasksSecretsInsideURLs() {
        for (text, expected) in [
            ("GET https://a.test/cart?page=2&token=abc123 200", "GET https://a.test/cart?page=2&token=•••••••• 200"),
            ("failed (https://a.test/?token=abc123)", "failed (https://a.test/?token=••••••••)"),
            (#"url="/cart?token=abc123&page=2""#, #"url="/cart?token=••••••••&page=2""#),
            ("open app://login#access_token=abc123", "open app://login#access_token=••••••••"),
        ] {
            XCTAssertEqual(SecretMasking.maskText(text, rules: rules), expected)
        }
    }

    func testLogTextLeavesOrdinaryMessagesAlone() {
        for text in [
            "token: nil", "has token=null", "Basic authentication failed", "loaded page 2 at 10:42:01",
            "GET https://x.com:8080/a?page=2", #"{"name":"An","password":""}"#,
        ] {
            XCTAssertEqual(SecretMasking.maskText(text, rules: rules), text)
        }
    }

    func testLogTextStaysFastOnLongUnbrokenRuns() {
        let start = ContinuousClock.now
        for text in [String(repeating: "a", count: 500_000), String(repeating: "token-", count: 80_000),
                     String(repeating: "?a", count: 250_000)] {
            XCTAssertEqual(SecretMasking.maskText(text, rules: rules), text)
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    func testMasksPasswordsOfURLsInsideJSON() {
        let dots = SecretMasking.dots
        for (text, expected) in [
            (#"{"page":"https://me:pw@a.test/x"}"#, #"{"page":"https://me:\#(dots)@a.test/x"}"#),
            (#"{"page":"https:\/\/me:pw@a.test\/x"}"#, #"{"page":"https:\/\/me:\#(dots)@a.test\/x"}"#),
            (#"{"a":"https://a.test:80","b":"me@a.test"}"#, #"{"a":"https://a.test:80","b":"me@a.test"}"#),
        ] {
            XCTAssertEqual(SecretMasking.maskJSON(text, rules: rules), expected)
        }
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
