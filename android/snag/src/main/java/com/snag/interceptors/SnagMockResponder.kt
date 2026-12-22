package com.snag.interceptors

import com.snag.models.SnagMockRule
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import java.io.IOException
import java.net.SocketTimeoutException

/** Builds the response of a mock rule without touching the network. */
internal object SnagMockResponder {

    private const val CANCEL_CHECK_MS = 50L

    /**
     * Waits for the rule's delay on the calling thread, as a slow server would make it wait:
     * a cancelled call and one that passes its read timeout both fail.
     */
    fun respond(rule: SnagMockRule, body: ByteArray, chain: Interceptor.Chain): Response {
        val sentAt = System.currentTimeMillis()
        wait(rule.delayMs, chain)

        val builder = Response.Builder()
            .request(chain.request())
            .protocol(Protocol.HTTP_1_1)
            .code(rule.statusCode)
            .message("Mocked")
            .sentRequestAtMillis(sentAt)
            .receivedResponseAtMillis(System.currentTimeMillis())
        try {
            rule.headers.forEach { (name, value) -> builder.addHeader(name, value) }
        } catch (e: IllegalArgumentException) {
            throw IOException("The mock rule has a header OkHttp does not allow", e)
        }
        val contentType = rule.headers.entries.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value
        return builder.body(body.toResponseBody(contentType?.toMediaTypeOrNull())).build()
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
