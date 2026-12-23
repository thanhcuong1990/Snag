package com.snag.network

internal data class SnagBoundedQueueSnapshot(
    val size: Int,
    val droppedCount: Long,
    val enqueuedCount: Long
)

internal data class SnagBoundedQueueEnqueueResult(
    val dropped: Boolean,
    val size: Int,
    val droppedCount: Long
)

internal class SnagBoundedQueue<T>(
    private val maxSize: Int,
    private val maxBytes: Long = Long.MAX_VALUE,
    private val bytesOf: (T) -> Long = { 0L }
) {
    private val queue = ArrayDeque<T>()
    private var queuedBytes: Long = 0
    private var droppedCount: Long = 0
    private var enqueuedCount: Long = 0

    init {
        require(maxSize > 0) { "maxSize must be greater than zero" }
        require(maxBytes > 0) { "maxBytes must be greater than zero" }
    }

    /** Drops the oldest items to make room. The newest item is kept even when it alone exceeds `maxBytes`. */
    @Synchronized
    fun enqueue(item: T): SnagBoundedQueueEnqueueResult {
        val itemBytes = bytesOf(item)
        enqueuedCount += 1
        var dropped = false
        while (queue.isNotEmpty() && (queue.size >= maxSize || queuedBytes + itemBytes > maxBytes)) {
            queuedBytes -= bytesOf(queue.removeFirst())
            droppedCount += 1
            dropped = true
        }
        queue.addLast(item)
        queuedBytes += itemBytes
        return SnagBoundedQueueEnqueueResult(
            dropped = dropped,
            size = queue.size,
            droppedCount = droppedCount
        )
    }

    @Synchronized
    fun drain(): List<T> {
        val drained = queue.toList()
        queue.clear()
        queuedBytes = 0
        return drained
    }

    @Synchronized
    fun size(): Int = queue.size

    @Synchronized
    fun snapshot(): SnagBoundedQueueSnapshot {
        return SnagBoundedQueueSnapshot(
            size = queue.size,
            droppedCount = droppedCount,
            enqueuedCount = enqueuedCount
        )
    }
}
