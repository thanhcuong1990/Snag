import os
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

    func testStoppingWhileTheAppPrintsDoesNotBlockIt() async throws {
        fflush(stdout)
        let console = dup(STDOUT_FILENO)
        let nowhere = open("/dev/null", O_WRONLY)
        dup2(nowhere, STDOUT_FILENO)
        defer {
            dup2(console, STDOUT_FILENO)
            close(console)
            close(nowhere)
        }
        let state = OSAllocatedUnfairLock(initialState: (writes: 0, isDone: false))
        let finished = expectation(description: "The app can still print")
        Thread.detachNewThread {
            let text = Data(repeating: 97, count: 200_000)
            while !state.withLock({ $0.isDone }) {
                _ = text.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
                state.withLock { $0.writes += 1 }
            }
            finished.fulfill()
        }
        let interceptor = SnagLogInterceptor.shared
        for _ in 0..<100 {
            await interceptor.startCapturingOutput()
            try await Task.sleep(for: .milliseconds(3))
            await interceptor.stopCapturing()
        }
        state.withLock { $0.isDone = true }
        await fulfillment(of: [finished], timeout: 5)
    }

    func testACharacterSplitBetweenTwoReadsIsKept() {
        let line = "Giá 5 € 傢俱 🛋️ a"
        let bytes = Data(line.utf8)
        for cut in 0...bytes.count {
            var unread = Data()
            let pieces = [bytes.prefix(cut), bytes.dropFirst(cut)].map { SnagLogInterceptor.text(adding: $0, to: &unread) }
            XCTAssertEqual(pieces.joined(), line, "\(cut)")
            XCTAssertFalse(pieces.joined().contains("\u{FFFD}"))
            XCTAssertTrue(unread.isEmpty)
        }
    }

    func testASlowReadIsFollowedByALongerPause() {
        XCTAssertEqual(SnagLogInterceptor.pause(after: .milliseconds(5)), .milliseconds(200))
        XCTAssertEqual(SnagLogInterceptor.pause(after: .seconds(1)), .seconds(2))
        XCTAssertEqual(SnagLogInterceptor.pause(after: .seconds(20)), .seconds(5))
    }
}
