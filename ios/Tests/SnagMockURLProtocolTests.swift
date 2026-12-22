import XCTest
@testable import Snag

final class SnagMockURLProtocolTests: XCTestCase {

    private static let installed: Void = SnagMockURLProtocol.install()
    private let source = NSObject()

    override func setUp() {
        _ = Self.installed
    }

    override func tearDown() {
        SnagMockTable.shared.removeAll(from: ObjectIdentifier(source))
    }

    private func mock(_ url: String, status: Int = 503, body: String = "mocked", delayMs: Int = 0) {
        let rule = SnagMockRule(
            id: "1", method: nil, url: url, statusCode: status, headers: ["X-Mock": "yes"], body: Data(body.utf8), delayMs: delayMs)
        SnagMockTable.shared.set([rule], from: ObjectIdentifier(source))
    }

    func testMockedRequestsNeverReachTheNetwork() async throws {
        mock("https://mock.invalid/*")
        let url = try XCTUnwrap(URL(string: "https://mock.invalid/cart?page=1"))
        for session in [URLSession.shared, URLSession(configuration: .default), URLSession(configuration: .ephemeral)] {
            let (data, response) = try await session.data(from: url)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 503)
            XCTAssertEqual(http.value(forHTTPHeaderField: "X-Mock"), "yes")
            XCTAssertEqual(data, Data("mocked".utf8))
        }
    }

    func testOtherRequestsLoadAsUsual() async throws {
        mock("https://mock.invalid/*")
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:9/cart"))
        do {
            _ = try await URLSession(configuration: .default).data(from: url)
            XCTFail("Nothing listens on this port")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cannotConnectToHost)
        }
    }

    func testAMockWinsOverACachedResponse() async throws {
        let url = try XCTUnwrap(URL(string: "https://mock.invalid/cached"))
        let configuration = URLSessionConfiguration.default
        let cache = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
        configuration.urlCache = cache
        let headers = ["Cache-Control": "max-age=3600"]
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
        cache.storeCachedResponse(CachedURLResponse(response: response, data: Data("cached".utf8)), for: URLRequest(url: url))
        mock("https://mock.invalid/cached")
        let (data, _) = try await URLSession(configuration: configuration).data(from: url)
        XCTAssertEqual(data, Data("mocked".utf8))
    }

    func testADelayPastTheRequestTimeoutTimesOut() async throws {
        mock("https://mock.invalid/slow", delayMs: 10_000)
        let url = try XCTUnwrap(URL(string: "https://mock.invalid/slow"))
        do {
            _ = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 1))
            XCTFail("The request should time out")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
    }
}
