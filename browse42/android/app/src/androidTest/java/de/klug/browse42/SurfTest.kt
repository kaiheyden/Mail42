package de.klug.browse42

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlinx.coroutines.launch
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Echte Seiten von einem Server im Test, im echten Chromium des Emulators. */
@RunWith(AndroidJUnit4::class)
class SurfTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val app = inst.targetContext
    private val b get() = App.browser
    private lateinit var server: MockWebServer; private lateinit var root: String
    private lateinit var scenario: ActivityScenario<MainActivity>
    private val asked = java.util.Collections.synchronizedList(mutableListOf<String>()); private val questions = java.util.Collections.synchronizedList(mutableListOf<String>())

    private fun page(title: String, body: String) = MockResponse().setHeader("Content-Type", "text/html; charset=utf-8").setHeader("Cache-Control", "no-store").setBody("<!doctype html><html lang=de><meta name=viewport content='width=device-width'><title>$title</title><body style='font:17px sans-serif;padding:20px;color-scheme:light dark'>$body")
    @Before fun start() {
        server = MockWebServer().apply {
            dispatcher = object : Dispatcher() {
                override fun dispatch(r: RecordedRequest): MockResponse { asked += r.path!!; return when (r.path!!.substringBefore('?')) {
                    "/eins" -> page("Seite eins", "<h1>Eins</h1><a id=l href=/zwei>Weiter</a> <a id=n target=_blank href=/zwei>Neu</a><p style='height:3000px'>Lang</p><p>Nadel</p>")
                    "/zwei" -> page("Seite zwei", "<h1>Zwei</h1><p id=ua></p><script>ua.textContent=navigator.userAgent;document.cookie='x=1'</script>")
                    "/werbung" -> page("Werbung", "<h1>Werbung</h1><script src=/ads/cbr.js></script><img src=/bild.png>")
                    "/login" -> page("Anmelden", "<form action=/drin method=post><p><input id=u name=email autocomplete=username><p><input id=p type=password name=pass><p><button id=k>Anmelden</button></form>")
                    "/kekse", "/nurja" -> page("Kekse", "<h1>Text</h1><div id=hinweis role=dialog style='position:fixed;bottom:0;left:0;right:0;height:260px;background:#eee;z-index:99'><h2>Wir verwenden Cookies</h2><p>Wir und unsere Partner nutzen Cookies und ähnliche Techniken, um Inhalte zu personalisieren. Deine Einwilligung kannst du jederzeit widerrufen.</p>" + (if (r.path == "/kekse") listOf("Alle akzeptieren", "Alle ablehnen") else listOf("Alle akzeptieren", "Einstellungen")).joinToString("") { "<button onclick=\"document.title='$it';hinweis.remove()\">$it</button>" } + "</div>")
                    "/artikel" -> { val satz = "Die Antwort auf die Frage nach dem Leben, dem Universum und dem ganzen Rest lautet zweiundvierzig, und sie wurde nach langem Rechnen gefunden. "
                        page("Artikel", "<nav><a href=/>Start</a></nav><article><h1>Warum ausgerechnet 42?</h1><p>${satz.repeat(3)}</p><h2>Der Rechner</h2><p>${satz.repeat(4)}</p><ul><li>Erstens: $satz</li><li>Zweitens: $satz</li></ul>${"<p>${satz.repeat(4)}</p>".repeat(6)}</article><footer>Impressum</footer>").setHeader("content-security-policy", "style-src 'none'; script-src 'none'; require-trusted-types-for 'script'") }
                    "/drin" -> page("Drin", "<h1>Willkommen</h1>")
                    "/blob" -> page("Blob", "<a id=d download='bericht.txt'>Laden</a><script>d.href=URL.createObjectURL(new Blob(['Hallo Welt'],{type:'text/plain'}));function frei(){const a=document.createElement('a');a.download='sofort.csv';a.href=URL.createObjectURL(new Blob(['1;2'],{type:'text/csv'}));a.click();URL.revokeObjectURL(a.href)}</script><p><button id=f onclick=frei()>Frei</button>")
                    "/ki/v1/models" -> MockResponse().setBody("""{"data":[{"id":"claude-opus-5-6"},{"id":"claude-haiku-5-5"}]}""")
                    "/ki/v1/messages" -> { questions += r.body.readUtf8(); val parts = "**Kurz gesagt:** Die Seite zeigt eine *Eins* und einen Link.\n\n- Der Link führt zur **Seite zwei**\n- Ganz unten steht das Wort `Nadel`\n\nMehr steht dort nicht. Keine Panik.".chunked(7)
                        MockResponse().setHeader("content-type", "text/event-stream").setBody((parts.map { org.json.JSONObject().put("type", "content_block_delta").put("delta", org.json.JSONObject().put("type", "text_delta").put("text", it)).toString() } + """{"type":"message_delta","delta":{"stop_reason":"end_turn"}}""" + """{"type":"message_stop"}""").joinToString("") { "data: $it\n\n" }).throttleBody(400, 60, TimeUnit.MILLISECONDS) }
                    else -> MockResponse().setResponseCode(404).setBody("nichts")
                } }
            }
            start()
        }
        root = server.url("/").toString().trimEnd('/') // hier und nicht im Hauptthread, weil es den Namen im Netz nachschlägt
        inst.runOnMainSync { b.menu = false; b.site = false; b.editing = false; b.screen = Screen.WEB; b.tabs.toList().forEach(b::close); b.asks.clear(); b.clear(0, true, false); b.settings.adblock.value = true; b.settings.adblockOff.value = emptySet(); b.passwords.list().forEach { b.passwords.remove(it.id) } }
        scenario = ActivityScenario.launch(MainActivity::class.java)
        waitFor("Filter") { b.filter != null }
    }
    @After fun stop() { scenario.close(); server.shutdown() }

    private fun url(path: String) = root + path
    private fun <T> ui(f: () -> T): T { var r: Result<T>? = null; inst.runOnMainSync { r = runCatching(f) }; return r!!.getOrThrow() }
    private fun waitFor(what: String, seconds: Int = 20, ok: () -> Boolean) { val end = System.currentTimeMillis() + seconds * 1000; while (System.currentTimeMillis() < end) { if (ui(ok)) return; Thread.sleep(60) }; shot("fehler"); throw AssertionError("Zu lange gewartet: $what. Tab: ${ui { b.active?.let { "${it.url} | ${it.title} | ${it.progress} | ${it.error}" } }}, Fragen: ${ui { b.asks.map { it.javaClass.simpleName } }}") }
    private fun open(path: String, title: String) { ui { b.load(url(path)) }; waitFor(title) { b.active!!.title == title && !b.active!!.loading } }
    private fun js(code: String): String { val l = CountDownLatch(1); var out = ""; ui { b.active!!.web!!.evaluateJavascript(code) { out = it; l.countDown() } }; assertTrue(l.await(10, TimeUnit.SECONDS)); return out }
    /** Echter Tipp auf ein Element der Seite, damit Chromium ihn als Tipp des Nutzers sieht. */
    private fun tap(id: String) {
        val r = js("(()=>{const r=document.getElementById('$id').getBoundingClientRect();return [(r.x+r.width/2)*devicePixelRatio,(r.y+r.height/2)*devicePixelRatio].join()})()").trim('"').split(',').map { it.toFloat() }
        val at = IntArray(2); ui { b.active!!.web!!.getLocationOnScreen(at) }; val t = android.os.SystemClock.uptimeMillis()
        for ((d, a) in listOf(0L to 0, 60L to 1)) { val e = android.view.MotionEvent.obtain(t, t + d, a, at[0] + r[0], at[1] + r[1], 0); e.source = android.view.InputDevice.SOURCE_TOUCHSCREEN; inst.uiAutomation.injectInputEvent(e, true); e.recycle(); Thread.sleep(60) }
    }
    private fun shot(name: String) = runCatching { Thread.sleep(700); File(app.getExternalFilesDir(null), "$name.jpg").outputStream().use { inst.uiAutomation.takeScreenshot().let { s -> Bitmap.createScaledBitmap(s, 540, s.height * 540 / s.width, true) }.compress(Bitmap.CompressFormat.JPEG, 80, it) } }

    @Test fun surfenZurueckUndVerlauf() {
        shot("start"); open("/eins", "Seite eins"); shot("seite"); tap("l"); waitFor("zwei") { b.active!!.title == "Seite zwei" }
        assertFalse("Kennung verrät die WebView", js("ua.textContent").let { "wv" in it || "Version/" in it })
        assertTrue(ui { b.back() }); waitFor("zurück") { b.active!!.title == "Seite eins" && b.active!!.forward }
        waitFor("Verlauf") { b.store.history().map { it.title }.containsAll(listOf("Seite eins", "Seite zwei")) }
        assertTrue(ui { b.back() }); waitFor("Startseite") { b.active!!.url.isEmpty() }; assertFalse(ui { b.back() })
    }
    @Test fun neuerTabUndNeustart() {
        open("/eins", "Seite eins"); val first = ui { b.active!! }; tap("n"); waitFor("neuer Tab") { b.active !== first && b.active!!.title == "Seite zwei" }; assertEquals(2, ui { b.tabs.size })
        ui { b.shoot(); b.screen = Screen.TABS }; shot("tabs")
        // Drehen und Wegräumen durch Android: die Seiten kommen wieder.
        ui { b.screen = Screen.WEB }; scenario.recreate(); waitFor("wieder da") { b.active!!.web != null && b.active!!.title == "Seite zwei" }
        assertTrue(ui { b.back() }); waitFor("beim ersten Tab") { b.active === first && b.tabs.size == 1 }
        waitFor("gespeichert") { b.store.tabs().singleOrNull()?.url == url("/eins") }
    }
    @Test fun lesemodus() {
        open("/eins", "Seite eins"); assertFalse(ui { b.active!!.readable }); open("/artikel", "Artikel"); waitFor("Artikel erkannt") { b.active!!.readable }; shot("lesen-knopf")
        ui { b.lesen.toggle(b.active!!) }; waitFor("Lesemodus") { b.active!!.reading }; val text = js("__b42lesen.text"); assertTrue("Zweitens" in text); assertFalse("Impressum" in text)
        js("__b42lesen.change({size:22,theme:'sepia'})"); waitFor("gemerkt") { b.settings.readSize.value == 22 && b.settings.readTheme.value == "sepia" }; shot("lesen-sepia")
        js("__b42lesen.change({size:19,theme:'dunkel'});__b42lesen.talk()"); Thread.sleep(2500); shot("lesen-vorlesen"); js("__b42lesen.pause()")
        assertTrue(ui { b.back() }); waitFor("zu") { !b.active!!.reading }; assertEquals("Artikel", ui { b.active!!.title }); ui { b.settings.readTheme.value = "" }
    }
    @Test fun seiteAlsPdf() {
        open("/artikel", "Artikel"); var pdf: ByteArray? = null; var done = false; ui { b.scope.launch { pdf = Mail.pdf(b, b.active!!); done = true } }; waitFor("PDF", 40) { done }
        assertTrue("PDF-Datei", pdf != null && String(pdf!!, 0, 5) == "%PDF-" && pdf!!.size > 2000); ui { b.ask(Ask.Mailing(b.active!!, "Warum ausgerechnet 42?")) }; shot("mail"); ui { b.asks.clear() }
    }
    @Test fun cookieBanner() {
        ui { b.load(url("/kekse")) }; waitFor("abgelehnt") { b.active!!.title == "Alle ablehnen" && b.active!!.banner == "abgelehnt" }
        ui { b.load(url("/nurja")) }; waitFor("Kekse") { b.active!!.title == "Kekse" }; Thread.sleep(5000); assertEquals("Nie zustimmen", "Kekse", ui { b.active!!.title })
    }
    @Test fun werbungWirdBlockiert() {
        open("/werbung", "Werbung"); waitFor("blockiert") { b.active!!.blocked > 0 }; assertFalse(asked.any { "cbr.js" in it }); assertTrue("Normales Bild muss laden", asked.any { "bild.png" in it })
        ui { b.site = true }; shot("info"); ui { b.site = false; b.setShield(b.active!!, false) }; waitFor("Ausnahme wirkt") { asked.any { "cbr.js" in it } }
    }
    @Test fun passwortMerkenUndEinsetzen() {
        open("/login", "Anmelden"); js("u.value='kai@example.com';p.value='geheim42'"); tap("k"); waitFor("Drin") { b.active!!.title == "Drin" }
        waitFor("Frage") { b.asks.firstOrNull() is Ask.SavePassword }; shot("merken")
        ui { val a = b.asks.first() as Ask.SavePassword; assertEquals("kai@example.com", a.username); b.passwords.save(Login(a.origin, a.username, a.password)); b.done(a) }
        open("/login", "Anmelden"); tap("p"); waitFor("Vorschlag") { b.offer?.entries?.size == 1 }; assertEquals("Vor dem Tippen darf nichts drinstehen", "\"\"", js("p.value")); shot("vorschlag")
        ui { b.offer!!.let { b.fill(it, it.entries[0]) } }; waitFor("eingesetzt") { b.offer == null }; Thread.sleep(400); assertEquals("\"geheim42\"", js("p.value")); assertEquals("\"kai@example.com\"", js("u.value"))
    }
    @Test fun privatHinterlaesstNichts() {
        assumeTrue("WebView zu alt für private Tabs", Web.privateSupported)
        ui { b.newTab(isPrivate = true) }; open("/zwei", "Seite zwei"); assertTrue(js("document.cookie").contains("x=1")); assertTrue(ui { b.store.history().isEmpty() })
        ui { b.newTab(url("/eins"), false) }; waitFor("eins") { b.active!!.title == "Seite eins" }; assertEquals("Cookie darf nicht herüberkommen", "\"\"", js("document.cookie")); ui { b.closePrivate() }; assertTrue(ui { b.tabs.none { it.isPrivate } })
    }
    @Test fun arbeitsbereiche() {
        assumeTrue("WebView zu alt für Arbeitsbereiche", Web.privateSupported)
        open("/zwei", "Seite zwei"); assertTrue(js("document.cookie").contains("x=1")); val first = ui { b.active!! }
        ui { b.enter(Raum.KLUG) }; assertEquals(Raum.KLUG, ui { b.active!!.space }); shot("klug-start")
        open("/eins", "Seite eins"); assertEquals("Anmeldungen bleiben getrennt", "\"\"", js("document.cookie")); val second = ui { b.active!! }
        tap("n"); waitFor("neues Fenster") { b.active !== second && b.active!!.title == "Seite zwei" }; assertEquals(Raum.KLUG, ui { b.active!!.space }); assertFalse("Auch neue Fenster dürfen sich nicht als eingebettet verraten", "; wv" in js("navigator.userAgent"))
        ui { b.shoot(); b.screen = Screen.TABS }; shot("klug-tabs")
        ui { b.save() }; waitFor("gemerkt") { b.store.tabs().count { it.space == Raum.KLUG } == 2 && b.store.tabs().any { it.space == Raum.PRIVAT } }
        ui { b.enter(Raum.PRIVAT) }; assertTrue(ui { b.active === first })
        ui { b.enter(Raum.KLUG); b.tabs.filter { it.space == Raum.KLUG }.forEach(b::close) }; assertEquals("Der Bereich bleibt offen", Raum.KLUG, ui { b.active!!.space })
        ui { val leer = b.active!!; b.enter(Raum.PRIVAT); b.close(leer) }; assertEquals(Raum.PRIVAT, ui { b.active!!.space })
    }
    @Test fun linksAusMail42() {
        assumeTrue("WebView zu alt für Arbeitsbereiche", Web.privateSupported)
        fun mail(p: String, account: String) = app.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url(p))).setPackage(app.packageName).putExtra(MAIL_ACCOUNT, account).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        ui { b.settings.mailSpaces.value = emptyMap(); b.enter(Raum.PRIVAT) }
        mail("/eins", "Kai@Klug.example"); waitFor("in Klug") { b.active!!.space == Raum.KLUG && b.active!!.title == "Seite eins" }; shot("mail-link")
        ui { b.toast!!.action!!() }; waitFor("doch privat") { b.active!!.space == Raum.PRIVAT && b.active!!.title == "Seite eins" }; assertEquals(mapOf("kai@klug.example" to Raum.PRIVAT), ui { b.settings.mailSpaces.value })
        ui { b.enter(Raum.KLUG); b.toast = null }; mail("/zwei", "kai@klug.example"); waitFor("gemerkt") { b.active!!.space == Raum.PRIVAT && b.active!!.title == "Seite zwei" }; assertTrue(ui { b.toast == null })
        ui { b.screen = Screen.SETTINGS }; device.wait(androidx.test.uiautomator.Until.hasObject(androidx.test.uiautomator.By.text("Einstellungen")), 5000); shot("mail-konten")
        ui { b.screen = Screen.WEB; b.settings.mailSpaces.value = emptyMap() }
    }
    private val device by lazy { androidx.test.uiautomator.UiDevice.getInstance(inst) }
    private fun node(text: String) = (device.findObjects(androidx.test.uiautomator.By.text(text)) + device.findObjects(androidx.test.uiautomator.By.desc(text))).lastOrNull { runCatching { it.visibleBounds.let { r -> r.height() > 10 && r.width() > 10 } }.getOrDefault(false) }
    private fun find(text: String): androidx.test.uiautomator.UiObject2 {
        val end = System.currentTimeMillis() + 10_000; while (System.currentTimeMillis() < end) { node(text)?.let { return it }; Thread.sleep(150) }
        shot("fehlt"); throw AssertionError("Nicht zu sehen: $text\n" + java.io.ByteArrayOutputStream().also { device.dumpWindowHierarchy(it) }.toString().let { x -> Regex("(text|content-desc)=\"([^\"]+)\"").findAll(x).joinToString(" | ") { it.groupValues[2] } })
    }
    private fun see(text: String) { find(text) }
    private fun press(text: String) { find(text).click(); Thread.sleep(400) }
    private fun back(gone: String) { device.pressBack(); waitFor("zu: $gone", 10) { node(gone) == null } }
    /** Bedient die Seiten von Hand: Jeder Dialog muss wirklich zu sehen sein. */
    @Test fun dialogeSindSichtbar() {
        open("/eins", "Seite eins"); ui { b.passwords.list().forEach { b.passwords.remove(it.id) }; b.version++; b.menu = true }; press("Passwörter"); see("Noch keine Passwörter")
        press("Passwörter importieren"); see("CSV-Datei auswählen"); shot("passwort-import"); back("CSV-Datei auswählen")
        press("Passwort anlegen"); see("Neues Passwort"); shot("passwort-neu"); back("Neues Passwort")
        ui { b.passwords.save(Login("https://example.org", "kai@example.org", "geheim42")); b.version++ }; press("example.org"); see("Benutzername")
        press("Passwort anzeigen"); see("geheim42"); press("Löschen"); see("Dieses Passwort wirklich löschen?"); press("Löschen"); waitFor("gelöscht") { b.passwords.list().isEmpty() }
        ui { b.passwords.save(Login("https://eins.example", "kai", "Passwort2024")); b.passwords.save(Login("https://zwei.example", "kai", "Passwort2024")); b.version++ }; press("Passwort-Check"); see("2 von 2 ändern"); shot("passwort-check"); back("2 von 2 ändern"); shot("passwort-liste")
        ui { b.screen = Screen.HISTORY }; press("Browserdaten löschen"); see("Löschen"); shot("daten-loeschen"); back("Löschen")
        ui { b.screen = Screen.SETTINGS }; press("Suchmaschine"); see("DuckDuckGo"); back("DuckDuckGo")
        ui { b.screen = Screen.TABS }; press("Alle schließen"); see("Alle Tabs schließen?"); back("Alle Tabs schließen?"); ui { b.screen = Screen.WEB }
    }
    @Test fun selbstErzeugteDatei() { open("/blob", "Blob"); tap("d"); waitFor("Datei") { b.store.downloads().any { it.name.startsWith("bericht") && it.name.endsWith(".txt") } }; tap("f"); waitFor("Datei, die gleich wieder freigegeben wird") { b.store.downloads().any { it.name.startsWith("sofort") && it.name.endsWith(".csv") } }; ui { b.screen = Screen.DOWNLOADS }; shot("downloads"); ui { b.screen = Screen.WEB; b.store.downloads().forEach { b.store.removeDownload(it.id) } } }
    @Test fun fehlerseiteUndLink() {
        ui { b.load("http://127.0.0.1:9/") }; waitFor("Fehler") { b.active!!.error != null }; shot("fehlerseite")
        app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url("/eins"))).setPackage(app.packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); waitFor("Link aus anderer App") { b.active!!.title == "Seite eins" && b.active!!.external }
        ui { b.finding = true; b.find("Nadel") }; waitFor("Treffer") { b.found == 1 to 1 }; shot("suche"); ui { b.stopFind() }
    }
    @Test fun deepThought() {
        val t = b.talk; t.ai.urls = mapOf("claude" to "$root/ki"); ui { t.clear(); t.ai.forget(Thought.Provider.CLAUDE); t.version++ }; open("/eins", "Seite eins")
        ui { t.open() }; shot("denken-einrichten"); t.ai.connect(Thought.Provider.CLAUDE, "geheim"); ui { t.version++; t.setup = false }; shot("denken-leer")
        ui { t.ask("Fasse diese Seite kurz zusammen.", true) }; waitFor("Antwort") { !t.busy && t.turns.size == 2 }; assertEquals("Seite eins", ui { t.turns[0].note }); assertTrue(ui { t.turns[1].text.endsWith("Keine Panik.") }); assertTrue(questions[0].contains("Nadel")); shot("denken-antwort")
        ui { t.ask("Und sonst?") }; waitFor("zweite Antwort") { !t.busy && t.turns.size == 4 }; assertEquals("Die Seite geht nur einmal mit", 1, Regex("<seite titel").findAll(questions[1]).count())
        app.startActivity(Intent(Intent.ACTION_PROCESS_TEXT).setClassName(app.packageName, "${app.packageName}.Fragen").setType("text/plain").putExtra(Intent.EXTRA_PROCESS_TEXT, "Eine markierte Stelle").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); waitFor("Auswahl") { t.selection == "Eine markierte Stelle" }
        ui { t.clear(); t.selection = "Eine markierte Stelle" }; shot("denken-auswahl"); ui { t.clear(); t.ai.forget(Thought.Provider.CLAUDE); b.screen = Screen.WEB }
    }
    @Test fun ansichten() {
        ui { b.store.addBookmark("https://www.heise.de/", "heise online"); b.store.addBookmark("https://example.org/", "Projekt", "Arbeit"); b.passwords.save(Login("https://example.org", "kai", "x")); b.version++ }; open("/eins", "Seite eins")
        for (dark in listOf(false, true)) {
            val n = if (dark) "dunkel" else "hell"; scenario.onActivity { it.setTheme42(if (dark) 2 else 1) }; Thread.sleep(1500)
            for (s in listOf(Screen.HISTORY, Screen.BOOKMARKS, Screen.PASSWORDS, Screen.SETTINGS)) { ui { b.screen = s }; shot("${s.name.lowercase()}-$n") }
            ui { b.screen = Screen.WEB; b.menu = true }; shot("menue-$n"); ui { b.menu = false; b.editing = true }; shot("adresse-$n"); ui { b.editing = false; b.newTab(isPrivate = false) }; shot("start-$n")
            inst.sendStringSync(""); assertNotNull(ui { b.active }); ui { b.close(b.active!!) }
        }
        ui { b.store.bookmarks().forEach { b.store.removeBookmark(it.id) } }
    }
}
