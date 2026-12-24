package com.snag.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class SnagControl(
    @SerialName("type")
    val type: String, // "appInfoRequest", "appInfoResponse", "logStreamingControl", "logStreamingStatusRequest", "logStreamingStatusResponse"
    @SerialName("appInfo")
    val appInfo: SnagAppInfo? = null,
    @SerialName("shouldStreamLogs")
    val shouldStreamLogs: Boolean? = null,
    /** Every rule the desktop app has on for this app; replaces the ones it sent before. */
    @SerialName("mockRules")
    val mockRules: List<SnagMockRule>? = null,
    /** The conditions the desktop app wants; replaces the ones it sent before. */
    @SerialName("simulation")
    val simulation: SnagSimulation? = null,
    @SerialName("screenshot")
    val screenshot: SnagScreenshot? = null,
    /** Set in "auth_success" by a desktop app that answers "ping" with "pong". */
    @SerialName("answersPings")
    val answersPings: Boolean? = null,
    
    // Handshake
    @SerialName("deviceId")
    val deviceId: String? = null,
    @SerialName("authMode")
    val authMode: String? = null,
    
    // Encryption (Base64 encoded)
    @SerialName("encryptedPayload")
    val encryptedPayload: String? = null, // Base64
    @SerialName("encryptedNonce")
    val encryptedNonce: String? = null // Base64
)
