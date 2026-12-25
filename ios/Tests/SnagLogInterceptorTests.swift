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

    /// Under Xcode or `simctl`, the app's output can be a pipe too.
    func testStartingAndStoppingWhileTheAppPrintsDoesNotEndOrBlockIt() async throws {
        let interceptor = SnagLogInterceptor.shared
        await interceptor.stopCapturing() // A debug build captures from launch.
        fflush(stdout)
        let console = dup(STDOUT_FILENO)
        let output = Pipe()
        output.fileHandleForReading.readabilityHandler = { _ = $0.availableData }
        dup2(output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        defer {
            dup2(console, STDOUT_FILENO)
            close(console)
            output.fileHandleForReading.readabilityHandler = nil
        }
        let isDone = OSAllocatedUnfairLock(initialState: false)
        let finished = expectation(description: "The app can still print")
        Thread.detachNewThread {
            let text = Data(repeating: 97, count: 200_000)
            while !isDone.withLock({ $0 }) {
                _ = text.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            }
            finished.fulfill()
        }
        for _ in 0..<100 {
            await interceptor.startCapturingOutput()
            try await Task.sleep(for: .milliseconds(3))
            await interceptor.stopCapturing()
            try await Task.sleep(for: .milliseconds(1))
        }
        isDone.withLock { $0 = true }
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
