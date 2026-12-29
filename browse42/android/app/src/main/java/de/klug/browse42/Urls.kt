package de.klug.browse42

import java.net.IDN
import java.net.URLEncoder
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

enum class Engine(val label: String, private val search: String, val suggest: String?) {
    GOOGLE("Google", "https://www.google.com/search?q=", "https://suggestqueries.google.com/complete/search?client=chrome&hl=de&q="),
    DUCKDUCKGO("DuckDuckGo", "https://duckduckgo.com/?q=", "https://duckduckgo.com/ac/?type=list&q="),
    STARTPAGE("Startpage", "https://www.startpage.com/do/search?q=", null),
    ECOSIA("Ecosia", "https://www.ecosia.org/search?q=", "https://ac.ecosia.org/?type=list&q="),
    BING("Bing", "https://www.bing.com/search?q=", "https://api.bing.com/osjson.aspx?query=");

    fun url(text: String) = search + URLEncoder.encode(text, "UTF-8")
}

/** Ergebnis einer Eingabe. `guessed`: https war nur angenommen, http darf versucht werden. */
data class Target(val url: String, val search: Boolean = false, val guessed: Boolean = false)

object Urls {
    private val tlds: Set<String> by lazy {
        Urls::class.java.getResourceAsStream("/tlds.txt")!!.bufferedReader().readLines().filter { '.' !in it }.toHashSet()
    }
    private val ipv4 = Regex("""(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})""")

    fun host(url: String): String = url.toHttpUrlOrNull()?.host ?: ""
    fun bareHost(url: String): String = host(url).removePrefix("www.")
    fun origin(url: String): String = url.toHttpUrlOrNull()?.let {
        val h = if (':' in it.host) "[${it.host}]" else it.host
        "${it.scheme}://$h" + if (it.port != okhttp3.HttpUrl.defaultPort(it.scheme)) ":${it.port}" else ""
    } ?: ""
    fun isWeb(url: String?) = url != null && (url.startsWith("https://", true) || url.startsWith("http://", true))

    /** Registrierbare Domain; auf geteilten Diensten wie github.io zählt der einzelne Nutzer. */
    fun site(url: String): String = url.toHttpUrlOrNull()?.let { u ->
        if (isIp(u.host)) u.host else runCatching { u.topPrivateDomain() }.getOrNull() ?: u.host
    } ?: ""

    fun isIp(host: String) = ipv4.matches(host) || ':' in host

    /** Geräte im eigenen Netz (Router, Kameras, Rekorder) sprechen meist nur http. */
    fun isLocal(host: String): Boolean {
        val h = host.lowercase().removeSurrounding("[", "]")
        if (h == "localhost" || h == "fritz.box" || h == "::1") return true
        if (listOf(".localhost", ".local", ".lan", ".home", ".internal", ".fritz.box").any(h::endsWith)) return true
        if (Regex("f[cd][0-9a-f]{2}:.*").matches(h) || h.startsWith("fe80:")) return true
        val m = ipv4.matchEntire(h) ?: return false
        val a = m.groupValues[1].toInt(); val b = m.groupValues[2].toInt()
        return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b in 16..31) || (a == 169 && b == 254)
    }

    fun resolve(input: String, engine: Engine): Target? {
        val text = input.trim()
        if (text.isEmpty()) return null
        val search = Target(engine.url(text), search = true)
        if (isWeb(text)) return text.toHttpUrlOrNull()?.let { Target(it.toString()) } ?: search
        if (text.any(Char::isWhitespace) || '@' in text || Regex("^[a-zA-Z][a-zA-Z0-9+.-]*:(?!\\d).*").matches(text)) return search
        val host = text.split('/', '?', '#')[0]
        val bare = host.replace(Regex(":\\d+$"), "")
        val local = isLocal(bare) || ipv4.matches(bare) || Regex("""\[[0-9a-fA-F:]+]""").matches(bare)
        if (!local) {
            val ascii = runCatching { IDN.toASCII(bare).lowercase() }.getOrNull() ?: return search
            val tld = ascii.substringAfterLast('.', "")
            val known = tld in tlds || runCatching { IDN.toUnicode(tld) }.getOrDefault("") in tlds
            if (!known || !Regex("""([a-z0-9_]([a-z0-9_-]*[a-z0-9_])?\.)+[a-z0-9-]+""").matches(ascii)) return search
        }
        val u = ((if (local) "http://" else "https://") + text).toHttpUrlOrNull() ?: return search
        return Target(u.toString(), guessed = !local)
    }

    /** Adresse so zeigen, wie Menschen sie lesen. Steuerzeichen, die Text umdrehen, bleiben kodiert. */
    fun pretty(url: String): String {
        val u = url.toHttpUrlOrNull() ?: return url
        val host = u.host.removePrefix("www.").let { h -> if ("xn--" in h && safeIdn(h)) IDN.toUnicode(h) else h }
        val port = if (u.port != okhttp3.HttpUrl.defaultPort(u.scheme)) ":${u.port}" else ""
        val path = if (u.encodedPath == "/" && u.query == null) "" else {
            val p = u.pathSegments.joinToString("/", "/") + (u.query?.let { "?$it" } ?: "")
            p.map { c -> if (c.isISOControl() || c.isWhitespace() || c in '\u200b'..'\u200f' || c in '\u202a'..'\u202e' || c in '\u2066'..'\u2069') URLEncoder.encode(c.toString(), "UTF-8") else c.toString() }.joinToString("")
        }
        return (if (u.isHttps) "" else "http://") + host + port + path
    }

    /** Umlaute zeigen, fremde Schriften (Verwechslungsgefahr mit lateinischen Buchstaben) nicht. */
    private fun safeIdn(h: String) = runCatching { IDN.toUnicode(h) }.getOrDefault(h).all { it.code < 0x250 }
}
