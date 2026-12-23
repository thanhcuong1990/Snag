package com.snag

import com.snag.interceptors.SnagCaller
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SnagCallerTest {

    private fun frame(type: String, method: String) = StackTraceElement(type, method, "File.kt", 7)

    /** Answers without a network and keeps what [SnagCaller] found on OkHttp's thread. */
    private fun client(found: MutableList<List<String>?>, configure: OkHttpClient.Builder.() -> Unit = {}) = OkHttpClient.Builder()
        .apply(configure)
        .addInterceptor { chain ->
            found += SnagCaller.of(chain)
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK").body("".toResponseBody()).build()
        }

    private fun enqueue(client: OkHttpClient) {
        val done = CountDownLatch(1)
        client.newCall(Request.Builder().url("https://a.test/").build()).enqueue(object : okhttp3.Callback {
            override fun onFailure(call: Call, e: java.io.IOException) = done.countDown()
            override fun onResponse(call: Call, response: Response) = done.countDown()
        })
        assertTrue(done.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun knowsWhoEnqueuedACallAndKeepsTheAppsListener() {
        val found = mutableListOf<List<String>?>()
        var created = 0
        val builder = client(found) { eventListenerFactory { created++; EventListener.NONE } }
        SnagCaller.watch(builder)
        SnagCaller.watch(builder)
        enqueue(builder.build())
        assertEquals(1, created)
        // This test is in the SDK's package but not in one that is left out.
        assertTrue(found.toString(), found.single().orEmpty().first().startsWith("com.snag.SnagCallerTest.enqueue(SnagCallerTest.kt:"))
    }

    @Test
    fun doesNotTakeAnInterceptorForTheCaller() {
        val found = mutableListOf<List<String>?>()
        enqueue(client(found).build())
        assertNull(found.single())
    }

    @Test
    fun leavesOutLibrariesAndWhatRunsInsideTheCall() {
        val stack = arrayOf(
            frame("com.shop.AuthInterceptor", "intercept"), frame("okhttp3.internal.connection.RealCall", "execute"),
            frame("retrofit2.OkHttpCall", "execute"), frame("com.shop.Cart", "load"), frame("java.lang.Thread", "run"))
        assertEquals(listOf("com.shop.Cart.load(File.kt:7)"), SnagCaller.names(stack))
        assertNull(SnagCaller.names(arrayOf(frame("com.facebook.react.modules.network.NetworkingModule", "sendRequest"))))
    }
}
