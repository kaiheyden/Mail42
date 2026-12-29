@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package de.klug.browse42

import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable
fun Root(b: Browser, a: MainActivity) {
    val full = b.fullscreen
    LaunchedEffect(full != null) { a.fullscreen(full != null) }
    val tab = b.active
    LaunchedEffect(tab?.isPrivate) { a.secret(tab?.isPrivate == true) }
    val ime = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    BackHandler { if (!b.back()) a.moveTaskToBack(true) }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal)).statusBarsPadding().windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars))) {
            Box(Modifier.weight(1f).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(c.page)) {
                if (tab != null) Page(b, tab)
                b.offer?.takeIf { it.tab === tab && ime }?.let { OfferBar(b, it, Modifier.align(Alignment.BottomCenter)) }
            }
            // Dunkle Leiste, unabhängig von Hell und Dunkel: wie der Kopf von Mail42.
            CompositionLocalProvider(LocalColors provides Dark) { if (b.finding) FindBar(b) else if (!ime || b.editing) Bar(b, a, tab) }
        }
        AnimatedVisibility(b.editing, enter = fadeIn(tween(120)), exit = fadeOut(tween(120))) { Edit(b, a) }
        AnimatedVisibility(b.screen != Screen.WEB, enter = fadeIn(tween(160)) + slideInVertically(tween(200)) { it / 12 }, exit = fadeOut(tween(140)) + slideOutVertically(tween(160)) { it / 12 }) {
            var last by remember { mutableStateOf(b.screen) }; if (b.screen != Screen.WEB) last = b.screen
            Screens(b, a, last)
        }
        Sheets(b, a)
        Dialogs()
        full?.let { f -> AndroidView({ FrameLayout(it).apply { setBackgroundColor(android.graphics.Color.BLACK) } }, Modifier.fillMaxSize(), update = { box -> if (f.first.parent !== box) { (f.first.parent as? ViewGroup)?.removeView(f.first); box.removeAllViews(); box.addView(f.first) } }) }
        ToastBar(b, Modifier.align(Alignment.BottomCenter))
    }
}

@Composable
private fun ToastBar(b: Browser, modifier: Modifier) {
    var last by remember { mutableStateOf<Toast?>(null) }; b.toast?.let { last = it }
    AnimatedVisibility(b.toast != null, modifier.windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars)).padding(bottom = 76.dp, start = 16.dp, end = 16.dp), enter = fadeIn() + slideInVertically { it / 2 }, exit = fadeOut()) {
        last?.let { t ->
            Row(Modifier.clip(RoundedCornerShape(24.dp)).background(Color(0xFF2E2E2C)).padding(start = 20.dp, end = if (t.action == null) 20.dp else 6.dp).heightIn(min = 48.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                T(t.text, Modifier.weight(1f, false).padding(vertical = 10.dp), 14.sp, Dark.text, lines = 2)
                if (t.action != null) Box(Modifier.clip(CircleShape).clickable { b.toast = null; t.action.invoke() }.padding(14.dp, 11.dp)) { T(t.label ?: "", size = 14.sp, color = Dark.brand, weight = 600) }
            }
        }
    }
}

