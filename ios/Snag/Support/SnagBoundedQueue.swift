import Foundation
import os

struct SnagQueueMetricsSnapshot: Sendable {
    let queuedPackets: Int
    let droppedPackets: Int
    let enqueuedPackets: Int
}

/// A lock-guarded FIFO that drops its oldest item when full.
final class SnagBoundedQueue<Element: Sendable>: Sendable {
    private struct State {
        var items: [Element] = []
        var droppedCount = 0
        var enqueuedCount = 0
    }

    private let maxSize: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(maxSize: Int) {
        self.maxSize = max(1, maxSize)
    }

    /// Returns true when the oldest item was dropped to make room.
    @discardableResult
    func enqueue(_ item: Element) -> Bool {
        state.withLock { state in
            state.enqueuedCount += 1
            var dropped = false
            if state.items.count >= maxSize {
                state.items.removeFirst()
                state.droppedCount += 1
                dropped = true
            }
            state.items.append(item)
            return dropped
        }
    }

    func drain() -> [Element] {
        state.withLock { state in
            let drained = state.items
            state.items.removeAll()
            return drained
        }
    }

    func clear() {
        state.withLock { $0.items.removeAll() }
    }

    func snapshot() -> SnagQueueMetricsSnapshot {
        state.withLock { state in
            SnagQueueMetricsSnapshot(
                queuedPackets: state.items.count,
                droppedPackets: state.droppedCount,
                enqueuedPackets: state.enqueuedCount
            )
        }
    }
}
