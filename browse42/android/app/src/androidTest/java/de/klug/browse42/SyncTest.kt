package de.klug.browse42

import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Gleicht mit dem echten Programm vom Computer ab (desktop/test/gegenstelle.js läuft auf dem Rechner neben dem Emulator). */
@RunWith(AndroidJUnit4::class)
class SyncTest {
    private val inst = InstrumentationRegistry.getInstrumentation(); private val b get() = App.browser
    private fun peer(path: String = "/") = JSONObject(java.net.URL("http://10.0.2.2:10994$path").openConnection().apply { connectTimeout = 3000; readTimeout = 5000 }.getInputStream().bufferedReader().readText())
    private fun <T> ui(f: () -> T): T { var r: Result<T>? = null; inst.runOnMainSync { r = runCatching(f) }; return r!!.getOrThrow() }
    private fun wait(what: String, ok: () -> Boolean) { val end = System.currentTimeMillis() + 30_000; while (System.currentTimeMillis() < end) { if (ok()) return; Thread.sleep(150) }; throw AssertionError("Zu lange gewartet: $what. Zustand ${b.sync.state} ${b.sync.error}. Wartet noch: ${b.store.out(9)}. Gegenstelle: ${peer()}\n${Thread.getAllStackTraces().filter { it.key.name.startsWith("abgleich") }.map { "${it.key.name}: ${it.value.take(14).joinToString(" < ")}" }.joinToString("\n")}") }
    private fun shot(n: String) = runCatching { Thread.sleep(900); File(inst.targetContext.getExternalFilesDir(null), "$n.jpg").outputStream().use { inst.uiAutomation.takeScreenshot().let { s -> android.graphics.Bitmap.createScaledBitmap(s, 540, s.height * 540 / s.width, true) }.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, it) } }

    @Test fun mitDemRechner() {
        val p = runCatching { peer() }.getOrNull(); assumeTrue("Gegenstelle läuft nicht", p != null); p!!
        ui { b.tabs.toList().forEach(b::close); b.asks.clear() }
        ActivityScenario.launch(MainActivity::class.java).use {
            ui { b.screen = Screen.DEVICES }; shot("geraete-einrichten")
            val user = p.getString("user"); val pass = p.getString("pass"); val port = p.getInt("port"); val code = p.getString("code")
            assertEquals("pass", runCatching { b.sync.setup(user, "falsch", "10.0.2.2", port, code) }.exceptionOrNull().let { (it as SetupError).field })
            assertTrue((runCatching { b.sync.setup(user, pass, "10.0.2.2", port, null) }.exceptionOrNull() as SetupError).needCode)
            assertEquals("code", (runCatching { b.sync.setup(user, pass, "10.0.2.2", port, Sealed.newCode()) }.exceptionOrNull() as SetupError).field)
            b.sync.setup(user, pass, "10.0.2.2", port, code)
            wait("Tabs vom Rechner") { b.sync.devices().singleOrNull()?.let { it.name == "Rechner" && it.tabs.single().title == "Vom Rechner" } == true }
            wait("Verlauf vom Rechner") { b.store.history().any { it.title == "Früher am Rechner" } }; ui { b.version++ }; shot("geraete")
            b.store.addVisit("https://handy.example/ä", "Vom Handy", true); ui { b.tabs.first().apply { url = "https://handy.example/ä"; title = "Vom Handy" }; b.save() }; b.sync.now()
            wait("Rechner sieht Handy-Tabs") { peer().getJSONArray("devices").let { it.length() == 1 && it.getJSONObject(0).getJSONArray("tabs").toString().contains("Vom Handy") } }
            wait("Rechner sieht Handy-Verlauf") { peer().getJSONArray("history").toString().contains("Vom Handy") }
            peer("/senden?u=https://geschickt.example/"); wait("Seite vom Rechner") { ui { b.tabs.any { it.url.startsWith("https://geschickt.example") } } }
            assertTrue(b.sync.send(b.sync.devices()[0].id, "https://vom-handy.example/", "Karte")); wait("Seite am Rechner") { peer().getJSONArray("got").toString().contains("vom-handy.example") }
            peer("/leeren"); wait("Gelöschter Verlauf verschwindet auch hier") { b.store.history().none { "handy.example" in it.url || "rechner.example" in it.url } }
            b.sync.leave(); assertTrue(!b.sync.on)
        }
    }
}
