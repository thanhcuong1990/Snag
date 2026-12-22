import XCTest
@testable import Snag

@MainActor
final class EndpointHistoryTests: XCTestCase {

    private func packet(
        _ id: String, _ url: String = "https://api.test/items/1", method: RequestMethod = .get,
        status: String = "200", ms: Double = 100, mockId: String? = nil, error: String? = nil
    ) -> SnagPacket {
        let start = Date(timeIntervalSince1970: 1_000)
        return SnagPacket(
            id: id,
            requestInfo: SnagRequestInfo(
                url: url, requestMethod: method, statusCode: status, startDate: start,
                endDate: start.addingTimeInterval(ms / 1_000), mockId: mockId, error: error),
            project: SnagProjectModel(), device: SnagDeviceModel(), receivedAt: start)
    }

    private func ids(_ history: EndpointHistory?) -> [String]? { history?.calls.map(\.id) }

    func testMatchesTheSameEndpointWithOtherIdentifiersAndQueries() {
        let uuid = "7B0C1B0E-6C5E-4E0A-9B52-0B7A4D3E2F10"
        let current = packet("now", "https://api.test/items/2?page=3")
        let all = [
            packet("number", "https://api.test/items/991"), packet("uuid", "https://api.test/items/\(uuid)#top"),
            packet("name", "https://api.test/items/new"), packet("host", "https://other.test/items/1"),
            packet("port", "https://api.test:8443/items/1"), packet("method", method: .post),
            packet("deeper", "https://api.test/items/1/reviews"), packet("mock", mockId: "m"),
            current, packet("later"),
        ]
        XCTAssertEqual(ids(EndpointHistory(of: current, in: all)), ["number", "uuid", "now"])
    }

    func testRequestsThatCannotBeGroupedHaveNoHistory() {
        let graphQL = packet("a", "https://api.test/graphql", method: .post)
        XCTAssertNil(EndpointHistory(of: graphQL, in: [packet("b", "https://api.test/graphql", method: .post), graphQL]))
        XCTAssertNil(EndpointHistory(of: packet("saved"), in: [packet("a")]))
    }

    func testKeepsTheNewestCalls() {
        let all = (0..<50).map { packet("\($0)") }
        XCTAssertEqual(ids(EndpointHistory(of: all[40], in: all)), (21...40).map(String.init))
    }

    func testUsualDurationIgnoresFailuresAndNeedsEnoughCalls() throws {
        let fast = [packet("a", ms: 300), packet("b", ms: 500)]
        let failures = [
            packet("err", status: "ERR", ms: 1, error: "Host not found"), packet("500", status: "500", ms: 2),
            packet("cut", ms: 3, error: "Connection lost"),
        ]
        let slow = packet("now", ms: 1_200)
        XCTAssertNil(try XCTUnwrap(EndpointHistory(of: slow, in: fast + failures + [slow])).slowdown)

        let history = try XCTUnwrap(EndpointHistory(of: slow, in: fast + [packet("c", ms: 400)] + failures + [slow]))
        XCTAssertEqual(try XCTUnwrap(history.usualDuration), 0.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(history.slowdown), 3, accuracy: 0.001)
        XCTAssertEqual(history.failureCount(now: Date()), 3)
        XCTAssertEqual(history.lastSuccess?.id, "c")
    }

    func testSmallOrMeaninglessDifferencesAreNotCalledSlow() throws {
        let earlier = (0..<3).map { packet("\($0)", ms: 5) }
        for current in [packet("now", ms: 40), packet("now", status: "ERR", ms: 9_000), packet("now", ms: 9_000, mockId: "m")] {
            XCTAssertNil(try XCTUnwrap(EndpointHistory(of: current, in: earlier + [current])).slowdown)
        }
    }
}
