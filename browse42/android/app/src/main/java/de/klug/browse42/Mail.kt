package de.klug.browse42

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.print.PdfFile
import android.print.PrintAttributes
import java.io.File
import java.net.URLEncoder
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Base64
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Seite oder PDF per Mail: legt einen fertigen Entwurf ins eigene Postfach, dort steht er in Mail42 bereit. Verschickt nie etwas. Gegenstück zu desktop/src/main/mail.js. */
object Mail {
    private fun wrap(b: ByteArray) = Base64.getMimeEncoder(76, "\r\n".toByteArray()).encodeToString(b) + "\r\n"
    /** Kopfzeile mit Umlauten: in Stücke geteilt, die kein Zeichen zerschneiden. */
    fun word(text: String): String {
        val t = text.replace(Regex("[\\r\\n\\t]+"), " ").trim(); if (t.length < 70 && t.all { it in ' '..'~' } && "=?" !in t) return t
        val out = mutableListOf(""); var i = 0
        while (i < t.length) { val n = Character.charCount(t.codePointAt(i)); val c = t.substring(i, i + n); i += n; if ((out.last() + c).toByteArray().size > 42) out += ""; out[out.lastIndex] = out.last() + c }
        return out.joinToString("\r\n ") { "=?UTF-8?B?${Base64.getEncoder().encodeToString(it.toByteArray())}?=" }
    }
    fun draft(from: String, title: String, url: String, pdf: ByteArray?): ByteArray {
        val name = title.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim().take(80).ifEmpty { "Seite" }; val mark = "b42-" + UUID.randomUUID()
        val text = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" + wrap("\r\n\r\n$title\r\n$url\r\n".toByteArray())
        val head = (if (Regex("[^\\s<>@\"]+@[^\\s<>@\"]+").matches(from)) "From: $from\r\n" else "") + "Subject: ${word(title.ifBlank { url })}\r\nDate: ${DateTimeFormatter.RFC_1123_DATE_TIME.format(ZonedDateTime.now(ZoneOffset.UTC)).replace("GMT", "+0000")}\r\nMessage-ID: <${UUID.randomUUID()}@browse42>\r\nX-Unsent: 1\r\nMIME-Version: 1.0\r\n"
        if (pdf == null) return (head + text).toByteArray()
        val file = "Content-Type: application/pdf\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment; filename*=UTF-8''${URLEncoder.encode("$name.pdf", "UTF-8").replace("+", "%20").replace("*", "%2A")}\r\n\r\n" + wrap(pdf)
        return (head + "Content-Type: multipart/mixed; boundary=\"$mark\"\r\n\r\n--$mark\r\n$text--$mark\r\n$file--$mark--\r\n").toByteArray()
    }
    /** Ordner für Entwürfe: am Kennzeichen erkannt, sonst am Namen. */
    fun draftsFolder(lines: List<Pair<String, ByteArray?>>): String? {
        val all = lines.mapNotNull { (t, lit) ->
            val m = Regex("^\\* LIST \\(([^)]*)\\) (?:\"(\\\\?.)\"|NIL) ?(.*)$", RegexOption.IGNORE_CASE).find(t) ?: return@mapNotNull null
            val raw = m.groupValues[3].trim(); val name = lit?.let { String(it) } ?: if (raw.startsWith("\"")) raw.drop(1).dropLast(1).replace(Regex("\\\\(.)"), "$1") else raw
            Triple(m.groupValues[1], name, name.substringAfterLast(m.groupValues[2].takeLast(1).ifEmpty { "/" }))
        }.filter { !it.first.contains("\\Noselect", true) }
        return (all.find { Regex("\\\\Drafts\\b", RegexOption.IGNORE_CASE).containsMatchIn(it.first) } ?: all.find { Regex("(drafts?|entw(ü|&APw-)rfe)", RegexOption.IGNORE_CASE).matches(it.third) })?.second
    }

    // ---------- Oberfläche ----------
    /** Link an Mail42, und wenn das nicht installiert ist, an die Mail-App des Handys. */
    fun link(b: Browser, url: String, title: String) {
        val i = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:?subject=${Uri.encode(title)}&body=${Uri.encode("$title\n$url")}")).putExtra(Intent.EXTRA_SUBJECT, title).putExtra(Intent.EXTRA_TEXT, "$title\n$url").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { b.app.startActivity(Intent(i).setPackage("de.klug.mail42")) } catch (_: ActivityNotFoundException) { runCatching { b.app.startActivity(i) }.onFailure { b.say("Auf diesem Handy ist keine Mail-App eingerichtet.") } }
    }
    suspend fun pdf(b: Browser, tab: Tab): ByteArray? {
        val w = tab.web ?: return null; val file = File(b.app.cacheDir, "seite-${UUID.randomUUID()}.pdf")
        val a = PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).setResolution(PrintAttributes.Resolution("pdf", "pdf", 300, 300)).setMinMargins(PrintAttributes.Margins(400, 400, 400, 400)).build()
        return try {
            val ok = withTimeoutOrNull(60_000) { suspendCancellableCoroutine { c -> PdfFile.write(w.createPrintDocumentAdapter("Seite"), a, file) { if (c.isActive) c.resumeWith(Result.success(it)) } } }
            if (ok == true) withContext(Dispatchers.IO) { file.readBytes() }.takeIf { it.isNotEmpty() } else null
        } finally { file.delete() }
    }
    fun put(b: Browser, tab: Tab) {
        val title = tab.name; val url = tab.url; b.say("PDF wird erstellt …")
        b.scope.launch {
            val data = runCatching { pdf(b, tab) }.getOrNull() ?: return@launch b.say("Das PDF ließ sich nicht erstellen.")
            val error = withContext(Dispatchers.IO) { b.sync.draft(title, url, data) }
            b.say(error ?: "Liegt in Mail42 bei den Entwürfen")
        }
    }
}
