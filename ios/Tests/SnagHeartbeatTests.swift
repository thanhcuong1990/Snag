import XCTest
@testable import Snag

final class SnagHeartbeatTests: XCTestCase {

    private func request(_ id: String) -> SnagPacket {
        SnagPacket(id: id, requestInfo: SnagRequestInfo())
    }

    func testAnAnswerConfirmsOnlyWhatWasSentBeforeThePing() {
        var heartbeat = SnagHeartbeat()
        heartbeat.sent(request("before"))
        XCTAssertEqual(heartbeat.tick(), .ping)
        heartbeat.sent(request("after"))
        heartbeat.answered()
        XCTAssertEqual(heartbeat.unconfirmed.map(\.id), ["after"])
        heartbeat.answered()
        XCTAssertEqual(heartbeat.unconfirmed.map(\.id), ["after"], "a second answer belongs to no ping")
    }

    func testAConnectionIsLostOnlyAfterEveryAllowedMiss() {
        var heartbeat = SnagHeartbeat()
        XCTAssertEqual(heartbeat.tick(), .ping)
        XCTAssertEqual(heartbeat.tick(), .wait)
        heartbeat.answered()
        XCTAssertEqual(heartbeat.tick(), .ping, "an answer clears earlier misses")
        for _ in 1..<SnagHeartbeat.allowedMisses { XCTAssertEqual(heartbeat.tick(), .wait) }
        XCTAssertEqual(heartbeat.tick(), .lost)
    }

    func testHoldsTheNewestRequestsAndNoLogs() {
        var heartbeat = SnagHeartbeat()
        for number in 1...(SnagHeartbeat.maxPackets + 1) { heartbeat.sent(request("\(number)")) }
        heartbeat.sent(SnagPacket(id: "log", log: SnagLog(level: "info", message: "text")))
        XCTAssertEqual(heartbeat.unconfirmed.first?.id, "2")
        XCTAssertEqual(heartbeat.unconfirmed.last?.id, "\(SnagHeartbeat.maxPackets + 1)")
        _ = heartbeat.tick()
        heartbeat.answered()
        XCTAssertTrue(heartbeat.unconfirmed.isEmpty)
    }
}
