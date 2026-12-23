package com.snag.core

import com.snag.models.SnagMockRule
import com.snag.models.SnagReplay
import com.snag.models.SnagSimulation
import java.security.MessageDigest
import kotlin.random.Random

/** What happens to a request under the conditions the desktop app set. */
internal data class SnagPlan(val delayMs: Long, val outcome: Outcome) {
    sealed interface Outcome {
        data object Server : Outcome
        data object Lost : Outcome
        /** The replayed session has no answer to the request. */
        data object NotRecorded : Outcome
        data class Status(val code: Int) : Outcome
        data class Recorded(val entry: SnagReplay.Entry) : Outcome
    }

    /** How the desktop app labels the request. */
    val label: String
        get() = when (outcome) {
            Outcome.Server -> "delayed"
            Outcome.Lost, is Outcome.Status -> "failed"
            Outcome.NotRecorded -> "not_recorded"
            is Outcome.Recorded -> "replayed"
        }
}

/** The conditions of each connected desktop app. Callable from any thread. */
internal object SnagSimulator {

    private class Entry(val source: Any, val simulation: SnagSimulation) {
        val used = mutableSetOf<Int>()
        val addresses = simulation.replay?.entries.orEmpty().withIndex().groupBy({ address(it.value.url) }, { it.index })
    }

    /** Development servers on the computer, such as Metro. */
    private val localHosts = setOf("localhost", "127.0.0.1", "::1", "10.0.2.2", "10.0.3.2")

    @Volatile
    private var entries: List<Entry> = emptyList()

    val isActive: Boolean get() = entries.isNotEmpty()

    /** Replaces the conditions [source] set earlier. A replay starts from its beginning. */
    @Synchronized
    fun set(simulation: SnagSimulation, source: Any) {
        val others = entries.filter { it.source !== source }
        entries = if (simulation.badDay == null && simulation.replay == null) others else others + Entry(source, simulation)
    }

    fun removeAll(source: Any) = set(SnagSimulation(), source)

    @Synchronized
    fun clear() {
        entries = emptyList()
    }

    /** Null when the request goes to the server as usual. */
    @Synchronized
    fun plan(method: String, url: String, host: String, body: ByteArray?, roll: () -> Int = { Random.nextInt(100) }): SnagPlan? {
        if (host.lowercase() in localHosts) return null
        val entry = entries.lastOrNull() ?: return null
        val badDay = entry.simulation.badDay?.takeIf { it.url == null || SnagMockRule.urlMatches(it.url, url) }
        val delayMs = badDay?.delayMs ?: 0
        if (badDay != null) {
            val number = roll()
            if (number < badDay.lostPercent) return SnagPlan(delayMs, SnagPlan.Outcome.Lost)
            if (number < badDay.lostPercent + badDay.errorPercent && badDay.statusCodes.isNotEmpty()) {
                return SnagPlan(delayMs, SnagPlan.Outcome.Status(badDay.statusCodes.random()))
            }
        }
        val replay = entry.simulation.replay
        if (replay != null) {
            val recorded = recorded(entry, replay, method, url, body)
            if (recorded != null) return SnagPlan(delayMs + recorded.delayMs, SnagPlan.Outcome.Recorded(recorded))
            if (!replay.asksServer) return SnagPlan(delayMs, SnagPlan.Outcome.NotRecorded)
        }
        return if (delayMs > 0) SnagPlan(delayMs, SnagPlan.Outcome.Server) else null
    }

    /** The next answer to this request, or the last one again when all were used. The same body comes first. */
    private fun recorded(entry: Entry, replay: SnagReplay, method: String, url: String, body: ByteArray?): SnagReplay.Entry? {
        val sameRequest = entry.addresses[address(url)].orEmpty().filter { index ->
            val candidate = replay.entries[index]
            candidate.method.equals(method, ignoreCase = true) &&
                (candidate.operation == null || names(candidate.operation, url, body))
        }
        if (sameRequest.isEmpty()) return null
        val hash = body?.takeIf { it.isNotEmpty() }?.let(::sha256)
        val sameBody = sameRequest.filter { replay.entries[it].requestHash == hash }
        val choices = sameBody.ifEmpty { sameRequest }
        val index = choices.firstOrNull { it !in entry.used } ?: choices.last()
        entry.used += index
        return replay.entries[index]
    }

    /** The URL without its fragment, with its query in a fixed order. */
    private fun address(url: String): String {
        val whole = url.substringBefore('#')
        return whole.substringBefore('?') + "?" + whole.substringAfter('?', "").split('&').sorted().joinToString("&")
    }

    private fun names(operation: String, url: String, body: ByteArray?): Boolean {
        val word = Regex("(?<![A-Za-z0-9_])" + Regex.escape(operation) + "(?![A-Za-z0-9_])")
        return word.containsMatchIn(url) || (body != null && word.containsMatchIn(body.decodeToString()))
    }

    private fun sha256(body: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(body).joinToString("") { "%02x".format(it) }
}
