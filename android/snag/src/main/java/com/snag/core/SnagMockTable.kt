package com.snag.core

import com.snag.models.SnagMockRule

/** The mock rules of each connected desktop app. Callable from any thread. */
internal object SnagMockTable {

    private class Entry(val source: Any, val rules: List<SnagMockRule>)

    @Volatile
    private var entries: List<Entry> = emptyList()

    /** Replaces the rules [source] set earlier. */
    @Synchronized
    fun set(rules: List<SnagMockRule>, source: Any) {
        val others = entries.filter { it.source !== source }
        entries = if (rules.isEmpty()) others else others + Entry(source, rules)
    }

    fun removeAll(source: Any) = set(emptyList(), source)

    @Synchronized
    fun clear() {
        entries = emptyList()
    }

    /** The first rule that matches. */
    fun rule(method: String, url: String): SnagMockRule? =
        entries.firstNotNullOfOrNull { entry -> entry.rules.firstOrNull { it.matches(method, url) } }
}
