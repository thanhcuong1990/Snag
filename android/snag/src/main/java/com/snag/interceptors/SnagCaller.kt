package com.snag.interceptors

import com.snag.core.log.SnagInternalLogger
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import java.lang.reflect.Method
import java.util.Collections
import java.util.WeakHashMap

/**
 * Finds the app's functions that led to a request. OkHttp runs an enqueued call on its own thread, where the stack
 * no longer shows who made it, so [watch] keeps the stack from the moment the call is created.
 */
internal object SnagCaller {

    private const val MAX_FRAMES = 12
    private const val REAL_CALL = "okhttp3.internal.connection.RealCall"
    private const val ASYNC_CALL = "okhttp3.internal.connection.RealCall\$AsyncCall"

    private val platform = listOf(
        "java.", "javax.", "jdk.", "sun.", "libcore.", "dalvik.", "android.", "androidx.", "com.android.",
        "kotlin.", "kotlinx.", "okhttp3.", "okio.", "retrofit2.", "\$Proxy", "com.facebook.react.",
        "com.snag.core.", "com.snag.interceptors.", "com.snag.network."
    )

    /** A throwable holds its stack in a compact form, and turns it into names only when asked. */
    private class Stack : Throwable()

    private val stacks: MutableMap<Call, Stack> = Collections.synchronizedMap(WeakHashMap())

    private class Factory(private val next: EventListener.Factory) : EventListener.Factory {
        override fun create(call: Call): EventListener {
            stacks[call] = Stack()
            return SnagCallTiming.listen(call, next.create(call))
        }
    }

    /** OkHttp has no public way to read a builder's listener, and replacing one the app set would lose it. */
    fun watch(builder: OkHttpClient.Builder) {
        try {
            val current = builder.javaClass.getMethod("getEventListenerFactory\$okhttp").invoke(builder) as EventListener.Factory
            if (current !is Factory) builder.eventListenerFactory(Factory(current))
        } catch (e: ReflectiveOperationException) {
            SnagInternalLogger.e(e, "Snag: Cannot see who creates this client's requests")
        }
    }

    /** Null when no function of the app is known, such as in React Native. */
    fun of(chain: Interceptor.Chain): List<String>? {
        val stack = stacks.remove(chain.call()) ?: Stack()
        return names(stack.stackTrace) ?: service(chain)?.let(::listOf)
    }

    /** The app's frames outside of OkHttp's call, because the app's interceptors run inside it. */
    fun names(stack: Array<StackTraceElement>): List<String>? {
        val call = stack.indexOfLast { it.className.startsWith(REAL_CALL) }
        if (call >= 0 && stack[call].className.startsWith(ASYNC_CALL)) return null
        return stack.asSequence().drop(call + 1)
            .filter { frame -> platform.none { frame.className.startsWith(it) } }
            .take(MAX_FRAMES)
            .map(StackTraceElement::toString)
            .toList()
            .ifEmpty { null }
    }

    /** The service function of a Retrofit call. */
    private fun service(chain: Interceptor.Chain): String? = try {
        invocation?.let { (type, method) ->
            chain.request().tag(type)?.let { method.invoke(it) as Method }?.let { "${it.declaringClass.name}.${it.name}" }
        }
    } catch (e: ReflectiveOperationException) {
        SnagInternalLogger.e(e, "Snag: Cannot read the Retrofit function of a request")
        null
    }

    private val invocation: Pair<Class<*>, Method>? by lazy {
        try {
            val type = Class.forName("retrofit2.Invocation")
            type to type.getMethod("method")
        } catch (_: ReflectiveOperationException) {
            // The app does not use Retrofit.
            null
        }
    }
}
