package com.snag.interceptors

import okhttp3.MediaType
import okhttp3.Response
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer
import java.io.IOException

private val STREAMED_TYPES = setOf(
    "text/event-stream",
    "application/x-ndjson",
    "application/ndjson",
    "application/stream+json",
    "multipart/x-mixed-replace"
)

/** Whether the server sends the body piece by piece, so reading it ahead would hold it back from the app. */
internal fun Response.isStreamed(): Boolean {
    val type = body?.contentType() ?: return false
    return "${type.type}/${type.subtype}".lowercase() in STREAMED_TYPES
}

/**
 * Hands the body to the app as it arrives and keeps a copy of the first `cap` bytes.
 * `onEnd` runs once: at the end of the body, when reading fails, or when the app closes it.
 */
internal class StreamedResponseBody(
    private val original: ResponseBody,
    private val cap: Int,
    private val onEnd: (bytes: ByteArray, truncated: Boolean, error: IOException?) -> Unit
) : ResponseBody() {

    private val captured = Buffer()
    private var isTruncated = false
    private var hasEnded = false

    private val copyingSource: BufferedSource = object : ForwardingSource(original.source()) {
        override fun read(sink: Buffer, byteCount: Long): Long {
            val count = try {
                super.read(sink, byteCount)
            } catch (e: IOException) {
                end(e)
                throw e
            }
            if (count == -1L) end(null) else capture(sink, count)
            return count
        }

        override fun close() {
            end(null)
            super.close()
        }
    }.buffer()

    override fun contentType(): MediaType? = original.contentType()

    override fun contentLength(): Long = original.contentLength()

    override fun source(): BufferedSource = copyingSource

    @Synchronized
    private fun capture(sink: Buffer, count: Long) {
        if (hasEnded) return
        val kept = minOf(count, cap - captured.size)
        if (kept < count) isTruncated = true
        if (kept > 0) sink.copyTo(captured, offset = sink.size - count, byteCount = kept)
    }

    private fun end(error: IOException?) {
        val bytes = synchronized(this) {
            if (hasEnded) return
            hasEnded = true
            captured.readByteArray()
        }
        onEnd(bytes, isTruncated, error)
    }
}
