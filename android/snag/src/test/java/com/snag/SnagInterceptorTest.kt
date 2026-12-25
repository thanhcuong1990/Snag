package com.snag

import com.snag.interceptors.sentHeaders
import com.snag.models.SnagLog
import com.snag.models.SnagPacket
import com.snag.models.SnagRequestInfo
import com.snag.network.SnagBrowser
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.ResponseBody.Companion.asResponseBody
import okio.Buffer
import okio.Source
import okio.Timeout
import okio.buffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class SnagInterceptorTest {

    private fun headers(body: RequestBody, vararg headers: Pair<String, String>) =
        Request.Builder().url("https://a.test/").post(body).apply { headers.forEach { header(it.first, it.second) } }.build().sentHeaders()

    /** OkHttp sends the content type of the body even when the app set another one. */
    @Test
    fun headersHoldTheContentTypeOfTheBody() {
        val json = "{}".toByteArray().toRequestBody("application/json".toMediaType())
        assertEquals(mapOf("a" to "1", "Content-Type" to "application/json"), headers(json, "a" to "1"))
        assertEquals(mapOf("Content-Type" to "application/json"), headers(json, "content-type" to "text/plain"))
        assertEquals(mapOf("content-type" to "text/plain"), headers("{}".toByteArray().toRequestBody(), "content-type" to "text/plain"))
    }

    private val sent = LinkedBlockingQueue<SnagRequestInfo>()

    private fun browser() = object : SnagBrowser {
        override fun sendPacket(requestInfo: SnagRequestInfo) = Unit
        override fun sendPacket(requestInfo: SnagRequestInfo, packetId: String) { sent += requestInfo }
        override fun sendLog(log: SnagLog) = Unit
        override fun sendPacket(packet: SnagPacket) = Unit
        override fun addPacketListener(listener: SnagBrowser.PacketListener) = Unit
        override fun removePacketListener(listener: SnagBrowser.PacketListener) = Unit
    }

    private fun client(answer: Response.Builder.() -> Unit) = OkHttpClient.Builder().also(Snag::addInterceptor).addInterceptor { chain ->
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK").apply(answer).build()
    }.build()

    private fun OkHttpClient.get(path: String = "") = newCall(Request.Builder().url("https://a.test/$path").build()).execute()

    private fun nextSent() = requireNotNull(sent.poll(5, TimeUnit.SECONDS)) { "Nothing was sent" }

    /** Encoding a captured body needs Android. */
    private val tooLargeToCapture get() = Buffer().asResponseBody(null, Long.MAX_VALUE)

    @After
    fun stop() = Snag.shutdown()

    /** The status arrives before the connection breaks, so it says nothing about the body. */
    @Test
    fun aResponseThatBreaksOffIsReportedAsAnError() {
        SnagBrowser.initialize(browser())
        client { body(BrokenSource().buffer().asResponseBody("application/json".toMediaType(), 100)) }.get().use { response ->
            assertThrows(IOException::class.java) { response.body!!.bytes() }
        }

        assertEquals(null, nextSent().statusCode)
        val answered = nextSent()
        assertEquals("200", answered.statusCode)
        assertEquals("IOException: connection lost", answered.error)
    }

    /** OkHttp keeps the time a cached response first arrived, which is long before this request. */
    @Test
    fun aCachedResponseEndsAfterItsRequestStarted() {
        SnagBrowser.initialize(browser())
        client { receivedResponseAtMillis(1_000).body(tooLargeToCapture) }.get().close()

        nextSent()
        val answered = nextSent()
        assertTrue(answered.endDate!! >= answered.startDate)
    }

    @Test
    fun aClientMadeBeforeSnagStartedIsCapturedAfterEveryStart() {
        val client = client { body(tooLargeToCapture) }
        client.get("early").close()

        repeat(2) { start ->
            SnagBrowser.initialize(browser())
            client.get("$start").close()
            // The answer to a request from before the start may still arrive.
            val captured = generateSequence { nextSent() }.filter { it.url.endsWith("/$start") }.take(2).map { it.statusCode }.toList()
            assertEquals(listOf(null, "200"), captured)
            Snag.shutdown()
        }
    }

    private class BrokenSource : Source {
        private var hasStarted = false

        override fun read(sink: Buffer, byteCount: Long): Long {
            if (hasStarted) throw IOException("connection lost")
            hasStarted = true
            sink.writeUtf8("{")
            return 1
        }

        override fun timeout() = Timeout.NONE
        override fun close() = Unit
    }
}