// ---------- Seite ----------
@Composable
private fun Page(b: Browser, tab: Tab) {
    when {
        tab.url.isEmpty() -> Start(b, tab)
        tab.crashed -> Problem("Die Seite ist abgestürzt", "Das kann passieren, wenn eine Seite sehr viel Speicher braucht.", "Neu laden") { b.reload(tab) }
        else -> {
            AndroidView({ FrameLayout(it) }, Modifier.fillMaxSize(), update = { box -> val w = tab.web; if (box.getChildAt(0) !== w) { box.removeAllViews(); if (w != null) { (w.parent as? ViewGroup)?.removeView(w); box.addView(w) } } })
            tab.error?.let { (code, text) -> ErrorPage(b, tab, code, text) }
            val pull by animateFloatAsState(tab.pull, tween(if (tab.pull > 0) 0 else 180), label = "ziehen")
            if (pull > .02f) Box(Modifier.fillMaxWidth().padding(top = (pull * 44).dp), Alignment.TopCenter) { Box(Modifier.size(42.dp).alpha(pull.coerceAtMost(1f)).clip(CircleShape).background(c.card).border(1.dp, c.line, CircleShape), Alignment.Center) { Ic(Icons.reload, 20.dp, if (pull >= 1f) c.brand else c.muted, Modifier.rotate(pull * 270)) } }
        }
    }
}
@Composable
private fun Problem(title: String, text: String, button: String, code: String = "", onClick: () -> Unit) = Column(Modifier.fillMaxSize().background(c.page).verticalScroll(rememberScrollState()).padding(28.dp), Arrangement.Center, Alignment.CenterHorizontally) {
    T("42", size = 64.sp, weight = 700, family = Grotesk, spacing = (-3).sp, color = c.strong)
    T(title, Modifier.padding(top = 18.dp), 22.sp, weight = 600); T(text, Modifier.padding(top = 10.dp, bottom = 24.dp).widthIn(max = 380.dp), color = c.muted); Btn(button, Look.MAIN, onClick = onClick)
    if (code.isNotEmpty()) T(code, Modifier.padding(top = 22.dp), 12.sp, c.muted)
}
@Composable
private fun ErrorPage(b: Browser, tab: Tab, code: Int, text: String) {
    val host = Urls.bareHost(tab.url); val low = text.lowercase()
    val (title, sub) = when {
        "internet_disconnected" in low -> "Kein Internet" to "Prüfe WLAN oder mobile Daten."
        code == android.webkit.WebViewClient.ERROR_HOST_LOOKUP -> "Seite nicht gefunden" to "$host gibt es nicht, oder du hast gerade kein Internet. Ist die Adresse richtig geschrieben?"
        code == android.webkit.WebViewClient.ERROR_CONNECT -> "Keine Verbindung" to "$host antwortet nicht."
        code == android.webkit.WebViewClient.ERROR_TIMEOUT -> "Das dauert zu lange" to "$host hat nicht rechtzeitig geantwortet."
        code == android.webkit.WebViewClient.ERROR_FAILED_SSL_HANDSHAKE || "ssl" in low || "cert" in low -> "Keine sichere Verbindung" to "$host und Browse42 konnten sich nicht sicher verbinden."
        code == android.webkit.WebViewClient.ERROR_REDIRECT_LOOP -> "Die Seite dreht sich im Kreis" to "$host leitet immer wieder auf sich selbst um."
        else -> "Das hat nicht geklappt" to "$host lässt sich gerade nicht laden."
    }
    Problem(if (b.settings.panic.value) title else title, sub, "Noch einmal versuchen", text.removePrefix("net::")) { b.reload(tab) }
}

