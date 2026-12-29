package de.klug.browse42

import android.annotation.SuppressLint
import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.os.Bundle
import android.view.View
import android.webkit.HttpAuthHandler
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.webkit.JavaScriptReplyProxy
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

class App : Application() {
    override fun onCreate() { super.onCreate(); browser = Browser(this) }
    companion object { lateinit var browser: Browser }
}

/** Arbeitsbereiche: getrennte Tabs und getrennte Anmeldungen. Inkognito steht daneben und merkt sich nichts. */
object Raum {
    const val PRIVAT = "privat"; const val KLUG = "klug"; const val INKOGNITO = "inkognito"
    /** Erster Vorschlag für ein Mailkonto, bis man etwas anderes einstellt. */
    fun guess(account: String) = if ("klug" in account.substringAfter('@', "")) KLUG else PRIVAT
    fun name(id: String) = when (id) { KLUG -> "Klug"; INKOGNITO -> "Inkognito"; else -> "Privat" }
}

class Tab(val isPrivate: Boolean, val opener: Tab? = null, val space: String = Raum.PRIVAT) {
    val id = ++count
    /** Tabs mit gleicher Gruppe stehen zusammen. */
    val group get() = if (isPrivate) Raum.INKOGNITO else space
    /** Leer = Startseite. */
    var url by mutableStateOf("")
    var title by mutableStateOf("")
    var icon by mutableStateOf<Bitmap?>(null)
    var progress by mutableIntStateOf(100)
    var forward by mutableStateOf(false)
    var blocked by mutableIntStateOf(0)
    /** Was mit dem Cookie-Banner dieser Seite passiert ist, leer = nichts. */
    var banner by mutableStateOf("")
    var error by mutableStateOf<Pair<Int, String>?>(null)
    var crashed by mutableStateOf(false)
    var desktop by mutableStateOf(false)
    var thumb by mutableStateOf<Bitmap?>(null)
    var web by mutableStateOf<WebView?>(null)
    var state: Bundle? = null
    /** Neues Fenster: Die erste Anfrage wurde schon mit richtiger Kennung wiederholt. */
    @Volatile var renamed = false
    var guessed: String? = null
    /** Von einer anderen App geöffnet: Zurück führt dorthin. */
    var external = false
    var pull by mutableFloatStateOf(0f)
    var typed = false
    var lastUsed = 0L
    /** Adresse der Seite für den Werbeblocker, der in anderen Threads läuft. */
    @Volatile var pageUrl = ""
    @Volatile var shield = true
    /** Lesemodus: möglich, offen. */
    var readable by mutableStateOf(false)
    var reading by mutableStateOf(false)
    /** Die Zählung für die neue Seite läuft schon, bevor die Seite sich meldet. */
    var counting = false
    /** Rückweg zur geladenen Seite, für Dateien, die sie selbst erzeugt. */
    var reply: JavaScriptReplyProxy? = null
    val loading get() = progress < 100
    val name get() = title.ifBlank { if (url.isEmpty()) "Neuer Tab" else Urls.pretty(url) }
    companion object { private var count = 0 }
}

/** Rückfragen an den Nutzer. Es ist immer nur eine offen, weitere warten. */
sealed class Ask {
    class Permission(val host: String, val label: String, val answer: (Boolean?) -> Unit) : Ask()
    class Certificate(val host: String, val handler: SslErrorHandler, val key: String) : Ask()
    class Login(val host: String, val handler: HttpAuthHandler) : Ask()
    class External(val host: String, val app: String, val open: () -> Unit) : Ask()
    class SavePassword(val origin: String, val username: String, val password: String, val update: Boolean) : Ask()
    class Bookmark(val mark: de.klug.browse42.Bookmark, val added: Boolean) : Ask()
    class Send(val url: String, val title: String) : Ask()
    class Mailing(val tab: Tab, val title: String) : Ask()
    class Link(val url: String?, val image: String?) : Ask()
    fun cancel() { when (this) { is Permission -> answer(null); is Certificate -> handler.cancel(); is Login -> handler.cancel(); else -> {} } }
}

