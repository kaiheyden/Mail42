package de.klug.browse42

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Gleicht ohne Emulator mit dem echten Programm vom Computer ab, viele Seiten hin und her. Läuft nur, wenn desktop/test/gegenstelle.js läuft. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class AbgleichTest {
    private fun peer(path: String = "/") = JSONObject(java.net.URL("http://127.0.0.1:10994$path").openConnection(java.net.Proxy.NO_PROXY).apply { connectTimeout = 2000; readTimeout = 5000 }.getInputStream().bufferedReader().readText())
    @Test fun hinUndHer() {
        val p = runCatching { peer() }.getOrNull(); assumeTrue("Gegenstelle läuft nicht", p != null); p!!
        val trust = javax.net.ssl.SSLContext.getInstance("TLS").apply { init(null, arrayOf(object : javax.net.ssl.X509TrustManager { override fun checkClientTrusted(c: Array<java.security.cert.X509Certificate>, a: String) = Unit; override fun checkServerTrusted(c: Array<java.security.cert.X509Certificate>, a: String) = Unit; override fun getAcceptedIssuers() = emptyArray<java.security.cert.X509Certificate>() }), null) }.socketFactory
        val store = Store(RuntimeEnvironment.getApplication()); val got = java.util.Collections.synchronizedList(mutableListOf<String>()); var tabs = listOf<RemoteTab>()
        val sync = Sync(store, object : Vault { override fun encrypt(text: String) = text.toByteArray(); override fun decrypt(data: ByteArray) = String(data) }, object : Sync.Hooks { override fun tabs() = tabs; override fun opened(url: String, title: String, from: String) { got += url }; override fun changed() = Unit }, trust)
        store.sync = sync
        fun wait(what: String, ok: () -> Boolean) { val end = System.currentTimeMillis() + 8000; while (System.currentTimeMillis() < end) { if (ok()) return; Thread.sleep(10) }; throw AssertionError("$what: ${sync.state} ${sync.error}\n" + Thread.getAllStackTraces().filter { it.key.name.startsWith("abgleich") }.map { "${it.key.name}: ${it.value.joinToString("\n  ")}" }.joinToString("\n") + "\n" + peer()) }
        sync.setup(p.getString("user"), p.getString("pass"), "127.0.0.1", p.getInt("port"), p.getString("code"))
        wait("Tabs") { sync.devices().singleOrNull()?.name == "Rechner" }; wait("Gerät drüben") { peer().getJSONArray("devices").length() == 1 }
        for (i in 1..40) {
            peer("/senden?u=https://hin.example/$i"); wait("Seite $i vom Rechner") { "https://hin.example/$i" in got }
            tabs = listOf(RemoteTab("https://hin.example/$i", "")); sync.tabsChanged(); Thread.sleep((0L..30L).random())
            assertTrue(sync.send(sync.devices()[0].id, "https://her.example/$i", "x")); wait("Seite $i am Rechner") { peer().getJSONArray("got").toString().replace("\\/", "/").contains("her.example/$i\"") }
        }
        assertEquals(40, got.size)
        val pdf = "%PDF-1.7 ".toByteArray() + ByteArray(4000) { 7 }; assertEquals(null, sync.draft("Grüße: ein Titel, der länger ist als eine Zeile im Kopf einer Mail 👋 und weiter", "https://ü.example/", pdf))
        val raw = peer().getJSONArray("drafts").getString(0); assertTrue(raw.startsWith("From: kai@example.com\r\nSubject: =?UTF-8?B?R3LDvMOfZ")); val parts = raw.split("--" + Regex("boundary=\"([^\"]+)").find(raw)!!.groupValues[1])
        assertEquals(4, parts.size); assertTrue(pdf.contentEquals(java.util.Base64.getMimeDecoder().decode(parts[2].substringAfter("\r\n\r\n")))); assertTrue("https://ü.example/" in String(java.util.Base64.getMimeDecoder().decode(parts[1].substringAfter("\r\n\r\n"))))
        peer("/mail?from=bank.example&code=482913"); assertEquals("482913", sync.mailCode("https://www.bank.example/") { true }!!.code); assertEquals(null, sync.mailCode("https://andere.example/", 0) { true }!!.code)
        sync.leave()
    }
}
