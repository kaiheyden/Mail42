package de.klug.browse42

import java.io.BufferedReader

/**
 * Schutz vor Werbung und Trackern nach den Regeln von EasyList.
 * Versteht Netzregeln (`||host^`, Platzhalter, $-Optionen, @@-Ausnahmen) und Ausblendregeln für einzelne Seiten.
 * Regeln mit Funktionen, die Android nicht bietet, lässt er aus, statt sie falsch anzuwenden.
 */
class AdFilter {
    companion object {
        const val SCRIPT = 1; const val IMAGE = 2; const val CSS = 4; const val FRAME = 8; const val XHR = 16
        const val FONT = 32; const val MEDIA = 64; const val SOCKET = 128; const val PING = 256; const val OTHER = 512
        const val ANY = 1023
        private val TYPES = mapOf("script" to SCRIPT, "image" to IMAGE, "stylesheet" to CSS, "subdocument" to FRAME, "xmlhttprequest" to XHR,
            "font" to FONT, "media" to MEDIA, "websocket" to SOCKET, "ping" to PING, "other" to OTHER, "object" to OTHER)

        fun load(reader: BufferedReader): AdFilter = AdFilter().apply { reader.useLines { l -> l.forEach(::add) } }

        /** Was für eine Datei wird angefragt? Android sagt es nicht, darum aus Kopfzeile und Endung geschlossen. */
        fun typeOf(url: String, accept: String?): Int {
            when {
                accept == null -> {}
                accept.startsWith("text/css") -> return CSS
                accept.startsWith("image/") -> return IMAGE
                accept.startsWith("text/html") -> return FRAME
            }
            val path = url.substringBefore('?').substringBefore('#')
            return when (path.substringAfterLast('/').substringAfterLast('.', "").lowercase()) {
                "js", "mjs" -> SCRIPT
                "css" -> CSS
                "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "avif" -> IMAGE
                "woff", "woff2", "ttf", "otf" -> FONT
                "mp4", "webm", "mp3", "m4a", "m3u8", "ts" -> MEDIA
                "json" -> XHR
                else -> SCRIPT or XHR or PING or OTHER or IMAGE
            }
        }
        private val PROCEDURAL = Regex(":(-abp-|has-text|matches-|xpath|upward|remove|style|min-text|watch-attr|others)")
        private val STARS = Regex("\\*+")
        private fun token(c: Char) = c in 'a'..'z' || c in '0'..'9' || c == '%'
        private fun separator(c: Char) = !(c.isLetterOrDigit() || c == '_' || c == '-' || c == '.' || c == '%')
    }

    private class Rule(val pattern: String, val hostAnchor: Boolean, val start: Boolean, val end: Boolean, val types: Int, val third: Int, val on: Array<String>?, val off: Array<String>?)
    private class Index {
        val hosts = HashSet<String>()
        val byToken = HashMap<String, MutableList<Rule>>()
        val rest = ArrayList<Rule>()
    }

    private val block = Index()
    private val allow = Index()
    private val hide = HashMap<String, MutableList<String>>()
    private val unhide = HashMap<String, MutableSet<String>>()
    var size = 0; private set

    fun add(raw: String) {
        val line = raw.trim()
        if (line.length < 3 || line[0] == '!' || line[0] == '[') return
        val hash = line.indexOf('#')
        if (hash >= 0 && hash + 1 < line.length) {
            if (line.startsWith("##", hash)) return cosmetic(line.substring(0, hash), line.substring(hash + 2), hide)
            if (line.startsWith("#@#", hash)) return cosmetic(line.substring(0, hash), line.substring(hash + 3), unhide)
            if (line[hash + 1] == '?' || line[hash + 1] == '$' || line[hash + 1] == '%') return
        }
        network(line)
    }

    private fun <C : MutableCollection<String>> cosmetic(domains: String, selector: String, into: HashMap<String, C>) {
        if (domains.isEmpty() || '~' in domains || '*' in domains || selector.startsWith("+js") || selector.startsWith("^") || selector.any { it == '{' || it == '}' || it == '<' }) return
        if (':' in selector && PROCEDURAL.containsMatchIn(selector)) return
        @Suppress("UNCHECKED_CAST")
        for (d in domains.split(',')) (into.getOrPut(d.trim().lowercase()) { (if (into === hide) ArrayList<String>() else HashSet<String>()) as C }).add(selector)
        size++
    }

    private fun network(line: String) {
        val exception = line.startsWith("@@")
        var p = if (exception) line.substring(2) else line
        var types = 0; var third = 0; var on: Array<String>? = null; var off: Array<String>? = null
        val dollar = p.lastIndexOf('$')
        if (dollar >= 0 && dollar < p.length - 1 && p[dollar + 1] != '/' && p[dollar + 1] != ')') {
            var not = 0
            for (o in p.substring(dollar + 1).lowercase().split(',')) {
                when {
                    o == "third-party" || o == "3p" -> third = 1
                    o == "~third-party" || o == "1p" || o == "first-party" -> third = -1
                    o.startsWith("domain=") -> {
                        val (n, y) = o.substring(7).split('|').partition { it.startsWith('~') }
                        if (y.isNotEmpty()) on = y.toTypedArray()
                        if (n.isNotEmpty()) off = n.map { it.substring(1) }.toTypedArray()
                    }
                    o in TYPES -> types = types or TYPES.getValue(o)
                    o.startsWith("~") && o.substring(1) in TYPES -> not = not or TYPES.getValue(o.substring(1))
                    o == "match-case" || o == "important" || o == "all" -> {}
                    o == "document" && exception -> types = types or ANY
                    else -> return // Option, die hier nicht geht (popup, csp, generichide …)
                }
            }
            p = p.substring(0, dollar)
            if (not != 0) types = ANY and not.inv()
        }
        if (types == 0) types = ANY
        if (p.length > 2 && p.startsWith("/") && p.endsWith("/")) return
        val host = p.startsWith("||"); val start = !host && p.startsWith("|")
        p = (if (host) p.substring(2) else if (start) p.substring(1) else p).lowercase()
        val end = p.endsWith("|"); if (end) p = p.dropLast(1)
        p = if ("**" in p) p.replace(STARS, "*") else p
        if (!start && !host) p = p.removePrefix("*")
        if (!end) p = p.removeSuffix("*")
        if (p.length < 2 && !(host && on != null)) return
        val index = if (exception) allow else block
        size++
        if (host && !end && types == ANY && third == 0 && on == null && off == null && p.endsWith("^") && p.dropLast(1).none { it == '*' || it == '/' || it == '^' }) {
            index.hosts.add(p.dropLast(1)); return
        }
        val rule = Rule(p, host, start, end, types, third, on, off)
        val key = bestToken(rule)
        if (key == null) index.rest.add(rule) else index.byToken.getOrPut(key) { ArrayList(1) }.add(rule)
    }

