package com.snag.interceptors

import android.util.Base64
import com.snag.core.SnagPlan
import com.snag.models.SnagMockRule
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import java.io.IOException
import java.net.SocketTimeoutException

/** Answers requests in place of the server. */
internal object SnagMockResponder {

    private const val CANCEL_CHECK_MS = 50L

    /**
     * Answers with the rule's response after its delay. Waits on the calling thread, as a slow server would make it wait:
     * a cancelled call and one that passes its read timeout both fail.
     */
    fun respond(rule: SnagMockRule, body: ByteArray, chain: Interceptor.Chain): Response =
        respond(rule.statusCode, rule.headers, body, rule.delayMs, "Mocked", chain)

    /** Does what [plan] says. */
    fun follow(plan: SnagPlan, chain: Interceptor.Chain): Response = when (val outcome = plan.outcome) {
        SnagPlan.Outcome.Server -> {
            wait(plan.delayMs, chain)
            // The delay is not time the request waited for a connection.
            SnagCallTiming.of(chain.call())?.begin()
            chain.proceed(chain.request())
        }
        SnagPlan.Outcome.Lost -> {
            wait(plan.delayMs, chain)
            throw IOException("Connection lost (simulated by Snag)")
        }
        SnagPlan.Outcome.NotRecorded -> {
            wait(plan.delayMs, chain)
            throw IOException("The session Snag replays has no answer to this request")
        }
        is SnagPlan.Outcome.Status -> {
            val headers = mapOf("Content-Type" to "application/json") +
                if (outcome.code == 429 || outcome.code == 503) mapOf("Retry-After" to "5") else emptyMap()
            respond(outcome.code, headers, """{"error":"Simulated by Snag"}""".toByteArray(), plan.delayMs, "Simulated", chain)
        }
        is SnagPlan.Outcome.Recorded -> with(outcome.entry) {
            respond(statusCode, headers, decode(body), plan.delayMs, "Replayed", chain)
        }
    }

    fun decode(body: String): ByteArray = try {
        Base64.decode(body, Base64.DEFAULT)
    } catch (e: IllegalArgumentException) {
        throw IOException("Snag's response body is not valid Base64", e)
    }

    private fun respond(
        statusCode: Int, headers: Map<String, String>, body: ByteArray, delayMs: Long, message: String, chain: Interceptor.Chain
    ): Response {
        val sentAt = System.currentTimeMillis()
        wait(delayMs, chain)

        val builder = Response.Builder()
            .request(chain.request())
            .protocol(Protocol.HTTP_1_1)
            .code(statusCode)
            .message(message)
            .sentRequestAtMillis(sentAt)
            .receivedResponseAtMillis(System.currentTimeMillis())
        try {
            headers.forEach { (name, value) -> builder.addHeader(name, value) }
        } catch (e: IllegalArgumentException) {
            throw IOException("Snag's response has a header OkHttp does not allow", e)
        }
        val contentType = headers.entries.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value
        builder.body(body.toResponseBody(contentType?.toMediaTypeOrNull()))
        return try {
            builder.build()
        } catch (e: IllegalStateException) {
            throw IOException("Snag's response has a status OkHttp does not allow", e)
        }
    }

    private fun wait(delayMs: Long, chain: Interceptor.Chain) {
        val timeoutMs = chain.readTimeoutMillis().toLong()
        val timesOut = timeoutMs in 1 until delayMs
        val waitMs = if (timesOut) timeoutMs else delayMs
        val startedAt = System.nanoTime()
        while (true) {
            if (chain.call().isCanceled()) throw IOException("Canceled")
            val left = waitMs - (System.nanoTime() - startedAt) / 1_000_000
            if (left <= 0) break
            try {
                Thread.sleep(minOf(left, CANCEL_CHECK_MS))
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                throw IOException("Interrupted during a mock delay", e)
            }
        }
        if (timesOut) throw SocketTimeoutException("timeout")
    }
}
