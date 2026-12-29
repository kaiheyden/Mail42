package de.klug.browse42

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Offene Dialoge. Gezeichnet werden sie ganz oben im Fenster: In einer Liste, die schon den ganzen Platz füllt, blieben sie sonst unsichtbar. */
private val dialogs = mutableStateListOf<@Composable () -> Unit>()
@Composable
fun Dialogs() { dialogs.forEach { d -> key(d) { d() } } }
@Composable
fun Dialog42(title: String, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val name by rememberUpdatedState(title); val close by rememberUpdatedState(onClose); val body by rememberUpdatedState(content)
    DisposableEffect(Unit) { val d: @Composable () -> Unit = { DialogBox(name, { close() }) { body() } }; dialogs.add(d); onDispose { dialogs.remove(d) } }
}
@Composable
private fun DialogBox(title: String, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    BackHandler { onClose() }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .55f)).clickable(remember { MutableInteractionSource() }, null, onClickLabel = "Schließen", onClick = onClose).systemBarsPadding().imePadding().padding(22.dp), Alignment.Center) {
        Column(Modifier.widthIn(max = 460.dp).fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(c.card).clickable(remember { MutableInteractionSource() }, null, enabled = false) {}.verticalScroll(rememberScrollState()).padding(22.dp), Arrangement.spacedBy(14.dp)) { T(title, size = 20.sp, weight = 600); content() }
    }
}
@Composable
fun Buttons(no: String, yes: String, danger: Boolean = false, onNo: () -> Unit, onYes: () -> Unit) = Row(Modifier.fillMaxWidth().padding(top = 4.dp), Arrangement.spacedBy(8.dp, Alignment.End)) { Btn(no, Look.QUIET, onClick = onNo); Btn(yes, if (danger) Look.DANGER else Look.MAIN, Modifier.weight(1f, false), onClick = onYes) }

@Composable
fun Sheets(b: Browser, a: MainActivity) {
    val tab = b.active
    fun leave(then: () -> Unit): () -> Unit = { b.menu = false; b.site = false; then() }
    Sheet(b.menu, { b.menu = false }) {
        val web = tab != null && tab.url.isNotEmpty(); val url = tab?.url ?: ""
        val marked = remember(url, b.version) { web && b.store.bookmark(url) != null }
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), Arrangement.SpaceBetween) {
            IconBtn(Icons.back, "Zurück", web, onClick = leave { b.back() }); IconBtn(Icons.forward, "Vor", tab?.forward == true, onClick = leave { tab?.web?.goForward() }); IconBtn(Icons.reload, "Neu laden", web, onClick = leave { tab?.let(b::reload) })
            IconBtn(if (marked) Icons.starFull else Icons.star, "Lesezeichen setzen", web, if (marked) c.brand else c.text, onClick = leave { b.toggleBookmark() }); IconBtn(Icons.share, "Teilen", web, onClick = leave { a.share(url, tab?.title ?: "") })
        }
        Line()
        b.update?.let { v -> Row42("Neue Version $v", "Tippen zum Herunterladen", Icons.update, c.brand, onClick = leave { b.newTab(Browser.RELEASE + "Browse42.apk", false) }) }
        Item(Icons.plus, "Neuer Tab", leave { b.newTab(isPrivate = false) }); Item(Icons.mask, "Neuer Inkognito-Tab", leave { b.newTab(isPrivate = true) })
        if (Web.privateSupported) (if (b.settings.space.value == Raum.KLUG) Raum.PRIVAT else Raum.KLUG).let { r -> Item(Icons.room, "Zum Bereich ${Raum.name(r)}", leave { b.enter(r) }) }
        if (b.canReopen()) Item(Icons.undo, "Geschlossenen Tab wieder öffnen", leave { b.reopen() })
        Row42("Deep Thought", if (web) "Seite zusammenfassen, übersetzen, fragen" else null, lead = { ThoughtMark(24.dp, false) }, onClick = leave { b.talk.open() })
        Line()
        Item(Icons.clock, "Verlauf", leave { b.screen = Screen.HISTORY }); Item(Icons.star, "Lesezeichen", leave { b.screen = Screen.BOOKMARKS }); Item(Icons.down, "Downloads", leave { b.screen = Screen.DOWNLOADS }); Item(Icons.key, "Passwörter", leave { b.screen = Screen.PASSWORDS }); Item(Icons.screen, "Tabs von anderen Geräten", leave { b.screen = Screen.DEVICES })
        if (web && tab != null) {
            Line()
            if (tab != null && (tab.readable || tab.reading)) Item(Icons.read, if (tab.reading) "Lesemodus schließen" else "Lesemodus mit Vorlesen", leave { b.lesen.toggle(tab) })
            Item(Icons.search, "Auf der Seite suchen", leave { b.finding = true })
            Item(Icons.mail, "Seite per Mail", leave { b.ask(Ask.Mailing(tab, tab.name)) })
            Item(Icons.send, "An Gerät senden", leave { if (b.sync.on && b.sync.devices().isNotEmpty()) b.ask(Ask.Send(url, tab.name)) else b.screen = Screen.DEVICES })
            SwitchRow("Computer-Ansicht", null, Icons.screen, tab.desktop) { on -> tab.desktop = on; tab.web?.let { Web.applyAgent(it, on); it.reload() }; b.menu = false }
            Item(Icons.home, "Zum Startbildschirm hinzufügen", leave { a.pin(tab) }); Item(Icons.print, "Drucken oder als PDF sichern", leave { a.print(tab) })
        }
        Line(); Item(Icons.gear, "Einstellungen", leave { b.screen = Screen.SETTINGS })
    }
    Sheet(b.site, { b.site = false }) { if (tab != null && tab.url.isNotEmpty()) SiteInfo(b, tab) }
    // Eine Frage nach der anderen. Beim Zumachen gilt immer die vorsichtige Antwort.
    val ask = b.asks.firstOrNull(); var last by remember { mutableStateOf<Ask?>(null) }; if (ask != null) last = ask
    if (ask is Ask.Certificate || ask is Ask.Login) key(ask) { AskDialog(b, ask) }
    else Sheet(ask != null, { ask?.let { it.cancel(); b.done(it) } }) { last?.let { key(it) { AskSheet(b, a, it) } } }
}
@Composable private fun Line() = HorizontalDivider(Modifier.padding(vertical = 6.dp), 1.dp, c.line)
@Composable private fun Item(icon: ImageVector, text: String, onClick: () -> Unit) = Row42(text, icon = icon, onClick = onClick)