    /** Das längste Wort der Regel, das in jeder passenden Adresse als ganzes Wort stehen muss. */
    private fun bestToken(r: Rule): String? {
        val p = r.pattern; var best: String? = null; var i = 0
        while (i < p.length) {
            if (!token(p[i])) { i++; continue }
            val from = i
            while (i < p.length && token(p[i])) i++
            val left = if (from == 0) r.hostAnchor || r.start else p[from - 1] != '*'
            val right = if (i == p.length) r.end else p[i] != '*'
            if (left && right && i - from > 1 && (best == null || i - from > best.length)) best = p.substring(from, i)
        }
        return best?.takeIf { it !in setOf("https", "http", "www", "com", "js") }
    }

    fun blocks(url: String, page: String, type: Int): Boolean {
        val u = url.lowercase()
        val host = hostOf(u); if (host.isEmpty()) return false
        val pageHost = Urls.host(page)
        val third = Urls.site(url) != Urls.site(page)
        val words = HashSet<String>(); var i = 0
        while (i < u.length) {
            if (!token(u[i])) { i++; continue }
            val from = i
            while (i < u.length && token(u[i])) i++
            if (i - from > 1) words.add(u.substring(from, i))
        }
        return hit(block, u, host, pageHost, third, type, words) && !hit(allow, u, host, pageHost, third, type, words)
    }

    private fun hit(x: Index, u: String, host: String, page: String, third: Boolean, type: Int, words: Set<String>): Boolean {
        if (parents(host).any { it in x.hosts }) return true
        fun ok(r: Rule) = r.types and type != 0 && (r.third == 0 || (r.third == 1) == third)
            && (r.on == null || r.on.any { under(page, it) }) && (r.off == null || r.off.none { under(page, it) }) && matches(r, u, host)
        for (w in words) x.byToken[w]?.let { l -> for (r in l) if (ok(r)) return true }
        for (r in x.rest) if (ok(r)) return true
        return false
    }

    private fun hostOf(u: String): String {
        val a = u.indexOf("://"); if (a < 0) return ""
        var e = a + 3; while (e < u.length && u[e] != '/' && u[e] != '?' && u[e] != '#') e++
        return u.substring(a + 3, e).substringAfterLast('@').let { if (it.startsWith("[")) it else it.substringBefore(':') }
    }
    private fun parents(host: String) = generateSequence(host) { h -> h.indexOf('.').let { if (it < 0) null else h.substring(it + 1) } }
    private fun under(host: String, domain: String) = host == domain || (host.endsWith(domain) && host.getOrNull(host.length - domain.length - 1) == '.')

    private fun matches(r: Rule, u: String, host: String): Boolean {
        if (r.start) return at(r, u, 0, 0)
        if (r.hostAnchor) {
            val from = u.indexOf(host, u.indexOf("://") + 3); if (from < 0) return false
            var i = from
            while (i < from + host.length) {
                if (at(r, u, i, 0)) return true
                i = u.indexOf('.', i); if (i < 0) return false
                i++
            }
            return false
        }
        val c = r.pattern[0]
        for (i in u.indices) if ((c == '^' || c == u[i]) && at(r, u, i, 0)) return true
        return false
    }

    /** Platzhaltervergleich ohne Rekursion: merkt sich nur den letzten Stern. */
    private fun at(r: Rule, u: String, from: Int, pFrom: Int): Boolean {
        val p = r.pattern; var i = from; var j = pFrom; var star = -1; var mark = 0
        while (true) {
            if (j == p.length) { if (!r.end || i == u.length) return true }
            else if (p[j] == '*') { star = ++j; mark = i; continue }
            else if (i < u.length && (p[j] == u[i] || (p[j] == '^' && separator(u[i])))) { i++; j++; continue }
            else if (i == u.length && p[j] == '^' && j == p.length - 1) return true
            if (star < 0 || mark >= u.length) return false
            i = ++mark; j = star
        }
    }

    /** CSS, das Werbeflächen auf dieser Seite ausblendet. Jede Regel einzeln, damit eine unbekannte nicht alle mitreißt. */
    fun css(page: String): String {
        val host = Urls.host(page); if (host.isEmpty()) return ""
        val off = parents(host).flatMap { unhide[it].orEmpty() }.toSet()
        return parents(host).flatMap { hide[it].orEmpty() }.filter { it !in off }.distinct().take(1500).joinToString("\n") { "$it{display:none!important}" }
    }
}
