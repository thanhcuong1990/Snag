package com.snag

import com.snag.interceptors.SnagCallTiming
import com.snag.interceptors.SnagCaller
import com.snag.models.SnagRequestTiming
import okhttp3.Cache
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.IOException
import java.io.OutputStream
import java.lang.reflect.Modifier
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.Collections
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class SnagCallTimingTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val server = ServerSocket(0, 50, InetAddress.getLoopbackAddress()).also { socket ->
        thread(isDaemon = true) {
            while (!socket.isClosed) {
                val connection = try { socket.accept() } catch (_: IOException) { break }
                thread(isDaemon = true) { connection.use(::serve) }
            }
        }
    }

    @After
    fun stop() = server.close()

    /** Waits before it answers and again before the last part of the body. */
    private fun serve(connection: Socket) {
        val input = connection.getInputStream().bufferedReader()
        val output = connection.getOutputStream()
        while (true) {
            val path = input.readLine()?.split(" ")?.get(1)?.substringBefore("?") ?: return
            val headers = generateSequence { input.readLine()?.ifEmpty { null } }.map { it.lowercase() }.toList()
            val length = headers.firstOrNull { it.startsWith("content-length:") }?.substringAfter(":")?.trim()?.toInt() ?: 0
            repeat(length) { input.read() }
            when (path) {
                "/silent" -> Thread.sleep(5_000)
                "/redirect" -> output.text("HTTP/1.1 302 Found\r\nLocation: /slow\r\nContent-Length: 0\r\n\r\n")
                "/cached" -> output.text("HTTP/1.1 200 OK\r\nCache-Control: max-age=600\r\nContent-Length: 2\r\n\r\n{}")
                "/checked" -> output.text(
                    if (headers.any { it.startsWith("if-none-match:") }) "HTTP/1.1 304 Not Modified\r\nETag: \"a\"\r\nContent-Length: 0\r\n\r\n"
                    else "HTTP/1.1 200 OK\r\nCache-Control: no-cache\r\nETag: \"a\"\r\nContent-Length: 2\r\n\r\n{}")
                else -> {
                    Thread.sleep(PAUSE)
                    output.text("HTTP/1.1 200 OK\r\nContent-Length: 40\r\n\r\n" + "a".repeat(20))
                    Thread.sleep(PAUSE)
                    if (path == "/cut") return
                    output.text("a".repeat(20))
                }
            }
        }
    }

    private fun OutputStream.text(text: String) {
        write(text.toByteArray())
        flush()
    }

    private var timing: List<SnagRequestTiming>? = null

    /** Does what `SnagInterceptor` does around a request. */
    private fun client(configure: OkHttpClient.Builder.() -> Unit = {}) = OkHttpClient.Builder().apply(configure).also(SnagCaller::watch)
        .addInterceptor { chain ->
            val measured = SnagCallTiming.of(chain.call())
            measured?.begin()
            try {
                chain.proceed(chain.request()).also { it.peekBody(1_000).bytes() }
            } finally {
                timing = measured?.snapshot()
            }
        }.build()

    private fun OkHttpClient.load(path: String, body: String? = null, host: String = "127.0.0.1"): List<SnagRequestTiming> {
        val url = "http://user:pass@$host:${server.localPort}$path"
        newCall(Request.Builder().url(url).apply { body?.let { post(it.toByteArray().toRequestBody()) } }.build()).execute().close()
        return requireNotNull(timing)
    }

    private fun SnagRequestTiming.millis(name: String) = phases.firstOrNull { it.name == name }?.let { (it.end - it.start) * 1_000 }

    @Test
    fun separatesTheServersWorkFromTheDownload() {
        val client = client()
        val first = client.load("/slow", body = "hello", host = "localhost").single()
        assertNull(first.url)
        assertNull(first.reusedConnection)
        assertNotNull(first.millis("dns"))
        assertNotNull(first.millis("connect"))
        assertTrue("$first", first.millis("waiting")!! >= PAUSE * 0.9)
        assertTrue("$first", first.millis("download")!! >= PAUSE * 0.9)
        first.phases.zipWithNext { phase, next -> assertTrue("${phase.name} overlaps ${next.name}", phase.end <= next.start) }

        val second = client.load("/slow", host = "localhost").single()
        assertEquals(true, second.reusedConnection)
        assertNull(second.millis("connect"))
    }

    @Test
    fun aRedirectIsTimedOnItsOwnAndHidesSecrets() {
        val timing = client().load("/redirect?token=secret")
        assertEquals(listOf("/redirect", "/slow").map { "http://127.0.0.1:${server.localPort}$it" }, timing.map { it.url })
        assertTrue("$timing", timing[1].millis("waiting")!! >= PAUSE * 0.9)
    }

    @Test
    fun aResponseFromTheCacheSaysSoUnlessTheServerWasAsked() {
        val client = client { cache(Cache(folder.newFolder(), 1_000_000)) }
        client.load("/cached")
        assertEquals(listOf(SnagRequestTiming(fromCache = true, phases = emptyList())), client.load("/cached"))

        client.load("/checked")
        val checked = client.load("/checked").single()
        assertNull(checked.fromCache)
        assertNotNull(checked.millis("waiting"))
    }

    @Test
    fun aFailedRequestShowsWhereItStopped() {
        val client = client { readTimeout(300, TimeUnit.MILLISECONDS).retryOnConnectionFailure(false) }
        for ((path, phase) in mapOf("/silent" to "waiting", "/cut" to "download")) {
            try { client.load(path) } catch (_: IOException) { }
            assertEquals("$timing", phase, timing!!.last().phases.last().name)
        }
    }

    /** Names every event, also those of an OkHttp newer than the one this SDK is built with. */
    private fun events(configure: OkHttpClient.Builder.() -> OkHttpClient): List<String> {
        val seen = Collections.synchronizedList(mutableListOf<String>())
        val listener = object : EventListener() {
            override fun callStart(call: Call) { seen += "callStart" }
            override fun connectionAcquired(call: Call, connection: okhttp3.Connection) { seen += "connectionAcquired" }
            override fun connectionReleased(call: Call, connection: okhttp3.Connection) { seen += "connectionReleased" }
            override fun requestHeadersEnd(call: Call, request: Request) { seen += "requestHeadersEnd ${request.method}" }
            override fun requestBodyEnd(call: Call, byteCount: Long) { seen += "requestBodyEnd $byteCount" }
            override fun responseHeadersEnd(call: Call, response: okhttp3.Response) { seen += "responseHeadersEnd ${response.code}" }
            override fun responseBodyEnd(call: Call, byteCount: Long) { seen += "responseBodyEnd $byteCount" }
            override fun callEnd(call: Call) { seen += "callEnd" }
        }
        val client = OkHttpClient.Builder().eventListener(listener).configure()
        client.newCall(Request.Builder().url("http://127.0.0.1:${server.localPort}/slow").post("hello".toByteArray().toRequestBody()).build())
            .execute().use { it.body!!.bytes() }
        return seen.toList()
    }

    @Test
    fun theAppsListenerStillGetsEveryEvent() {
        val alone = events { build() }
        assertTrue("$alone", alone.contains("requestBodyEnd 5") && alone.contains("callEnd"))
        assertEquals(alone, events { also(SnagCaller::watch).build() })

        // An event this OkHttp has must reach the app, or its listener has to stay as it is.
        val call = OkHttpClient().newCall(Request.Builder().url("http://a.test/").build())
        val app = object : EventListener() {}
        val used = SnagCallTiming.listen(call, app)
        if (used === app || EventListener::class.java.methods.any { it.name == "plus" }) return
        val events = EventListener::class.java.declaredMethods.filter { Modifier.isPublic(it.modifiers) && !Modifier.isStatic(it.modifiers) }
        assertEquals(emptyList<String>(), events.map { it.name } - used.javaClass.declaredMethods.map { it.name }.toSet())
    }

    private companion object {
        const val PAUSE = 100L
    }
}
