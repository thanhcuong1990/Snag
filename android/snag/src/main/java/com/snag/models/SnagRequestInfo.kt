package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class SnagRequestInfo(
    @SerialName("url")
    val url: String,
    @SerialName("requestMethod")
    val requestMethod: String,
    @SerialName("requestHeaders")
    val requestHeaders: Map<String, String> = emptyMap(),
    @SerialName("requestBody")
    val requestBody: String? = null,
    @SerialName("responseHeaders")
    val responseHeaders: Map<String, String> = emptyMap(),
    @SerialName("responseData")
    val responseData: String? = null,
    @SerialName("statusCode")
    val statusCode: String? = null,
    @SerialName("startDate")
    val startDate: Double,
    @SerialName("endDate")
    val endDate: Double? = null,
    @SerialName("requestBodyTruncated")
    val requestBodyTruncated: Boolean? = null,
    @SerialName("responseBodyTruncated")
    val responseBodyTruncated: Boolean? = null,
    /** The mock rule that answered this request. */
    @SerialName("mockId")
    val mockId: String? = null,
    /** Why the request failed. */
    @SerialName("error")
    val error: String? = null,
    /** What the desktop app's test conditions did: delayed, failed, replayed or not_recorded. */
    @SerialName("simulated")
    val simulated: String? = null,
    /** The app's functions that led to this request, innermost first, such as `com.shop.Cart.load(Cart.kt:12)`. */
    @SerialName("caller")
    val caller: List<String>? = null,
    /** Where the time went, one entry per request the call sent. Known once the request ended. */
    @SerialName("timing")
    val timing: List<SnagRequestTiming>? = null
)
