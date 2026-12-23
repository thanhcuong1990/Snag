package com.snag.models

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class SnagPacket(
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("packetId")
    val id: String? = null,
    @SerialName("requestInfo")
    val requestInfo: SnagRequestInfo? = null,
    @SerialName("device")
    val device: SnagDevice? = null,
    @SerialName("project")
    val project: SnagProject? = null,
    @SerialName("log")
    val log: SnagLog? = null,
    @SerialName("control")
    val control: SnagControl? = null
) {
    /** Roughly the memory this packet holds: its bodies and log text, plus an allowance for the rest. */
    internal fun approximateBytes(): Long =
        1_024L + (requestInfo?.requestBody?.length ?: 0) + (requestInfo?.responseData?.length ?: 0) + (log?.message?.length ?: 0) +
            (control?.screenshot?.image?.length ?: 0)
}
