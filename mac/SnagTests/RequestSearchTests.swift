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
            XCTAssertTrue(RequestSearch.matches(request, everywhere(text), bodies: { RequestSearch.bodyTexts(of: request) }), text)
        }
        XCTAssertFalse(RequestSearch.matches(request, everywhere("missing"), bodies: { RequestSearch.bodyTexts(of: request) }))
    }

    func testUrlScopeIgnoresHeadersAndBodies() {
        let request = info(body: "example.org")
        let urlOnly = RequestSearchTerm(text: "example.org", scope: .url)
        XCTAssertFalse(RequestSearch.matches(request, urlOnly, bodies: { XCTFail("bodies read for a URL search"); return [] }))
        XCTAssertTrue(RequestSearch.matches(request, RequestSearchTerm(text: "example.com", scope: .url), bodies: { [] }))
    }

    func testSkipsBinaryAndOversizedBodies() {
        let binary = SnagRequestInfo(url: "https://x", requestBody: Data([0xFF, 0xFE, 0x00]).base64EncodedString())
        XCTAssertEqual(RequestSearch.bodyTexts(of: binary), [])
        let large = String(repeating: "a", count: RequestSearch.maxBodyBytes + 3)
        XCTAssertEqual(RequestSearch.bodyTexts(of: info(response: large)), [])
        XCTAssertEqual(RequestSearch.bodyTexts(of: info(response: "small")), ["small"])
    }

    func testPacketSearchSeesTheResponseOnceItArrives() {
        let packet = SnagPacket()
        packet.requestInfo = info(status: nil)
        XCTAssertFalse(packet.matches(everywhere("out of stock")))
        packet.requestInfo = info(response: "Out of stock", status: "409")
        XCTAssertTrue(packet.matches(everywhere("out of stock")))
    }
}
