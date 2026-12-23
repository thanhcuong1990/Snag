package com.snag

import com.snag.interceptors.StreamedResponseBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.asResponseBody
import okio.Buffer
import okio.Source
import okio.Timeout
import okio.buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException

class StreamedResponseBodyTest {

    private val ended = mutableListOf<Triple<String, Boolean, String?>>()

    /** Serves one chunk per read, then ends or fails. */
    private class Chunks(vararg chunks: String, private val failure: IOException? = null) : Source {
        private val left = ArrayDeque(chunks.toList())
        val remaining get() = left.size

        override fun read(sink: Buffer, byteCount: Long): Long {
            val chunk = left.removeFirstOrNull() ?: failure?.let { throw it } ?: return -1
            sink.writeUtf8(chunk)
            return chunk.length.toLong()
        }

        override fun timeout() = Timeout.NONE
        override fun close() = Unit
    }

    private fun body(chunks: Source, cap: Int = 100) =
        StreamedResponseBody(chunks.buffer().asResponseBody("text/event-stream".toMediaType(), -1), cap) { bytes, truncated, error ->
            ended += Triple(String(bytes), truncated, error?.message)
        }

    @Test
    fun handsOverEachPieceBeforeTheNextArrives() {
        val chunks = Chunks("one\n", "two\n")
        val body = body(chunks)
        assertEquals("one", body.source().readUtf8Line())
        assertEquals(1, chunks.remaining)
        assertEquals(emptyList<Any>(), ended)

        assertEquals("two\n", body.source().readUtf8())
        body.close()
        assertEquals(listOf(Triple("one\ntwo\n", false, null)), ended)
    }

    @Test
    fun keepsOnlyTheCapButHandsOverEverything() {
        assertEquals("abcdefgh", body(Chunks("abc", "def", "gh"), cap = 4).string())
        assertEquals(listOf(Triple("abcd", true, null)), ended)
    }

    @Test
    fun reportsWhatArrivedWhenClosedEarlyOrBroken() {
        val closed = body(Chunks("one\n", "two\n"))
        closed.source().readUtf8Line()
        closed.close()

        val broken = body(Chunks("one\n", failure = IOException("reset")))
        assertThrows(IOException::class.java) { broken.string() }
        assertEquals(listOf(Triple("one\n", false, null), Triple("one\n", false, "reset")), ended)
    }
}