// ---------- Startseite ----------
@Composable
private fun Start(b: Browser, tab: Tab) {
    val move by rememberInfiniteTransition("licht").animateFloat(0f, 1f, infiniteRepeatable(tween(26000, easing = LinearEasing), RepeatMode.Reverse), "licht")
    val dark = c.dark; var edit by remember { mutableStateOf(false) }; var tile by remember { mutableStateOf<Int?>(null) }
    val tiles = remember(b.version) { b.tiles() }
    Box(Modifier.fillMaxSize().background(c.page)) {
        Canvas(Modifier.fillMaxSize()) {
            val r = size.minDimension * .85f; val mid = Offset(size.width / 2, size.height * .38f); val k = if (tab.isPrivate) .5f else 1f
            fun glow(color: Color, dx: Float, dy: Float) { val p = mid + Offset(dx * size.width, dy * size.height); drawCircle(Brush.radialGradient(0f to color, .5f to color.copy(alpha = color.alpha * .38f), 1f to color.copy(alpha = 0f), center = p, radius = r), r, p) }
            glow(Color(0xFF468CFF).copy(alpha = (if (dark) .26f else .15f) * k), -.32f + .2f * move, -.08f + .1f * move); glow(Color(0xFFFF8A1F).copy(alpha = (if (dark) .24f else .15f) * k), .34f - .18f * move, .12f - .1f * move)
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.fillMaxHeight(.16f).heightIn(min = 90.dp))
            if (tab.isPrivate) {
                Ic(Icons.mask, 64.dp); T("Inkognito", Modifier.padding(top = 10.dp), 30.sp, weight = 600, family = Grotesk)
                T("Verlauf, Cookies und Eingaben verschwinden, sobald du den letzten Inkognito-Tab schließt. Downloads und Lesezeichen bleiben. Für dein WLAN, deinen Anbieter und die Webseiten bist du nicht unsichtbar.", Modifier.padding(top = 12.dp, bottom = 26.dp).widthIn(max = 400.dp), 14.sp, c.muted)
            } else { T("42", size = 104.sp, weight = 700, family = Grotesk, spacing = (-6).sp); T(if (tab.space == Raum.KLUG) "KLUG" else "BROWSE42", Modifier.padding(top = 2.dp, bottom = 32.dp), 11.sp, if (tab.space == Raum.KLUG) c.brand else c.muted, spacing = 5.sp) }
            Row(Modifier.widthIn(max = 520.dp).fillMaxWidth().height(56.dp).clip(CircleShape).background(c.card).border(1.dp, c.line, CircleShape).clickable(role = Role.Button) { b.editing = true }.semantics { contentDescription = "Suchen oder Adresse eingeben" }.padding(horizontal = 20.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) { Ic(Icons.search, 19.dp, c.muted); T("Suchen oder Adresse eingeben", size = 16.sp, color = c.muted, lines = 1) }
            if (!tab.isPrivate) {
                Column(Modifier.widthIn(max = 520.dp).padding(top = 26.dp), Arrangement.spacedBy(4.dp)) {
                    val all = tiles.map<Tile, Tile?> { it } + if (edit) listOf(null) else emptyList()
                    all.chunked(4).forEachIndexed { y, row -> Row(Modifier.fillMaxWidth()) {
                        row.forEachIndexed { x, t -> val i = y * 4 + x
                            Box(Modifier.weight(1f)) {
                                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).combinedClickable(onLongClick = { edit = true }) { if (t == null) tile = -1 else if (edit) tile = i else b.load(t.url, true) }.padding(vertical = 11.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                                    if (t != null) SiteIcon(t.url, 54.dp, true, t.title) else Box(Modifier.size(54.dp).clip(RoundedCornerShape(16.dp)).border(1.dp, c.strong, RoundedCornerShape(16.dp)), Alignment.Center) { Ic(Icons.plus, color = c.muted) }
                                    T(t?.title ?: "Neu", size = 12.sp, color = c.muted, lines = 1)
                                }
                                if (edit && t != null) Box(Modifier.align(Alignment.TopEnd).size(40.dp).clip(CircleShape).clickable { b.saveTiles(tiles.filterIndexed { n, _ -> n != i }) }.semantics { contentDescription = "${t.title} entfernen" }, Alignment.Center) { Box(Modifier.size(22.dp).clip(CircleShape).background(c.text), Alignment.Center) { Ic(Icons.close, 13.dp, c.page) } }
                            }
                        }
                        repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
                    } }
                }
                Btn(if (edit) "Fertig" else "Anpassen", if (edit) Look.SOFT else Look.QUIET, Modifier.padding(top = 10.dp)) { edit = !edit }
                if (b.settings.panic.value) T("Keine Panik.", Modifier.padding(top = 18.dp, bottom = 20.dp), 13.sp, c.muted)
            }
        }
        tile?.let { i -> TileDialog(b, tiles, i) { tile = null } }
    }
}
@Composable
private fun TileDialog(b: Browser, tiles: List<Tile>, i: Int, close: () -> Unit) {
    val old = tiles.getOrNull(i); var name by remember { mutableStateOf(old?.title ?: "") }; var url by remember { mutableStateOf(old?.url ?: "") }
    val target = Urls.resolve(url, b.settings.engine.value)?.takeIf { !it.search }?.url
    fun save() { if (target != null) { val t = Tile(name.trim().ifEmpty { Urls.pretty(target).substringBefore('/') }.take(40), target); b.saveTiles(if (old == null) tiles + t else tiles.mapIndexed { n, x -> if (n == i) t else x }); close() } }
    Dialog42(if (old == null) "Neue Kachel" else "Kachel ändern", close) {
        Field(url, { url = it }, "Adresse", options = KeyboardOptions(KeyboardCapitalization.None, false, KeyboardType.Uri)); Field(name, { name = it }, "Name") { save() }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.End)) {
            if (i > 0) Btn("Nach vorn", Look.QUIET) { b.saveTiles(tiles.toMutableList().apply { add(i - 1, removeAt(i)) }); close() }
            Btn("Sichern", Look.MAIN, enabled = target != null) { save() }
        }
    }
}

