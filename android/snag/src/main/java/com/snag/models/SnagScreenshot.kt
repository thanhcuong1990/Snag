package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The app's screen, sent when the desktop app asks for it. In that request only [hash] is set: the picture it already has. */
@Serializable
data class SnagScreenshot(
    /** "taken", "unchanged", "inactive", "secure" or "unsupported". */
    @SerialName("status")
    val status: String? = null,
    /** Base64 JPEG. Null unless [status] is "taken". */
    @SerialName("image")
    val image: String? = null,
    @SerialName("hash")
    val hash: String? = null,
    /** Seconds since 1970 on this device's clock, which its requests use too. */
    @SerialName("takenAt")
    val takenAt: Double? = null
)
