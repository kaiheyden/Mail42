package de.klug.browse42

import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.SSLSocketFactory
import org.json.JSONArray
import org.json.JSONObject

data class RemoteTab(val url: String, val title: String)
data class Device(val id: String, val name: String, val os: String, val at: Long, val tabs: List<RemoteTab>)
class SetupError(message: String, val field: String, val needCode: Boolean = false) : Exception(message)

/** Verschlüsselte Nachrichten, gleiches Format wie auf Mac und Windows (desktop/src/main/sync.js). */
object Sealed {
    private const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    class Message(val dev: String, val kind: String, val data: JSONObject?)
    fun newCode() = pretty(SecureRandom().let { r -> String(CharArray(24) { ALPHABET[r.nextInt(32)] }) })
    fun clean(code: String) = code.uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }
    fun pretty(code: String) = clean(code).chunked(4).joinToString("-")
    fun key(code: String): ByteArray = MessageDigest.getInstance("SHA-256").digest("browse42-abgleich-v1|${clean(code)}".toByteArray())
    fun seal(key: ByteArray, dev: String, kind: String, data: JSONObject): ByteArray {
        val iv = ByteArray(12).also(SecureRandom()::nextBytes)
        val body = Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv)); updateAAD("$dev|$kind".toByteArray()); iv + doFinal(data.toString().toByteArray()) }
        val date = java.text.SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss Z", java.util.Locale.US).format(java.util.Date())
        return ("From: Browse42 <browse42@localhost>\r\nTo: Browse42 <browse42@localhost>\r\nSubject: Browse42 Abgleich (nicht loeschen)\r\nDate: $date\r\nMessage-ID: <${UUID.randomUUID()}@browse42>\r\nX-Browse42: $dev $kind\r\nMIME-Version: 1.0\r\nContent-Type: application/octet-stream\r\nContent-Transfer-Encoding: base64\r\n\r\n" + Base64.getMimeEncoder().encodeToString(body) + "\r\n").toByteArray()
    }
    fun unseal(key: ByteArray, raw: ByteArray): Message? {
        val text = String(raw, Charsets.ISO_8859_1); val m = Regex("^X-Browse42: ([\\w-]{8,40}) (\\w+)\\s*$", setOf(RegexOption.IGNORE_CASE, RegexOption.MULTILINE)).find(text) ?: return null; val i = text.indexOf("\r\n\r\n"); if (i < 0) return null
        val (dev, kind) = m.destructured
        return Message(dev, kind, runCatching { val b = Base64.getMimeDecoder().decode(text.substring(i + 4)); JSONObject(String(Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, b, 0, 12)); updateAAD("$dev|$kind".toByteArray()); doFinal(b, 12, b.size - 12) })) }.getOrNull())
    }
}

/** Abgleich zwischen Geräten über das eigene Postfach. Gegenstück zu desktop/src/main/sync.js. */
class Sync(private val store: Store, private val vault: Vault, private val hooks: Hooks, private val factory: SSLSocketFactory? = null) {
    interface Hooks { fun tabs(): List<RemoteTab>; fun opened(url: String, title: String, from: String); fun changed() }
    private companion object { const val FOLDER = "Browse42"; const val KEEP = 90 * 86_400_000L }
    @Volatile var state = "aus"; private set
    @Volatile var error = ""; private set
    private var run: Any? = null; @Volatile private var im: Imap? = null; @Volatile private var dirty = false; @Volatile private var rewrite = false
    private val timer = Executors.newSingleThreadScheduledExecutor { Thread(it, "abgleich-uhr").apply { isDaemon = true } }
    private var due: ScheduledFuture<*>? = null; private var dueAt = 0L; private val nap = Object()

