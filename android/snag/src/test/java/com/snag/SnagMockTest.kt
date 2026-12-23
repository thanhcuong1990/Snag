package com.snag

import com.snag.core.SnagMockTable
import com.snag.interceptors.SnagMockResponder
import com.snag.models.SnagMockRule
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class SnagMockTest {

    @After
    fun tearDown() = SnagMockTable.clear()

    private fun rule(url: String, method: String? = null, id: String = "1", delayMs: Long = 0) = SnagMockRule(
        id = id, method = method, url = url, statusCode = 503,
        headers = mapOf("content-type" to "application/json"), body = "", delayMs = delayMs
    )

    /** The iOS SDK runs the same cases, so one rule matches alike on both platforms. */
    @Test
    fun urlMatching() {
        val cases = listOf(
            Triple("https://a.test/cart", "https://a.test/cart", true),
            Triple("https://a.test/cart", "https://A.test/cart?page=2#top", true),
            Triple("https://a.test/cart", "https://a.test/cart/1", false),
            Triple("https://a.test/cart?page=1", "https://a.test/cart?page=1", true),
            Triple("https://a.test/cart?page=1", "https://a.test/cart?page=2", false),
            Triple("https://a.test/cart?*page=2", "https://a.test/cart?size=5&page=2", true),
            Triple("*/orders/*/items", "https://a.test/v1/orders/42/items", true),
            Triple("*/orders/*/items", "https://a.test/v1/orders/42/items/7", false),
            Triple("*/ab*ab", "https://a.test/abxabab", true),
            Triple("*", "https://a.test/", true),
            Triple("https://a.test/a.b", "https://a.test/aXb", false),
        )
        for ((pattern, url, expected) in cases) {
            assertEquals("$pattern on $url", expected, rule(pattern).matches("GET", url))
        }
        assertEquals(true, rule("*", method = "POST").matches("post", "https://a.test/"))
        assertEquals(false, rule("*", method = "POST").matches("GET", "https://a.test/"))
    }

    @Test
    fun rulesLeaveWithTheAppThatSetThem() {
        val first = Any()
        val second = Any()
        SnagMockTable.set(listOf(rule("*/one", id = "a")), first)
        SnagMockTable.set(listOf(rule("*/two", id = "b")), second)
        SnagMockTable.removeAll(first)
        assertNull(SnagMockTable.rule("GET", "https://a.test/one"))
        assertEquals("b", SnagMockTable.rule("GET", "https://a.test/two")?.id)
    }

    private fun client(rule: SnagMockRule, body: String, readTimeoutMs: Long = 10_000) = OkHttpClient.Builder()
        .readTimeout(readTimeoutMs, TimeUnit.MILLISECONDS)
        .addInterceptor { chain -> SnagMockResponder.respond(rule, body.toByteArray(), chain) }
        .build()

    private val request = Request.Builder().url("https://mock.invalid/cart").build()

    @Test
    fun respondsWithoutTheNetwork() {
        client(rule("*"), """{"items":[]}""").newCall(request).execute().use { response ->
            assertEquals(503, response.code)
            assertEquals("application/json", response.header("Content-Type"))
            assertEquals("""{"items":[]}""", response.body?.string())
        }
    }

    @Test
    fun aDelayPastTheReadTimeoutFailsAsATimeout() {
        assertThrows(SocketTimeoutException::class.java) {
            client(rule("*", delayMs = 5_000), "", readTimeoutMs = 100).newCall(request).execute()
        }
    }

    @Test
    fun cancellingEndsTheDelay() {
        val call = client(rule("*", delayMs = 5_000), "").newCall(request)
        val startedAt = System.nanoTime()
        thread { Thread.sleep(100); call.cancel() }
        assertThrows(IOException::class.java) { call.execute() }
        assertEquals(true, System.nanoTime() - startedAt < 2_000_000_000)
    }

    /** OkHttp rethrows anything but an IOException on its own thread, which ends the app. */
    @Test
    fun aStatusOkHttpRefusesFailsTheCall() {
        assertThrows(IOException::class.java) {
            client(rule("*").copy(statusCode = -1), "").newCall(request).execute()
        }
    }
}
