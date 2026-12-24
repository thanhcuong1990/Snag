import OSLog
import XCTest
@testable import Snag

final class SnagLogInterceptorTests: XCTestCase {

    func testReadsOnlyTheEntriesAfterADate() throws {
        let category = UUID().uuidString
        let logger = Logger(subsystem: "SnagTests", category: category)
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        for index in 0..<20 {
            logger.notice("\(index, privacy: .public)")
            usleep(1_000) // Entries written back to back can share one date.
        }

        let all = try store.getEntries().compactMap { $0 as? OSLogEntryLog }.filter { $0.category == category }
        XCTAssertEqual(all.map(\.composedMessage), (0..<20).map(String.init))
        let later = try SnagLogInterceptor.entries(in: store, after: all[11].date).compactMap { $0 as? OSLogEntryLog }
        XCTAssertEqual(later.filter { $0.category == category }.map(\.composedMessage), (12..<20).map(String.init))
        XCTAssertFalse(later.contains { $0.date <= all[11].date })
    }

    func testASlowReadIsFollowedByALongerPause() {
        XCTAssertEqual(SnagLogInterceptor.pause(after: .milliseconds(5)), .milliseconds(200))
        XCTAssertEqual(SnagLogInterceptor.pause(after: .seconds(1)), .seconds(2))
        XCTAssertEqual(SnagLogInterceptor.pause(after: .seconds(20)), .seconds(5))
    }
}
