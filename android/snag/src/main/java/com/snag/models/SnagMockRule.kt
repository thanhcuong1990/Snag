package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** A response the desktop app wants returned instead of asking the server. */
@Serializable
data class SnagMockRule(
    @SerialName("id")
    val id: String,
    /** Null matches every method. */
    @SerialName("method")
    val method: String? = null,
    /** A full URL. `*` matches any text, and a pattern without `?` ignores the query. */
    @SerialName("url")
    val url: String,
    @SerialName("statusCode")
    val statusCode: Int,
    @SerialName("headers")
    val headers: Map<String, String>,
    @SerialName("body")
    val body: String, // Base64
    @SerialName("delayMs")
    val delayMs: Long
) {
    fun matches(requestMethod: String, requestUrl: String): Boolean {
        if (method != null && !method.equals(requestMethod, ignoreCase = true)) return false
        return urlMatches(url, requestUrl)
    }

    companion object {
        /** Whether [requestUrl] matches [pattern], which follows the rules of [url]. */
        internal fun urlMatches(pattern: String, requestUrl: String): Boolean {
            var target = requestUrl.substringBefore('#')
            if (!pattern.contains('?')) target = target.substringBefore('?')
            return glob(pattern.lowercase(), target.lowercase())
        }

        private fun glob(pattern: String, text: String): Boolean {
            var p = 0
            var t = 0
            var retryPattern = -1
            var retryText = 0
            while (t < text.length) {
                if (p < pattern.length && pattern[p] == '*') {
                    p++
                    retryPattern = p
                    retryText = t
                } else if (p < pattern.length && pattern[p] == text[t]) {
                    p++
                    t++
                } else if (retryPattern >= 0) {
                    retryText++
                    p = retryPattern
                    t = retryText
                } else {
                    return false
                }
            }
            return pattern.substring(p).all { it == '*' }
        }
    }
}