// ---------- Leiste unten ----------
@Composable
private fun Bar(b: Browser, a: MainActivity, tab: Tab?) {
    val url = tab?.url ?: ""
    Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 6.dp).barSwipe({ b.neighbour(it) }) { b.shoot(); b.screen = Screen.TABS }, verticalAlignment = Alignment.CenterVertically) {
        val pill = RoundedCornerShape(23.dp)
        Box(Modifier.weight(1f).padding(start = 4.dp).height(46.dp).clip(pill).background(c.surface)) {
            val p by animateFloatAsState(if (tab?.loading == true) tab.progress / 100f else 1f, tween(200), label = "laden")
            if (tab?.loading == true && url.isNotEmpty()) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(p).height(2.dp).background(c.brand))
            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                val broken = url.isNotEmpty() && b.certificates.any { it.startsWith(Urls.host(url)) }; val http = url.startsWith("http:") && !Urls.isLocal(Urls.host(url))
                if (url.isEmpty()) Box(Modifier.size(44.dp), Alignment.Center) { Ic(if (tab?.isPrivate == true) Icons.mask else Icons.search, 18.dp, c.muted) }
                else IconBtn(if (broken || http || tab?.error != null) Icons.warn else if (tab?.isPrivate == true) Icons.mask else if (tab?.shield == true) Icons.shield else Icons.lock, "Infos zur Seite", color = if (broken || http) c.brand else c.muted, size = 18.dp, box = 44.dp) { b.site = true }
                Box(Modifier.weight(1f).fillMaxHeight().clickable(role = Role.Button) { b.editing = true }.semantics { contentDescription = if (url.isEmpty()) "Suchen oder Adresse eingeben" else "Adresse ${Urls.pretty(url)}" }, Alignment.CenterStart) {
                    if (url.isEmpty()) T("Suchen oder Adresse eingeben", size = 15.sp, color = c.muted, lines = 1) else {
                        val text = Urls.pretty(url); val host = text.substringBefore('/')
                        Text(buildAnnotatedString { append(host); withStyle(SpanStyle(color = c.muted)) { append(text.removePrefix(host)) } }, color = c.text, style = TextStyle(fontFamily = Inter, fontSize = 15.sp), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    }
                }
                if (tab != null && (tab.readable || tab.reading) && !tab.loading) IconBtn(Icons.read, if (tab.reading) "Lesemodus schließen" else "Lesemodus", size = 19.dp, box = 42.dp, color = if (tab.reading) c.brand else c.muted) { b.lesen.toggle(tab) }
                // Neu laden geht durch Ziehen und im Menü, dafür ist hier Platz für Deep Thought.
                if (url.isNotEmpty() && tab?.loading == true) IconBtn(Icons.close, "Anhalten", size = 18.dp, box = 44.dp, color = c.muted) { tab.web?.stopLoading(); tab.progress = 100 }
                Box(Modifier.size(46.dp).clip(CircleShape).clickable(role = Role.Button) { b.talk.open() }.semantics { contentDescription = "Deep Thought" }, Alignment.Center) { ThoughtMark(26.dp, b.talk.busy) }
            }
        }
        val count = b.tabs.count { it.group == tab?.group }
        Box(Modifier.size(48.dp).clip(CircleShape).combinedClickable(role = Role.Button, onLongClick = { b.newTab() }) { b.shoot(); b.screen = Screen.TABS }.semantics { contentDescription = "$count Tabs, Bereich ${Raum.name(tab?.group ?: Raum.PRIVAT)}" }, Alignment.Center) { Box(Modifier.size(24.dp).border(1.8.dp, c.text, RoundedCornerShape(7.dp)), Alignment.Center) { T(if (count > 99) "∞" else "$count", size = 11.sp, weight = 600) } }
        Box { IconBtn(Icons.more, "Menü") { b.menu = true }; if (b.update != null) Box(Modifier.align(Alignment.TopEnd).padding(10.dp).size(8.dp).clip(CircleShape).background(c.brand)) }
    }
}
@Composable
private fun FindBar(b: Browser) {
    var q by remember { mutableStateOf("") }; val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    Row(Modifier.fillMaxWidth().padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Field(q, { q = it; b.find(it) }, "Auf der Seite suchen", Modifier.weight(1f).padding(start = 4.dp).focusRequester(focus), options = KeyboardOptions(imeAction = ImeAction.Search)) { b.active?.web?.findNext(true) }
        if (q.isNotEmpty()) T("${b.found.first}/${b.found.second}", Modifier.padding(start = 10.dp), 13.sp, c.muted)
        IconBtn(Icons.up, "Voriger Treffer", b.found.second > 0) { b.active?.web?.findNext(false) }; IconBtn(Icons.dn, "Nächster Treffer", b.found.second > 0) { b.active?.web?.findNext(true) }; IconBtn(Icons.close, "Suche schließen") { b.stopFind() }
    }
}
@Composable
private fun OfferBar(b: Browser, o: Offer, modifier: Modifier) = CompositionLocalProvider(LocalColors provides Dark) {
    LazyRow(modifier.fillMaxWidth().background(Color.Black).padding(vertical = 6.dp), contentPadding = PaddingValues(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(o.entries) { e -> Chip(Icons.key, e.username.ifEmpty { "Ohne Namen" }, if (e.other) e.host else null) { b.fill(o, e) } }
        if (o.code) item { Chip(Icons.key, "Code aus Mail holen", "Nur vom passenden Absender") { b.fetchCode(o) } }
        if (o.fresh != null) item { Chip(Icons.key, "Sicheres Passwort", o.fresh) { b.fill(o, null) } }
    }
}
@Composable
private fun Chip(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, sub: String?, onClick: () -> Unit) = Row(Modifier.heightIn(min = 46.dp).clip(RoundedCornerShape(16.dp)).background(c.surface).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 5.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { Ic(icon, 18.dp, c.brand); Column { T(text, size = 14.sp, weight = 500, lines = 1); if (sub != null) T(sub, size = 12.sp, color = c.muted, lines = 1) } }

// ---------- Adresse eingeben ----------
@Composable
private fun Edit(b: Browser, a: MainActivity) {
    val url = b.active?.url ?: ""; var value by remember { mutableStateOf(TextFieldValue(url, TextRange(0, url.length))) }; val focus = remember { FocusRequester() }; val fm = LocalFocusManager.current
    var list by remember { mutableStateOf<List<Suggestion>>(emptyList()) }; val text = value.text; val touched = text != url
    fun close() { fm.clearFocus(); b.editing = false }
    fun take(s: Suggestion) { fm.clearFocus(); b.editing = false; if (s.tab != null) b.select(s.tab) else b.load(s.url, s.typed) }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BackHandler { close() }
    LaunchedEffect(text) {
        if (!touched || text.isBlank()) { list = emptyList(); return@LaunchedEffect }
        val near = withContext(Dispatchers.IO) { b.local(text) }; list = near
        delay(120); val far = b.remote(text.trim()); if (far.isNotEmpty()) list = near.take(1) + far.filter { f -> near.none { it.text.equals(f.text, true) } }.take(4) + near.drop(1)
    }
    Column(Modifier.fillMaxSize().background(c.page).statusBarsPadding().windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars))) {
        // Das Beste steht unten, direkt über dem Daumen.
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), reverseLayout = true, contentPadding = PaddingValues(vertical = 8.dp)) {
            if (!touched && url.isNotEmpty()) item { Row42(b.active?.name ?: "", Urls.pretty(url), lead = { SiteIcon(url) }) { IconBtn(Icons.copy, "Adresse kopieren") { a.copy(url); close() }; IconBtn(Icons.share, "Teilen") { close(); a.share(url, b.active?.title ?: "") } } }
            items(list) { s ->
                val icon = when (s.kind) { Kind.SEARCH -> Icons.search; Kind.URL -> Icons.globe; Kind.TAB -> Icons.tab; Kind.BOOKMARK -> Icons.star; Kind.HISTORY -> Icons.clock }
                Row42(s.text, s.sub, icon, onClick = { take(s) }) { if (s.kind == Kind.SEARCH) IconBtn(Icons.up, "Übernehmen", color = c.muted) { value = TextFieldValue(s.text + " ", TextRange(s.text.length + 1)) } }
            }
        }
        Row(Modifier.fillMaxWidth().padding(10.dp).heightIn(min = 54.dp).clip(RoundedCornerShape(27.dp)).background(c.card).border(1.dp, c.strong, RoundedCornerShape(27.dp)), verticalAlignment = Alignment.CenterVertically) {
            IconBtn(Icons.back, "Schließen", color = c.muted) { close() }
            BasicTextField(value, { value = it }, Modifier.weight(1f).focusRequester(focus).semantics { contentDescription = "Adresse eingeben" }, singleLine = true, textStyle = TextStyle(fontFamily = Inter, fontSize = 16.sp, color = c.text), cursorBrush = SolidColor(c.brand),
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, false, KeyboardType.Uri, ImeAction.Go), keyboardActions = KeyboardActions(onGo = { if (text.isNotBlank()) { fm.clearFocus(); b.editing = false; b.go(text) } })) { inner -> Box { if (text.isEmpty()) T("Suchen oder Adresse eingeben", size = 16.sp, color = c.muted, lines = 1); inner() } }
            if (text.isNotEmpty()) IconBtn(Icons.close, "Leeren", color = c.muted, size = 18.dp) { value = TextFieldValue("") }
        }
    }
}
