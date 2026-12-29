package de.klug.browse42

import java.security.MessageDigest
import kotlin.math.ln

/**
 * Passwort-Check: schwach, mehrfach benutzt, in einem Datenleck aufgetaucht. Kein Passwort verlässt dafür das Handy:
 * An „Have I Been Pwned“ gehen nur die ersten 5 von 40 Zeichen des SHA-1-Werts, verglichen wird hier.
 */
object Check {
    enum class Why(val text: String) { LEAK("In einem Datenleck aufgetaucht. Bitte bald ändern."), WEAK("Leicht zu erraten"), TWICE("Auf mehreren Seiten gleich") }
    class Result(val count: Int, val found: List<Pair<Entry, List<Why>>>, val offline: Boolean)
    private val common = Regex("^(passwor[td]|qwert[yz]|hallo|admin|geheim|sommer|winter|willkommen|welcome|letmein|iloveyou|schatz|abc|master|test)", RegexOption.IGNORE_CASE)

    fun weak(p: String): Boolean {
        if (p.length < 8 || p.all(Char::isDigit) || p.toSet().size < 5) return true
        if (common.containsMatchIn(p) && p.length < 14) return true
        val pool = (if (p.any { it in 'a'..'z' }) 26 else 0) + (if (p.any { it in 'A'..'Z' }) 26 else 0) + (if (p.any(Char::isDigit)) 10 else 0) + (if (p.any { it !in 'a'..'z' && it !in 'A'..'Z' && !it.isDigit() }) 30 else 0)
        return p.length * ln(pool.toDouble()) / ln(2.0) < 50
    }
    /** range(prefix) liefert die Zeilen „REST:ANZAHL“. */
    fun run(all: List<Pair<Entry, String>>, range: (String) -> String): Result {
        val sites = all.groupBy({ it.second }, { Urls.site(it.first.origin) }).mapValues { it.value.toSet() }
        var offline = false; val leaked = mutableSetOf<String>()
        for (p in sites.keys) {
            val h = MessageDigest.getInstance("SHA-1").digest(p.toByteArray()).joinToString("") { "%02X".format(it) }
            try { if (range(h.take(5)).lineSequence().any { l -> l.substringBefore(':') == h.drop(5) && (l.substringAfter(':').trim().toIntOrNull() ?: 0) > 0 }) leaked += p } catch (_: Exception) { offline = true; break }
        }
        val found = all.map { (e, p) -> e to buildList { if (p in leaked) add(Why.LEAK); if (weak(p)) add(Why.WEAK); if (sites[p]!!.size > 1) add(Why.TWICE) } }.filter { it.second.isNotEmpty() }
        return Result(all.size, found.sortedByDescending { Why.LEAK in it.second }, offline)
    }
}
