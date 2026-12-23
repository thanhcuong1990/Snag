import XCTest
@testable import Snag

final class SnagBoundedQueueTests: XCTestCase {
    func testDropOldestWhenQueueIsFull() {
        let queue = SnagBoundedQueue<Int>(maxSize: 2)

        XCTAssertFalse(queue.enqueue(1))
        XCTAssertFalse(queue.enqueue(2))
        XCTAssertTrue(queue.enqueue(3))

        let drained = queue.drain()
        XCTAssertEqual(drained, [2, 3])

        let snapshot = queue.snapshot()
        XCTAssertEqual(snapshot.queuedPackets, 0)
        XCTAssertEqual(snapshot.droppedPackets, 1)
        XCTAssertEqual(snapshot.enqueuedPackets, 3)
    }

    func testDropsOldestUntilTheBytesFit() {
        let queue = SnagBoundedQueue<String>(maxSize: 10, maxBytes: 10) { $0.utf8.count }
        queue.enqueue("aaaa")
        queue.enqueue("bbbb")
        XCTAssertTrue(queue.enqueue("cccccccc"))
        XCTAssertEqual(queue.snapshot().droppedPackets, 2)
        XCTAssertEqual(queue.drain(), ["cccccccc"])

        XCTAssertFalse(queue.enqueue("dddddddd"), "a drained queue holds no bytes")
        queue.enqueue("an item larger than the limit")
        XCTAssertEqual(queue.drain(), ["an item larger than the limit"])
    }
}