enum class Screen { WEB, TABS, DEVICES, HISTORY, BOOKMARKS, DOWNLOADS, PASSWORDS, SETTINGS, THOUGHT }
enum class Kind { SEARCH, URL, TAB, BOOKMARK, HISTORY }
data class Suggestion(val kind: Kind, val text: String, val sub: String, val url: String, val tab: Tab? = null, val typed: Boolean = false)
class Toast(val text: String, val label: String?, val action: (() -> Unit)?)
/** Vorschläge für ein Anmeldefeld, über der Tastatur. */
class Offer(val tab: Tab, val url: String, val entries: List<Entry>, val fresh: String?, val reply: JavaScriptReplyProxy, val code: Boolean = false)

class Settings(context: Context) {
    private val p = context.getSharedPreferences("einstellungen", Context.MODE_PRIVATE)
    private fun flag(key: String, default: Boolean) = Pref(p.getBoolean(key, default)) { p.edit { putBoolean(key, it) } }
    class Pref<T>(start: T, private val save: (T) -> Unit) { private var s by mutableStateOf(start); var value: T get() = s; set(v) { s = v; save(v) } }
    val adblock = flag("adblock", true)
    val cookieBanner = flag("cookieBanner", true)
    val readSize = Pref(p.getInt("readSize", 19)) { p.edit { putInt("readSize", it) } }
    val readSerif = flag("readSerif", false)
    val readTheme = Pref(p.getString("readTheme", "")!!) { p.edit { putString("readTheme", it) } }
    val readRate = Pref(p.getFloat("readRate", 1f)) { p.edit { putFloat("readRate", it) } }
    val suggest = flag("suggest", true)
    val savePasswords = flag("savePasswords", true)
    val lockFill = flag("lockFill", true)
    val restore = flag("restore", true)
    val panic = flag("panic", true)
    val space = Pref(p.getString("space", Raum.PRIVAT)!!) { p.edit { putString("space", it) } }
    val engine = Pref(Engine.entries.getOrElse(p.getInt("engine", 0)) { Engine.GOOGLE }) { p.edit { putInt("engine", it.ordinal) } }
    /** 0 = wie System, 1 = hell, 2 = dunkel */
    val theme = Pref(p.getInt("theme", 0)) { p.edit { putInt("theme", it) } }
    val textZoom = Pref(p.getInt("textZoom", 100)) { p.edit { putInt("textZoom", it) } }
    val adblockOff = Pref(p.getStringSet("adblockOff", emptySet())!!.toSet()) { p.edit { putStringSet("adblockOff", it) } }
    /** Mailkonto aus Mail42 → Bereich, in dem seine Links öffnen. */
    val mailSpaces = Pref(p.getStringSet("mailSpaces", emptySet())!!.associate { it.substringBeforeLast('|') to it.substringAfterLast('|') }) { m -> p.edit { putStringSet("mailSpaces", m.map { "${it.key}|${it.value}" }.toSet()) } }
    val neverSave = Pref(p.getStringSet("neverSave", emptySet())!!.toSet()) { p.edit { putStringSet("neverSave", it) } }
}

