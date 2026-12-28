package com.jarvis.flutter

/** Pure contact matching logic (no Android imports, directly unit-testable on JVM). */
object ContactMatcher {
    data class ContactEntry(val displayName: String, val number: String)

    sealed class MatchResult {
        data class Exact(val contact: ContactEntry) : MatchResult()
        data class Ambiguous(val candidates: List<ContactEntry>) : MatchResult()
        object NotFound : MatchResult()
    }

    fun normalizeNumber(raw: String): String {
        var digits = raw.filter(Char::isDigit).trimStart('0')
        if (digits.length == 10) digits = "91$digits"
        return digits
    }

    fun aliasesFor(rawName: String): List<String> {
        val low = rawName.trim().lowercase()
        return when (low) {
            "brother", "bro" -> listOf("brother", "bro", "anna", "thambi")
            "sister", "sis" -> listOf("sister", "sis", "akka", "thangachi")
            "mom", "mother", "amma", "mummy" -> listOf("mom", "mother", "amma", "mummy")
            "dad", "father", "appa", "papa", "daddy" -> listOf("dad", "father", "appa", "papa", "daddy")
            else -> if (low.isNotEmpty()) listOf(low) else emptyList()
        }
    }

    /**
     * Resolve a requested contact name strictly:
     * - Returns Exact ONLY when there is a single unique number matching the exact name or alias.
     * - Returns Ambiguous when multiple exact numbers match OR when only substring matches exist (never guesses).
     * - Returns NotFound when nothing matches.
     */
    fun resolve(query: String, contacts: List<ContactEntry>): MatchResult {
        val q = query.trim().lowercase()
        if (q.isEmpty()) return MatchResult.NotFound
        val aliases = aliasesFor(q)

        val cleaned = contacts
            .map { ContactEntry(it.displayName.trim(), normalizeNumber(it.number)) }
            .filter { it.displayName.isNotEmpty() && it.number.isNotEmpty() }

        // 1. Exact match on display name (against requested name or known relationship alias)
        val exact = cleaned
            .filter { c -> aliases.any { a -> c.displayName.equals(a, ignoreCase = true) } }
            .distinctBy { it.number }

        if (exact.size == 1) return MatchResult.Exact(exact[0])
        if (exact.size > 1) return MatchResult.Ambiguous(exact)

        // 2. Substring fallback: NEVER auto-select — always return Ambiguous so user chooses
        val partial = cleaned
            .filter { c -> aliases.any { a -> c.displayName.lowercase().contains(a) } }
            .distinctBy { it.number }

        return if (partial.isNotEmpty()) MatchResult.Ambiguous(partial) else MatchResult.NotFound
    }
}
