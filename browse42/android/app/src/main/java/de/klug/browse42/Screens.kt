package de.klug.browse42

import android.net.Uri
import android.provider.DocumentsContract
import android.text.format.DateUtils
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun Screens(b: Browser, a: MainActivity, s: Screen) {
    BackHandler(b.screen != Screen.WEB) { b.screen = Screen.WEB; b.active?.let { if (it.web == null) b.select(it) } }
    if (s == Screen.THOUGHT) return ThoughtScreen(b, a)
    Column(Modifier.fillMaxSize().background(Color.Black).statusBarsPadding()) {
        Column(Modifier.fillMaxSize().clip(RoundedCornerShape(topStart = 16.dp, topEnd = 16.dp)).background(c.page).clickable(enabled = false) {}.windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars))) {
            when (s) { Screen.TABS -> Tabs(b); Screen.DEVICES -> Devices(b, a); Screen.HISTORY -> History(b); Screen.BOOKMARKS -> Bookmarks(b, a); Screen.DOWNLOADS -> DownloadList(b); Screen.PASSWORDS -> PasswordList(b, a); Screen.SETTINGS -> SettingsPage(b, a); Screen.WEB, Screen.THOUGHT -> {} }
        }
    }
}
@Composable
fun Head(b: Browser, title: String, actions: @Composable RowScope.() -> Unit = {}) = Row(Modifier.fillMaxWidth().padding(start = 6.dp, end = 8.dp, top = 10.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
    IconBtn(Icons.back, "Zurück") { b.screen = Screen.WEB }; T(title, Modifier.weight(1f).padding(start = 4.dp), 24.sp, weight = 600, lines = 1, spacing = (-.5).sp); actions()
}
@Composable
private fun Empty(title: String, text: String) = Column(Modifier.fillMaxWidth().padding(36.dp, 70.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) { T(title, size = 18.sp, weight = 600); T(text, color = c.muted) }
@Composable
private fun <T> load(vararg keys: Any?, start: T, read: () -> T): State<T> = produceState(start, *keys) { value = withContext(Dispatchers.IO) { read() } }

// ---------- Tabs ----------
@Composable
private fun Tabs(b: Browser) {
    var group by remember { mutableStateOf(b.active?.group ?: Raum.PRIVAT) }; val private = group == Raum.INKOGNITO; val list = b.tabs.filter { it.group == group }; var closeAll by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
        IconBtn(Icons.back, "Zurück zur Seite") { b.active?.let(b::select) }
        val groups = listOf(Raum.PRIVAT, Raum.KLUG, Raum.INKOGNITO); Segments(groups.map(Raum::name), groups.indexOf(group), Modifier.weight(1f)) { group = groups[it] }
        IconBtn(Icons.trash, "Alle schließen", list.isNotEmpty()) { closeAll = true }
    }
    Box(Modifier.fillMaxSize()) {
        if (list.isEmpty()) Empty(if (private) "Keine Inkognito-Tabs" else "Keine Tabs offen", if (private) "Inkognito-Tabs hinterlassen auf deinem Handy keine Spuren." else if (group == Raum.KLUG) "Hier sind Tabs und Anmeldungen für die Arbeit getrennt vom Rest." else "Tippe auf das Plus.")
        val state = rememberLazyGridState(list.indexOf(b.active).coerceAtLeast(0) / 2 * 2)
        LazyVerticalGrid(GridCells.Adaptive(158.dp), Modifier.fillMaxSize(), state, PaddingValues(14.dp, 6.dp, 14.dp, 96.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(list, { it.id }) { t ->
                val on = t === b.active; val shape = RoundedCornerShape(18.dp)
                Column(Modifier.animateItem().height(208.dp).clip(shape).background(c.card).border(if (on) 2.dp else 1.dp, if (on) c.text else c.line, shape).clickable(role = Role.Button) { b.select(t) }.semantics { contentDescription = "Tab ${t.name}" }) {
                    Row(Modifier.fillMaxWidth().padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        t.icon?.let { Image(it.asImageBitmap(), null, Modifier.size(16.dp).clip(RoundedCornerShape(4.dp))) } ?: Ic(if (t.isPrivate) Icons.mask else if (t.url.isEmpty()) Icons.home else Icons.globe, 16.dp, c.muted)
                        T(t.name, Modifier.weight(1f).padding(start = 8.dp), 13.sp, weight = 500, lines = 1); IconBtn(Icons.close, "${t.name} schließen", size = 17.dp, box = 44.dp, color = c.muted) { b.close(t) }
                    }
                    Box(Modifier.weight(1f).fillMaxWidth().background(c.surface), Alignment.Center) { val th = t.thumb; if (th != null && t.url.isNotEmpty()) Image(th.asImageBitmap(), null, Modifier.fillMaxSize(), Alignment.TopCenter, ContentScale.Crop) else if (t.url.isEmpty()) T("42", size = 44.sp, weight = 700, family = Grotesk, spacing = (-2).sp) else SiteIcon(t.url, 46.dp, true) }
                }
            }
        }
        Row(Modifier.align(Alignment.BottomCenter).padding(18.dp).clip(CircleShape).background(c.text).clickable(role = Role.Button) { if (private) b.newTab(isPrivate = true) else b.newTab(isPrivate = false, space = group) }.semantics { contentDescription = if (private) "Neuer Inkognito-Tab" else "Neuer Tab" }.padding(24.dp, 15.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { Ic(Icons.plus, 20.dp, c.page); T(if (private) "Neuer Inkognito-Tab" else "Neuer Tab", color = c.page, weight = 600) }
    }
    if (closeAll) Dialog42(if (private) "Alle Inkognito-Tabs schließen?" else "Alle Tabs schließen?", { closeAll = false }) { T(if (list.size == 1) "1 Tab wird geschlossen." else "${list.size} Tabs werden geschlossen.", color = c.muted); Buttons("Abbrechen", "Schließen", true, { closeAll = false }) { closeAll = false; list.forEach(b::close) } }
}

// ---------- Verlauf ----------
@Composable
private fun History(b: Browser) {
    var q by remember { mutableStateOf("") }; val list by load(q, b.version, start = null as List<Visit>?) { b.store.history(q) }; var clear by remember { mutableStateOf(false) }
    Head(b, "Verlauf") { IconBtn(Icons.trash, "Browserdaten löschen") { clear = true } }
    Field(q, { q = it }, "Verlauf durchsuchen", Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), icon = Icons.search)
    val rows = list ?: return
    if (rows.isEmpty()) Empty(if (q.isEmpty()) "Noch nichts besucht" else "Nichts gefunden", if (q.isEmpty()) "Hier stehen die Seiten, die du öffnest." else "Versuch es mit einem anderen Wort.")
    LazyColumn(Modifier.fillMaxSize()) {
        itemsIndexed(rows, { _, v -> v.id }) { i, v ->
            if (i == 0 || day(rows[i - 1].at) != day(v.at)) T(day(v.at), Modifier.padding(20.dp, 16.dp, 20.dp, 4.dp), 13.sp, c.muted, 600)
            Row42(v.title.ifBlank { Urls.pretty(v.url) }, "${java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(v.at)}  ${Urls.pretty(v.url)}".take(90), lead = { SiteIcon(v.url) }, onClick = { b.load(v.url) }) { IconBtn(Icons.close, "Aus dem Verlauf löschen", size = 17.dp, color = c.muted) { b.store.deleteVisit(v.id); b.version++ } }
        }
    }
    if (clear) ClearDialog(b) { clear = false }
}
private fun day(at: Long) = if (DateUtils.isToday(at)) "Heute" else if (DateUtils.isToday(at + 86_400_000)) "Gestern" else java.text.SimpleDateFormat("EEEE, d. MMMM", java.util.Locale.GERMAN).format(at)
@Composable
fun ClearDialog(b: Browser, close: () -> Unit) {
    var span by remember { mutableIntStateOf(0) }; var history by remember { mutableStateOf(true) }; var cookies by remember { mutableStateOf(false) }; var cache by remember { mutableStateOf(true) }
    @Composable fun Check(text: String, sub: String?, on: Boolean, set: (Boolean) -> Unit) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(role = Role.Checkbox) { set(!on) }, verticalAlignment = Alignment.CenterVertically) { Checkbox(on, set, colors = CheckboxDefaults.colors(checkedColor = c.text, checkmarkColor = c.card)); Column { T(text); if (sub != null) T(sub, size = 13.sp, color = c.muted) } }
    Dialog42("Browserdaten löschen", close) {
        Segments(listOf("1 Stunde", "24 Stunden", "Alles"), span) { span = it }
        Check("Verlauf", null, history) { history = it }; Check("Cookies und Anmeldungen", "Immer alle. Du wirst überall abgemeldet.", cookies) { cookies = it }; Check("Zwischenspeicher", "Immer alles", cache) { cache = it }
        Buttons("Abbrechen", "Löschen", true, close) { b.clear(if (history) when (span) { 0 -> System.currentTimeMillis() - 3_600_000; 1 -> System.currentTimeMillis() - 86_400_000; else -> 0L } else null, cookies, cache); close() }
    }
}

// ---------- Lesezeichen ----------
@Composable
private fun Bookmarks(b: Browser, a: MainActivity) {
    var q by remember { mutableStateOf("") }; val all by load(b.version, start = null as List<Bookmark>?) { b.store.bookmarks() }; var folder by remember { mutableStateOf<String?>(null) }; val scope = rememberCoroutineScope()
    BackHandler(folder != null) { folder = null }
    Head(b, folder ?: "Lesezeichen") { IconBtn(Icons.down, "Lesezeichen importieren") { a.openFile("text/html", "application/octet-stream") { u -> scope.launch { val n = withContext(Dispatchers.IO) { runCatching { b.store.importBookmarks(BookmarkFile.parse(a.contentResolver.openInputStream(u)!!.bufferedReader().readText())) }.getOrDefault(-1) }; b.version++; b.say(if (n < 0) "Das ist keine Lesezeichen-Datei." else if (n == 0) "Keine neuen Lesezeichen gefunden." else "$n Lesezeichen importiert") } } } }
    Field(q, { q = it }, "Lesezeichen durchsuchen", Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), icon = Icons.search)
    val list = all ?: return
    if (list.isEmpty()) return Empty("Noch keine Lesezeichen", "Setze eins über das Menü mit dem Stern. Oben rechts kannst du eine Datei aus Chrome einlesen.")
    val shown = if (q.isNotBlank()) list.filter { q.lowercase() in (it.title + it.url + it.folder).lowercase() } else list.filter { it.folder == (folder ?: "") }
    LazyColumn(Modifier.fillMaxSize()) {
        if (q.isBlank() && folder == null) items(list.map { it.folder }.filter(String::isNotEmpty).distinct()) { f -> Row42(f, "${list.count { it.folder == f }}", Icons.folder, c.brand, onClick = { folder = f }) { Ic(Icons.chev, 16.dp, c.muted) } }
        items(shown, { it.id }) { m -> Row42(m.title, Urls.pretty(m.url), lead = { SiteIcon(m.url) }, onClick = { b.load(m.url, true) }) { IconBtn(Icons.edit, "${m.title} ändern", size = 18.dp, color = c.muted) { b.ask(Ask.Bookmark(m, false)) } } }
    }
}

// ---------- Downloads ----------
@Composable
private fun DownloadList(b: Browser) {
    var tick by remember { mutableIntStateOf(0) }; val list by load(b.version, tick, start = null as List<DownloadItem>?) { Downloads.list(b) }
    LaunchedEffect(list) { if (list?.any { it.state == DownloadItem.State.RUNNING } == true) { delay(600); tick++ } }
    Head(b, "Downloads")
    val rows = list ?: return
    if (rows.isEmpty()) Empty("Noch keine Downloads", "Geladene Dateien liegen im Ordner „Downloads“ deines Handys.")
    LazyColumn(Modifier.fillMaxSize()) { items(rows, { it.id }) { d ->
        val size = { n: Long -> Formatter.formatShortFileSize(b.app, n) }
        Column { Row42(d.name, when (d.state) { DownloadItem.State.RUNNING -> if (d.total > 0) "${size(d.done)} von ${size(d.total)}" else size(d.done); DownloadItem.State.DONE -> listOfNotNull(d.total.takeIf { it > 0 }?.let(size), day(d.at)).joinToString(", "); DownloadItem.State.FAILED -> "Nicht geklappt. Tippen für neuen Versuch."; DownloadItem.State.GONE -> "Datei ist nicht mehr da" }, Icons.file,
            onClick = { when (d.state) { DownloadItem.State.DONE -> Downloads.open(b, d); DownloadItem.State.FAILED, DownloadItem.State.GONE -> b.active?.let { t -> b.store.removeDownload(d.id); Downloads.start(b, t, d.url, null, null, null) }; else -> {} } }) { IconBtn(Icons.close, if (d.state == DownloadItem.State.RUNNING) "Abbrechen" else "Aus der Liste nehmen", size = 17.dp, color = c.muted) { Downloads.remove(b, d) } }
            if (d.state == DownloadItem.State.RUNNING && d.total > 0) LinearProgressIndicator({ d.done.toFloat() / d.total }, Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(3.dp), c.brand, c.surface, drawStopIndicator = {})
        }
    } }
}

// ---------- Passwörter ----------
@Composable
private fun PasswordList(b: Browser, a: MainActivity) {
    var q by remember { mutableStateOf("") }; val all by load(b.version, start = null as List<Entry>?) { b.passwords.list() }; val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf<Pair<Entry, Login?>?>(null) }; var help by remember { mutableStateOf(false) }; var add by remember { mutableStateOf(false) }; var leftover by remember { mutableStateOf<Uri?>(null) }; var checking by remember { mutableStateOf(false) }; var report by remember { mutableStateOf<Check.Result?>(null) }
    DisposableEffect(open?.second, add) { a.secret(open?.second != null || add || b.active?.isPrivate == true); onDispose { a.secret(b.active?.isPrivate == true) } }
    Head(b, "Passwörter") { IconBtn(Icons.down, "Passwörter importieren") { help = true }; IconBtn(Icons.plus, "Passwort anlegen") { add = true } }
    Field(q, { q = it }, "Passwörter durchsuchen", Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), icon = Icons.search)
    all?.let { list ->
        val shown = list.filter { q.isBlank() || q.lowercase() in (it.origin + it.username).lowercase() }
        if (list.isEmpty()) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Empty("Noch keine Passwörter", "Browse42 fragt beim Anmelden, ob es sie sich merken soll. Oder du holst sie aus Google herüber."); Btn("Aus Google importieren", Look.MAIN) { help = true } }
        LazyColumn(Modifier.fillMaxSize()) {
            if (list.isNotEmpty() && q.isBlank()) item(-1L) { Row42("Passwort-Check", if (checking) "Ich prüfe …" else "Findet schwache, doppelte und geleakte Passwörter", Icons.shield, c.brand, onClick = { if (!checking) a.unlock("Passwörter prüfen") { checking = true; scope.launch { report = runCatching { b.checkPasswords() }.getOrNull(); checking = false; if (report == null) b.say("Die Prüfung hat nicht geklappt.") } } }) { Ic(Icons.chev, 16.dp, c.muted) } }
            items(shown, { it.id }) { e -> Row42(e.host, e.username.ifEmpty { "Ohne Benutzernamen" }, lead = { SiteIcon(e.origin) }, onClick = { open = e to null }) { Ic(Icons.chev, 16.dp, c.muted) } } }
    }
    open?.let { (e, shown) ->
        var sure by remember { mutableStateOf(false) }
        fun reveal(then: (Login) -> Unit) = a.unlock { runCatching { b.passwords.reveal(e.id) }.getOrNull()?.let(then) ?: b.say("Das Passwort lässt sich nicht mehr lesen.") }
        Dialog42(e.host, { open = null }) {
            Group { Row42(e.username.ifEmpty { "Ohne Benutzernamen" }, "Benutzername") { IconBtn(Icons.copy, "Benutzernamen kopieren", color = c.muted) { a.copy(e.username) } }
                Row42(shown?.password ?: "••••••••••", "Passwort") { if (shown == null) IconBtn(Icons.eye, "Passwort anzeigen", color = c.muted) { reveal { open = e to it } }; IconBtn(Icons.copy, "Passwort kopieren", color = c.muted) { reveal { a.copy(it.password, true) } } }
                if (!shown?.note.isNullOrEmpty()) Row42(shown!!.note, "Notiz") }
            if (sure) { T("Dieses Passwort wirklich löschen?", color = c.muted); Buttons("Abbrechen", "Löschen", true, { sure = false }) { b.passwords.remove(e.id); b.version++; open = null } }
            else Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.End)) { Btn("Löschen", Look.QUIET) { sure = true }; Btn("Seite öffnen", Look.MAIN) { open = null; b.load(e.origin) } }
        }
    }
    report?.let { r -> Dialog42(if (r.found.isNotEmpty()) "${r.found.size} von ${r.count} ändern" else if (r.offline) "Nichts gefunden" else "Alles gut", { report = null }) {
        T(if (r.offline) "Die Prüfung auf Datenlecks ging gerade nicht. Bist du online?" else (if (r.found.isEmpty()) "Keine schwachen, doppelten oder geleakten Passwörter. Keine Panik. " else "") + "Kein Passwort hat dafür dein Handy verlassen.", color = c.muted)
        if (r.found.isNotEmpty()) Group { r.found.forEach { (e, why) -> Row42(e.host, (listOf(e.username).filter(String::isNotEmpty) + why.map { it.text }).joinToString(" · "), lead = { SiteIcon(e.origin) }, onClick = { report = null; b.newTab(e.origin, false) }) } }
    } }
    if (add) Dialog42("Neues Passwort", { add = false }) {
        var url by remember { mutableStateOf("") }; var user by remember { mutableStateOf("") }; var pass by remember { mutableStateOf("") }; val target = Urls.resolve(url, b.settings.engine.value)?.takeIf { !it.search }?.url
        Field(url, { url = it }, "Webseite", options = KeyboardOptions(KeyboardCapitalization.None, false, KeyboardType.Uri)); Field(user, { user = it }, "Benutzername", options = KeyboardOptions(KeyboardCapitalization.None, false)); Field(pass, { pass = it }, "Passwort", options = KeyboardOptions(KeyboardCapitalization.None, false, KeyboardType.Password))
        Btn("Sicheres Passwort vorschlagen", Look.QUIET) { pass = Passwords.generate() }
        Row(Modifier.fillMaxWidth(), Arrangement.End) { Btn("Sichern", Look.MAIN, enabled = target != null && pass.isNotEmpty()) { b.passwords.save(Login(Urls.origin(target!!), user.trim(), pass)); b.version++; add = false } }
    }
    if (help) Dialog42("Aus Google importieren", { help = false }) {
        T("1. Tippe auf „Google öffnen“ und melde dich an.\n2. Wähle dort „Passwörter exportieren“. Du bekommst eine CSV-Datei.\n3. Komm zurück und wähle die Datei hier aus.\n\nCSV-Dateien aus Enpass, Bitwarden und anderen gehen auch, wenn sie Spalten für Webseite, Benutzername und Passwort haben.", color = c.muted)
        Btn("Google öffnen", Look.SOFT, Modifier.fillMaxWidth()) { help = false; b.newTab("https://passwords.google.com/options", false) }
        Btn("CSV-Datei auswählen", Look.MAIN, Modifier.fillMaxWidth()) { a.openFile("text/*", "application/csv", "application/vnd.ms-excel", "application/octet-stream") { u ->
            help = false
            scope.launch {
                val r = withContext(Dispatchers.IO) { runCatching { Csv.passwords(a.contentResolver.openInputStream(u)!!.bufferedReader().readText()).also { if (it.valid) b.passwords.import(it.logins) } }.getOrNull() }
                b.version++
                if (r == null || !r.valid) b.say("In dieser Datei stehen keine Passwörter, die ich lesen kann.") else { b.say("${r.logins.size} Passwörter importiert" + if (r.skipped > 0) ", ${r.skipped} ausgelassen" else ""); leftover = u }
            }
        } }
    }
    leftover?.let { u -> Dialog42("CSV-Datei löschen?", { leftover = null }) { T("In der Datei stehen alle Passwörter lesbar für jeden. Du brauchst sie nicht mehr.", color = c.muted); Buttons("Behalten", "Datei löschen", true, { leftover = null }) { b.say(if (runCatching { DocumentsContract.deleteDocument(a.contentResolver, u) }.getOrDefault(false)) "Datei gelöscht" else "Ich darf die Datei nicht löschen. Bitte lösche sie in „Dateien“."); leftover = null } } }
}

