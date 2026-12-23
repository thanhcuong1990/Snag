package com.snag

import com.snag.core.SnagPlan
import com.snag.core.SnagSimulator
import com.snag.interceptors.SnagMockResponder
import com.snag.models.SnagBadDay
import com.snag.models.SnagReplay
import com.snag.models.SnagSimulation
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException

class SnagSimulatorTest {

    @After
    fun tearDown() = SnagSimulator.clear()

    private fun plan(url: String, method: String = "GET", body: String? = null, roll: Int = 99, host: String = "a.test") =
        SnagSimulator.plan(method, url, host, body?.toByteArray()) { roll }

    private fun outcome(url: String, method: String = "GET", body: String? = null) =
        when (val outcome = plan(url, method, body)?.outcome) {
            is SnagPlan.Outcome.Recorded -> outcome.entry.statusCode.toString()
            null -> "server"
            else -> outcome.toString()
        }

    private fun entry(status: Int, url: String, method: String = "GET", hash: String? = null, operation: String? = null) =
        SnagReplay.Entry(method, url, operation, hash, status, emptyMap(), "", 0)

    private fun replay(vararg entries: SnagReplay.Entry, asksServer: Boolean = false) =
        SnagSimulator.set(SnagSimulation(replay = SnagReplay("s", entries.toList(), asksServer)), this)

    /** The iOS SDK runs the same cases. */
    @Test
    fun badDaySplitsRequestsByPercent() {
        SnagSimulator.set(SnagSimulation(badDay = SnagBadDay("*/v1/*", 10, 20, listOf(503), 40)), this)
        val url = "https://a.test/v1/cart?x=1"
        assertEquals(SnagPlan(40, SnagPlan.Outcome.Lost), plan(url, roll = 9))
        assertEquals(SnagPlan(40, SnagPlan.Outcome.Status(503)), plan(url, roll = 10))
        assertEquals(SnagPlan(40, SnagPlan.Outcome.Status(503)), plan(url, roll = 29))
        assertEquals(SnagPlan(40, SnagPlan.Outcome.Server), plan(url, roll = 30))
        assertNull(plan("https://a.test/v2/cart", roll = 0))
        assertNull("the development server must keep working", plan(url, roll = 0, host = "10.0.2.2"))
    }

    @Test
    fun replayAnswersInOrderThenRepeatsTheLast() {
        replay(entry(200, "https://a.test/cart?b=2&a=1"), entry(201, "https://a.test/cart?a=1&b=2"), entry(500, "https://a.test/cart"))
        val url = "https://a.test/cart?a=1&b=2#top"
        assertEquals(listOf("200", "201", "201"), List(3) { outcome(url) })
        assertEquals("500", outcome("https://a.test/cart"))
        assertEquals("NotRecorded", outcome(url, method = "DELETE"))
        assertEquals("NotRecorded", outcome("https://a.test/other"))
    }

    @Test
    fun replayPrefersTheSameBody() {
        // SHA-256 of "one"
        val one = "7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed"
        replay(entry(200, "https://a.test/add", "POST", "other"), entry(201, "https://a.test/add", "POST", one))
        assertEquals("201", outcome("https://a.test/add", "POST", "one"))
        assertEquals("200", outcome("https://a.test/add", "POST", "new time 5"))
    }

    @Test
    fun replayKeepsGraphQLOperationsApart() {
        val url = "https://a.test/graphql"
        replay(entry(200, url, "POST", operation = "Cart"), entry(201, url, "POST", operation = "CartItems"))
        assertEquals("201", outcome(url, "POST", """{"query":"query CartItems { id }"}"""))
        assertEquals("200", outcome(url, "POST", """{"operationName":"Cart"}"""))
        assertEquals("NotRecorded", outcome(url, "POST", """{"operationName":"Wishlist"}"""))
    }

    @Test
    fun unknownRequestsCanGoToTheServerAndConditionsLeaveWithTheirApp() {
        replay(entry(200, "https://a.test/cart"), asksServer = true)
        assertNull(plan("https://a.test/other"))
        SnagSimulator.removeAll(this)
        assertNull(plan("https://a.test/cart"))
    }

    @Test
    fun followsThePlanWithoutTheNetwork() {
        fun execute(outcome: SnagPlan.Outcome) = OkHttpClient.Builder()
            .addInterceptor { chain -> SnagMockResponder.follow(SnagPlan(0, outcome), chain) }.build()
            .newCall(Request.Builder().url("https://mock.invalid/").build()).execute()
        execute(SnagPlan.Outcome.Status(429)).use {
            assertEquals(429, it.code)
            assertEquals("5", it.header("Retry-After"))
        }
        assertThrows(IOException::class.java) { execute(SnagPlan.Outcome.Lost) }
    }
}
