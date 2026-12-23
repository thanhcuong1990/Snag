import Foundation
import os

struct SnagQueueMetricsSnapshot: Sendable {
    let queuedPackets: Int
    let droppedPackets: Int
    let enqueuedPackets: Int
}

/// A lock-guarded FIFO that drops its oldest items when it holds too many items or bytes.
final class SnagBoundedQueue<Element: Sendable>: Sendable {
    private struct State {
        var items: [Element] = []
        var bytes = 0
        var droppedCount = 0
        var enqueuedCount = 0
    }

    private let maxSize: Int
    private let maxBytes: Int
    private let bytesOf: @Sendable (Element) -> Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(maxSize: Int, maxBytes: Int = .max, bytesOf: @escaping @Sendable (Element) -> Int = { _ in 0 }) {
        self.maxSize = max(1, maxSize)
        self.maxBytes = maxBytes
        self.bytesOf = bytesOf
    }

    /// Returns true when older items were dropped to make room.
    /// The newest item is kept even when it alone exceeds `maxBytes`.
    @discardableResult
    func enqueue(_ item: Element) -> Bool {
        let itemBytes = bytesOf(item)
        return state.withLock { state in
            state.enqueuedCount += 1
            var dropped = false
            while !state.items.isEmpty, state.items.count >= maxSize || state.bytes + itemBytes > maxBytes {
                state.bytes -= bytesOf(state.items.removeFirst())
                state.droppedCount += 1
                dropped = true
            }
            state.items.append(item)
            state.bytes += itemBytes
            return dropped
        }
    }

    func drain() -> [Element] {
        state.withLock { state in
            let drained = state.items
            state.items.removeAll()
            state.bytes = 0
            return drained
        }
    }

    func clear() {
        _ = drain()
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
