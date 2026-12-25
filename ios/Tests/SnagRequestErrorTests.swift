import XCTest
@testable import Snag

final class SnagRequestErrorTests: XCTestCase {

    private func packet(error: String?, response: HTTPURLResponse? = nil) throws -> SnagRequestInfo {
        let url = try XCTUnwrap(URL(string: "https://a.test/cart"))
        let carrier = SnagCarrier(task: URLSession.shared.dataTask(with: url), maxBodyBytes: 1_000)
        carrier.response = response
        carrier.error = error
        carrier.complete(at: Date())
        let sent = try JSONEncoder().encode(XCTUnwrap(carrier.packet().requestInfo))
        return try JSONDecoder().decode(SnagRequestInfo.self, from: sent)
    }

    /// URLSession hands the injector CFNetwork errors, whose own message only repeats the code.
    func testReasonIsReadableForBothErrorDomains() {
        for domain in [NSURLErrorDomain, kCFErrorDomainCFNetwork as String] {
            XCTAssertEqual(
                SnagRequestError.describe(NSError(domain: domain, code: -1003)), "Host not found (\(domain) -1003)")
        }
        XCTAssertTrue(
            SnagRequestError.describe(NSError(domain: "Other", code: -1003)).hasSuffix("(Other -1003)"))
    }

    func testRequestWithoutResponseIsSentAsFailedWithItsReason() throws {
        let info = try packet(error: "Host not found")
        XCTAssertEqual(info.statusCode, "ERR")
        XCTAssertEqual(info.error, "Host not found")
    }

    func testResponseThatBreaksOffKeepsItsStatusAndTheReason() throws {
        let url = try XCTUnwrap(URL(string: "https://a.test/cart"))
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        let info = try packet(error: "Connection lost", response: response)
        XCTAssertEqual(info.statusCode, "200")
        XCTAssertEqual(info.error, "Connection lost")
    }
}