// ---------- Einstellungen ----------
@Composable
private fun SettingsPage(b: Browser, a: MainActivity) {
    val s = b.settings; val v = b.version; var engine by remember { mutableStateOf(false) }; var clear by remember { mutableStateOf(false) }; val scope = rememberCoroutineScope()
    Head(b, "Einstellungen")
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp, 8.dp)) {
        val default = remember(v) { a.isDefault }
        if (!default) Group { Row42("Browse42 als Standardbrowser", "Links aus anderen Apps öffnen sich dann hier", Icons.globe, c.brand, onClick = { a.becomeDefault() }) { Ic(Icons.chev, 16.dp, c.muted) } }
        Group("Aussehen") {
            Column(Modifier.padding(16.dp, 14.dp), Arrangement.spacedBy(10.dp)) { T("Farben"); Segments(listOf("Wie System", "Hell", "Dunkel"), s.theme.value) { a.setTheme42(it) }; T("Startseite", Modifier.padding(top = 4.dp)); Segments(listOf("Panik", "Seriös"), if (s.panic.value) 0 else 1) { s.panic.value = it == 0 }
                T("Schriftgröße auf Webseiten", Modifier.padding(top = 4.dp)); val sizes = listOf(85, 100, 120, 150); Segments(sizes.map { "$it %" }, sizes.indexOf(s.textZoom.value)) { s.textZoom.value = sizes[it]; b.tabs.forEach { t -> t.web?.settings?.textZoom = sizes[it] } } }
        }
        Group("Deep Thought") { Row42("KI und Stimme", remember(v, b.talk.version) { b.talk.ai.source }, lead = { ThoughtMark(24.dp, false) }, onClick = { b.talk.open(); b.talk.setup = true }) { Ic(Icons.chev, 16.dp, c.muted) } }
        Group("Suchen") { Row42("Suchmaschine", s.engine.value.label, Icons.search, onClick = { engine = true }) { Ic(Icons.chev, 16.dp, c.muted) }; if (s.engine.value.suggest != null) SwitchRow("Suchvorschläge beim Tippen", "Dafür gehen deine Eingaben an ${s.engine.value.label}, nie aus privaten Tabs", on = s.suggest.value) { s.suggest.value = it } }
        Group("Schutz") {
            SwitchRow("Werbung und Tracker blockieren", b.filter?.let { "%,d Regeln".format(java.util.Locale.GERMAN, it.size) }, Icons.shield, s.adblock.value) { s.adblock.value = it }
            SwitchRow("Cookie-Banner automatisch ablehnen", "Stimmt niemals zu. Manche Banner lassen sich nicht ablehnen, die bleiben stehen.", on = s.cookieBanner.value) { s.cookieBanner.value = it }
            s.adblockOff.value.sorted().forEach { site -> Row42(site, "Werbung erlaubt") { IconBtn(Icons.close, "Ausnahme für $site entfernen", size = 17.dp, color = c.muted) { s.adblockOff.value -= site } } }
            Row42("Browserdaten löschen", "Verlauf, Cookies, Zwischenspeicher", Icons.trash, onClick = { clear = true })
        }
        Group("Passwörter") { SwitchRow("Passwörter merken", "Browse42 fragt nach dem Anmelden. Ausschalten, wenn du zum Beispiel Enpass benutzt.", Icons.key, s.savePasswords.value) { s.savePasswords.value = it }
            SwitchRow("Vor dem Einsetzen bestätigen", "Mit Fingerabdruck, Gesicht oder PIN. Danach fünf Minuten lang ohne Nachfrage.", on = s.lockFill.value) { if (it) s.lockFill.value = true else a.unlock("Schutz ausschalten", true) { s.lockFill.value = false } }
            Row42("Enpass oder anderer Passwort-Manager", "Öffnet die Android-Einstellung für automatisches Ausfüllen", onClick = { runCatching { a.startActivity(android.content.Intent(android.provider.Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE, Uri.parse("package:none"))) }.onFailure { b.say("Diese Einstellung gibt es auf deinem Handy nicht.") } }) { Ic(Icons.chev, 16.dp, c.muted) }
            s.neverSave.value.sorted().forEach { o -> Row42(Urls.bareHost(o), "Wird nie gemerkt") { IconBtn(Icons.close, "Ausnahme entfernen", size = 17.dp, color = c.muted) { s.neverSave.value -= o } } } }
        Group("Geräte") { Row42("Tabs und Verlauf abgleichen", if (b.sync.on) "Eingerichtet mit ${b.sync.mail}" else "Verschlüsselt über dein Postfach", Icons.screen, onClick = { b.screen = Screen.DEVICES }) { Ic(Icons.chev, 16.dp, c.muted) } }
        if (s.mailSpaces.value.isNotEmpty()) Group("Links aus Mail42") { s.mailSpaces.value.toSortedMap().forEach { (account, space) -> Column(Modifier.padding(16.dp, 12.dp), Arrangement.spacedBy(8.dp)) { T(account); Segments(listOf("Privat", "Klug"), if (space == Raum.KLUG) 1 else 0) { s.mailSpaces.value += account to if (it == 1) Raum.KLUG else Raum.PRIVAT } } } }
        Group("Tabs") { SwitchRow("Tabs beim Start wieder öffnen", on = s.restore.value) { s.restore.value = it } }
        val rights = remember(v) { b.store.permissions() }
        if (rights.isNotEmpty()) Group("Erlaubnisse") { rights.forEach { (o, k, ok) -> Row42(Urls.bareHost(o), "${kindName(k)}: ${if (ok) "erlaubt" else "verboten"}") { IconBtn(Icons.close, "Vergessen", size = 17.dp, color = c.muted) { b.store.removePermission(o, k); b.version++ } } } }
        Group("Über Browse42") {
            val chrome = remember { androidx.webkit.WebViewCompat.getCurrentWebViewPackage(a)?.versionName ?: "unbekannt" }
            Row42("Version ${BuildConfig.VERSION_NAME}", "Chromium $chrome, wird über den Play Store aktualisiert")
            if (b.update != null) Row42("Neue Version ${b.update} herunterladen", icon = Icons.update, tint = c.brand, onClick = { b.newTab(Browser.RELEASE + "Browse42.apk", false) }) else Row42("Nach neuer Version suchen", icon = Icons.update, onClick = { scope.launch { b.say(when (b.checkUpdate()) { true -> "Neue Version gefunden"; false -> "Du hast die neueste Version."; null -> "Das ließ sich gerade nicht prüfen." }) } })
        }
    }
    if (engine) Dialog42("Suchmaschine", { engine = false }) { Group { Engine.entries.forEach { e -> Row42(e.label, onClick = { s.engine.value = e; engine = false }) { if (e == s.engine.value) Box(Modifier.size(10.dp).clip(CircleShape).background(c.brand)) } } } }
    if (clear) ClearDialog(b) { clear = false }
}

