import XCTest
@testable import Snag

@MainActor
final class ResendQueryTests: XCTestCase {

    private func captured(
        _ url: String = "https://api.example.com/v1/cart?page=1&token=abc", method: RequestMethod? = .post,
        body: String? = #"{"a":1}"#
    ) -> SnagPacket {
        let packet = SnagPacket()
        packet.requestInfo = SnagRequestInfo(
            url: url, requestHeaders: ["Authorization": "Bearer secret", "X-Trace": "1", "Content-Type": "application/json"],
            requestBody: body.map { Data($0.utf8).base64EncodedString() }, requestMethod: method)
        return packet
    }

    private func refusal(_ query: ResendQuery, _ packet: SnagPacket? = nil) -> String? {
        do {
            _ = try query.request(for: packet ?? captured())
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func testReplacesOnlyWhatTheQueryNames() throws {
        var query = ResendQuery(id: "1")
        query.headers = ["x-trace": "2", "authorization": ""]
        query.body = #"{"a":2}"#
        let request = try query.request(for: captured())
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/cart?page=1&token=abc")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Trace"), "2")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.httpBody, Data(#"{"a":2}"#.utf8))
    }

    func testCredentialsNeverLeaveTheServerTheyWereCapturedFor() {
        for url in ["https://evil.example/v1/cart", "http://api.example.com/v1/cart", "https://api.example.com:8443/v1",
                    "https://api.example.com@evil.example/", "/v1/cart"] {
            XCTAssertNotNil(refusal(ResendQuery(id: "1", url: url)), url)
        }
        XCTAssertNil(refusal(ResendQuery(id: "1", url: "https://API.example.com:443/v2/cart?page=2")))
    }

    func testRefusesMaskedValuesCopiedFromAReply() {
        XCTAssertNotNil(refusal(ResendQuery(id: "1", url: "https://api.example.com/v1/cart?token=••••••••abcd")))
        XCTAssertNotNil(refusal(ResendQuery(id: "1", headers: ["Authorization": "Bearer ••••••••cret"])))
        XCTAssertNotNil(refusal(ResendQuery(id: "1", body: #"{"token":"••••••••cret"}"#)))
    }

    func testChangingToGetNeedsTheBodyRemoved() {
        XCTAssertNotNil(refusal(ResendQuery(id: "1", method: "GET")))
        XCTAssertNil(refusal(ResendQuery(id: "1", method: "GET", body: "")))
    }

    func testRefusesARequestWhoseMethodIsUnknown() {
        XCTAssertNotNil(refusal(ResendQuery(id: "1"), captured(method: nil, body: nil)))
    }

    func testSetupQuotesAPathWithSpacesAndQuotes() throws {
        let setup = AIToolSetup(scriptPath: "/Users/o'neil/My Apps/Snag.app/Contents/Resources/snag-query")
        XCTAssertEqual(setup.text(for: .claudeCode),
                       #"claude mcp add --scope user snag -- '/Users/o'\''neil/My Apps/Snag.app/Contents/Resources/snag-query' mcp"#)
        guard case .ready(let bundled) = AIToolSetup.bundled() else { return XCTFail("the test app runs from a fixed folder") }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: bundled.scriptPath))
    }

    func testPauseHoldsWhileRequestsArriveAndEndsWithTheLogsTab() throws {
        let controller = SnagController.shared
        let simulator = UUID().uuidString
        func arrive() -> SnagPacket {
            let packet = captured()
            packet.packetId = UUID().uuidString
            packet.device = SnagDeviceModel()
            packet.device?.deviceId = simulator
            packet.project = SnagProjectModel()
            packet.project?.bundleId = "test.logs.\(simulator)"
            packet.project?.projectName = "Logs"
            controller.receive(packet)
            return packet
        }
        let first = arrive()
        let device = try XCTUnwrap(controller.projectControllers.flatMap(\.deviceControllers).first { $0.packets.contains { $0 === first } })
        controller.route = .network
        XCTAssertFalse(device.isStreamingLogs)
        controller.collectLogsForAWhile()
        XCTAssertTrue(device.isStreamingLogs, "a query for logs starts them with the Logs tab closed")
        controller.route = .logs
        device.isLogsPaused = true
        controller.updateLogStreaming()
        _ = arrive()
        XCTAssertFalse(device.isStreamingLogs, "a request must not undo Pause")
        controller.route = .network
        XCTAssertTrue(device.isStreamingLogs)
    }
}
