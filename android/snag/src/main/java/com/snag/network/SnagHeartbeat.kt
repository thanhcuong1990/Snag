package com.snag.network

/**
 * Tells whether the desktop app still reads one connection, and holds what it has not confirmed yet.
 *
 * A connection whose other side lost power or its network stays open and silently takes every packet.
 * The desktop app reads in order, so its answer to a ping confirms every packet written before that ping.
 */
internal class SnagHeartbeat<T>(private val bytesOf: (T) -> Long) {

    enum class Step { PING, WAIT, LOST }

    private class Held<T>(val number: Long, val item: T)

    private val held = ArrayDeque<Held<T>>()
    private var heldBytes = 0L
    private var writtenCount = 0L
    private var isWaiting = false
    private var pingedAt: Long? = null
    private var misses = 0
    private var isClosed = false

    /** Call right after `item` was written, in the order of the writes. False when the connection closed meanwhile. */
    @Synchronized
    fun written(item: T): Boolean {
        if (isClosed) return false
        writtenCount += 1
        held.addLast(Held(writtenCount, item))
        heldBytes += bytesOf(item)
        while (held.size > MAX_ITEMS || (held.size > 1 && heldBytes > MAX_BYTES)) {
            heldBytes -= bytesOf(held.removeFirst().item)
        }
        return true
    }

    /** Call right before the ping is written. */
    @Synchronized
    fun pinging() {
        pingedAt = writtenCount
    }

    /** Call every `INTERVAL_MS`. Counting calls instead of time keeps a frozen app from finding every connection lost. */
    @Synchronized
    fun tick(): Step {
        if (!isWaiting) {
            isWaiting = true
            misses = 0
            return Step.PING
        }
        misses += 1
        return if (misses < ALLOWED_MISSES) Step.WAIT else Step.LOST
    }

    @Synchronized
    fun answered() {
        val confirmed = pingedAt ?: return
        pingedAt = null
        isWaiting = false
        while (held.isNotEmpty() && held.first().number <= confirmed) heldBytes -= bytesOf(held.removeFirst().item)
    }

    /** Hands over what was not confirmed, oldest first. */
    @Synchronized
    fun close(): List<T> {
        isClosed = true
        val items = held.map { it.item }
        held.clear()
        heldBytes = 0
        return items
    }

    companion object {
        const val INTERVAL_MS = 5_000L
        /** Generous, because an answer waits behind large packets on a slow network. */
        const val ALLOWED_MISSES = 4
        /** A request is up to two items: its start and its end. */
        const val MAX_ITEMS = 500
        private const val MAX_BYTES = 10_000_000L
    }
}
