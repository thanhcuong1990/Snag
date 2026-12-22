import XCTest
@testable import Snag

final class SnagLogReaderConnectionsTests: XCTestCase {

    private let activated = "[0x10a] activating connection: mach=false listener=false peer=false name="
    private let invalidated = "[0x10a] invalidated because the current process cancelled the connection by calling xpc_connection_cancel()"

    func testRecognizesTheLogServiceConnectionUntilItIsInvalidated() {
        var connections = SnagLogReaderConnections()
        XCTAssertTrue(connections.wrote(subsystem: "com.apple.xpc", message: activated + "com.apple.OSLogService"))
        XCTAssertTrue(connections.wrote(subsystem: "com.apple.xpc", message: invalidated))
        XCTAssertFalse(connections.wrote(subsystem: "com.apple.xpc", message: invalidated))
    }

    func testKeepsOtherConnectionsEvenAtAReusedAddress() {
        var connections = SnagLogReaderConnections()
        XCTAssertFalse(connections.wrote(subsystem: "com.apple.xpc", message: activated + "com.example.service"))
        XCTAssertFalse(connections.wrote(subsystem: "com.apple.xpc", message: invalidated))
        XCTAssertTrue(connections.wrote(subsystem: "com.apple.xpc", message: activated + "com.apple.OSLogService"))
        XCTAssertFalse(connections.wrote(subsystem: "com.apple.xpc", message: activated + "com.example.service"))
        XCTAssertFalse(connections.wrote(subsystem: "com.apple.xpc", message: invalidated))
    }

    func testIgnoresAppLogsThatQuoteTheService() {
        var connections = SnagLogReaderConnections()
        XCTAssertFalse(connections.wrote(subsystem: "com.example.app", message: activated + "com.apple.OSLogService"))
    }
}