@Composable
private fun SiteInfo(b: Browser, tab: Tab) {
    val host = Urls.host(tab.url); val broken = b.certificates.any { it.startsWith(host) }; val http = tab.url.startsWith("http:")
    Row42(Urls.bareHost(tab.url), when { broken -> "Verbindung nicht geprüft: Du hast ein unbekanntes Zertifikat erlaubt."; http && Urls.isLocal(host) -> "Gerät in deinem eigenen Netz, ohne Verschlüsselung"; http -> "Nicht verschlüsselt. Gib hier keine Passwörter ein."; else -> "Sicher verbunden" }, lead = { SiteIcon(tab.url, 42.dp) })
    if (Urls.isWeb(tab.url)) {
        val on = tab.shield
        SwitchRow("Werbung und Tracker blockieren", if (!on) "Hier ausgeschaltet" else if (tab.blocked == 1) "1 Anfrage auf dieser Seite blockiert" else "${tab.blocked} Anfragen auf dieser Seite blockiert", Icons.shield, on) { b.setShield(tab, it) }
        if (tab.banner.isNotEmpty()) Row42("Cookie-Banner ${tab.banner}", "Browse42 stimmt niemals für dich zu", Icons.close)
        val rights = remember(host, b.version) { b.store.permissions().filter { it.first == Urls.origin(tab.url) } }
        rights.forEach { (o, kind, allow) -> SwitchRow(kindName(kind), if (allow) "Erlaubt" else "Verboten", Icons.eye, allow) { b.store.setPermission(o, kind, it); b.version++ } }
        if (rights.isNotEmpty()) Row42("Erlaubnisse vergessen", "Die Seite fragt beim nächsten Mal wieder", Icons.trash, onClick = { rights.forEach { b.store.removePermission(it.first, it.second) }; b.version++ })
    }
}
fun kindName(kind: String) = when (kind) { "kamera" -> "Kamera"; "mikrofon" -> "Mikrofon"; "standort" -> "Standort"; else -> kind }

