package de.klug.browse42

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.Base64
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/** Der Server hat Nein gesagt (im Unterschied zu einer abgebrochenen Verbindung). */
class ImapNo(message: String, val login: Boolean = false) : IOException(message)
class MailItem(val uid: Long, val raw: ByteArray)

/** Kleiner IMAP-Zugang, nur was der Abgleich braucht. Gegenstück zu desktop/src/main/imap.js. Blockiert, läuft in einem eigenen Thread. */
class Imap(private val host: String, private val port: Int, private val user: String, private val pass: String, private val factory: SSLSocketFactory? = null) {
    private class Line(val text: String, val data: ByteArray?)
    private lateinit var sock: SSLSocket; private lateinit var input: BufferedInputStream
    private var n = 0; private var caps = ""; private var folder = ""
    private val lock = Any(); private var idling = false; @Volatile private var poked = false
    /** Neue Nachricht gemeldet, aber noch nicht geholt. Die Meldung kann auch mitten in einem anderen Befehl kommen und kommt nur einmal. */
    @Volatile private var news = false

    fun connect() {
        val plain = Socket(); plain.connect(InetSocketAddress(host, port), 15000)
        sock = ((factory ?: SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(plain, host, port, true) as SSLSocket).apply { soTimeout = 20000 }
        sock.startHandshake()
        if (factory == null && !HttpsURLConnection.getDefaultHostnameVerifier().verify(host, sock.session)) { close(); throw IOException("Das Zertifikat gehört nicht zu $host") }
        input = BufferedInputStream(sock.inputStream, 32768); line()
    }
    fun close() { runCatching { sock.close() } }
    private fun rawLine(): String { val b = ByteArrayOutputStream(); while (true) { val c = input.read(); if (c < 0) throw IOException("Verbindung beendet"); if (c == 10) break; b.write(c); if (b.size() > 1_000_000) throw IOException("Antwort zu groß") }; return b.toString("UTF-8").trimEnd('\r') }
    private fun line(): Line {
        var text = rawLine(); var data: ByteArray? = null
        while (true) {
            val size = Regex("\\{(\\d+)\\}$").find(text)?.groupValues?.get(1)?.toInt() ?: break
            if (size > 40_000_000) throw IOException("Antwort zu groß")
            val b = ByteArray(size); var at = 0; while (at < size) { val r = input.read(b, at, size - at); if (r < 0) throw IOException("Verbindung beendet"); at += r }
            data = data ?: b; text = text.substringBeforeLast('{') + " " + rawLine()
        }
        if (text.startsWith("* BYE", true)) throw IOException("Der Server hat die Verbindung beendet")
        if (text.startsWith("* ") && text.endsWith(" EXISTS", true)) news = true
        return Line(text, data)
    }
    private fun send(text: String) { sock.outputStream.apply { write((text + "\r\n").toByteArray()); flush() } }
    private fun cmd(text: String, literal: ByteArray? = null, more: (() -> Unit)? = null): Pair<List<Line>, String> {
        val tag = "b${++n}"; send(if (literal != null) "$tag $text {${literal.size}}" else "$tag $text"); val out = mutableListOf<Line>()
        while (true) {
            val l = line()
            if (l.text.startsWith("+")) { if (literal != null) { sock.outputStream.write(literal); send("") } else more?.invoke() }
            else if (l.text.startsWith("$tag ")) { val s = l.text.substring(tag.length + 1); if (s.startsWith("OK", true)) return out to s; throw ImapNo(s) }
            else out += l
        }
    }
    private fun q(s: String) = "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
    private fun capability() { caps = cmd("CAPABILITY").first.joinToString(" ") { it.text }.uppercase() }

    fun login() {
        capability()
        try { if ("AUTH=PLAIN" in caps) cmd("AUTHENTICATE PLAIN") { send(Base64.getEncoder().encodeToString("\u0000$user\u0000$pass".toByteArray())) } else cmd("LOGIN ${q(user)} ${q(pass)}") } catch (e: ImapNo) { throw ImapNo("Benutzername oder Passwort stimmt nicht.", true) }
        capability()
    }
    /** Liefert die Gültigkeitsnummer des Ordners. */
    fun open(name: String): Long {
        val sep = Regex("^\\* LIST \\([^)]*\\) \"(.)\"", RegexOption.IGNORE_CASE).find(cmd("LIST \"\" \"\"").first.firstOrNull()?.text ?: "")?.groupValues?.get(1) ?: "."
        for (f in listOf(name, "INBOX$sep$name")) for (make in listOf(false, true)) try {
            if (make) cmd("CREATE ${q(f)}")
            val r = cmd("SELECT ${q(f)}"); folder = f
            return Regex("UIDVALIDITY (\\d+)", RegexOption.IGNORE_CASE).find(r.first.joinToString(" ") { it.text })?.groupValues?.get(1)?.toLong() ?: 0
        } catch (_: ImapNo) {}
        throw ImapNo("Der Ordner lässt sich im Postfach nicht anlegen.")
    }
    fun append(message: ByteArray) { cmd("APPEND ${q(folder)} (\\Seen)", message) }
    /** Legt einen Entwurf ab. false, wenn das Postfach keinen Ordner dafür hat. */
    fun draft(message: ByteArray): Boolean {
        val to = Mail.draftsFolder(cmd("LIST \"\" \"*\"").first.map { it.text to it.data }) ?: return false
        sock.soTimeout = 120_000; cmd("APPEND ${q(to)} (\\Draft \\Seen)", message); return true
    }
    /** Die jüngsten Mails im Posteingang, neueste zuerst. Nur lesend, nichts wird als gelesen markiert. */
    fun recent(count: Int = 8): List<MailCode.Letter> {
        val n = cmd("EXAMINE INBOX").first.firstNotNullOfOrNull { Regex("^\\* (\\d+) EXISTS", RegexOption.IGNORE_CASE).find(it.text)?.groupValues?.get(1)?.toInt() } ?: 0; if (n == 0) return emptyList()
        val format = java.text.SimpleDateFormat("d-MMM-yyyy HH:mm:ss Z", java.util.Locale.US)
        return cmd("FETCH ${maxOf(1, n - count + 1)}:$n (INTERNALDATE BODY.PEEK[]<0.150000>)").first.mapNotNull { l ->
            val at = Regex("INTERNALDATE \"([^\"]+)\"", RegexOption.IGNORE_CASE).find(l.text)?.let { runCatching { format.parse(it.groupValues[1].trim())!!.time }.getOrNull() } ?: return@mapNotNull null
            MailCode.Letter(at, String(l.data ?: return@mapNotNull null, Charsets.ISO_8859_1))
        }.reversed()
    }
    private fun uid(l: Line) = Regex("UID (\\d+)", RegexOption.IGNORE_CASE).find(l.text)?.groupValues?.get(1)?.toLong()
    private fun items(range: String, what: String) = cmd("UID FETCH $range (UID $what)").first.filter { Regex("^\\* \\d+ FETCH", RegexOption.IGNORE_CASE).containsMatchIn(it.text) }.mapNotNull { l -> uid(l)?.let { MailItem(it, l.data ?: ByteArray(0)) } }
    fun fetch(range: String): List<MailItem> { news = false; return items(range, "BODY.PEEK[]") }
    /** Nur die Kennzeile: (Nummer, Gerät, Art) */
    fun heads() = items("1:*", "BODY.PEEK[HEADER.FIELDS (X-BROWSE42)]").mapNotNull { m -> Regex("X-Browse42: ([\\w-]+) (\\w+)", RegexOption.IGNORE_CASE).find(String(m.raw))?.let { Triple(m.uid, it.groupValues[1], it.groupValues[2]) } }
    fun remove(uids: List<Long>) { if (uids.isEmpty()) return; val s = uids.joinToString(","); cmd("UID STORE $s +FLAGS.SILENT (\\Deleted)"); cmd(if ("UIDPLUS" in caps) "UID EXPUNGE $s" else "EXPUNGE") }

    /** Wartet, bis der Server etwas Neues meldet, [poke] ruft oder die Zeit um ist. */
    fun idle(ms: Int) {
        if (news) return
        if (!Regex("\\bIDLE\\b").containsMatchIn(caps)) { val end = System.currentTimeMillis() + minOf(ms, 60_000); while (!poked && System.currentTimeMillis() < end) Thread.sleep(200); poked = false; cmd("NOOP"); return }
        val tag = "b${++n}"; send("$tag IDLE"); sock.soTimeout = ms
        try {
            while (true) {
                val l = try { line() } catch (e: SocketTimeoutException) { if (!idling) throw e; sock.soTimeout = 20000; stopIdle(); continue }
                if (l.text.startsWith("+")) synchronized(lock) { idling = true; if (poked || news) stopIdle() }
                else if (l.text.startsWith("$tag ")) break
                else if (l.text.endsWith("EXISTS", true)) { sock.soTimeout = 20000; stopIdle() }
            }
        } finally { synchronized(lock) { idling = false; poked = false }; runCatching { sock.soTimeout = 20000 } }
    }
    private fun stopIdle() = synchronized(lock) { if (idling) { idling = false; send("DONE") } }
    /** Darf aus anderen Threads kommen, aber nicht aus dem der Oberfläche (schreibt ins Netz). */
    fun poke() { synchronized(lock) { poked = true; if (idling) runCatching { stopIdle() } } }
}
