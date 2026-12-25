import XCTest
@testable import Snag

final class SnagCarrierTests: XCTestCase {

    func testTheBodyLimitAppliesToTheRequestToo() throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://a.test/login")))
        request.httpMethod = "POST"
        request.httpBody = Data("password".utf8)
        for (limit, sent) in [(0, ""), (4, "pass"), (8, "password")] {
            let task = URLSession.shared.dataTask(with: request)
            SnagTaskRequest.capture(task)
            let info = try XCTUnwrap(SnagCarrier(task: task, maxBodyBytes: limit).packet().requestInfo)
            XCTAssertEqual(info.requestBody.map { String(decoding: $0, as: UTF8.self) }, sent)
            XCTAssertEqual(info.requestBodyTruncated ?? false, limit < 8)
        }
    }
}
