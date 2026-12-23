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
    val supportsSimulation: Boolean? = null,
    /** Whether this SDK sends pictures of the app's screen when the desktop app asks. */
    @SerialName("supportsScreenshots")
    val supportsScreenshots: Boolean? = null,
    /** Another one each time the app starts, so the desktop app can tell a restart from a lost connection. */
    @SerialName("launchId")
    val launchId: String? = null
)