    private fun conf() = store.kv("sync")?.let(::JSONObject)
    val on get() = store.kv("sync") != null
    val mail get() = conf()?.getString("user") ?: ""
    val id: String get() = store.kv("sync.id") ?: UUID.randomUUID().toString().also { store.setKv("sync.id", it) }
    var name: String get() = store.kv("sync.name") ?: android.os.Build.MODEL ?: "Android"
        set(v) { store.setKv("sync.name", v.trim().take(60).ifEmpty { null }); now() }
    private fun secret() = JSONObject(vault.decrypt(Base64.getDecoder().decode(conf()!!.getString("secret"))))
    /** Legt eine Seite als Entwurf ins Postfach. Liefert den Fehlertext oder null. */
    fun draft(title: String, url: String, pdf: ByteArray?): String? {
        val c = conf() ?: return "Dafür brauche ich dein Postfach."; var i: Imap? = null
        return try {
            i = Imap(c.getString("host"), c.getInt("port"), c.getString("user"), secret().getString("pass"), factory); i.connect(); i.login()
            if (i.draft(Mail.draft(c.getString("user"), title, url, pdf))) null else "In deinem Postfach finde ich keinen Ordner für Entwürfe."
        } catch (e: ImapNo) { if (e.login) e.message else "Das Postfach hat den Entwurf abgelehnt. Vielleicht ist die Seite zu groß." }
        catch (e: Exception) { "Das Postfach ist gerade nicht erreichbar." } finally { i?.close() }
    }
    /** Wartet bis zu einer Minute auf eine Mail mit Anmeldecode für diese Seite. Blockiert, wirft bei Netzfehlern. */
    fun mailCode(url: String, ms: Long = 60_000, alive: () -> Boolean): MailCode.Found? {
        val c = conf() ?: return null; val i = Imap(c.getString("host"), c.getInt("port"), c.getString("user"), secret().getString("pass"), factory); val end = System.currentTimeMillis() + ms; var other: MailCode.Found? = null
        try {
            i.connect(); i.login()
            while (alive()) { val r = MailCode.pick(i.recent(), url); if (r?.code != null) return r; other = r; if (System.currentTimeMillis() > end) break; Thread.sleep(2000) }
            return other
        } finally { i.close() }
    }
    fun code(): String = runCatching { secret().getString("code") }.getOrDefault("")
    fun devices(): List<Device> = JSONObject(store.kv("sync.devices") ?: "{}").let { o -> o.keys().asSequence().map { k -> val d = o.getJSONObject(k); val t = d.getJSONArray("tabs"); Device(k, d.getString("name"), d.getString("os"), d.getLong("at"), (0 until t.length()).map { i -> t.getJSONObject(i).let { RemoteTab(it.getString("url"), it.optString("title")) } }) }.filter { System.currentTimeMillis() - it.at < 60 * 86_400_000L }.sortedByDescending { it.at }.toList() }

