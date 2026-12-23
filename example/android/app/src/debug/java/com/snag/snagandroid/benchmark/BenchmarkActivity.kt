package com.snag.snagandroid.benchmark

import android.app.Activity
import android.os.Bundle
import android.os.Debug
import android.os.Process
import android.os.SystemClock
import com.snag.Snag
import com.snag.core.SnagConfiguration
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread

/** Measures what this app spends on a steady flow of requests. Started by `scripts/sdk-benchmark`. */
class BenchmarkActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val mode = requireNotNull(intent.getStringExtra("mode")) { "mode is missing" }
        val server = requireNotNull(intent.getStringExtra("server")) { "server is missing" }
        val requests = intent.getIntExtra("requests", 0).also { require(it > 0) { "requests is missing" } }
        val size = intent.getIntExtra("size", 0).also { require(it > 0) { "size is missing" } }
        val rate = intent.getIntExtra("rate", 0).also { require(it > 0) { "rate is missing" } }
        thread(name = "benchmark") { run(client(mode), server, requests, size, rate) }
    }

    private fun client(mode: String): OkHttpClient {
        Snag.shutdown()
        val builder = OkHttpClient.Builder()
        when (mode) {
            "off" -> return builder.build()
            "open" -> Snag.start(this)
            "closed" -> Snag.start(this, SnagConfiguration.getDefault(this).copy(debugPort = UNUSED_PORT))
            else -> throw IllegalArgumentException("Unknown mode $mode")
        }
        Snag.addInterceptor(builder)
        return builder.build()
    }

    private fun run(client: OkHttpClient, server: String, requests: Int, size: Int, rate: Int) {
        val result = JSONObject()
        Thread.sleep(4_000)
        result.put("idleBefore", idleCpu())

        val latency = AtomicLong()
        val failed = AtomicInteger()
        val pool = Executors.newFixedThreadPool(8)
        val cpu = Process.getElapsedCpuTime()
        val start = SystemClock.elapsedRealtime()
        var peak = 0.0
        repeat(requests) { index ->
            Thread.sleep(maxOf(0, start + index * 1_000L / rate - SystemClock.elapsedRealtime()))
            peak = maxOf(peak, heap())
            pool.execute {
                val sent = System.nanoTime()
                try {
                    client.newCall(Request.Builder().url("$server/json/$size?i=$index").build()).execute().use { it.body!!.bytes() }
                    latency.addAndGet(System.nanoTime() - sent)
                } catch (_: IOException) {
                    failed.incrementAndGet()
                }
            }
        }
        pool.shutdown()
        check(pool.awaitTermination(60, TimeUnit.SECONDS)) { "Requests did not finish" }
        Thread.sleep(2_000)

        result.put("cpuPerRequest", (Process.getElapsedCpuTime() - cpu).toDouble() / requests)
        result.put("latency", latency.get() / 1e6 / maxOf(1, requests - failed.get()))
        result.put("failed", failed.get())
        result.put("memory", memory())
        result.put("peakMemory", peak)
        val metrics = Snag.metrics(this)
        result.put("queued", metrics.preAuthQueue.queuedPackets + metrics.transportQueue.queuedPackets)
        result.put("dropped", metrics.preAuthQueue.droppedPackets + metrics.transportQueue.droppedPackets)
        result.put("idleAfter", idleCpu())
        result.put("firstStreamedPiece", firstStreamedPiece(client, server))
        File(filesDir, "benchmark.json").writeText(result.toString())
    }

    /** Milliseconds until the app holds the first piece of a stream that lasts three seconds. */
    private fun firstStreamedPiece(client: OkHttpClient, server: String): Long {
        val sent = SystemClock.elapsedRealtime()
        client.newCall(Request.Builder().url("$server/stream").build()).execute().use {
            it.body!!.source().readUtf8LineStrict()
            return SystemClock.elapsedRealtime() - sent
        }
    }

    /** Percent of one core over six quiet seconds. */
    private fun idleCpu(): Double {
        val before = Process.getElapsedCpuTime()
        Thread.sleep(6_000)
        return (Process.getElapsedCpuTime() - before) / 6_000.0 * 100
    }

    private fun heap(): Double = Runtime.getRuntime().run { totalMemory() - freeMemory() } / 1_048_576.0

    private fun memory(): Double {
        Runtime.getRuntime().gc()
        Thread.sleep(300)
        return Debug.MemoryInfo().also(Debug::getMemoryInfo).totalPss / 1_024.0
    }

    private companion object {
        /** Nothing listens on it, so Snag stays disconnected. */
        const val UNUSED_PORT = 1
    }
}
