package com.snag.network

import com.snag.core.SnagIdentityMismatchEvent
import com.snag.core.log.SnagInternalLogger
import com.snag.models.SnagPacket
import com.snag.models.SnagQueueMetrics
import com.snag.models.SnagTrustMetrics
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import kotlin.concurrent.getOrSet
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager
import java.security.cert.X509Certificate

/**
 * Manages active socket connections, packet serialization, and delivery.
 */
internal class ConnectionManager(
    private val trustStore: SnagTrustStore,
    private val scope: CoroutineScope,
    private val json: Json,
    private val onPacketReceived: (serviceName: String, connection: Any, packet: SnagPacket) -> Unit,
    /** Called after the last packet of `connection` was delivered. */
    private val onDisconnected: (connection: Any) -> Unit
) {
    private val socketConnections = ConcurrentHashMap<String, ConcurrentHashMap<String, Socket>>()
    private val pendingBuffers = SnagBoundedQueue<PendingBuffer>(
        maxSize = MAX_OFFLINE_BUFFER,
        maxBytes = MAX_OFFLINE_BYTES,
        bytesOf = { it.data.size.toLong() }
    )
    private val lastReconnectAttempt = AtomicLong(0)
    private val droppedFromChannel = AtomicLong(0)

    // Packet ingestion channel. We use a bounded channel with default suspend overflow
    // and check the trySend result so dropped packets are observable in metrics.
    private val packetChannel = Channel<OutboundPacket>(capacity = MAX_PACKET_BUFFER)
    private val channelBytes = AtomicLong(0)

    private var config: com.snag.core.SnagConfiguration? = null

    fun setConfig(config: com.snag.core.SnagConfiguration) {
        this.config = config
    }

    init {
        scope.launch(Dispatchers.IO) {
            for (outbound in packetChannel) {
                try {
                    processPacket(outbound)
                } catch (e: Exception) {
                    SnagInternalLogger.e(e, "Snag: Error processing packet in IO loop")
                } catch (e: OutOfMemoryError) {
                    SnagInternalLogger.e(e, "Snag: Not enough memory for a packet, dropping it")
                } finally {
                    channelBytes.addAndGet(-outbound.packet.approximateBytes())
                }
            }
        }
    }

    fun send(packet: SnagPacket, preferredServiceName: String? = null) {
        val bytes = packet.approximateBytes()
        val held = channelBytes.addAndGet(bytes)
        // A socket that stopped reading must not fill the app's memory. A packet that is alone always goes.
        val fits = held <= MAX_CHANNEL_BYTES || held == bytes
        val isQueued = fits && packetChannel.trySend(OutboundPacket(packet = packet, preferredServiceName = preferredServiceName?.lowercase())).isSuccess
        if (!isQueued) {
            channelBytes.addAndGet(-bytes)
            val total = droppedFromChannel.incrementAndGet()
            if (total == 1L || total % 100L == 0L) {
                SnagInternalLogger.w("Snag packet channel full (%d packets, %d bytes). Dropped packets so far: %d", MAX_PACKET_BUFFER, held, total)
            }
        }
    }

    fun connectToHost(hostAddress: String, port: Int, serviceName: String, onConnected: () -> Unit = {}) {
        val normalizedServiceName = serviceName.lowercase()
        val connections = socketConnections.getOrPut(normalizedServiceName) { ConcurrentHashMap() }
        
        var shouldTriggerConnected = false
        synchronized(connections) {
            // If we already have any active connection for this service, don't create another one.
            // This prevents the handshake race condition where multiple interfaces (WiFi, Ethernet, etc.)
            // connect simultaneously and challenges/responses get mixed up.
            val activeConnection = connections.values.firstOrNull { it.isConnected && !it.isClosed }
            if (activeConnection != null) {
                SnagInternalLogger.d("Already connected to service %s. Skipping %s.", normalizedServiceName, hostAddress)
                return
            }

            try {
                SnagInternalLogger.d("Connecting to $hostAddress:$port")
                
                val socket = if (config?.isSecurityEnabled == true) {
                    createSSLSocket(hostAddress, port)
                } else {
                    Socket().apply {
                        connect(InetSocketAddress(hostAddress, port), 1500)
                    }
                }
                
                socket.apply {
                    keepAlive = true
                }

                if (socket.isConnected) {
                    val trustKey = trustKeyFor(serviceName = normalizedServiceName, hostAddress = hostAddress, port = port)
                    if (!validateServerTrust(socket = socket, trustKey = trustKey)) {
                        closeSocketSilently(socket, normalizedServiceName, hostAddress)
                        return
                    }

                    SnagInternalLogger.d("Connected to %s at %s:%d", normalizedServiceName, hostAddress, port)
                    connections[hostAddress] = socket
                    
                    startReceiving(socket = socket, serviceName = normalizedServiceName, hostAddress = hostAddress)
                    shouldTriggerConnected = true
                }
            } catch (e: Exception) {
                SnagInternalLogger.w("Connection failed to $hostAddress:$port: ${e.message}")
            }
        }
        
        if (shouldTriggerConnected) {
            onConnected()
            flushPending()
        }
    }

    fun disconnectService(serviceName: String) {
        socketConnections.remove(serviceName.lowercase())?.values?.forEach { socket ->
            try {
                if (socket.isConnected) socket.close()
            } catch (e: Exception) {
                SnagInternalLogger.w("Error closing socket: ${e.message}")
            }
        }
    }

    fun hasActiveConnection(serviceName: String): Boolean {
        val normalized = serviceName.lowercase()
        val serviceConnections = socketConnections[normalized] ?: return false
        return serviceConnections.values.any { socket -> socket.isConnected && !socket.isClosed }
    }

    private fun processPacket(outbound: OutboundPacket) {
        val payload = try {
            json.encodeToString(outbound.packet).toByteArray()
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Failed to encode packet")
            return
        }

        val data = PacketFraming.frame(payload)

        val target = getAvailableTarget(preferredServiceName = outbound.preferredServiceName)
        if (target == null) {
            enqueuePendingBuffer(PendingBuffer(data = data, preferredServiceName = outbound.preferredServiceName))
            return
        }

        val (serviceName, hostAddress, socket) = target
        val succeeded = writeToSocket(socket, data, serviceName, hostAddress)

        if (!succeeded) {
            enqueuePendingBuffer(PendingBuffer(data = data, preferredServiceName = outbound.preferredServiceName))
        }
    }

    private fun getAvailableTarget(preferredServiceName: String?): Triple<String, String, Socket>? {
        if (preferredServiceName != null) {
            val preferredTargets = socketConnections[preferredServiceName] ?: return null
            return preferredTargets.entries.firstOrNull()?.let { hostEntry ->
                Triple(preferredServiceName, hostEntry.key, hostEntry.value)
            }
        }

        return socketConnections.entries.firstNotNullOfOrNull { serviceEntry ->
            serviceEntry.value.entries.firstOrNull()?.let { hostEntry ->
                Triple(serviceEntry.key, hostEntry.key, hostEntry.value)
            }
        }
    }

    private fun writeToSocket(socket: Socket, data: ByteArray, serviceName: String, hostAddress: String): Boolean {
        return try {
            if (!socket.isClosed) {
                synchronized(socket) {
                    val outputStream = socket.getOutputStream()
                    outputStream.write(data)
                    outputStream.flush()
                }
                true
            } else {
                false
            }
        } catch (e: Exception) {
            SnagInternalLogger.w("Write failed to $hostAddress: ${e.message}")
            closeSocketSilently(socket, serviceName, hostAddress)
            false
        }
    }

    private fun closeSocketSilently(socket: Socket, serviceName: String, hostAddress: String) {
        try {
            socket.close()
        } catch (_: Exception) {}
        socketConnections[serviceName]?.remove(hostAddress)
    }

    private fun trustKeyFor(serviceName: String, hostAddress: String, port: Int): String {
        if (serviceName.equals("DebugHost", ignoreCase = true)) {
            return "debug|${hostAddress.lowercase()}:$port"
        }
        return "bonjour|${serviceName.lowercase()}"
    }

    private fun validateServerTrust(socket: Socket, trustKey: String): Boolean {
        if (socket !is SSLSocket) return true

        return try {
            val cert = socket.session.peerCertificates.firstOrNull() as? X509Certificate
            if (cert == null) {
                SnagInternalLogger.e("TLS peer certificate is missing for key=%s", trustKey)
                false
            } else {
                val fingerprint = sha256Hex(cert.encoded)
                when (val decision = trustStore.verifyOrTrust(trustKey, fingerprint)) {
                    is SnagTrustDecision.Trusted -> true
                    is SnagTrustDecision.Mismatch -> {
                        notifyIdentityMismatch(
                            trustKey = trustKey,
                            expected = decision.expectedFingerprint,
                            actual = decision.actualFingerprint
                        )
                        false
                    }
                }
            }
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Failed to validate TLS trust for key=%s", trustKey)
            false
        }
    }

    @OptIn(kotlin.ExperimentalStdlibApi::class)
    private fun sha256Hex(input: ByteArray): String {
        val md = sha256ThreadLocal.getOrSet { MessageDigest.getInstance("SHA-256") }
        md.reset()
        return md.digest(input).toHexString()
    }

    private fun flushPending() {
        scope.launch(Dispatchers.IO) {
            pendingBuffers.drain().forEach { pending ->
                val targets = targetsForPending(preferredServiceName = pending.preferredServiceName)
                if (targets.isEmpty()) {
                    enqueuePendingBuffer(pending)
                    return@forEach
                }

                val succeeded = targets.any { (serviceName, hostAddress, socket) ->
                    writeToSocket(socket, pending.data, serviceName, hostAddress)
                }

                if (!succeeded) {
                    enqueuePendingBuffer(pending)
                }
            }
        }
    }

    private fun enqueuePendingBuffer(buffer: PendingBuffer) {
        if (pendingBuffers.enqueue(buffer).dropped) {
            SnagInternalLogger.w("Transport queue full (%d packets, %d bytes). Dropping the oldest.", MAX_OFFLINE_BUFFER, MAX_OFFLINE_BYTES)
        }
    }

    private fun targetsForPending(preferredServiceName: String?): List<Triple<String, String, Socket>> {
        if (preferredServiceName != null) {
            val preferredTargets = socketConnections[preferredServiceName] ?: return emptyList()
            return preferredTargets.entries.map { hostEntry ->
                Triple(preferredServiceName, hostEntry.key, hostEntry.value)
            }
        }
        return socketConnections.entries.flatMap { serviceEntry ->
            serviceEntry.value.entries.map { hostEntry ->
                Triple(serviceEntry.key, hostEntry.key, hostEntry.value)
            }
        }
    }

    private fun startReceiving(socket: Socket, serviceName: String, hostAddress: String) {
        // Bounded inbound channel decouples socket reads from the Main-thread dispatcher.
        // If the consumer (Mac viewer logic) lags, we drop the oldest pending inbound packet
        // rather than blocking the read loop.
        val inboundChannel = Channel<SnagPacket>(
            capacity = INBOUND_PACKET_BUFFER,
            onBufferOverflow = BufferOverflow.DROP_OLDEST
        )

        scope.launch(Dispatchers.Main) {
            try {
                for (packet in inboundChannel) {
                    onPacketReceived(serviceName, socket, packet)
                }
            } finally {
                onDisconnected(socket)
            }
        }

        scope.launch(Dispatchers.IO) {
            try {
                // Throws when another thread closed the socket before this one started.
                val inputStream = socket.getInputStream()
                val headerBuffer = ByteArray(PacketFraming.HEADER_SIZE)

                while (!socket.isClosed && socket.isConnected) {
                    if (!readFully(inputStream, headerBuffer)) break

                    val length = PacketFraming.parseLength(headerBuffer)
                    val bodyBuffer = ByteArray(length)

                    if (!readFully(inputStream, bodyBuffer)) break

                    val packetString = String(bodyBuffer)
                    try {
                        val packet = json.decodeFromString<SnagPacket>(packetString)
                        inboundChannel.trySend(packet)
                    } catch (e: Exception) {
                        SnagInternalLogger.e(e, "Snag: Failed to decode packet: $packetString")
                    }
                }
            } catch (e: Exception) {
                SnagInternalLogger.w("Receive error: ${e.message}")
            } catch (e: OutOfMemoryError) {
                SnagInternalLogger.e(e, "Snag: Not enough memory for a packet from the desktop app, closing the connection")
            } finally {
                inboundChannel.close()
                closeSocketSilently(socket, serviceName, hostAddress)
            }
        }
    }

    private fun notifyIdentityMismatch(trustKey: String, expected: String, actual: String) {
        val listener = config?.securityListener
        if (listener == null) {
            SnagInternalLogger.e(
                "Snag identity mismatch for key=%s. expected=%s actual=%s. Recovery: Call Snag.resetTrustedServers() after confirming trusted server identity.",
                trustKey,
                expected,
                actual
            )
            return
        }
        scope.launch(Dispatchers.Main) {
            listener.onServerIdentityMismatch(
                SnagIdentityMismatchEvent(
                    serverKey = trustKey,
                    expectedFingerprint = expected,
                    actualFingerprint = actual
                )
            )
        }
    }

    private fun readFully(inputStream: java.io.InputStream, buffer: ByteArray): Boolean {
        var read = 0
        while (read < buffer.size) {
            val r = inputStream.read(buffer, read, buffer.size - read)
            if (r == -1) return false
            read += r
        }
        return true
    }

    fun shouldAttemptReconnect(): Boolean {
        val now = System.currentTimeMillis()
        val last = lastReconnectAttempt.get()
        if (now - last < RECONNECT_THROTTLE_MS) return false
        return lastReconnectAttempt.compareAndSet(last, now)
    }

    fun transportQueueMetricsSnapshot(): SnagQueueMetrics {
        val pending = pendingBuffers.snapshot()
        return SnagQueueMetrics(
            queuedPackets = pending.size,
            droppedPackets = pending.droppedCount + droppedFromChannel.get(),
            enqueuedPackets = pending.enqueuedCount
        )
    }

    fun trustMetricsSnapshot(): SnagTrustMetrics {
        return trustStore.metricsSnapshot()
    }


    private fun createSSLSocket(host: String, port: Int): Socket {
        val socket = sharedSslSocketFactory.createSocket() as SSLSocket
        socket.connect(InetSocketAddress(host, port), 1500)
        socket.startHandshake()
        return socket
    }

    companion object {
        private const val MAX_PACKET_BUFFER = 500
        private const val MAX_CHANNEL_BYTES = 20_000_000L
        private const val MAX_OFFLINE_BUFFER = 50
        private const val MAX_OFFLINE_BYTES = 10_000_000L
        private const val RECONNECT_THROTTLE_MS = 2000L
        private const val INBOUND_PACKET_BUFFER = 256

        private val sha256ThreadLocal = ThreadLocal<MessageDigest>()

        private val sharedSslSocketFactory: javax.net.ssl.SSLSocketFactory by lazy {
            buildSharedSslSocketFactory()
        }

        @android.annotation.SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
        private fun buildSharedSslSocketFactory(): javax.net.ssl.SSLSocketFactory {
            val trustAllCerts = arrayOf<TrustManager>(object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
                override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
            })
            return SSLContext.getInstance("TLS").apply {
                init(null, trustAllCerts, java.security.SecureRandom())
            }.socketFactory
        }
    }

    private data class OutboundPacket(
        val packet: SnagPacket,
        val preferredServiceName: String?
    )

    private data class PendingBuffer(
        val data: ByteArray,
        val preferredServiceName: String?
    )
}
