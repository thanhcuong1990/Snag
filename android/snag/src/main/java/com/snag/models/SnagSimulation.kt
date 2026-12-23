package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Conditions the desktop app wants this app to run under. */
@Serializable
data class SnagSimulation(
    @SerialName("badDay")
    val badDay: SnagBadDay? = null,
    @SerialName("replay")
    val replay: SnagReplay? = null
)

/** Makes some requests slow or fail. */
@Serializable
data class SnagBadDay(
    /** A full URL, where `*` matches any text. Null matches every request. */
    @SerialName("url")
    val url: String? = null,
    /** How many of 100 requests lose their connection. */
    @SerialName("lostPercent")
    val lostPercent: Int,
    /** How many of 100 requests get one of [statusCodes]. */
    @SerialName("errorPercent")
    val errorPercent: Int,
    @SerialName("statusCodes")
    val statusCodes: List<Int>,
    @SerialName("delayMs")
    val delayMs: Long
)

/** A recorded session that answers requests instead of the server. */
@Serializable
data class SnagReplay(
    @SerialName("id")
    val id: String,
    /** In the order they were recorded. */
    @SerialName("entries")
    val entries: List<Entry>,
    /** Whether a request that was not recorded goes to the server instead of failing. */
    @SerialName("asksServer")
    val asksServer: Boolean
) {
    @Serializable
    data class Entry(
        @SerialName("method")
        val method: String,
        @SerialName("url")
        val url: String,
        /** The GraphQL operation, because all of them share one URL. */
        @SerialName("operation")
        val operation: String? = null,
        /** SHA-256 of the request body, in lowercase hex. */
        @SerialName("requestHash")
        val requestHash: String? = null,
        @SerialName("statusCode")
        val statusCode: Int,
        @SerialName("headers")
        val headers: Map<String, String>,
        @SerialName("body")
        val body: String, // Base64
        @SerialName("delayMs")
        val delayMs: Long
    )
}
