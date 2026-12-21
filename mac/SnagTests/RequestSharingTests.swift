import XCTest
@testable import Snag

@MainActor
final class RequestSharingTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Links

    func testLinkRoundTripsTheRequestId() throws {
        let url = RequestLink.url(for: "8F0B6B47-A49A-48E2-A3FD-99165D4275A9")
        XCTAssertEqual(url.absoluteString, "snag://request/8F0B6B47-A49A-48E2-A3FD-99165D4275A9")
        XCTAssertEqual(try RequestLink.id(from: url), "8F0B6B47-A49A-48E2-A3FD-99165D4275A9")
    }

    func testLinkRejectsOtherSnagUrlsAndMissingIds() {
        XCTAssertThrowsError(try RequestLink.id(from: URL(string: "snag://capture/start?token=x")!)) {
            XCTAssertEqual($0 as? RequestLink.ParseError, .notARequestLink)
        }
        XCTAssertThrowsError(try RequestLink.id(from: URL(string: "snag://request/")!)) {
            XCTAssertEqual($0 as? RequestLink.ParseError, .missingId)
        }
        XCTAssertThrowsError(try RequestLink.id(from: URL(string: "snag://request/a/b")!)) {
            XCTAssertEqual($0 as? RequestLink.ParseError, .missingId)
        }
    }

    func testRevealSelectsTheRequestAndRejectsUnknownIds() throws {
        let controller = SnagController.shared
        let packet = SnagPacket()
        packet.packetId = UUID().uuidString
        packet.requestInfo = SnagRequestInfo(url: "https://reveal.test/x", requestMethod: .get)
        packet.device = SnagDeviceModel()
        packet.device?.deviceId = UUID().uuidString
        packet.project = SnagProjectModel()
        packet.project?.bundleId = "test.reveal.\(packet.id)"
        controller.addPacket(newPacket: packet)

        try controller.reveal(packetId: packet.id)
        XCTAssertEqual(controller.selectedProjectController?.bundleId, packet.project?.bundleId)
        XCTAssertTrue(controller.currentSelectedPacket === packet)
        XCTAssertEqual(controller.route, .network)

        XCTAssertThrowsError(try controller.reveal(packetId: "no-such-request"))
    }

    // MARK: - Copy for AI

    private func brief(_ info: SnagRequestInfo, startedSecondsAgo: Double = 1) -> String {
        RequestBrief.markdown(
            info: info, id: "abc", startedAt: now.addingTimeInterval(-startedSecondsAgo), now: now,
            app: "Shop", bundleId: "com.example.shop", device: "iPhone 18 Pro", rules: SecretRules())
    }

    func testBriefHidesCredentialHeaderValues() {
        let info = SnagRequestInfo(
            url: "https://api.example.com/me",
            requestHeaders: ["Authorization": "Bearer s3cret", "X-Api-Token": "t0ken", "Accept": "application/json"],
            requestMethod: .get,
            responseHeaders: ["Set-Cookie": "sid=abc123"],
            statusCode: "200",
            startDate: now, endDate: now.addingTimeInterval(0.25))
        let text = brief(info)
        XCTAssertFalse(text.contains("s3cret"))
        XCTAssertFalse(text.contains("t0ken"))
        XCTAssertFalse(text.contains("abc123"))
        XCTAssertTrue(text.contains("Authorization: Bearer ••••••••"))
        XCTAssertTrue(text.contains("Set-Cookie: sid=••••••••"))
        XCTAssertTrue(text.contains("Accept: application/json"))
        XCTAssertTrue(text.contains("- Status: 200\n"))
        XCTAssertTrue(text.contains("- Duration: 250 ms"))
        XCTAssertTrue(text.contains("- From: Shop (com.example.shop) on iPhone 18 Pro"))
        XCTAssertTrue(text.contains("- Snag link: snag://request/abc"))
    }

    func testBriefFormatsJsonCutsLongTextAndSkipsBinary() {
        let json = Data(#"{"b":1,"a":"x/y"}"#.utf8).base64EncodedString()
        let long = Data(String(repeating: "z", count: RequestBrief.maxBodyCharacters + 10).utf8).base64EncodedString()
        let binary = Data([0xFF, 0xFE, 0x00, 0x81]).base64EncodedString()

        let jsonText = brief(SnagRequestInfo(url: "https://x", requestBody: json, requestMethod: .post, responseData: binary, statusCode: "201"))
        XCTAssertTrue(jsonText.contains("```json\n{\n  \"a\" : \"x/y\",\n  \"b\" : 1\n}\n```"))
        XCTAssertTrue(jsonText.contains("Binary content, not included."))

        let longText = brief(SnagRequestInfo(url: "https://x", requestMethod: .get, responseData: long, statusCode: "200"))
        XCTAssertTrue(longText.contains("Cut to the first \(RequestBrief.maxBodyCharacters) of \(RequestBrief.maxBodyCharacters + 10) characters."))
    }

    func testBriefFenceOutlastsBackticksInTheBody() {
        let body = Data("see ```code``` here".utf8).base64EncodedString()
        let text = brief(SnagRequestInfo(url: "https://x", requestMethod: .get, responseData: body, statusCode: "200"))
        XCTAssertTrue(text.contains("````\nsee ```code``` here\n````"))
    }

    func testBriefReportsTimeoutAndPending() {
        let waiting = SnagRequestInfo(url: "https://x", requestMethod: .get, startDate: now)
        XCTAssertTrue(brief(waiting, startedSecondsAgo: 61).contains("- Status: timed out (no response after 60 s)"))
        XCTAssertTrue(brief(waiting, startedSecondsAgo: 5).contains("- Status: pending"))
    }
}
