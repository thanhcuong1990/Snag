package com.snag.interceptors

import com.snag.core.log.SnagInternalLogger
import com.snag.models.SnagRequestTiming
import okhttp3.Call
import okhttp3.Connection
import okhttp3.EventListener
import okhttp3.Handshake
import okhttp3.HttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.util.Collections
import java.util.WeakHashMap

/** The phases OkHttp went through for one call. OkHttp may report them from several threads. */
internal class SnagCallTiming {

    /** One request the call sent, in nanoseconds. */
    private class Hop(val began: Long) {
        var url: HttpUrl? = null
        var status: Int? = null
        var dnsStart: Long? = null
        var dnsEnd: Long? = null
        var connectStart: Long? = null
        var tlsStart: Long? = null
        var tlsEnd: Long? = null
        var connectEnd: Long? = null
        var requestStart: Long? = null
        var requestEnd: Long? = null
        var responseStart: Long? = null
        var responseEnd: Long? = null
        var isFromCache = false
    }

    private val hops = mutableListOf<Hop>()
    private var began = System.nanoTime()
    private var beganAtSeconds = System.currentTimeMillis() / 1000.0

    /** Starts over: an interceptor of the app may send the same call again, and a test condition may hold it back first. */
    @Synchronized
    fun begin() {
        hops.clear()
        began = System.nanoTime()
        beganAtSeconds = System.currentTimeMillis() / 1000.0
    }

    /** The request the call works on. Anything before a request's response belongs to that request. */
    private fun hop(): Hop {
        val last = hops.lastOrNull()
        if (last != null && last.responseStart == null && !last.isFromCache) return last
        return Hop(last?.let { it.responseEnd ?: it.responseStart } ?: began).also(hops::add)
    }

    @Synchronized
    fun dnsStart() = hop().run { if (dnsStart == null) dnsStart = System.nanoTime() }

    @Synchronized
    fun dnsEnd() = hop().run { dnsEnd = System.nanoTime() }

    /** OkHttp tries the addresses of a server one after another, or several at once. */
    @Synchronized
    fun connectStart() = hop().run { if (connectStart == null) connectStart = System.nanoTime() }

    @Synchronized
    fun tlsStart() = hop().run { if (connectEnd == null) tlsStart = System.nanoTime() }

    @Synchronized
    fun tlsEnd() = hop().run { if (connectEnd == null) tlsEnd = System.nanoTime() }

    @Synchronized
    fun connectEnd() = hop().run { if (connectEnd == null) connectEnd = System.nanoTime() }

    @Synchronized
    fun connectFailed() = hop().run {
        if (connectEnd == null) {
            tlsStart = null
            tlsEnd = null
        }
    }

    @Synchronized
    fun requestStart() = hop().run {
        requestStart = System.nanoTime()
        requestEnd = null
    }

    @Synchronized
    fun requestEnd(url: HttpUrl? = null) = hop().run {
        requestEnd = System.nanoTime()
        if (url != null) this.url = url
    }

    /** `responseHeadersStart` comes before OkHttp waits for the server, so only the end of the headers tells when it answered. */
    @Synchronized
    fun responseStart(status: Int) = hop().run {
        responseStart = System.nanoTime()
        this.status = status
    }

    @Synchronized
    fun responseEnd() {
        hops.lastOrNull()?.run { if (responseStart != null) responseEnd = System.nanoTime() }
    }

    /** OkHttp also reports a hit when the server just confirmed that the cached response is still valid. */
    @Synchronized
    fun cacheHit(url: HttpUrl) {
        if (hops.lastOrNull()?.status == NOT_MODIFIED) return
        hop().run {
            isFromCache = true
            this.url = url
        }
    }

    /** Null when the call never got to the network or the cache. A phase that is still going on ends now. */
    @Synchronized
    fun snapshot(): List<SnagRequestTiming>? {
        val now = System.nanoTime()
        return hops.mapIndexed { index, hop ->
            val url = hop.url?.takeIf { hops.size > 1 }?.newBuilder()?.username("")?.password("")?.query(null)?.fragment(null)?.build()?.toString()
            if (hop.isFromCache) return@mapIndexed SnagRequestTiming(url = url, fromCache = true, phases = emptyList())
            SnagRequestTiming(
                url = url,
                reusedConnection = if (hop.connectStart == null && hop.requestStart != null) true else null,
                phases = phases(hop, end = if (index == hops.lastIndex) now else hop.responseStart ?: now)
            )
        }.ifEmpty { null }
    }

    private fun phases(hop: Hop, end: Long): List<SnagRequestTiming.Phase> = buildList {
        fun add(name: String, from: Long?, to: Long?) {
            val until = to ?: end
            if (from != null && until >= from) add(SnagRequestTiming.Phase(name, seconds(from), seconds(until)))
        }
        val first = hop.dnsStart ?: hop.connectStart ?: hop.requestStart
        if (first != null && first - hop.began >= SHORTEST_WAIT) add("queued", hop.began, first)
        add("dns", hop.dnsStart, hop.dnsEnd ?: hop.connectStart ?: hop.requestStart)
        add("connect", hop.connectStart, hop.tlsStart ?: hop.connectEnd ?: hop.requestStart)
        add("tls", hop.tlsStart, hop.tlsEnd ?: hop.connectEnd ?: hop.requestStart)
        add("request", hop.requestStart, hop.requestEnd)
        add("waiting", hop.requestEnd, hop.responseStart)
        add("download", hop.responseStart, hop.responseEnd)
    }

    private fun seconds(nanos: Long) = beganAtSeconds + (nanos - began) / 1e9

