package com.snag.network

import com.snag.network.SnagHeartbeat.Step
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class SnagHeartbeatTest {
    private val heartbeat = SnagHeartbeat<String> { it.length.toLong() }

    @Test
    fun anAnswerConfirmsOnlyWhatWasWrittenBeforeThePing() {
        heartbeat.written("before")
        assertEquals(Step.PING, heartbeat.tick())
        heartbeat.written("still before")
        heartbeat.pinging()
        heartbeat.written("after")
        heartbeat.answered()
        assertEquals(listOf("after"), heartbeat.close())
    }

    @Test
    fun aConnectionIsLostAfterEveryAllowedMissEvenWhenThePingCannotBeWritten() {
        assertEquals(Step.PING, heartbeat.tick())
        repeat(SnagHeartbeat.ALLOWED_MISSES - 1) { assertEquals(Step.WAIT, heartbeat.tick()) }
        assertEquals(Step.LOST, heartbeat.tick())
    }

    @Test
    fun anItemWrittenWhileTheConnectionClosesIsRefused() {
        heartbeat.written("held")
        assertEquals(listOf("held"), heartbeat.close())
        assertFalse(heartbeat.written("late"))
    }
}
