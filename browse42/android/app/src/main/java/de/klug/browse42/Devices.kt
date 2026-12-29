package de.klug.browse42

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

fun ago(at: Long): String { val m = (System.currentTimeMillis() - at) / 60_000; return when { m < 2 -> "gerade eben"; m < 60 -> "vor $m Minuten"; m < 1440 -> "vor ${m / 60} Std."; m < 2880 -> "gestern"; else -> "vor ${m / 1440} Tagen" } }
fun osIcon(os: String) = if (os == "android" || os == "ios") Icons.phone else Icons.screen

@Composable
fun Devices(b: Browser, a: MainActivity) {
    val v = b.version; val on = remember(v) { b.sync.on }; val scope = rememberCoroutineScope()
    Head(b, "Geräte") { if (on) IconBtn(Icons.reload, "Jetzt abgleichen") { b.sync.now() } }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp, 4.dp)) {
        if (!on) return@Column Setup(b)
        val devices = remember(v) { b.sync.devices() }; var show by remember { mutableStateOf(false) }; var leave by remember { mutableStateOf(false) }; var rename by remember { mutableStateOf(false) }
        devices.forEach { d ->
            Group { Row42(d.name, "${if (d.tabs.size == 1) "1 Tab" else "${d.tabs.size} Tabs"}, ${ago(d.at)}", osIcon(d.os), c.text)
                d.tabs.take(100).forEach { t -> Row42(t.title.ifBlank { Urls.pretty(t.url) }, Urls.pretty(t.url).take(80), lead = { SiteIcon(t.url) }, onClick = { b.newTab(t.url, false) }) } }
        }
        if (devices.isEmpty()) { T("Jetzt das zweite Gerät verbinden", Modifier.padding(6.dp, 4.dp), 17.sp, weight = 600); T("Öffne Browse42 am Computer, wähle dort im Menü „Tabs von anderen Geräten“, trage dasselbe Postfach ein und gib diesen Abgleich-Code ein:", Modifier.padding(6.dp, 4.dp), color = c.muted); T(b.sync.code(), Modifier.padding(6.dp, 10.dp, 6.dp, 22.dp), 19.sp, weight = 600, family = Grotesk) }
        Group("Abgleich") {
            Row42(b.sync.mail, when (b.sync.state) { "da" -> "Verbunden"; "verbindet" -> "Verbindet …"; "passwort" -> "Das Passwort des Postfachs stimmt nicht mehr. Bitte beenden und neu einrichten."; else -> b.sync.error })
            Row42("Abgleich-Code", if (show) b.sync.code() else "Für weitere Geräte. Gib ihn niemandem.") { if (!show) IconBtn(Icons.eye, "Code anzeigen", color = c.muted) { a.unlock { show = true } }; IconBtn(Icons.copy, "Code kopieren", color = c.muted) { a.unlock { a.copy(b.sync.code(), true) } } }
            Row42("Name dieses Geräts", b.sync.name, onClick = { rename = true }) { Ic(Icons.edit, 18.dp, c.muted) }
            Row42("Abgleich beenden", "Löscht die Daten dieses Geräts aus dem Postfach. Dein Verlauf hier bleibt.", titleColor = c.danger, onClick = { leave = true })
        }
        if (leave) Dialog42("Abgleich beenden?", { leave = false }) { Buttons("Abbrechen", "Beenden", true, { leave = false }) { leave = false; scope.launch(Dispatchers.IO) { b.sync.leave() } } }
        if (rename) Dialog42("Name dieses Geräts", { rename = false }) { var n by remember { mutableStateOf(b.sync.name) }; Field(n, { n = it }, "Name"); Buttons("Abbrechen", "Sichern", false, { rename = false }) { b.sync.name = n; b.version++; rename = false } }
    }
}

@Composable
private fun Setup(b: Browser) {
    var first by remember { mutableStateOf(true) }; var mail by remember { mutableStateOf("") }; var pass by remember { mutableStateOf("") }; var code by remember { mutableStateOf("") }; var host by remember { mutableStateOf("") }
    var more by remember { mutableStateOf(false) }; var busy by remember { mutableStateOf(false) }; var error by remember { mutableStateOf<String?>(null) }
    fun go() { if (busy || mail.isBlank() || pass.isEmpty()) return; busy = true; error = null
        b.scope.launch { val e = withContext(Dispatchers.IO) { runCatching { val (h, p) = host.trim().let { it.substringBefore(':') to (it.substringAfter(':', "993").toIntOrNull() ?: 993) }; b.sync.setup(mail, pass, h.ifEmpty { null }, p, if (first) null else code) }.exceptionOrNull() }
            busy = false; if (e == null) b.version++ else { error = e.message ?: "Das hat nicht geklappt."; if (e is SetupError) { if (e.needCode) first = false; if (e.field == "host") more = true } } } }
    val plain = KeyboardOptions(KeyboardCapitalization.None, false)
    Column(Modifier.padding(horizontal = 6.dp), Arrangement.spacedBy(12.dp)) {
        T("Deine Tabs und dein Verlauf auf allen Geräten. Browse42 legt dafür in deinem Postfach den Ordner „Browse42“ an. Alles darin ist verschlüsselt, auch dein Mail-Anbieter kann es nicht lesen.", color = c.muted)
        Segments(listOf("Erstes Gerät", "Weiteres Gerät"), if (first) 0 else 1) { first = it == 0 }
        Field(mail, { mail = it }, "E-Mail-Adresse", options = plain.copy(keyboardType = KeyboardType.Email)); Field(pass, { pass = it }, "Passwort des Postfachs", secret = true, options = plain.copy(keyboardType = KeyboardType.Password))
        if (!first) Field(code, { code = it }, "Abgleich-Code vom anderen Gerät", options = plain.copy(capitalization = KeyboardCapitalization.Characters))
        if (more) Field(host, { host = it }, "IMAP-Server, z. B. imap.strato.de", options = plain.copy(keyboardType = KeyboardType.Uri)) else Btn("Server selbst eintragen", Look.QUIET) { more = true }
        error?.let { T(it, color = c.danger) }
        Btn(if (busy) "Verbinde …" else "Verbinden", Look.MAIN, Modifier.fillMaxWidth(), enabled = !busy && mail.isNotBlank() && pass.isNotEmpty() && (first || code.isNotBlank())) { go() }
        T("Inkognito-Tabs und Passwörter werden nie abgeglichen.", size = 13.sp, color = c.muted)
    }
}
