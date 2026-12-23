import XCTest
@testable import Snag

@MainActor
final class RequestSearchTests: XCTestCase {

    private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    private func info(body: String? = nil, response: String? = nil, status: String? = "200") -> SnagRequestInfo {
        SnagRequestInfo(
            url: "https://api.example.com/cart",
            requestHeaders: ["X-Trace-Id": "trace-777"],
            requestBody: body.map(base64),
            requestMethod: .post,
            responseHeaders: ["Content-Type": "application/json"],
            responseData: response.map(base64),
            statusCode: status)
    }

    private func everywhere(_ text: String) -> RequestSearchTerm { RequestSearchTerm(text: text, scope: .everywhere) }

    func testParseScopesUrlPrefixAndRejectsBlankInput() {
        XCTAssertEqual(RequestSearchTerm.parse("  sku-1 "), everywhere("sku-1"))
        XCTAssertEqual(RequestSearchTerm.parse("URL: example.com"), RequestSearchTerm(text: "example.com", scope: .url))
        XCTAssertNil(RequestSearchTerm.parse("   "))
        XCTAssertNil(RequestSearchTerm.parse("url:  "))
    }

    func testEverywhereMatchesMethodStatusHeadersAndBodiesIgnoringCase() {
        let request = info(body: #"{"sku":"SKU-123"}"#, response: #"{"error":"Out of stock"}"#, status: "409")
        for text in ["post", "409", "x-trace", "TRACE-777", "sku-123", "out of STOCK", "/CART"] {
            XCTAssertTrue(RequestSearch.matches(request, everywhere(text)), text)
        }
        XCTAssertFalse(RequestSearch.matches(request, everywhere("missing")))
    }

    func testUrlScopeIgnoresHeadersAndBodies() {
        let request = info(body: "example.org")
        let urlOnly = RequestSearchTerm(text: "example.org", scope: .url)
        XCTAssertFalse(RequestSearch.matches(request, urlOnly))
        XCTAssertTrue(RequestSearch.matches(request, RequestSearchTerm(text: "example.com", scope: .url)))
    }

    func testSkipsBinaryAndOversizedBodies() {
        let binary = SnagRequestInfo(url: "https://x", requestBody: (Data([0xFF, 0xFE, 0x00]) + Data("sku".utf8)).base64EncodedString())
        XCTAssertFalse(RequestSearch.matches(binary, everywhere("sku")))
        let large = "sku" + String(repeating: "a", count: RequestSearch.maxBodyBytes)
        XCTAssertFalse(RequestSearch.matches(info(response: large), everywhere("sku")))
        XCTAssertFalse(RequestSearch.matches(info(response: ""), everywhere("sku")))
    }

    func testFindsTextAtTheEdgesOfABodyAndOutsideASCII() {
        let filler = String(repeating: "ab", count: 2_000)
        let request = info(response: "Sofa[" + filler + "]Émile")
        for text in ["sofa[", "B]", "émile", "ÉMILE"] {
            XCTAssertTrue(RequestSearch.matches(request, everywhere(text)), text)
        }
        for text in ["sofa{", "b}", "emilee", "sofb"] {
            XCTAssertFalse(RequestSearch.matches(request, everywhere(text)), text)
        }
    }

    func testPacketSearchFollowsTheTerm() {
        let packet = SnagPacket()
        packet.requestInfo = info(response: "Out of stock")
        XCTAssertTrue(packet.matches(everywhere("stock")))
        XCTAssertFalse(packet.matches(everywhere("sofa")))
        XCTAssertTrue(packet.matches(everywhere("stock")))
    }

    func testPacketSearchSeesTheResponseOnceItArrives() {
        let packet = SnagPacket()
        packet.requestInfo = info(status: nil)
        XCTAssertFalse(packet.matches(everywhere("out of stock")))
        packet.requestInfo = info(response: "Out of stock", status: "409")
        XCTAssertTrue(packet.matches(everywhere("out of stock")))
    }
}

/// Bodies are kept compressed, and must come back exactly as the device sent them.
final class CapturedBodyTests: XCTestCase {

    func testBodiesComeBackUnchanged() {
        let json = Data(String(repeating: #"{"sku":"SOFA-1","price":12.5},"#, count: 400).utf8)
        let random = Data((0..<5_000).map { _ in UInt8.random(in: 0...255) })
        for data in [Data(), Data("ok".utf8), json, json.dropLast(), json.dropLast(2), random] {
            let text = data.base64EncodedString()
            let body = CapturedBody(base64: text)
            XCTAssertEqual(body.base64, text)
            XCTAssertEqual(body.data, Data(data))
            XCTAssertEqual(body.byteCount, data.count)
        }
    }

    func testInvalidBase64IsKeptAsSent() {
        let wrapped = Data(repeating: 7, count: 3_000).base64EncodedString(options: .lineLength76Characters)
        for text in ["not base64!", wrapped] {
            let body = CapturedBody(base64: text)
            XCTAssertEqual(body.base64, text)
            XCTAssertNil(body.data)
            XCTAssertEqual(body.byteCount, 0)
        }
    }
}

@MainActor
final class RefreshPacerTests: XCTestCase {

    private final class Screen { var isOn = false }

    func testABurstRefreshesOnceAtTheStartAndOnceAtTheEnd() async throws {
        var refreshes = 0
        let pacer = RefreshPacer(interval: 0.3, isOnScreen: { true }) { refreshes += 1 }
        pacer.request()
        pacer.request()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(refreshes, 1)
        for _ in 0..<50 { pacer.request() }
        XCTAssertEqual(refreshes, 1)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(refreshes, 2)
    }

    func testAHiddenWindowRefreshesWhenItIsShownAgain() async throws {
        var refreshes = 0
        let screen = Screen()
        let pacer = RefreshPacer(interval: 0.01, isOnScreen: { screen.isOn }) { refreshes += 1 }
        pacer.request()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(refreshes, 0)
        screen.isOn = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(refreshes, 1)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(refreshes, 1)
    }
}

final class JSONValueTests: XCTestCase {

    func testEveryKindOfValueIsRead() throws {
        let json = #"{"text":"Émile 🛋","one":1,"yes":true,"no":false,"zero":0,"none":null,"list":[],"map":{},"big":12345678901234567890,"nested":[{"price":12.5},[1e3]]}"#
        let value = try XCTUnwrap(JSONValue(data: Data(json.utf8)))
        XCTAssertEqual(value, .object([
            "text": .string("Émile 🛋"), "one": .number(1), "yes": .bool(true), "no": .bool(false), "zero": .number(0),
            "none": .null, "list": .array([]), "map": .object([:]), "big": .number(NSDecimalNumber(string: "12345678901234567890")),
            "nested": .array([.object(["price": .number(12.5)]), .array([.number(1000)])]),
        ]))
        XCTAssertEqual(JSONValue(data: Data("true".utf8)), .bool(true))
        XCTAssertNil(JSONValue(data: Data("{".utf8)))
    }
}
