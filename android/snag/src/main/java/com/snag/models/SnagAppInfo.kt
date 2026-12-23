package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class SnagAppInfo(
    @SerialName("bundleId")
    val bundleId: String? = null,
    @SerialName("isReactNative")
    val isReactNative: Boolean = false,
    /** Whether this SDK answers requests from the desktop app's mock rules. */
    @SerialName("supportsMocks")
    val supportsMocks: Boolean? = null,
    /** Whether this SDK follows the desktop app's bad day and replay settings. */
    @SerialName("supportsSimulation")
    val supportsSimulation: Boolean? = null
)
