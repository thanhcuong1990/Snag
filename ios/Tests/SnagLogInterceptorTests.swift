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

    func testStartingAndStoppingWhileTheAppPrintsLosesNothing() async throws {
        let console = AppConsole()
        defer { console.restore() }
        let interceptor = SnagLogInterceptor()
        await interceptor.startCapturingOutput()

        let line = String(repeating: "a", count: 20_000)
        let app = AppOutput { print(line) }
        for _ in 0..<50 {
            await interceptor.stopCapturing()
            try await Task.sleep(for: .milliseconds(3))
            await interceptor.startCapturingOutput()
            try await Task.sleep(for: .milliseconds(3))
        }
        await interceptor.stopCapturing()
        await fulfillment(of: [app.stop()], timeout: 10)
        fflush(stdout)

        let printed = app.rounds * line.utf8.count
        let end = Date().addingTimeInterval(10)
        while console.received < printed, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        let received = console.received
        console.restore()
        XCTAssertGreaterThan(printed, 0)
        XCTAssertEqual(received, printed)
    }

    /// Under Xcode or `simctl`, the app's output can be a pipe, which a large print fills.
    func testRedirectingAPrintInProgressNeitherEndsNorBlocksTheApp() async throws {
        let text = Data(repeating: UInt8(ascii: "a"), count: 200_000)
        for _ in 0..<20 {
            let console = AppConsole()
            defer { console.restore() }
            let app = AppOutput { _ = text.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) } }
            try await Task.sleep(for: .milliseconds(3))
            let interceptor = SnagLogInterceptor()
            await interceptor.startCapturingOutput()
            let before = app.rounds
            try await Task.sleep(for: .milliseconds(20))
            await interceptor.stopCapturing()
            await fulfillment(of: [app.stop()], timeout: 10)
            let after = app.rounds
            console.restore()
            XCTAssertGreaterThan(after, before)
        }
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

/// Stands in for the console of the app, and counts what reaches it.
private final class AppConsole: Sendable {
    private let pipe = Pipe()
    private let saved: OSAllocatedUnfairLock<[Int32]>
    private let count = OSAllocatedUnfairLock(initialState: 0)

    var received: Int { count.withLock { $0 } }

    init() {
        fflush(stdout)
        saved = OSAllocatedUnfairLock(initialState: [dup(STDOUT_FILENO), dup(STDERR_FILENO)])
        pipe.fileHandleForReading.readabilityHandler = { [count] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            let found = data.count { $0 == UInt8(ascii: "a") }
            count.withLock { $0 += found }
        }
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
    }

    func restore() {
        let descriptors = saved.withLock { saved in
            defer { saved = [] }
            return saved
        }
        for (copy, original) in zip(descriptors, [STDOUT_FILENO, STDERR_FILENO]) {
            dup2(copy, original)
            close(copy)
        }
    }
}

/// Prints on a thread of its own until it is stopped.
private final class AppOutput: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (rounds: 0, isStopped: false))
    private let finished = XCTestExpectation(description: "The app can still print")

    var rounds: Int { state.withLock { $0.rounds } }

    init(_ printOnce: @escaping @Sendable () -> Void) {
        Thread.detachNewThread { [state, finished] in
            while !state.withLock({ $0.isStopped }) {
                printOnce()
                state.withLock { $0.rounds += 1 }
            }
            finished.fulfill()
        }
    }

    func stop() -> XCTestExpectation {
        state.withLock { $0.isStopped = true }
        return finished
    }
}
