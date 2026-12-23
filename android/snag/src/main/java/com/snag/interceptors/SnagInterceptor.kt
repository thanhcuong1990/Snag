package com.snag.interceptors

import android.util.Base64
import com.snag.core.SnagMockTable
import com.snag.core.SnagSimulator
import com.snag.core.log.SnagInternalLogger
import com.snag.network.SnagBrowser
import com.snag.models.SnagRequestInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okio.Buffer
import java.util.UUID

/**
 * OkHttp Interceptor that captures network requests and responses for Snag.
 *
 * Requests that match a mock rule or a test condition from the desktop app are answered without the network.
 * Every other request passes through unmodified, and request body capture
 * happens AFTER the response is received. Body bytes are buffered in memory bounded by
 * `maxBodyCaptureBytes`; Base64 encoding and packet shipping are dispatched to a
 * background coroutine so the OkHttp call thread is not blocked by encoding.
 */
class SnagInterceptor private constructor() : Interceptor {

    private val browser by lazy { SnagBrowser.getInstance() }
    private val captureScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val packetId = UUID.randomUUID().toString()
        val startDateSeconds = System.currentTimeMillis() / 1000.0

        browser.sendPacket(
            requestInfo = SnagRequestInfo(
                url = request.url.toString(),
                requestMethod = request.method,
                requestHeaders = request.sentHeaders(),
                requestBody = null,
                startDate = startDateSeconds
            ),
            packetId = packetId
        )

        val mock = SnagMockTable.rule(method = request.method, url = request.url.toString())
        val plan = if (mock != null || !SnagSimulator.isActive) null else SnagSimulator.plan(
            method = request.method,
            url = request.url.toString(),
            host = request.url.host,
            body = captureRequestBytes(request.body, maxBodyCaptureBytes).first
        )

        return try {
            val response = when {
                mock != null -> SnagMockResponder.respond(mock, Base64.decode(mock.body, Base64.DEFAULT), chain)
                plan != null -> SnagMockResponder.follow(plan, chain)
                else -> chain.proceed(request)
            }

            val cap = maxBodyCaptureBytes
            val (responseBytes, responseTruncated) = captureResponseBytes(response, cap)
            val (requestBytes, requestTruncated) = captureRequestBytes(request.body, cap)

            val endDateSeconds = response.receivedResponseAtMillis / 1000.0
            val responseHeaders = response.headers.toMap()
            val statusCode = response.code.toString()

            captureScope.launch {
                val responseB64 = responseBytes?.let { Base64.encodeToString(it, Base64.NO_WRAP) }
                val requestB64 = requestBytes?.let { Base64.encodeToString(it, Base64.NO_WRAP) }

                browser.sendPacket(
                    requestInfo = SnagRequestInfo(
                        url = request.url.toString(),
                        requestMethod = request.method,
                        requestHeaders = request.sentHeaders(),
                        responseHeaders = responseHeaders,
                        startDate = startDateSeconds,
                        endDate = endDateSeconds,
                        responseData = responseB64,
                        requestBody = requestB64,
                        statusCode = statusCode,
                        requestBodyTruncated = if (requestTruncated) true else null,
                        responseBodyTruncated = if (responseTruncated) true else null,
                        mockId = mock?.id,
                        simulated = plan?.label
                    ),
                    packetId = packetId
                )
            }

            response
        } catch (e: Exception) {
            browser.sendPacket(
                requestInfo = SnagRequestInfo(
                    url = request.url.toString(),
                    requestMethod = request.method,
                    requestHeaders = request.sentHeaders(),
                    requestBody = null,
                    startDate = startDateSeconds,
                    endDate = System.currentTimeMillis() / 1000.0,
                    statusCode = "ERR",
                    mockId = mock?.id,
                    error = describe(e),
                    simulated = plan?.label
                ),
                packetId = packetId
            )
            throw e
        }
    }

    private fun describe(e: Exception): String =
        listOfNotNull(e.javaClass.simpleName, e.message).joinToString(": ")

    private fun captureResponseBytes(response: Response, cap: Int): Pair<ByteArray?, Boolean> {
        val contentLength = response.body?.contentLength() ?: -1L
        if (contentLength > cap) return null to true

        return try {
            val bytes = response.peekBody(cap.toLong()).bytes()
            val truncated = contentLength == -1L && bytes.size >= cap
            bytes to truncated
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Snag: Failed to read response body")
            null to false
        }
    }

    private fun captureRequestBytes(body: RequestBody?, cap: Int): Pair<ByteArray?, Boolean> {
        if (body == null) return null to false
        if (body.isOneShot() || body.isDuplex()) return null to false

        val contentLength = try { body.contentLength() } catch (_: Exception) { -1L }
        if (contentLength > cap) return null to true
        if (contentLength < 0) return null to true

        return try {
            val buffer = Buffer()
            body.writeTo(buffer)
            if (buffer.size > cap) {
                val capped = ByteArray(cap)
                buffer.readFully(capped)
                capped to true
            } else {
                buffer.readByteArray() to false
            }
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Snag: Failed to read request body")
            null to false
        }
    }

    internal fun shutdown() {
        captureScope.cancel()
    }

    companion object {
        @Volatile
        private var instance: SnagInterceptor? = null

        @Volatile
        private var maxBodyCaptureBytes: Int = 1_048_576

        @JvmStatic
        fun getInstance(): SnagInterceptor =
            instance ?: synchronized(this) {
                instance ?: SnagInterceptor().also { instance = it }
            }

        @JvmStatic
        fun configure(maxBodyCaptureBytes: Int) {
            this.maxBodyCaptureBytes = maxBodyCaptureBytes.coerceAtLeast(0)
        }

        internal fun shutdownIfStarted() {
            instance?.shutdown()
            instance = null
        }
    }
}

/** The app's headers with the body's content type, which OkHttp adds only after the interceptors ran. */
internal fun Request.sentHeaders(): Map<String, String> {
    val contentType = body?.contentType() ?: return headers.toMap()
    return headers.toMap().filterKeys { !it.equals("Content-Type", ignoreCase = true) } + ("Content-Type" to contentType.toString())
}