/** Lesezeichen-Datei (HTML), wie sie Chrome, Firefox und Safari ausgeben. */
object BookmarkFile {
    private val tokens = Regex("<h3[^>]*>([\\s\\S]*?)</h3>|<a\\s[^>]*?href=\"([^\"]*)\"[^>]*>([\\s\\S]*?)</a>|<dl[^>]*>|</dl>", RegexOption.IGNORE_CASE)
    private fun plain(s: String) = s.replace(Regex("<[^>]+>"), "").replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&#39;", "'").replace("&amp;", "&").trim()
    fun parse(html: String): List<Bookmark> {
        val out = mutableListOf<Bookmark>(); val folders = ArrayDeque<String>(); var next = ""
        for (m in tokens.findAll(html)) { val t = m.value.lowercase(); when {
            t.startsWith("<h3") -> next = plain(m.groupValues[1])
            t.startsWith("<a") -> plain(m.groupValues[2]).let { u -> if (Urls.isWeb(u)) out += Bookmark(0, u, plain(m.groupValues[3]).ifEmpty { u }, folders.lastOrNull(String::isNotEmpty) ?: "") }
            t.startsWith("<dl") -> { folders.addLast(next); next = "" }
            else -> folders.removeLastOrNull()
        } }
        check(out.isNotEmpty() || "netscape-bookmark" in html.lowercase()); return out
    }
}