    /** Blockiert. Ohne Code ist es das erste Gerät. Wirft [SetupError]. */
    fun setup(mail: String, pass: String, host: String?, port: Int, code: String?) {
        val user = mail.trim(); val server = host?.trim()?.ifEmpty { null } ?: server(user)
        if (code != null && Sealed.clean(code).length != 24) throw SetupError("Der Abgleich-Code hat 24 Zeichen.", "code")
        val im = Imap(server, port, user, pass, factory)
        try {
            im.connect(); im.login(); im.open(FOLDER)
            val old = im.fetch("1:*").mapNotNull { Sealed.unseal(Sealed.key(code ?: ""), it.raw) }
            if (code != null && old.isNotEmpty() && old.none { it.data != null }) throw SetupError("Der Code passt nicht zu den anderen Geräten.", "code")
            if (code != null && old.isEmpty()) throw SetupError("In diesem Postfach ist noch kein anderes Gerät eingerichtet.", "code")
            if (code == null && old.isNotEmpty()) throw SetupError("Hier gleicht schon ein anderes Gerät ab. Bitte gib dessen Code ein.", "code", true)
        } catch (e: ImapNo) { throw if (e.login) SetupError(if ("gmail" in server) "Anmeldung abgelehnt. Google verlangt hier ein App-Passwort." else e.message!!, "pass") else SetupError(e.message!!, "host") }
        catch (e: IOException) { throw SetupError("$server ist nicht erreichbar. Stimmt der Server?", "host") } finally { im.close() }
        val secret = JSONObject().put("pass", pass).put("code", if (code != null) Sealed.pretty(code) else Sealed.newCode())
        store.tx {
            store.setKv("sync", JSONObject().put("user", user).put("host", server).put("port", port).put("secret", Base64.getEncoder().encodeToString(vault.encrypt(secret.toString()))).toString())
            store.setKv("sync.seen", null); store.setKv("sync.devices", null); store.clearOut()
            store.visitsSince(System.currentTimeMillis() - KEEP, 3000).forEach { (u, a) -> queue(JSONObject().put("k", "v").put("u", u).put("a", a)) }
        }
        start()
    }
    private fun server(mail: String): String {
        val d = mail.substringAfter('@', "").lowercase()
        return when (d) { "gmail.com", "googlemail.com" -> "imap.gmail.com"; "gmx.de", "gmx.net" -> "imap.gmx.net"; "web.de" -> "imap.web.de"; "t-online.de" -> "secureimap.t-online.de"; "icloud.com", "me.com" -> "imap.mail.me.com"; "posteo.de" -> d; else ->
            // Eigene Domains liegen oft bei Strato oder Ionos und haben dort keinen eigenen Namen.
            listOf("imap.$d", "mail.$d").firstOrNull { h -> runCatching { java.net.Socket().use { it.connect(java.net.InetSocketAddress(h, 993), 4000) } }.isSuccess } ?: "imap.$d" }
    }
    /** Blockiert. */
    fun leave() {
        val c = conf(); val s = c?.let { runCatching { secret() }.getOrNull() }; stop(); state = "aus"
        store.tx { listOf("sync", "sync.seen", "sync.devices", "sync.cleared", "sync.state").forEach { store.setKv(it, null) }; store.clearOut() }; hooks.changed()
        if (c == null || s == null) return
        val im = Imap(c.getString("host"), c.getInt("port"), c.getString("user"), s.getString("pass"), factory)
        runCatching { im.connect(); im.login(); im.open(FOLDER); im.remove(im.heads().filter { it.second == id }.map { it.first }) }; im.close()
    }

    // ---------- Was hier passiert ----------
    private fun queue(e: JSONObject) = store.addOut(e.toString())
    fun visit(url: String, at: Long) { if (on && Urls.isWeb(url)) { queue(JSONObject().put("k", "v").put("u", url).put("a", at)); soon(15000) } }
    fun removed(url: String, at: Long) { if (on) { queue(JSONObject().put("k", "d").put("u", url).put("a", at)); rewrite = true; soon(300) } }
    fun cleared(since: Long) { if (on) { val a = System.currentTimeMillis(); store.dropOutVisits(); queue(JSONObject().put("k", "c").put("s", since).put("a", a)); remember(since, a); rewrite = true; soon(300) } }
    fun tabsChanged() { if (on) soon(3000) }
    fun send(to: String, url: String, title: String): Boolean { if (!on || !Urls.isWeb(url)) return false; queue(JSONObject().put("k", "s").put("to", to).put("u", url).put("t", title)); soon(0); return true }
    @Synchronized private fun soon(ms: Long) { val at = System.currentTimeMillis() + ms; if (due?.isDone == false && dueAt <= at) return; due?.cancel(false); dueAt = at; due = timer.schedule({ kick() }, ms, TimeUnit.MILLISECONDS) }
    private fun kick() { dirty = true; im?.poke() }
    fun now() { if (on) timer.execute { kick(); synchronized(nap) { nap.notifyAll() } } }

