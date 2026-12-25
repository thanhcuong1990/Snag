package com.snag.interceptors

import android.util.Base64
import com.snag.core.SnagMockTable
import com.snag.core.SnagSimulator
import com.snag.core.log.SnagInternalLogger
import com.snag.core.log.snagExceptionHandler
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
import okhttp3.ResponseBody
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
    private val captureScope = CoroutineScope(SupervisorJob() + Dispatchers.IO + snagExceptionHandler)

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val packetId = UUID.randomUUID().toString()
        val startDateSeconds = System.currentTimeMillis() / 1000.0
        val caller = SnagCaller.of(chain)

        browser.sendPacket(
            requestInfo = SnagRequestInfo(
                url = request.url.toString(),
                requestMethod = request.method,
                requestHeaders = request.sentHeaders(),
                requestBody = null,
                startDate = startDateSeconds,
                caller = caller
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
                mock != null -> SnagMockResponder.respond(mock, SnagMockResponder.decode(mock.body), chain)
                plan != null -> SnagMockResponder.follow(plan, chain)
                else -> chain.proceed(request)
            }

            val cap = maxBodyCaptureBytes
            val capture = Capture(request, packetId, startDateSeconds, mockId = mock?.id, simulated = plan?.label, caller = caller)
            val body = response.body
            if (body != null && response.isStreamed()) return stream(response, body, cap, capture)

            val captured = captureResponseBytes(response, cap)
            val (requestBytes, requestTruncated) = captureRequestBytes(request.body, cap)

            sendResponse(
                capture = capture,
                response = response,
                endDate = response.receivedResponseAtMillis / 1000.0,
                requestBytes = requestBytes,
                requestTruncated = requestTruncated,
                responseBytes = captured.bytes,
                responseTruncated = captured.isTruncated,
                error = captured.error?.let(::describe)
            )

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
                    simulated = plan?.label,
                    caller = caller
                ),
                packetId = packetId
            )
            throw e
        }
    }

    /** Reports the status right away and the body once the app has read it. */
    private fun stream(response: Response, body: ResponseBody, cap: Int, capture: Capture): Response {
        val (requestBytes, requestTruncated) = captureRequestBytes(capture.request.body, cap)
        // Sent on this thread, so it never arrives after the packet that ends the stream.
        browser.sendPacket(requestInfo = capture.info(response), packetId = capture.packetId)

        val streamed = StreamedResponseBody(body, cap) { bytes, truncated, error ->
            sendResponse(
                capture = capture,
                response = response,
                endDate = System.currentTimeMillis() / 1000.0,
                requestBytes = requestBytes,
                requestTruncated = requestTruncated,
                responseBytes = bytes,
                responseTruncated = truncated,
                error = error?.let(::describe)
            )
        }
        return response.newBuilder().body(streamed).build()
    }

    private fun sendResponse(
        capture: Capture,
        response: Response,
        endDate: Double,
        requestBytes: ByteArray?,
        requestTruncated: Boolean,
        responseBytes: ByteArray?,
        responseTruncated: Boolean,
        error: String? = null
    ) {
        captureScope.launch {
            browser.sendPacket(
                requestInfo = capture.info(response).copy(
                    endDate = endDate,
                    responseData = responseBytes?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                    requestBody = requestBytes?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                    requestBodyTruncated = if (requestTruncated) true else null,
                    responseBodyTruncated = if (responseTruncated) true else null,
                    error = error
                ),
                packetId = capture.packetId
            )
        }
    }

    /** What every packet about one answered request shares. */
    private class Capture(
        val request: Request,
        val packetId: String,
        val startDate: Double,
        val mockId: String?,
        val simulated: String?,
        val caller: List<String>?
    ) {
        fun info(response: Response) = SnagRequestInfo(
            url = request.url.toString(),
            requestMethod = request.method,
            requestHeaders = request.sentHeaders(),
            responseHeaders = response.headers.toMap(),
            startDate = startDate,
            statusCode = response.code.toString(),
            mockId = mockId,
            simulated = simulated,
            caller = caller
        )
    }

    private fun describe(e: Exception): String =
        listOfNotNull(e.javaClass.simpleName, e.message).joinToString(": ")

    private class CapturedResponse(val bytes: ByteArray?, val isTruncated: Boolean, val error: Exception? = null)

    private fun captureResponseBytes(response: Response, cap: Int): CapturedResponse {
        val contentLength = response.body?.contentLength() ?: -1L
        if (contentLength > cap) return CapturedResponse(null, isTruncated = true)

        return try {
            val bytes = response.peekBody(cap.toLong()).bytes()
            val truncated = contentLength == -1L && bytes.size >= cap
            CapturedResponse(bytes, truncated)
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Snag: Failed to read response body")
            CapturedResponse(null, isTruncated = false, error = e)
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
