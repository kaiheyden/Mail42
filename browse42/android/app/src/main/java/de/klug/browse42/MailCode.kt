package de.klug.browse42

import java.nio.charset.Charset
import java.util.Base64
import kotlin.math.abs

/**
 * Anmeldecodes aus Mails, Gegenstück zu desktop/src/main/mail-code.js. Eine Seite bekommt nur einen Code, dessen Absender zur
 * selben Domain gehört. So kann eine nachgemachte Seite keinen echten Code abgreifen. Gelesen wird erst nach einem Tipp.
 */
object MailCode {
    class Letter(val at: Long, val raw: String)
    class Found(val code: String?, val from: String)
    private val families = listOf(listOf("microsoft.com", "live.com", "microsoftonline.com", "outlook.com", "office.com"), listOf("amazon.de", "amazon.com"), listOf("paypal.de", "paypal.com"), listOf("google.com", "google.de", "youtube.com"), listOf("ebay.de", "ebay.com"))
    private fun family(site: String) = families.firstOrNull { site in it }?.first() ?: site
    fun belongs(from: String, url: String): Boolean { val a = Urls.site("https://$from/"); return '.' in a && family(a) == family(Urls.site(url)) }

    private val latin = Charsets.ISO_8859_1; private val i = RegexOption.IGNORE_CASE
    private fun text(b: ByteArray, set: String?) = String(b, runCatching { Charset.forName(set!!) }.getOrDefault(Charsets.UTF_8))
    private fun unquote(t: String) = t.replace(Regex("=\\r?\\n"), "").replace(Regex("=([0-9A-F]{2})", i)) { it.groupValues[1].toInt(16).toChar().toString() }.toByteArray(latin)
    private fun base64(t: String) = runCatching { Base64.getMimeDecoder().decode(t.replace(Regex("[^A-Za-z0-9+/]"), "").let { it.take(it.length / 4 * 4 + if (it.length % 4 > 1) it.length % 4 else 0) }) }.getOrDefault(ByteArray(0))
    private fun words(s: String) = s.replace(Regex("\\?=\\s+=\\?"), "?==?").replace(Regex("=\\?([^?]+)\\?([bq])\\?([^?]*)\\?=", i)) { m -> val (c, k, t) = m.destructured; text(if (k.equals("b", true)) base64(t) else unquote(t.replace('_', ' ')), c) }
    private fun strip(h: String) = h.replace(Regex("<(style|script|head)[\\s\\S]*?</\\1>", i), " ").replace(Regex("<[^>]*>"), " ").replace(Regex("&#(\\d{1,5});")) { it.groupValues[1].toInt().toChar().toString() }.replace("&nbsp;", " ").replace("&amp;", "&")

    private class Part(raw: String) {
        private val cut = Regex("\\r?\\n\\r?\\n").find(raw)
        private val head = raw.take(cut?.range?.first ?: raw.length).replace(Regex("\\r?\\n[ \\t]+"), " ")
        val body = cut?.let { raw.substring(it.range.last + 1) } ?: ""
        fun get(name: String) = Regex("^$name:[ \\t]*(.*)$", setOf(RegexOption.IGNORE_CASE, RegexOption.MULTILINE)).find(head)?.groupValues?.get(1)?.trim() ?: ""
    }
    /** Lesbarer Text einer Mail (raw als Latin-1). */
    fun textOf(raw: String, depth: Int = 0): String {
        val m = Part(raw); val type = m.get("Content-Type").ifEmpty { "text/plain" }; val edge = Regex("boundary=\"?([^\";]+)\"?", i).find(type)?.groupValues?.get(1)
        if (type.startsWith("multipart/", true) && edge != null && depth < 6) {
            val parts = m.body.split("--$edge").drop(1).filter { !it.startsWith("--") }.map { it.removePrefix("\r").removePrefix("\n") }
            val texts = parts.map { p -> Part(p).get("Content-Type").ifEmpty { "text/plain" }.startsWith("text/plain", true) to textOf(p, depth + 1) }
            return (if (type.contains("alternative", true)) texts.firstOrNull { it.first && it.second.isNotBlank() }?.second else null) ?: texts.joinToString("\n") { it.second }
        }
        if (!type.startsWith("text/", true) || m.get("Content-Disposition").contains("attachment", true)) return ""
        val b = when (m.get("Content-Transfer-Encoding").lowercase()) { "base64" -> base64(m.body); "quoted-printable" -> unquote(m.body); else -> m.body.toByteArray(latin) }
        val t = text(b, Regex("charset=\"?([^\";\\s]+)", i).find(type)?.groupValues?.get(1)); return if (type.contains("html", true)) strip(t) else t
    }

    private val key = Regex("code|\\bpin\\b|\\btan\\b|\\botp\\b|kennwort|passcode|verifi|bestätig|sicherheits|einmal|anmeld|login|sign.?in", i)
    private val shape = Regex("(?<![\\w.,€+/#-])(?:G-)?(\\d{3}[ -]\\d{3}|\\d{4,8}|(?=[A-Z0-9]*\\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{5,8}|[A-Z0-9]{3,4}-[A-Z0-9]{3,4})(?![\\w€%/-]|[.,]\\d)")
    /** Der wahrscheinlichste Code in einem Text, sonst leer. Es muss ein passendes Wort in der Nähe stehen. */
    fun codeIn(text: String): String {
        val t = text.replace(Regex("https?://\\S+"), " ").replace(Regex("\\s+"), " ").take(20000); val keys = key.findAll(t).map { it.range.first }.toList()
        return shape.findAll(t).mapNotNull { m ->
            val c = m.groupValues[1].replace(Regex("[ -]"), ""); val at = m.range.first
            if (c.none(Char::isDigit) || Regex("(19|20)\\d\\d").matches(c)) return@mapNotNull null
            val near = keys.minOfOrNull { abs(it - at) + if (it > at) 20 else 0 } ?: return@mapNotNull null
            if (near > 160) null else c to near - (if (Regex("\\d{6}").matches(c)) 60 else 0)
        }.minByOrNull { it.second }?.first ?: ""
    }
    /** Neueste zuerst. code = null: Der neueste Code gehört nicht zu dieser Seite. */
    fun pick(letters: List<Letter>, url: String, now: Long = System.currentTimeMillis()): Found? {
        var other: String? = null
        for (l in letters) {
            if (now - l.at > 15 * 60_000) continue
            val h = Part(l.raw); val from = Regex("@([\\w.-]+)>?\\s*$").find(words(h.get("From")))?.groupValues?.get(1)?.lowercase() ?: continue
            val code = codeIn(words(h.get("Subject"))).ifEmpty { codeIn(textOf(l.raw)) }; if (code.isEmpty()) continue
            if (belongs(from, url)) return Found(code, from); if (other == null) other = from
        }
        return other?.let { Found(null, it) }
    }
}
