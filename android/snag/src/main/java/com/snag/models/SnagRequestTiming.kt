package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Where the time of one request went. A redirect starts another one. */
@Serializable
data class SnagRequestTiming(
    /** Without user info, query and fragment. Set when there is more than one. */
    @SerialName("url")
    val url: String? = null,
    /** True when the request used a connection that was already open. */
    @SerialName("reusedConnection")
    val reusedConnection: Boolean? = null,
    /** True when the response came from the device's cache. */
    @SerialName("fromCache")
    val fromCache: Boolean? = null,
    /** In order and without overlap. */
    @SerialName("phases")
    val phases: List<Phase>
) {
    @Serializable
    data class Phase(
        /** queued, dns, connect, tls, request, waiting or download. */
        @SerialName("name")
        val name: String,
        @SerialName("start")
        val start: Double,
        @SerialName("end")
        val end: Double
    )
}