@Composable
private fun AskDialog(b: Browser, ask: Ask) {
    val no = { ask.cancel(); b.done(ask) }
    when (ask) {
        is Ask.Certificate -> Dialog42("Verbindung nicht sicher", no) {
            val local = Urls.isLocal(ask.host)
            T(if (local) "${ask.host} hat ein Zertifikat, das niemand bestätigt hat. Bei eigenen Geräten im Haus, etwa Router, Kamera oder Rekorder, ist das normal." else "${ask.host} kann nicht beweisen, dass es die echte Seite ist. Jemand könnte mitlesen. Gib hier keine Passwörter ein.", color = c.muted)
            Buttons("Abbrechen", if (local) "Trotzdem öffnen" else "Auf eigene Gefahr öffnen", !local, no) { b.certificates.add(ask.key); ask.handler.proceed(); b.done(ask) }
        }
        is Ask.Login -> Dialog42("Anmelden bei ${ask.host}", no) {
            var user by remember { mutableStateOf("") }; var pass by remember { mutableStateOf("") }; val yes = { ask.handler.proceed(user, pass); b.done(ask) }
            Field(user, { user = it }, "Benutzername"); Field(pass, { pass = it }, "Passwort", secret = true, onDone = yes); Buttons("Abbrechen", "Anmelden", false, no, yes)
        }
        else -> {}
    }
}
@Composable
private fun AskSheet(b: Browser, a: MainActivity, ask: Ask) {
    val done = { b.done(ask) }
    @Composable fun Question(title: String, text: String, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.padding(horizontal = 20.dp, vertical = 6.dp), Arrangement.spacedBy(12.dp)) { T(title, size = 19.sp, weight = 600); if (text.isNotEmpty()) T(text, color = c.muted); content() }
    when (ask) {
        is Ask.Permission -> Question("${ask.host} möchte ${ask.label} benutzen", "Du kannst das später bei den Infos zur Seite ändern.") { Buttons("Nicht erlauben", "Erlauben", onNo = { ask.answer(false); done() }) { ask.answer(true); done() } }
        is Ask.External -> Question("${ask.app} öffnen?", "${ask.host} möchte eine andere App öffnen.") { Buttons("Abbrechen", "Öffnen", onNo = done) { done(); ask.open() } }
        is Ask.SavePassword -> Question(if (ask.update) "Passwort aktualisieren?" else "Passwort merken?", "") {
            Row42(ask.username.ifEmpty { "Ohne Benutzernamen" }, Urls.bareHost(ask.origin), lead = { SiteIcon(ask.origin) })
            Buttons("Nicht jetzt", if (ask.update) "Aktualisieren" else "Merken", onNo = done) { runCatching { b.passwords.save(Login(ask.origin, ask.username, ask.password)) }.onFailure { b.say("Das Passwort ließ sich nicht sichern.") }; b.version++; done() }
            Btn("Für diese Seite nie merken", Look.QUIET, Modifier.fillMaxWidth()) { b.settings.neverSave.value += Urls.origin(ask.origin); done() }
        }
        is Ask.Bookmark -> Question(if (ask.added) "Lesezeichen gesetzt" else "Lesezeichen ändern", "") {
            var title by remember { mutableStateOf(ask.mark.title) }; var folder by remember { mutableStateOf(ask.mark.folder) }
            Field(title, { title = it }, "Name"); Field(folder, { folder = it }, "Ordner (leer lassen für keinen)")
            Buttons("Entfernen", "Fertig", onNo = { b.store.removeBookmark(ask.mark.id); b.version++; done() }) { b.store.updateBookmark(ask.mark.copy(title = title.ifBlank { ask.mark.title }, folder = folder.trim())); b.version++; done() }
        }
        is Ask.Mailing -> Question("Seite per Mail", ask.title) { Column {
            Row42("Als Link", "Öffnet eine neue Mail in Mail42", Icons.mail, onClick = { done(); Mail.link(b, ask.tab.url, ask.title) })
            Row42("Als PDF", if (b.sync.on) "Legt einen Entwurf mit Anhang in dein Postfach" else "Braucht dein Postfach, Einrichtung unter Geräte", Icons.print, onClick = { done(); if (b.sync.on) Mail.put(b, ask.tab) else b.screen = Screen.DEVICES })
        } }
        is Ask.Send -> Question("An welches Gerät?", ask.title) { Column { b.sync.devices().forEach { d -> Row42(d.name, ago(d.at), osIcon(d.os), onClick = { done(); if (b.sync.send(d.id, ask.url, ask.title)) b.say("Geschickt an ${d.name}") }) } } }
        is Ask.Link -> {
            val tab = b.active
            ask.url?.takeIf(Urls::isWeb)?.let { u ->
                T(Urls.pretty(u), Modifier.padding(horizontal = 20.dp, vertical = 8.dp), 13.sp, c.muted, lines = 2)
                Item(Icons.plus, "In neuem Tab öffnen") { done(); b.newTab(u, background = true, opener = tab); b.say("Im Hintergrund geöffnet", "Ansehen") { b.tabs.lastOrNull { it.url == u }?.let(b::select) } }
                if (tab?.isPrivate != true) Item(Icons.mask, "In Inkognito-Tab öffnen") { done(); b.newTab(u, true) }
                Item(Icons.copy, "Link kopieren") { done(); a.copy(u) }; Item(Icons.share, "Link teilen") { done(); a.share(u) }; Item(Icons.down, "Ziel herunterladen") { done(); tab?.let { Downloads.start(b, it, u, it.web?.settings?.userAgentString, null, null) } }
            }
            ask.image?.let { u ->
                if (ask.url != null) Line()
                if (Urls.isWeb(u)) Item(Icons.eye, "Bild in neuem Tab öffnen") { done(); b.newTab(u, opener = tab) }
                Item(Icons.down, "Bild herunterladen") { done(); tab?.let { Downloads.start(b, it, u, it.web?.settings?.userAgentString, null, null) } }
                if (Urls.isWeb(u)) Item(Icons.copy, "Bildadresse kopieren") { done(); a.copy(u) }
            }
        }
        else -> {}
    }
}