    // ---------- Verbindung ----------
    @Synchronized fun start() { if (!on || run != null) return; val me = Any(); run = me; dirty = true; Thread({ loop(me) }, "abgleich").apply { isDaemon = true }.start() }
    @Synchronized fun stop() { run = null; val i = im; im = null; timer.execute { i?.close(); synchronized(nap) { nap.notifyAll() } } }
    private fun set(s: String, e: String = "") { if (state == s && error == e) return; state = s; error = e; hooks.changed() }
    private fun loop(me: Any) {
        var wait = 5000L
        while (run === me) {
            var i: Imap? = null
            try {
                val c = conf() ?: return; val s = secret(); i = Imap(c.getString("host"), c.getInt("port"), c.getString("user"), s.getString("pass"), factory); val key = Sealed.key(s.getString("code"))
                if (state != "da") set("verbindet"); i.connect(); i.login(); val validity = i.open(FOLDER)
                if (run !== me) { i.close(); return }
                im = i; if (JSONObject(store.kv("sync.seen") ?: "{}").optLong("validity") != validity) seen(validity, 0)
                while (run === me) { receive(i, key); if (dirty) { dirty = false; push(i, key) }; set("da"); wait = 5000; if (!dirty) i.idle(9 * 60_000) }
            } catch (e: Exception) {
                if (run !== me) return
                dirty = true; val login = (e as? ImapNo)?.login == true
                set(if (login) "passwort" else "weg", if (login) e.message!! else "Keine Verbindung zum Postfach. Neuer Versuch läuft."); if (login) wait = 3_600_000
            } finally { if (im === i) im = null; i?.close() }
            synchronized(nap) { if (run === me) nap.wait(wait) }; wait = minOf(wait * 2, 300_000)
        }
    }
    private fun seen(validity: Long, uid: Long) = store.setKv("sync.seen", JSONObject().put("validity", validity).put("uid", uid).toString())
    private fun receive(im: Imap, key: ByteArray) {
        val s = JSONObject(store.kv("sync.seen")!!); val last = s.getLong("uid"); val list = im.fetch("${last + 1}:*").filter { it.uid > last }.sortedBy { it.uid }; if (list.isEmpty()) return
        val drop = mutableListOf<Long>(); val open = mutableListOf<Triple<String, String, String>>(); val devices = JSONObject(store.kv("sync.devices") ?: "{}"); var changed = false; val me = id
        store.tx {
            for (item in list) {
                val m = Sealed.unseal(key, item.raw) ?: continue; val d = m.data ?: continue; if (m.dev == me) continue
                changed = true
                runCatching { when (m.kind) {
                    "state" -> if ((devices.optJSONObject(m.dev)?.getLong("at") ?: 0) <= d.getLong("at")) {
                        val t = d.getJSONArray("tabs"); val clean = JSONArray(); for (x in 0 until minOf(t.length(), 300)) t.getJSONObject(x).let { if (Urls.isWeb(it.getString("url"))) clean.put(JSONObject().put("url", it.getString("url")).put("title", it.optString("title").take(300))) }
                        devices.put(m.dev, JSONObject().put("name", d.getString("name").take(60)).put("os", d.optString("os").take(20)).put("at", d.getLong("at")).put("tabs", clean))
                    }
                    "log" -> d.getJSONArray("events").let { e -> for (x in 0 until e.length()) apply(e.getJSONObject(x)) }
                    "send" -> if (d.getString("to") == me) { drop += item.uid; val u = d.getString("url"); if (Urls.isWeb(u)) open += Triple(u, d.optString("title"), devices.optJSONObject(m.dev)?.getString("name") ?: "einem anderen Gerät") }
                } }
            }
            store.setKv("sync.devices", devices.toString()); seen(s.getLong("validity"), list.last().uid)
        }
        open.forEach { hooks.opened(it.first, it.second, it.third) }; if (changed) hooks.changed(); im.remove(drop)
    }
    private fun clears() = JSONArray(store.kv("sync.cleared") ?: "[]").let { a -> (0 until a.length()).map { a.getJSONArray(it).let { r -> r.getLong(0)..r.getLong(1) } } }
    private fun remember(s: Long, a: Long) = store.setKv("sync.cleared", JSONArray((clears() + listOf(s..a)).takeLast(30).map { JSONArray(listOf(it.first, it.last)) }).toString())
    private fun apply(e: JSONObject) {
        val now = System.currentTimeMillis()
        when (e.getString("k")) {
            "v" -> { val u = e.getString("u"); val a = e.getLong("a"); if (Urls.isWeb(u) && a > now - KEEP && a < now + 86_400_000 && clears().none { a in it } && !store.hasVisit(u, a)) store.putVisit(u, e.optString("t").take(500), false, a) }
            "d" -> { store.dropVisit(e.getString("u"), e.getLong("a")); rewrite = true }
            "c" -> { store.dropRange(e.getLong("s"), e.getLong("a")); remember(e.getLong("s"), e.getLong("a")); rewrite = true }
        }
    }
    private fun push(im: Imap, key: ByteArray) {
        val rows = store.out(4000); val events = rows.map { JSONObject(it.second) }; val me = id
        events.filter { it.getString("k") == "s" }.forEach { im.append(Sealed.seal(key, me, "send", JSONObject().put("to", it.getString("to")).put("url", it.getString("u")).put("title", it.optString("t")))) }
        val log = events.filter { it.getString("k") != "s" }.map { if (it.getString("k") == "v") it.put("t", store.title(it.getString("u"))) else it }
        if (log.isNotEmpty()) im.append(Sealed.seal(key, me, "log", JSONObject().put("events", JSONArray(log))))
        if (rows.isNotEmpty()) store.clearOut(rows.last().first)
        if (rows.size == 4000) dirty = true
        val now = System.currentTimeMillis(); val tabs = JSONArray(hooks.tabs().filter { Urls.isWeb(it.url) }.take(300).map { JSONObject().put("url", it.url).put("title", it.title) }); val mark = name + tabs; val last = JSONObject(store.kv("sync.state") ?: "{}")
        if (last.optString("mark") != mark || now - last.optLong("at") > 86_400_000) { im.append(Sealed.seal(key, me, "state", JSONObject().put("name", name).put("os", "android").put("at", now).put("tabs", tabs))); store.setKv("sync.state", JSONObject().put("mark", mark).put("at", now).toString()) }
        tidy(im, key)
    }
    /** Eigene alte Nachrichten wegräumen: nur der neueste Stand bleibt, viele kleine Logs werden zu einem. */
    private fun tidy(im: Imap, key: ByteArray) {
        val mine = im.heads().filter { it.second == id }.sortedBy { it.first }; val old = mine.filter { it.third == "state" }.dropLast(1).map { it.first }.toMutableList(); val logs = mine.filter { it.third == "log" }.map { it.first }
        if (logs.size > 25 || rewrite && logs.isNotEmpty()) {
            val all = im.fetch(logs.joinToString(",")).sortedBy { it.uid }.flatMap { m -> Sealed.unseal(key, m.raw)?.data?.getJSONArray("events")?.let { a -> (0 until a.length()).map(a::getJSONObject) } ?: emptyList() }
            val gone = all.filter { it.getString("k") == "d" }.map { "${it.getLong("a")}${it.getString("u")}" }.toSet(); val ranges = clears() + all.filter { it.getString("k") == "c" }.map { it.getLong("s")..it.getLong("a") }; val min = System.currentTimeMillis() - KEEP
            val keep = all.filter { e -> val a = e.getLong("a"); a > min && (e.getString("k") != "v" || "$a${e.getString("u")}" !in gone && ranges.none { a in it } && store.hasVisit(e.getString("u"), a)) }
            if (keep.isNotEmpty()) im.append(Sealed.seal(key, id, "log", JSONObject().put("events", JSONArray(keep)))); old += logs; rewrite = false
        }
        im.remove(old)
    }
}