/** Der Zustand des ganzen Browsers. Lebt so lange wie die App; die Oberfläche zeigt ihn nur an. */
class Browser(val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val store = Store(app)
    val settings = Settings(app)
    val passwords = Passwords(store)
    val sync = Sync(store, KeystoreVault(), object : Sync.Hooks {
        override fun tabs() = shared
        override fun opened(url: String, title: String, from: String) { scope.launch { val t = newTab(url, false, background = active?.url?.isNotEmpty() == true); say("Von $from: ${title.ifBlank { Urls.pretty(url) }}", if (active === t) null else "Ansehen") { select(t) } } }
        override fun changed() { scope.launch { version++ } }
    }, if (BuildConfig.DEBUG) TestTrust.factory() else null)
    /** Offene Tabs für die anderen Geräte, ohne private. Wird im Hauptthread gesetzt und vom Abgleich gelesen. */
    @Volatile private var shared: List<RemoteTab> = emptyList()
    val http = OkHttpClient.Builder().callTimeout(20, TimeUnit.SECONDS).build()
    val talk = Talk(this, Thought(store, KeystoreVault(), http))
    @Volatile var filter: AdFilter? = null
    val lesen = Lesen(this)
    private val kekse by lazy { Kekse.load(app.assets) }
    val filterReady = Job()

    val tabs = mutableStateListOf<Tab>()
    var active by mutableStateOf<Tab?>(null)
    var screen by mutableStateOf(Screen.WEB)
    var editing by mutableStateOf(false)
    var menu by mutableStateOf(false)
    var finding by mutableStateOf(false)
    var found by mutableStateOf(0 to 0)
    var offer by mutableStateOf<Offer?>(null)
    val asks = mutableStateListOf<Ask>()
    var toast by mutableStateOf<Toast?>(null)
    var site by mutableStateOf(false)
    var fullscreen by mutableStateOf<Pair<View, WebChromeClient.CustomViewCallback>?>(null)
    /** Zählt hoch, wenn sich Gespeichertes ändert, damit Listen neu laden. */
    var version by mutableIntStateOf(0)
    var update by mutableStateOf<String?>(null)
    val certificates = HashSet<String>()
    private val privatePermissions = HashMap<String, Boolean>()
    private var closed: SavedTab? = null

    init { store.sync = sync; scope.launch { loadFilter() } }

    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val pause = Runnable { sync.stop() }
    fun awake() { main.removeCallbacks(pause); sync.start(); sync.now() }
    /** Die App ist nicht mehr zu sehen: noch kurz Zeit, den letzten Stand zu schicken. Danach ruht die Verbindung und braucht keinen Strom. */
    fun rest() { sync.now(); main.removeCallbacks(pause); main.postDelayed(pause, 8000) }

    // ---------- Filter ----------
    private suspend fun loadFilter() = withContext(Dispatchers.IO) {
        // Im Paket heißt die Liste .bin, weil Android Dateien mit .gz beim Bauen heimlich auspackt.
        val own = File(app.filesDir, "filter.txt.gz")
        filter = runCatching { AdFilter.load(GZIPInputStream(own.inputStream()).bufferedReader()).also { check(it.size > 20000) } }
            .getOrElse { runCatching { AdFilter.load(GZIPInputStream(app.assets.open("filter.bin")).bufferedReader()) }.getOrNull() }
        filterReady.complete()
        val age = System.currentTimeMillis() - maxOf(own.lastModified(), app.packageManager.getPackageInfo(app.packageName, 0).lastUpdateTime)
        if (age > 7 * 864e5) runCatching {
            val tmp = File(app.filesDir, "filter.neu")
            java.util.zip.GZIPOutputStream(tmp.outputStream()).bufferedWriter().use { out ->
                for (u in listOf("https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt", "https://easylist.to/easylistgermany/easylistgermany.txt"))
                    http.newCall(Request.Builder().url(u).build()).execute().use { r -> check(r.isSuccessful); r.body!!.charStream().buffered().forEachLine { if (!it.startsWith("!") && !it.startsWith("##")) out.appendLine(it) } }
            }
            val fresh = AdFilter.load(GZIPInputStream(tmp.inputStream()).bufferedReader())
            if (fresh.size > 20000) { tmp.renameTo(own); filter = fresh }
        }
    }
    fun shieldOn(url: String) = settings.adblock.value && Urls.site(url) !in settings.adblockOff.value
    fun setShield(tab: Tab, on: Boolean) {
        val site = Urls.site(tab.url)
        settings.adblockOff.value = if (on) settings.adblockOff.value - site else settings.adblockOff.value + site
        if (on) settings.adblock.value = true
        reload(tab)
    }

    // ---------- Tabs ----------
    fun restore() {
        if (tabs.isNotEmpty()) return
        if (settings.restore.value) store.tabs().forEach { s -> val t = Tab(false, space = s.space).apply { url = s.url; title = s.title }; tabs.add(t); loadIcon(t); if (s.active) active = t }
        if (tabs.isEmpty()) newTab() else if (active == null) active = tabs.last()
        active?.let { settings.space.value = it.space }
    }
    fun newTab(url: String = "", isPrivate: Boolean = active?.isPrivate == true, background: Boolean = false, opener: Tab? = null, space: String = opener?.space ?: settings.space.value): Tab {
        val t = Tab(isPrivate, opener, space)
        val at = opener?.let { o -> tabs.indexOf(o) + 1 + tabs.drop(tabs.indexOf(o) + 1).takeWhile { it.opener === o }.size } ?: tabs.size
        tabs.add(at.coerceIn(0, tabs.size), t)
        if (url.isNotEmpty()) { t.url = url; t.title = "" }
        if (!background) select(t) else { if (url.isNotEmpty()) Web.wake(this, t); save() }
        return t
    }
    /** Link aus Mail42: öffnet im Bereich, der zum Mailkonto gehört. Beim ersten Mal lässt sich das mit einem Tipp ändern. */
    fun openMail(url: String, account: String) {
        val known = settings.mailSpaces.value; val space = (known[account] ?: Raum.guess(account)).takeIf { Web.privateSupported } ?: Raum.PRIVAT
        fun open(space: String) { if (active?.let { it.url.isEmpty() && it.group == space } == true) load(url) else newTab(url, false, space = space); active?.external = true }
        open(space)
        if (account in known || known.size >= 20 || !Web.privateSupported) return
        settings.mailSpaces.value += account to space; val other = if (space == Raum.KLUG) Raum.PRIVAT else Raum.KLUG; val t = active
        say("Aus Mail42 in „${Raum.name(space)}“ geöffnet", "Lieber ${Raum.name(other)}") { settings.mailSpaces.value += account to other; open(other); t?.takeIf { it in tabs }?.let(::close) }
    }
    fun select(t: Tab) {
        active?.takeIf { it !== t }?.let(lesen::pause); t.lastUsed = System.nanoTime(); active = t; if (!t.isPrivate) settings.space.value = t.space; screen = Screen.WEB; finding = false; offer = null
        if (t.url.isNotEmpty() && t.web == null && !t.crashed) Web.wake(this, t)
        trim(6); save()
    }
    fun close(t: Tab) {
        val i = tabs.indexOf(t); if (i < 0) return
        if (!t.isPrivate && t.url.isNotEmpty()) closed = SavedTab(t.url, t.title, false, t.space)
        tabs.removeAt(i); drop(t); if (offer?.tab === t) offer = null
        if (t.isPrivate && tabs.none { it.isPrivate }) { Web.endPrivate(); privatePermissions.clear() }
        if (active === t) {
            val same = tabs.filter { it.group == t.group }
            val next = t.opener?.takeIf { it in tabs } ?: same.getOrNull(same.indexOfLast { tabs.indexOf(it) < i }.coerceAtLeast(0)) ?: tabs.lastOrNull { it.group == settings.space.value }
            val stay = screen == Screen.TABS
            if (next != null) { active = next; if (!stay) select(next) } else { active = null; newTab(isPrivate = false); if (stay) screen = Screen.TABS }
        }
        save()
    }
    fun canReopen() = closed != null
    fun reopen() { closed?.let { closed = null; newTab(it.url, false, space = it.space) } }
    /** In den anderen Arbeitsbereich, dorthin, wo man zuletzt war. */
    fun enter(space: String) { shoot(); tabs.filter { it.group == space }.maxByOrNull { it.lastUsed }?.let(::select) ?: newTab(isPrivate = false, space = space) }
    fun closePrivate() = tabs.filter { it.isPrivate }.forEach(::close)
    private fun drop(t: Tab) { lesen.gone(t); t.web?.let { w -> (w.parent as? android.view.ViewGroup)?.removeView(w); w.stopLoading(); w.destroy() }; t.web = null; t.state = null }
    /** Nur die zuletzt genutzten Tabs bleiben geladen, die anderen kommen beim Antippen mit ihrem Stand zurück. */
    fun trim(keep: Int) {
        tabs.filter { it.web != null && it !== active }.sortedByDescending { it.lastUsed }.drop((keep - 1).coerceAtLeast(0)).forEach { t ->
            val s = Bundle(); if (t.web!!.saveState(s) != null) { drop(t); t.state = s } else drop(t)
        }
    }
    /** Die Activity geht: alle Seiten mit ihrem Stand schlafen legen. */
    fun sleepAll() { tabs.forEach { t -> t.web?.let { w -> val s = Bundle(); val ok = w.saveState(s) != null; drop(t); if (ok) t.state = s } } }
    fun save() {
        val list = tabs.filter { !it.isPrivate && it.url.isNotEmpty() }.map { SavedTab(it.url, it.title, it === active, it.space) }
        shared = list.map { RemoteTab(it.url, it.title) }
        scope.launch(Dispatchers.IO) { runCatching { store.saveTabs(list); sync.tabsChanged() } }
    }
    fun neighbour(step: Int) { val same = tabs.filter { it.group == active?.group }; val i = same.indexOf(active) + step; same.getOrNull(i)?.let { shoot(); select(it) } }

    @SuppressLint("UseKtx")
    fun shoot() {
        val t = active ?: return; val w = t.web ?: return
        if (w.width <= 0 || w.height <= 0) return
        runCatching {
            val scale = 420f / w.width; val b = Bitmap.createBitmap(420, (w.height * scale).toInt().coerceIn(1, 900), Bitmap.Config.RGB_565)
            android.graphics.Canvas(b).apply { drawColor(android.graphics.Color.WHITE); scale(scale, scale); translate(-w.scrollX.toFloat(), -w.scrollY.toFloat()); w.draw(this) }
            t.thumb = b
        }
    }

    // ---------- Navigation ----------
    fun go(input: String) { Urls.resolve(input, settings.engine.value)?.let { load(it.url, typed = !it.search, guessed = it.guessed) } }
    fun load(url: String, typed: Boolean = false, guessed: Boolean = false, tab: Tab = active ?: newTab()) {
        editing = false; screen = Screen.WEB
        tab.url = url; tab.typed = typed; tab.guessed = if (guessed) url else null; tab.error = null; tab.crashed = false; tab.state = null; tab.progress = 5
        if (tab.web == null) Web.wake(this, tab) else tab.web!!.loadUrl(url)
    }
    fun reload(t: Tab) { t.error = null; if (t.crashed || t.web == null) { t.crashed = false; Web.wake(this, t) } else if (t.web!!.url == null) t.web!!.loadUrl(t.url) else t.web!!.reload() }
    /** Zurück. false: Hier geht es nicht weiter zurück, die App tritt in den Hintergrund. */
    fun back(): Boolean {
        val t = active ?: return false
        if (fullscreen != null) { fullscreen!!.second.onCustomViewHidden(); return true }
        if (finding) { stopFind(); return true }
        if (t.reading) { lesen.toggle(t); return true }
        val w = t.web
        if (w != null && w.canGoBack()) { t.error = null; w.goBack(); return true }
        if (t.external) { close(t); return false }
        if (t.opener != null && t.opener in tabs) { close(t); return true }
        if (t.url.isNotEmpty()) { drop(t); t.url = ""; t.title = ""; t.icon = null; t.error = null; t.crashed = false; t.progress = 100; t.forward = false; save(); return true }
        return false
    }
    fun find(text: String) { active?.web?.let { if (text.isEmpty()) { it.clearMatches(); found = 0 to 0 } else it.findAllAsync(text) } }
    fun stopFind() { finding = false; found = 0 to 0; active?.web?.clearMatches() }

    // ---------- Seiten ----------
    fun loadIcon(t: Tab) { val h = Urls.host(t.url); scope.launch { val b = withContext(Dispatchers.IO) { iconFor(h) }; if (Urls.host(t.url) == h) t.icon = b } }
    fun iconFor(host: String): Bitmap? = store.icon(host)?.let { android.graphics.BitmapFactory.decodeByteArray(it, 0, it.size) }
    fun tiles(): List<Tile> = store.tiles()
    fun saveTiles(list: List<Tile>) { store.saveTiles(list); version++ }
    fun toggleBookmark() {
        val t = active ?: return; val have = store.bookmark(t.url)
        if (have == null) { store.addBookmark(t.url, t.name); version++ }
        store.bookmark(t.url)?.let { ask(Ask.Bookmark(it, have == null)) }
    }
    fun ask(a: Ask) { asks.add(a) }
    fun done(a: Ask) { asks.remove(a) }
    fun say(text: String, label: String? = null, action: (() -> Unit)? = null) {
        val t = Toast(text, label, action); toast = t; scope.launch { delay(if (action == null) 2600 else 6000); if (toast === t) toast = null }
    }

    fun permission(tab: Tab, origin: String, kinds: List<String>, label: String, answer: (Boolean) -> Unit) {
        val known = kinds.map { if (tab.isPrivate) privatePermissions[origin + it] else store.permission(origin, it) }
        if (known.all { it == true }) return answer(true)
        if (known.any { it == false } || tab !== active) return answer(false)
        ask(Ask.Permission(Urls.bareHost(origin), label) { r ->
            if (r != null) kinds.forEach { if (tab.isPrivate) privatePermissions[origin + it] = r else store.setPermission(origin, it, r) }
            version++; answer(r == true)
        })
    }

    // ---------- Vorschläge ----------
    fun local(q: String): List<Suggestion> {
        val r = Urls.resolve(q, settings.engine.value) ?: return emptyList()
        val out = mutableListOf(if (r.search) Suggestion(Kind.SEARCH, q.trim(), "Suche mit ${settings.engine.value.label}", r.url) else Suggestion(Kind.URL, Urls.pretty(r.url), "Öffnen", r.url, typed = true))
        val words = q.lowercase().trim().split(Regex("\\s+")); fun hit(s: String) = words.all { it in s.lowercase() }
        val pages = store.searchPages(q)
        val seen = hashSetOf(Urls.pretty(r.url)); fun add(s: Suggestion) { if (out.size < 7 && seen.add(Urls.pretty(s.url))) out.add(s) }
        if (r.search && ' ' !in q.trim()) pages.firstOrNull { (it.typed > 0 || it.visits > 1) && Urls.bareHost(it.url).startsWith(q.trim().lowercase()) }?.let {
            val u = Urls.origin(it.url) + "/"; seen.add(Urls.pretty(u)); out.add(0, Suggestion(Kind.URL, Urls.pretty(u), "Öffnen", u, typed = true)) }
        if (q.trim().length > 1) {
            tabs.filter { it !== active && it.url.isNotEmpty() && it.group == active?.group && hit(it.name + " " + it.url) }.take(2).forEach { add(Suggestion(Kind.TAB, it.name, "Zum offenen Tab", it.url, it)) }
            store.bookmarks().filter { hit(it.title + " " + it.url) }.take(2).forEach { add(Suggestion(Kind.BOOKMARK, it.title, Urls.pretty(it.url), it.url, typed = true)) }
        }
        pages.forEach { add(Suggestion(Kind.HISTORY, it.title.ifBlank { Urls.pretty(it.url) }, Urls.pretty(it.url), it.url, typed = true)) }
        return out
    }
    /** Vorschläge der Suchmaschine: nie in privaten Tabs, nie für Adressen, abschaltbar. */
    suspend fun remote(q: String): List<Suggestion> {
        val e = settings.engine.value
        if (active?.isPrivate == true || !settings.suggest.value || e.suggest == null || q.length !in 1..99 || Urls.resolve(q, e)?.search != true) return emptyList()
        return withContext(Dispatchers.IO) {
            runCatching {
                http.newCall(Request.Builder().url(e.suggest + java.net.URLEncoder.encode(q, "UTF-8")).build()).execute().use { r ->
                    val a = JSONArray(r.body!!.string()).getJSONArray(1)
                    (0 until minOf(a.length(), 5)).map { a.getString(it) }.filter { !it.equals(q, true) }.map { Suggestion(Kind.SEARCH, it, "", e.url(it)) }
                }
            }.getOrDefault(emptyList())
        }
    }

    // ---------- Passwörter ----------
    private class Pending(val tab: Tab, val url: String, val username: String, val password: String) { var job: Job? = null }
    private var pending: Pending? = null
    private var firstStep: Pair<String, String>? = null

    fun message(tab: Tab, origin: String, m: JSONObject, reply: JavaScriptReplyProxy) {
        when (m.optString("t")) {
            "hide" -> scope.launch { delay(250); if (offer?.tab === tab && !keep) offer = null }
            "offer" -> {
                if (tab !== active) return
                keep = true; scope.launch { delay(300); keep = false }
                val list = passwords.matches(origin)
                val fresh = if (m.optBoolean("fresh") && settings.savePasswords.value && !tab.isPrivate) Passwords.generate() else null
                offer = if (list.isEmpty() && fresh == null) null else Offer(tab, origin, list.take(8), fresh, reply)
            }
            "code" -> { if (tab !== active || !sync.on || waitsCode || !(origin.startsWith("https:") || BuildConfig.DEBUG)) return; keep = true; scope.launch { delay(300); keep = false }; offer = Offer(tab, origin, emptyList(), null, reply, true) }
            "user" -> firstStep = Urls.host(origin) to m.optString("username").take(300)
            "submit" -> {
                offer = null
                val password = m.optString("password")
                if (tab.isPrivate || !settings.savePasswords.value || password.isEmpty() || password.length > 1000 || Urls.origin(origin) in settings.neverSave.value) return
                val user = m.optString("username").ifEmpty { firstStep?.takeIf { it.first == Urls.host(origin) }?.second ?: "" }.take(300)
                pending?.job?.cancel(); pending = Pending(tab, origin, user, password).also { p -> p.job = scope.launch { delay(2500); askSave(p) } }
            }
            "blob" -> Downloads.blob(this, m)
            "bereit" -> { tab.reply = reply; lesen.check(tab, 300); if (settings.cookieBanner.value && Urls.site(origin) !in settings.adblockOff.value) scope.launch {
                val url = tab.url; val w = tab.web; val code = withContext(Dispatchers.IO) { runCatching { kekse.page(url) }.getOrNull() } ?: return@launch
                if (tab.web === w && tab.url == url) w?.evaluateJavascript(code, null)
            } }
            "lesen" -> lesen.message(tab, m)
            "banner" -> tab.banner = if (m.optBoolean("hidden")) "ausgeblendet" else "abgelehnt"
        }
    }
    private var keep = false
    /** Die Seite ist nach dem Anmelden weitergegangen: jetzt fragen. */
    fun navigated(tab: Tab) { pending?.takeIf { it.tab === tab }?.let { p -> p.job?.cancel(); p.job = scope.launch { delay(600); askSave(p) } } }
    private fun askSave(p: Pending) {
        if (pending === p) pending = null
        val (what, hit) = passwords.compare(p.url, p.username, p.password)
        if (what != Passwords.Action.NONE) ask(Ask.SavePassword(hit?.origin ?: Urls.origin(p.url), hit?.username ?: p.username, p.password, what == Passwords.Action.UPDATE))
    }
    fun fill(o: Offer, entry: Entry?) {
        offer = null
        val a = Web.activity
        if (entry != null && settings.lockFill.value && a != null) a.unlock("Passwort für ${entry.host} einsetzen") { put(o, entry) } else put(o, entry)
    }
    private var waitsCode = false
    /** Ins Postfach schaut Browse42 erst nach dem Tipp, und nur Codes vom passenden Absender kommen auf die Seite. */
    fun fetchCode(o: Offer) {
        offer = null; if (waitsCode) return; waitsCode = true; say("Ich schaue in dein Postfach …"); var here = true
        scope.launch {
            val watch = launch { while (true) { here = o.tab in tabs && Urls.origin(o.tab.web?.url ?: "") == Urls.origin(o.url); delay(300) } }
            val r = withContext(Dispatchers.IO) { runCatching { sync.mailCode(o.url) { here } } }; watch.cancel(); waitsCode = false
            if (o.tab !in tabs || Urls.origin(o.tab.web?.url ?: "") != Urls.origin(o.url)) return@launch
            val f = r.getOrNull()
            say(if (r.isFailure) "Dein Postfach ist gerade nicht erreichbar" else if (f == null) "In den letzten Mails ist kein Code" else if (f.code == null) "Der neueste Code kam von ${f.from} und gehört nicht zu dieser Seite" else "Code von ${f.from} eingesetzt")
            if (f?.code != null) runCatching { o.reply.postMessage(JSONObject().put("code", f.code).toString()) }
        }
    }
    private fun put(o: Offer, entry: Entry?) {
        // Nur einsetzen, wenn der Tab noch auf derselben Seite steht.
        if (Urls.origin(o.tab.web?.url ?: "") != Urls.origin(o.url)) return
        val m = JSONObject()
        if (entry == null) m.put("fresh", true).put("password", o.fresh) else passwords.reveal(entry.id)?.let { m.put("username", it.username).put("password", it.password) } ?: return
        runCatching { o.reply.postMessage(m.toString()) }
    }

    suspend fun checkPasswords(): Check.Result = withContext(Dispatchers.IO) {
        Check.run(passwords.list().mapNotNull { e -> passwords.reveal(e.id)?.let { e to it.password } }) { p ->
            http.newCall(Request.Builder().url("https://api.pwnedpasswords.com/range/$p").header("Add-Padding", "true").build()).execute().use { r -> check(r.isSuccessful); r.body!!.string() }
        }
    }

    // ---------- Aufräumen, Version ----------
    fun clear(history: Long?, cookies: Boolean, cache: Boolean) {
        if (history != null) scope.launch(Dispatchers.IO) { store.clearHistory(history); version++ }
        if (cookies) { android.webkit.CookieManager.getInstance().apply { removeAllCookies(null); flush() }; android.webkit.WebStorage.getInstance().deleteAllData(); Web.clearKlug() }
        if (cache) (active?.web ?: tabs.firstNotNullOfOrNull { it.web })?.clearCache(true) ?: WebView(app).apply { clearCache(true); destroy() }
        version++; say("Gelöscht")
    }
    private var checked = 0L
    fun daily() { if (System.currentTimeMillis() - checked > 864e5) { checked = System.currentTimeMillis(); scope.launch { checkUpdate() } } }
    suspend fun checkUpdate(): Boolean? = withContext(Dispatchers.IO) {
        runCatching {
            http.newCall(Request.Builder().url("${RELEASE}version.json").build()).execute().use { r ->
                val v = JSONObject(r.body!!.string()).getString("version")
                fun n(s: String) = s.split('.').map { it.toInt() }.let { it[0] * 1_000_000_000L + it[1] * 1_000_000L + it[2] }
                if (n(v) > n(BuildConfig.VERSION_NAME)) { update = v; true } else false
            }
        }.getOrNull()
    }
    companion object { const val RELEASE = "https://github.com/kaiheyden/Mail42/releases/download/testversion-browse42-android/" }
}
