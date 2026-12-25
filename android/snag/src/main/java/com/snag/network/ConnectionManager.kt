package com.snag.network

import com.snag.core.SnagIdentityMismatchEvent
import com.snag.core.log.SnagInternalLogger
import com.snag.models.SnagControl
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
    /** A connected socket. For TLS, `transport` is the plain socket below it. */
    private class Link(val transport: Socket) {
        /** Set once the desktop app says that it answers pings. */
        @Volatile var heartbeat: SnagHeartbeat<PendingBuffer>? = null
    }

    private val socketConnections = ConcurrentHashMap<String, ConcurrentHashMap<String, Socket>>()
    private val links = ConcurrentHashMap<Socket, Link>()
    private val reportedMismatches = ConcurrentHashMap<String, String>()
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

    @Volatile
    private var isClosed = false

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
                
                val transport = Socket()
                val socket = try {
                    transport.connect(InetSocketAddress(hostAddress, port), CONNECT_TIMEOUT_MS)
                    transport.keepAlive = true
                    if (config?.isSecurityEnabled == true) secure(transport, hostAddress, port) else transport
                } catch (e: Exception) {
                    transport.close()
                    throw e
                }
                links[socket] = Link(transport)

                if (socket.isConnected) {
                    val trustKey = trustKeyFor(serviceName = normalizedServiceName, hostAddress = hostAddress, port = port)
                    if (!validateServerTrust(socket = socket, trustKey = trustKey)) {
                        closeSocketSilently(socket, normalizedServiceName, hostAddress)
                        return
                    }

                    SnagInternalLogger.d("Connected to %s at %s:%d", normalizedServiceName, hostAddress, port)
                    connections[hostAddress] = socket
                    if (isClosed) {
                        closeSocketSilently(socket, normalizedServiceName, hostAddress)
                        connections.remove(hostAddress, socket)
                        return
                    }

                    startReceiving(socket = socket, serviceName = normalizedServiceName, hostAddress = hostAddress)
                    shouldTriggerConnected = true
                }
            } catch (e: Exception) {
                SnagInternalLogger.w("Connection failed to $hostAddress:$port: ${e.message}")
            }
        }
        
        if (shouldTriggerConnected) {
            onConnected()
        }
    }

    fun disconnectService(serviceName: String) {
        socketConnections.remove(serviceName.lowercase())?.forEach { (hostAddress, socket) ->
            closeSocketSilently(socket, serviceName.lowercase(), hostAddress)
        }
    }

    /** Ends every connection for good. An attempt that is still connecting closes its socket when it is done. */
    fun close() {
        isClosed = true
        socketConnections.keys.toList().forEach(::disconnectService)
    }

    /** Watches a connection whose desktop app answers pings, so one that died without a word is replaced. */
    fun startHeartbeat(connection: Any, serviceName: String) {
        val socket = connection as Socket
        val link = links[socket] ?: return
        if (link.heartbeat != null) return
        val heartbeat = SnagHeartbeat<PendingBuffer> { it.data.size.toLong() }
        link.heartbeat = heartbeat
        val ping = PacketFraming.frame(json.encodeToString(SnagPacket(control = SnagControl(type = "ping"))).toByteArray())
        val hostAddress = socketConnections[serviceName.lowercase()]?.entries?.firstOrNull { it.value === socket }?.key ?: return
        scope.launch(Dispatchers.IO) {
            while (isActive) {
                delay(SnagHeartbeat.INTERVAL_MS)
                if (!links.containsKey(socket)) break
                when (heartbeat.tick()) {
                    // In its own coroutine: a write to a dead connection can block, and this loop has to close it.
                    SnagHeartbeat.Step.PING -> launch { writeToSocket(socket, ping, serviceName.lowercase(), hostAddress) { heartbeat.pinging() } }
                    SnagHeartbeat.Step.WAIT -> Unit
                    SnagHeartbeat.Step.LOST -> {
                        SnagInternalLogger.d("%s stopped answering. Reconnecting.", serviceName)
                        closeSocketSilently(socket, serviceName.lowercase(), hostAddress)
                    }
                }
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

        val buffer = PendingBuffer(
            data = data,
            preferredServiceName = outbound.preferredServiceName,
            isRequest = outbound.packet.requestInfo != null
        )
        val target = getAvailableTarget(preferredServiceName = outbound.preferredServiceName)
        if (target == null) {
            enqueuePendingBuffer(buffer)
            return
        }

        val (serviceName, hostAddress, socket) = target
        if (!deliver(buffer, socket, serviceName, hostAddress)) enqueuePendingBuffer(buffer)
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

    /** Only requests are held: the desktop app replaces a request it already has, but would list a log twice. */
    private fun deliver(buffer: PendingBuffer, socket: Socket, serviceName: String, hostAddress: String): Boolean {
        val heartbeat = links[socket]?.heartbeat
        return writeToSocket(socket, buffer.data, serviceName, hostAddress, afterWrite = {
            heartbeat == null || !buffer.isRequest || heartbeat.written(buffer)
        })
    }

    private fun writeToSocket(
        socket: Socket,
        data: ByteArray,
        serviceName: String,
        hostAddress: String,
        afterWrite: () -> Boolean = { true },
        beforeWrite: () -> Unit = {}
    ): Boolean {
        return try {
            if (!socket.isClosed) {
                synchronized(socket) {
                    beforeWrite()
                    val outputStream = socket.getOutputStream()
                    outputStream.write(data)
                    outputStream.flush()
                    afterWrite()
                }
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
        val link = links.remove(socket)
        // Closing a TLS socket waits for a write that hangs; closing the socket below it ends that write.
        for (open in listOfNotNull(link?.transport, socket)) {
            try {
                open.close()
            } catch (_: Exception) {}
        }
        socketConnections[serviceName]?.remove(hostAddress, socket)
        link?.heartbeat?.close()?.forEach(::enqueuePendingBuffer)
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

    /** Sends what waited for a connection. Call once the desktop app accepts packets; it drops earlier ones. */
    fun flushPending() {
        scope.launch(Dispatchers.IO) {
            pendingBuffers.drain().forEach { pending ->
                val targets = targetsForPending(preferredServiceName = pending.preferredServiceName)
                if (targets.isEmpty()) {
                    enqueuePendingBuffer(pending)
                    return@forEach
                }

                val succeeded = targets.any { (serviceName, hostAddress, socket) ->
                    deliver(pending, socket, serviceName, hostAddress)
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
                        // Not through the main thread, which the app may keep busy.
                        if (packet.control?.type == "pong") links[socket]?.heartbeat?.answered() else inboundChannel.trySend(packet)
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

    /** Once per identity, because connecting is tried again every few seconds. */
    private fun notifyIdentityMismatch(trustKey: String, expected: String, actual: String) {
        if (reportedMismatches.put(trustKey, actual) == actual) return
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


    private fun secure(transport: Socket, host: String, port: Int): Socket {
        transport.soTimeout = HANDSHAKE_TIMEOUT_MS
        val socket = sharedSslSocketFactory.createSocket(transport, host, port, true) as SSLSocket
        socket.startHandshake()
        socket.soTimeout = 0
        return socket
    }

    companion object {
        private const val MAX_PACKET_BUFFER = 500
        private const val MAX_CHANNEL_BYTES = 20_000_000L
        /** Holds everything a lost connection had not confirmed. */
        private const val MAX_OFFLINE_BUFFER = SnagHeartbeat.MAX_ITEMS
        private const val MAX_OFFLINE_BYTES = 10_000_000L
        private const val RECONNECT_THROTTLE_MS = 2000L
        private const val CONNECT_TIMEOUT_MS = 1_500
        /** A desktop app that sleeps or hangs accepts a connection and never answers. */
        private const val HANDSHAKE_TIMEOUT_MS = 5_000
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
        val preferredServiceName: String?,
        val isRequest: Boolean
    )
}