    companion object {
        private const val NOT_MODIFIED = 304
        /** A shorter wait is only the time between two of OkHttp's own steps. */
        private const val SHORTEST_WAIT = 1_000_000L

        private val timings: MutableMap<Call, SnagCallTiming> = Collections.synchronizedMap(WeakHashMap())

        /** Null for a client that Snag does not listen to. */
        fun of(call: Call): SnagCallTiming? = timings[call]

        /** The app's listener with Snag's beside it, or the app's alone when it would miss an event. */
        fun listen(call: Call, app: EventListener): EventListener {
            if (app !== EventListener.NONE && plus == null && hasUnknownEvents) return app
            val timing = SnagCallTiming()
            timings[call] = timing
            if (app === EventListener.NONE) return TimingListener(timing, app)
            val combine = plus ?: return TimingListener(timing, app)
            return combine.invoke(TimingListener(timing, EventListener.NONE), app) as EventListener
        }

        /** OkHttp 5.3 and later can combine two listeners. */
        private val plus: Method? =
            EventListener::class.java.methods.firstOrNull { it.name == "plus" && it.parameterTypes.contentEquals(arrayOf(EventListener::class.java)) }

        /** Whether this OkHttp has events that [TimingListener] does not pass on. */
        private val hasUnknownEvents: Boolean by lazy {
            val known = TimingListener::class.java.declaredMethods.map { it.name }.toSet()
            val unknown = EventListener::class.java.declaredMethods
                .filter { Modifier.isPublic(it.modifiers) && !Modifier.isStatic(it.modifiers) && it.name !in known }.map { it.name }
            if (unknown.isNotEmpty()) SnagInternalLogger.d("Snag: No timing for clients with their own event listener, which would miss $unknown")
            unknown.isNotEmpty()
        }
    }
}

/** Notes the times and passes every event on to `next`. */
private class TimingListener(private val timing: SnagCallTiming, private val next: EventListener) : EventListener() {
    override fun callStart(call: Call) = next.callStart(call)
    override fun proxySelectStart(call: Call, url: HttpUrl) = next.proxySelectStart(call, url)
    override fun proxySelectEnd(call: Call, url: HttpUrl, proxies: List<Proxy>) = next.proxySelectEnd(call, url, proxies)

    override fun dnsStart(call: Call, domainName: String) {
        timing.dnsStart()
        next.dnsStart(call, domainName)
    }

    override fun dnsEnd(call: Call, domainName: String, inetAddressList: List<InetAddress>) {
        timing.dnsEnd()
        next.dnsEnd(call, domainName, inetAddressList)
    }

    override fun connectStart(call: Call, inetSocketAddress: InetSocketAddress, proxy: Proxy) {
        timing.connectStart()
        next.connectStart(call, inetSocketAddress, proxy)
    }

    override fun secureConnectStart(call: Call) {
        timing.tlsStart()
        next.secureConnectStart(call)
    }

    override fun secureConnectEnd(call: Call, handshake: Handshake?) {
        timing.tlsEnd()
        next.secureConnectEnd(call, handshake)
    }

    override fun connectEnd(call: Call, inetSocketAddress: InetSocketAddress, proxy: Proxy, protocol: Protocol?) {
        timing.connectEnd()
        next.connectEnd(call, inetSocketAddress, proxy, protocol)
    }

    override fun connectFailed(call: Call, inetSocketAddress: InetSocketAddress, proxy: Proxy, protocol: Protocol?, ioe: IOException) {
        timing.connectFailed()
        next.connectFailed(call, inetSocketAddress, proxy, protocol, ioe)
    }

    override fun connectionAcquired(call: Call, connection: Connection) = next.connectionAcquired(call, connection)
    override fun connectionReleased(call: Call, connection: Connection) = next.connectionReleased(call, connection)

    override fun requestHeadersStart(call: Call) {
        timing.requestStart()
        next.requestHeadersStart(call)
    }

    override fun requestHeadersEnd(call: Call, request: Request) {
        timing.requestEnd(request.url)
        next.requestHeadersEnd(call, request)
    }

    override fun requestBodyStart(call: Call) = next.requestBodyStart(call)

    override fun requestBodyEnd(call: Call, byteCount: Long) {
        timing.requestEnd()
        next.requestBodyEnd(call, byteCount)
    }

    override fun requestFailed(call: Call, ioe: IOException) = next.requestFailed(call, ioe)
    override fun responseHeadersStart(call: Call) = next.responseHeadersStart(call)

    override fun responseHeadersEnd(call: Call, response: Response) {
        timing.responseStart(response.code)
        next.responseHeadersEnd(call, response)
    }

    override fun responseBodyStart(call: Call) = next.responseBodyStart(call)

    override fun responseBodyEnd(call: Call, byteCount: Long) {
        timing.responseEnd()
        next.responseBodyEnd(call, byteCount)
    }

    override fun responseFailed(call: Call, ioe: IOException) = next.responseFailed(call, ioe)
    override fun callEnd(call: Call) = next.callEnd(call)
    override fun callFailed(call: Call, ioe: IOException) = next.callFailed(call, ioe)
    override fun canceled(call: Call) = next.canceled(call)
    override fun satisfactionFailure(call: Call, response: Response) = next.satisfactionFailure(call, response)

    override fun cacheHit(call: Call, response: Response) {
        timing.cacheHit(response.request.url)
        next.cacheHit(call, response)
    }

    override fun cacheMiss(call: Call) = next.cacheMiss(call)
    override fun cacheConditionalHit(call: Call, cachedResponse: Response) = next.cacheConditionalHit(call, cachedResponse)
}
