package com.snag

import com.snag.interceptors.sentHeaders
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertEquals
import org.junit.Test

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
}
