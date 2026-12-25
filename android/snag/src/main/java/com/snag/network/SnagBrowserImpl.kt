package com.snag.network

import android.content.Context
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import com.snag.core.SnagAppMetadataProvider
import com.snag.core.SnagConfiguration
import com.snag.core.SnagMockTable
import com.snag.core.SnagSimulator
import com.snag.discovery.DiscoveryManager
import com.snag.models.SnagDevice
import com.snag.models.SnagMockRule
import com.snag.models.SnagSimulation
import com.snag.models.SnagPacket
import com.snag.models.SnagProject
import com.snag.models.SnagRequestInfo
import com.snag.models.SnagLog
import com.snag.models.SnagMetrics
import com.snag.models.SnagQueueMetrics
import com.snag.core.log.SnagInternalLogger
import com.snag.core.log.snagExceptionHandler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.plus
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.serialization.json.Json
import java.util.concurrent.ConcurrentHashMap

internal class SnagBrowserImpl(
    private val context: Context,
    private val config: SnagConfiguration
) : SnagBrowser, DiscoveryManager.DiscoveryListener {

    private val snagScope = MainScope() + snagExceptionHandler

    private var project: SnagProject? = null
    private var device: SnagDevice? = null

    private val json by lazy {
        Json {
            prettyPrint = false
            ignoreUnknownKeys = true
            encodeDefaults = true
        }
    }

    private val packetListeners = java.util.concurrent.CopyOnWriteArrayList<SnagBrowser.PacketListener>()
    
    private val connectionManager = ConnectionManager(
        trustStore = SnagTrustStore.getInstance(context),
        scope = snagScope,
        json = json,
        onPacketReceived = { serviceName, connection, packet ->
            if (handleHandshakePacket(serviceName = serviceName, connection = connection, packet = packet)) {
                // Handled
            } else if (packet.control?.type == "mockRules") {
                handleMockRules(packet.control.mockRules, serviceName, connection)
            } else if (packet.control?.type == "simulation") {
                handleSimulation(packet.control.simulation, serviceName, connection)
            } else {
                packetListeners.forEach { it.onPacketReceived(packet) }
            }
        },
        // Both last until their connection closes, so an app never stays changed after the desktop app is gone.
        onDisconnected = { connection ->
            SnagMockTable.removeAll(connection)
            SnagSimulator.removeAll(connection)
        }
    ).apply {
        setConfig(config)
    }

    private val serviceAuthModes = ConcurrentHashMap<String, String>()

    private val discoveryManager = DiscoveryManager(
        context = context,
        config = config,
        listener = this
    )

    private class Desktop(val host: String, val port: Int, val serviceName: String)

    /** Every desktop app that should be connected, by normalized service name. */
    private val desktops = ConcurrentHashMap<String, Desktop>()

    private var multicastLock: WifiManager.MulticastLock? = null
    
    private val pendingPackets = SnagBoundedQueue<SnagPacket>(
        maxSize = MAX_PENDING_PACKETS,
        maxBytes = MAX_PENDING_BYTES,
        bytesOf = SnagPacket::approximateBytes
    )
    private var lastPendingDropWarningCount: Long = 0
    private val iconRequested = AtomicBoolean(false)

    fun start(project: SnagProject, device: SnagDevice) {
        this.project = project
        this.device = device
        
        // Acquire multicast lock for NSD discovery
        try {
            val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            multicastLock = wifiManager?.createMulticastLock("SnagMulticastLock")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Snag: Failed to acquire multicast lock")
        }

        // Bonjour cannot see the host from an emulator, and on Android 17 browsing for it opens the
        // system device picker over the app, so an emulator uses the debug host alone.
        if (config.debugHost == null) {
            discoveryManager.startDiscovery()
        }

        // Optional debug host connection. This is the only path on an emulator.
        config.debugHost?.let { host ->
            desktops[normalizeServiceName(DEBUG_HOST_SERVICE)] = Desktop(host, config.debugPort, DEBUG_HOST_SERVICE)
        }

        // Keep retrying: a first attempt can time out while the app is busy launching, and discovery
        // reports a desktop app only once, so nothing else replaces a connection that was lost.
        snagScope.launch(Dispatchers.IO) {
            while (isActive) {
                desktops.values.forEach(::connect)
                delay(RECONNECT_INTERVAL_MS)
            }
        }
    }

    /** One at a time, so an attempt that comes second cannot clear what the first one was granted. */
    @Synchronized
    private fun connect(desktop: Desktop) {
        if (connectionManager.hasActiveConnection(desktop.serviceName)) return
        // Before connecting, so nothing is sent ahead of the hello.
        clearServiceAuth(desktop.serviceName)
        connectionManager.connectToHost(desktop.host, desktop.port, desktop.serviceName) {
            sendHelloPacket(desktop.serviceName)
        }
    }

    override fun onServiceFound(serviceInfo: NsdServiceInfo) {
        if (config.isSecurityEnabled && isLegacyService(serviceInfo.serviceName)) return
        val address = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            serviceInfo.hostAddresses.firstOrNull()
        } else {
            @Suppress("DEPRECATION")
            serviceInfo.host
        }

        address?.hostAddress?.let { hostAddress ->
            val desktop = Desktop(hostAddress, serviceInfo.port, serviceInfo.serviceName)
            desktops[normalizeServiceName(serviceInfo.serviceName)] = desktop
            snagScope.launch(Dispatchers.IO) { connect(desktop) }
        }
    }

    /** The desktop app also announces a cleartext service for old SDKs. TLS to it never succeeds. */
    private fun isLegacyService(name: String): Boolean = name == "SnagLegacy" || name.endsWith("-legacy")

    override fun onServiceLost(serviceInfo: NsdServiceInfo) {
        desktops.remove(normalizeServiceName(serviceInfo.serviceName))
        clearServiceAuth(serviceInfo.serviceName)
        connectionManager.disconnectService(serviceInfo.serviceName)
    }

    private fun sendHelloPacket(serviceName: String) {
        val proj = project ?: return
        val dev = device ?: return
        val helloControl = com.snag.models.SnagControl(
            type = "hello",
            deviceId = dev.deviceId,
            appInfo = SnagAppMetadataProvider.appInfo(context, allowsMocks = config.allowsMocks, allowsScreenshots = config.allowsScreenshots)
        )
        val packet = SnagPacket(control = helloControl, device = dev, project = proj)
        connectionManager.send(packet, preferredServiceName = normalizeServiceName(serviceName))
    }

    override fun sendPacket(requestInfo: SnagRequestInfo) {
        sendPacket(requestInfo, java.util.UUID.randomUUID().toString())
    }

    override fun sendPacket(requestInfo: SnagRequestInfo, packetId: String) {
        ensureAppIconLoaded()
        val proj = project
        val dev = device

        val packet = SnagPacket(
            id = packetId,
            requestInfo = requestInfo,
            project = proj,
            device = dev
        )

        if (proj == null || dev == null || (config.isSecurityEnabled && !hasAuthenticatedService())) {
            enqueuePendingPacket(packet, reason = "request_info_not_ready")
        } else {
            sendEncryptedIfRequired(packet)
        }
    }

    override fun sendLog(log: SnagLog) {
        ensureAppIconLoaded()
        val proj = project
        val dev = device

        val packet = SnagPacket(
            project = proj,
            device = dev,
            log = log
        )

        if (proj == null || dev == null || (config.isSecurityEnabled && !hasAuthenticatedService())) {
            enqueuePendingPacket(packet, reason = "log_not_ready")
        } else {
            sendEncryptedIfRequired(packet)
        }
    }

    private fun ensureAppIconLoaded() {
        if (project?.appIcon != null) return
        if (!iconRequested.compareAndSet(false, true)) return

        snagScope.launch(Dispatchers.IO) {
            val encoded = SnagAppMetadataProvider.ensureAppIconCached(context)
                ?: return@launch
            withContext(Dispatchers.Main) {
                project = project?.copy(appIcon = encoded)
            }
        }
    }

    override fun sendPacket(packet: SnagPacket) {
         val proj = project
         val dev = device
         
         val type = packet.control?.type
         val isHandshake = type == "hello"

         if (isHandshake) {
             connectionManager.send(packet, preferredServiceName = null)
             return
         }

         if (proj == null || dev == null || (config.isSecurityEnabled && !hasAuthenticatedService())) {
             enqueuePendingPacket(packet, reason = "packet_not_ready")
         } else {
             sendEncryptedIfRequired(packet)
         }
    }

    override fun addPacketListener(listener: SnagBrowser.PacketListener) {
        packetListeners.add(listener)
    }

    override fun removePacketListener(listener: SnagBrowser.PacketListener) {
        packetListeners.remove(listener)
    }
    // MARK: - Handshake

    private fun handleHandshakePacket(serviceName: String, connection: Any, packet: SnagPacket): Boolean {
        val type = packet.control?.type ?: return false
        
        if (type == "auth_success") {
            val normalizedService = normalizeServiceName(serviceName)
            val authMode = packet.control.authMode ?: "cleartext"
            serviceAuthModes[normalizedService] = authMode
            SnagInternalLogger.d("Auth Success. service=%s mode=%s", normalizedService, authMode)
            if (packet.control.answersPings == true) connectionManager.startHeartbeat(connection, serviceName)
            connectionManager.flushPending()
            flushPendingPackets()
            return true
        }
        
        return false
    }

    private fun handleMockRules(rules: List<SnagMockRule>?, serviceName: String, connection: Any) {
        if (!config.allowsMocks || rules == null) return
        if (!serviceAuthModes.containsKey(normalizeServiceName(serviceName))) return
        SnagMockTable.set(rules, connection)
    }

    private fun handleSimulation(simulation: SnagSimulation?, serviceName: String, connection: Any) {
        if (!config.allowsMocks || simulation == null) return
        if (!serviceAuthModes.containsKey(normalizeServiceName(serviceName))) return
        SnagSimulator.set(simulation, connection)
    }

    private fun sendEncryptedIfRequired(packet: SnagPacket) {
        val preferredServiceName = if (config.isSecurityEnabled) {
            firstAuthenticatedService()
        } else {
            null
        }

        if (config.isSecurityEnabled && preferredServiceName == null) {
            enqueuePendingPacket(packet, reason = "no_authenticated_service")
            return
        }

        connectionManager.send(packet, preferredServiceName = preferredServiceName)
    }

    private fun enqueuePendingPacket(packet: SnagPacket, reason: String) {
        val result = pendingPackets.enqueue(packet)
        if (result.dropped) {
            val shouldLogDrop = synchronized(this) {
                val droppedCount = result.droppedCount
                val shouldLog = droppedCount == 1L || droppedCount - lastPendingDropWarningCount >= DROP_WARNING_LOG_INTERVAL
                if (shouldLog) {
                    lastPendingDropWarningCount = droppedCount
                }
                shouldLog
            }

            if (shouldLogDrop) {
                SnagInternalLogger.w(
                    "Pending packet queue full (%d). Dropping oldest packet. dropped=%d reason=%s",
                    MAX_PENDING_PACKETS,
                    result.droppedCount,
                    reason
                )
            }
        }
        if (result.size == MAX_PENDING_PACKETS || result.size % 50 == 0) {
            SnagInternalLogger.d(
                "Pending packet queue size=%d dropped=%d reason=%s",
                result.size,
                result.droppedCount,
                reason
            )
        }
    }

    private fun flushPendingPackets() {
        val pendingToFlush = pendingPackets.drain()

        if (pendingToFlush.isNotEmpty()) {
            val snapshot = pendingPackets.snapshot()
            SnagInternalLogger.d(
                "Flushing %d pending packets (dropped=%d)",
                pendingToFlush.size,
                snapshot.droppedCount
            )
        }

        pendingToFlush.forEach { packet ->
            val enrichedPacket = packet.copy(project = project, device = device)
            sendEncryptedIfRequired(enrichedPacket)
        }
    }

    private fun hasAuthenticatedService(): Boolean {
        return serviceAuthModes.isNotEmpty()
    }

    private fun firstAuthenticatedService(): String? {
        val iterator = serviceAuthModes.keys.iterator()
        while (iterator.hasNext()) {
            val serviceName = iterator.next()
            if (connectionManager.hasActiveConnection(serviceName)) {
                return serviceName
            }
            serviceAuthModes.remove(serviceName)
        }
        return null
    }

    private fun clearServiceAuth(serviceName: String) {
        serviceAuthModes.remove(normalizeServiceName(serviceName))
    }

    private fun normalizeServiceName(serviceName: String): String {
        return serviceName.lowercase()
    }

    internal fun metricsSnapshot() = SnagMetrics(
        preAuthQueue = pendingPackets.snapshot().toExportedMetrics(),
        transportQueue = connectionManager.transportQueueMetricsSnapshot(),
        trust = connectionManager.trustMetricsSnapshot()
    )

    internal fun shutdown() {
        try {
            discoveryManager.stopDiscovery()
        } catch (_: Exception) { }

        try {
            multicastLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) { }
        multicastLock = null

        connectionManager.close()

        try {
            snagScope.cancel()
        } catch (_: Exception) { }
    }

    companion object {
        private const val MAX_PENDING_PACKETS = 500
        private const val MAX_PENDING_BYTES = 10_000_000L
        private const val DROP_WARNING_LOG_INTERVAL = 100L
        private const val DEBUG_HOST_SERVICE = "DebugHost"
        private const val RECONNECT_INTERVAL_MS = 3_000L
    }

    private fun SnagBoundedQueueSnapshot.toExportedMetrics(): SnagQueueMetrics {
        return SnagQueueMetrics(
            queuedPackets = size,
            droppedPackets = droppedCount,
            enqueuedPackets = enqueuedCount
        )
    }
}
