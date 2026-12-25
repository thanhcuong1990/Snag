package com.snag

import android.content.Context
import com.snag.core.SnagConfiguration
import com.snag.core.SnagMockTable
import com.snag.core.SnagScreen
import com.snag.core.SnagSimulator
import com.snag.core.log.SnagLogcatManager
import com.snag.core.log.SnagInternalLogger
import com.snag.core.log.snagExceptionHandler
import com.snag.core.SnagAppMetadataProvider
import com.snag.interceptors.SnagCaller
import com.snag.interceptors.SnagInterceptor
import com.snag.models.*
import com.snag.network.SnagBrowser
import com.snag.network.SnagBrowserImpl
import com.snag.network.SnagTrustStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean

object Snag {
    internal var appContext: Context? = null
    private lateinit var device: SnagDevice
    private lateinit var project: SnagProject
    private var startScope: CoroutineScope? = null
    private var allowsMocks = false
    private var allowsScreenshots = false
    private val isTakingScreenshot = AtomicBoolean(false)

    @JvmStatic
    @JvmOverloads
    fun start(
        context: Context,
        config: SnagConfiguration = SnagConfiguration.getDefault(context)
    ) {
        try {
            val appCtx = context.applicationContext ?: context
            this.appContext = appCtx
            SnagInternalLogger.setEnabled(config.enableInternalLogging)
            SnagInterceptor.configure(config.maxBodyCaptureBytes)
            allowsMocks = config.allowsMocks
            allowsScreenshots = config.allowsScreenshots
            com.snag.core.SnagLocalNetworkPermission.requestWhenNeeded(appCtx)

            // Snag starts by itself, so an app that starts it with its own settings replaces that one.
            (SnagBrowser.getInstance() as? SnagBrowserImpl)?.shutdown()
            val browser = SnagBrowserImpl(
                context = appCtx,
                config = config
            )
            SnagBrowser.initialize(browser)

            browser.addPacketListener { packet ->
                packet.control?.let { handleControl(it) }
            }

            if (config.enableLogs) {
                enableAutoLogCapture()
            }
            
            // Fetch heavy metadata asynchronously
            startScope?.cancel()
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main + snagExceptionHandler)
            startScope = scope
            scope.launch(Dispatchers.IO) {
                val fetchedDevice = SnagAppMetadataProvider.getDevice(appCtx)
                val fetchedProject = SnagAppMetadataProvider.getProject(appCtx, config.projectName)

                withContext(Dispatchers.Main) {
                    this@Snag.device = fetchedDevice
                    this@Snag.project = fetchedProject
                    
                    // Now that metadata is ready, start discovery and handshake
                    browser.start(fetchedProject, fetchedDevice)
                    
                    // Request initial log streaming status
                    browser.sendPacket(SnagPacket(
                        control = SnagControl(type = "logStreamingStatusRequest"),
                        device = fetchedDevice,
                        project = fetchedProject
                    ))
                }
            }
        } catch (e: Exception) {
            android.util.Log.e("Snag", "Failed to start Snag", e)
        }
    }

    @JvmStatic
    fun isEnabled(): Boolean {
        return SnagBrowser.isInitialized()
    }

    /**
     * Stops Snag and releases all background work (discovery, sockets, log capture).
     * Safe to call from `Application.onTerminate()` or your own DI scope teardown.
     * After this returns, calling other Snag APIs is a no-op until `Snag.start(...)` is called again.
     */
    @JvmStatic
    fun shutdown() {
        try {
            startScope?.cancel()
            startScope = null
        } catch (_: Exception) { }

        try {
            SnagLogcatManager.stopAutoLogCapture()
        } catch (_: Exception) { }

        try {
            (SnagBrowser.getInstance() as? SnagBrowserImpl)?.shutdown()
        } catch (_: Exception) { }
        SnagBrowser.shutdown()
        SnagMockTable.clear()
        SnagSimulator.clear()
        appContext = null
    }

    @JvmStatic
    @JvmOverloads
    fun resetTrustedServers(context: Context? = appContext) {
        context?.let {
            SnagTrustStore.getInstance(it).resetAll()
        }
    }

    @JvmStatic
    @JvmOverloads
    fun metrics(context: Context? = appContext): SnagMetrics {
        val browserMetrics = (SnagBrowser.getInstance() as? SnagBrowserImpl)?.metricsSnapshot()
        if (browserMetrics != null) {
            return browserMetrics
        }

        val trustMetrics = context?.let { SnagTrustStore.getInstance(it).metricsSnapshot() }
            ?: SnagTrustMetrics(trustedServerCount = 0, mismatchCount = 0)
        val emptyQueue = SnagQueueMetrics(queuedPackets = 0, droppedPackets = 0, enqueuedPackets = 0)
        return SnagMetrics(
            preAuthQueue = emptyQueue,
            transportQueue = emptyQueue,
            trust = trustMetrics
        )
    }

    /**
     * Helper to manually add Snag interceptor to your OkHttpClient.Builder.
     * Use this if you are not using React Native's default OkHttpClient or want to add it to a specific client.
     */
    @JvmStatic
    fun addInterceptor(builder: okhttp3.OkHttpClient.Builder) {
        try {
            // Prevent duplicate interceptors
            if (builder.interceptors().none { it is SnagInterceptor }) {
                builder.addInterceptor(SnagInterceptor.getInstance())
                SnagCaller.watch(builder)
            }
        } catch (_: Exception) { }
    }

    @JvmStatic
    @JvmOverloads
    fun log(
        message: String,
        level: String = "info",
        tag: String? = null,
        details: Map<String, String>? = null
    ) {
        try {
            SnagBrowser.getInstance().sendLog(
                SnagLog(
                    level = level,
                    message = message,
                    tag = tag,
                    details = details
                )
            )
        } catch (_: Exception) {
            // Snag not initialized or failed
        }
    }

    @JvmStatic
    fun enableAutoLogCapture() {
        try {
            SnagLogcatManager.startAutoLogCapture()
        } catch (_: Exception) { }
    }

    private fun handleControl(control: SnagControl) {
        if (!::device.isInitialized || !::project.isInitialized) return
        
        when (control.type) {
            "appInfoRequest" -> sendAppInfo()
            "logStreamingControl" -> {
                SnagLogcatManager.setStreamingEnabled(control.shouldStreamLogs ?: false)
            }
            "screenshotRequest" -> takeScreenshot(control.screenshot?.hash)
        }
    }

    /** One at a time, so a slow device skips pictures instead of falling behind. */
    private fun takeScreenshot(knownHash: String?) {
        val scope = startScope ?: return
        if (!allowsScreenshots || !isTakingScreenshot.compareAndSet(false, true)) return
        scope.launch(Dispatchers.Default) {
            try {
                val control = SnagControl(type = "screenshot", screenshot = SnagScreen.capture(knownHash))
                SnagBrowser.getInstance().sendPacket(SnagPacket(control = control, device = device, project = project))
            } finally {
                isTakingScreenshot.set(false)
            }
        }
    }

    private fun sendAppInfo() {
        val ctx = appContext ?: return
        if (!::device.isInitialized || !::project.isInitialized) return

        val appInfo = SnagAppMetadataProvider.appInfo(ctx, allowsMocks = allowsMocks, allowsScreenshots = allowsScreenshots)
        try {
            SnagBrowser.getInstance().sendPacket(SnagPacket(
                control = SnagControl(type = "appInfoResponse", appInfo = appInfo),
                device = device,
                project = project
            ))
        } catch (e: Exception) {
            SnagInternalLogger.e(e, "Snag: Failed to send appInfoResponse")
        }
    }
}
