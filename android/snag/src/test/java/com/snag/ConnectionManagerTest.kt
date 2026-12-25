package com.snag

import com.snag.core.SnagConfiguration
import com.snag.network.ConnectionManager
import com.snag.network.SnagTrustStore
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

@OptIn(ExperimentalCoroutinesApi::class)
class ConnectionManagerTest {

    private val uncaught = CopyOnWriteArrayList<Throwable>()
    private val scope = CoroutineScope(SupervisorJob() + CoroutineExceptionHandler { _, e -> uncaught.add(e) })

    @Before
    fun setUp() = Dispatchers.setMain(Dispatchers.Default)

    @After
    fun tearDown() {
        scope.cancel()
        Dispatchers.resetMain()
    }

    @Test
    fun aConnectionClosedBeforeItsReaderStartsEndsQuietly() {
        val ended = CountDownLatch(1)
        val manager = ConnectionManager(
            SnagTrustStore.createForTesting(), scope, Json,
            onPacketReceived = { _, _, _ -> }, onDisconnected = { ended.countDown() })
        val threads = maxOf(64, Runtime.getRuntime().availableProcessors())
        val busy = CountDownLatch(threads)
        val release = CountDownLatch(1)
        repeat(threads) {
            scope.launch(Dispatchers.IO) {
                busy.countDown()
                release.await()
            }
        }
        assertTrue(busy.await(10, TimeUnit.SECONDS))

        val loopback = InetAddress.getLoopbackAddress()
        ServerSocket(0, 1, loopback).use { server ->
            manager.connectToHost(loopback.hostAddress!!, server.localPort, "mac")
            assertTrue(manager.hasActiveConnection("mac"))
            manager.disconnectService("mac")
            release.countDown()
            val didEnd = ended.await(5, TimeUnit.SECONDS)
            assertEquals(emptyList<Throwable>(), uncaught.toList())
            assertTrue(didEnd)
        }
    }

    @Test
    fun aDesktopAppThatNeverAnswersDoesNotHoldTheConnectAttempt() {
        val manager = ConnectionManager(
            SnagTrustStore.createForTesting(), scope, Json,
            onPacketReceived = { _, _, _ -> }, onDisconnected = {})
        manager.setConfig(SnagConfiguration(projectName = "test", isSecurityEnabled = true))
        val loopback = InetAddress.getLoopbackAddress()
        ServerSocket(0, 1, loopback).use { server ->
            val returned = CountDownLatch(1)
            thread(isDaemon = true) {
                manager.connectToHost(loopback.hostAddress!!, server.localPort, "mac")
                returned.countDown()
            }
            assertTrue(returned.await(10, TimeUnit.SECONDS))
            assertFalse(manager.hasActiveConnection("mac"))
        }
    }

    @Test
    fun closingEndsEveryConnectionAndAllowsNoNewOne() {
        val manager = ConnectionManager(
            SnagTrustStore.createForTesting(), scope, Json,
            onPacketReceived = { _, _, _ -> }, onDisconnected = {})
        val loopback = InetAddress.getLoopbackAddress()
        ServerSocket(0, 2, loopback).use { server ->
            manager.connectToHost(loopback.hostAddress!!, server.localPort, "mac")
            server.accept().use { desktop ->
                desktop.soTimeout = 5_000
                manager.close()
                assertEquals(-1, desktop.getInputStream().read())
            }
            manager.connectToHost(loopback.hostAddress!!, server.localPort, "mac")
            assertFalse(manager.hasActiveConnection("mac"))
        }
    }
}
