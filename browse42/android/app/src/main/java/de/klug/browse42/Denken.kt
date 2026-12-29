package de.klug.browse42

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val Ember = Color(0xFFFF7A1A); private val Amber = Color(0xFFFFB347); private val DeepRed = Color(0xFFB8321A); private val Cream = Color(0xFFF6EDE4)

/** Das Zeichen aus Mail42: glühender Kern, schräge Umlaufbahn und ein kleiner Gedankenfunke. Steht still, außer Deep Thought denkt. */
@Composable
fun ThoughtMark(size: Dp, busy: Boolean) {
    var spin = 40f; var breathe = .92f
    if (busy) { val t = rememberInfiniteTransition("zeichen"); val s by t.animateFloat(40f, 400f, infiniteRepeatable(tween(2600, easing = LinearEasing)), "bahn"); val g by t.animateFloat(.75f, 1f, infiniteRepeatable(tween(700), RepeatMode.Reverse), "glut"); spin = s; breathe = g }
    Canvas(Modifier.size(size)) {
        val r = this.size.minDimension / 2; if (r <= 0f) return@Canvas // Ein Verlauf mit Radius 0 lässt Android abstürzen.
        drawCircle(Brush.radialGradient(listOf(Ember.copy(alpha = .4f * breathe), Color.Transparent), center, r), r, center)
        val core = r * .42f * breathe; drawCircle(Brush.radialGradient(listOf(Color(0xFFFFE0B0), Ember, DeepRed), center, core), core, center)
        val tilt = Math.toRadians(-28.0); val a = r * .92f; val b = r * .36f
        fun at(deg: Double): Offset { val th = Math.toRadians(deg); val x = a * cos(th); val y = b * sin(th); return center + Offset((x * cos(tilt) - y * sin(tilt)).toFloat(), (x * sin(tilt) + y * cos(tilt)).toFloat()) }
        drawPath(Path().apply { for (i in 0..48) at(i * 7.5).let { if (i == 0) moveTo(it.x, it.y) else lineTo(it.x, it.y) } }, Amber.copy(alpha = .75f), style = Stroke(1.2.dp.toPx())); drawCircle(Color.White, 1.7.dp.toPx(), at(spin.toDouble()))
    }
}

/** Der wabernde orangene Nebel. Beim Nachdenken schneller und heller, im Gespräch leiser. */
@Composable
private fun Nebula(modifier: Modifier, busy: Boolean, quiet: Boolean) {
    val t = rememberInfiniteTransition("nebel"); val time by t.animateFloat(0f, (2 * Math.PI).toFloat(), infiniteRepeatable(tween(14000, easing = LinearEasing)), "zeit"); val pulse by t.animateFloat(.8f, 1f, infiniteRepeatable(tween(if (busy) 700 else 2600), RepeatMode.Reverse), "glut")
    val blobs = remember { List(7) { FloatArray(5) { Random.nextFloat() } } }
    Canvas(modifier.clipToBounds()) {
        val base = size.minDimension * .27f; if (base <= 0f) return@Canvas
        val glow = pulse * if (!quiet) 1f else if (busy) .8f else .42f
        fun cloud(p: Offset, r: Float, inner: Color, mid: Color? = null) = drawCircle(Brush.radialGradient(listOfNotNull(inner, mid, inner.copy(alpha = 0f)), p, r), r, p)
        cloud(center, base * 2.1f, DeepRed.copy(alpha = .28f * glow))
        blobs.forEachIndexed { i, b ->
            // Ganze Umläufe, damit der Übergang von Ende zu Anfang nicht springt.
            val ph = time * (1 + (b[0] * 2).toInt()) + b[1] * 6.28f; val d = base * (.18f + b[2] * .42f); val r = base * (.55f + b[3] * .55f) * (if (busy) 1.12f else 1f) * (.92f + .08f * sin(ph * 2))
            cloud(center + Offset(cos(ph) * d * 1.25f, sin(ph + i) * d * .75f), r, when (i % 3) { 0 -> Ember; 1 -> Amber; else -> DeepRed }.copy(alpha = (.3f + b[4] * .25f) * glow))
        }
        if (!quiet) cloud(center, base * .55f, Color(0xFFFFE7C2).copy(alpha = .55f * glow), Ember.copy(alpha = .18f))
    }
}

private fun inline(text: String) = buildAnnotatedString {
    var at = 0
    for (m in Regex("\\*\\*([^*\\n]+)\\*\\*|`([^`\\n]+)`|(?<![\\w*])\\*([^*\\s][^*\\n]*)\\*(?![\\w*])").findAll(text)) {
        append(text.substring(at, m.range.first)); at = m.range.last + 1
        if (m.groupValues[1].isNotEmpty()) withStyle(SpanStyle(fontWeight = FontWeight(600), color = Color.White)) { append(m.groupValues[1]) } else if (m.groupValues[3].isNotEmpty()) withStyle(SpanStyle(fontStyle = androidx.compose.ui.text.font.FontStyle.Italic)) { append(m.groupValues[3]) } else withStyle(SpanStyle(fontFamily = FontFamily.Monospace, color = Amber)) { append(m.groupValues[2]) }
    }
    append(text.substring(at))
}
@Composable
private fun Answer(text: String) {
    val style = TextStyle(fontFamily = Inter, fontSize = 16.sp, lineHeight = 24.sp, color = Cream)
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(9.dp)) {
        blocks(text).forEach { b -> when (b.kind) {
            Block.Kind.TEXT -> Text(inline(b.text), style = style); Block.Kind.TITLE -> Text(b.text, style = style.copy(fontWeight = FontWeight(600), color = Color.White))
            Block.Kind.ITEM -> Row { Text(b.mark, Modifier.widthIn(min = 20.dp).padding(end = 6.dp), style = style.copy(color = Amber)); Text(inline(b.text), style = style) }
            Block.Kind.CODE -> Text(b.text, Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color.White.copy(alpha = .07f)).horizontalScroll(rememberScrollState()).padding(12.dp), softWrap = false, style = style.copy(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp))
        } }
    }
}

private val WAIT = listOf("Deep Thought denkt nach …", "Rechnet …", "Wägt ab …", "Fast so weit …")
private val QUICK = listOf("Zusammenfassen" to "Fasse diese Seite kurz zusammen.", "Übersetzen" to "Übersetze den Inhalt dieser Seite ins Deutsche. Nur die Übersetzung, ohne Menüs und Fußzeilen.", "Einfach erklären" to "Erkläre den Inhalt dieser Seite in einfachen Worten.")
private val QUICK_SELECTION = listOf("Erklären" to "Erkläre mir diese Stelle.", "Übersetzen" to "Übersetze diese Stelle ins Deutsche.", "Prüfen" to "Stimmt das? Sag, was daran belegt, zweifelhaft oder falsch ist.")

@Composable
fun ThoughtScreen(b: Browser, a: MainActivity) = CompositionLocalProvider(LocalColors provides Dark) {
    val t = b.talk; val ai = t.ai; val v = t.version; val ready = remember(v) { ai.ready }; val setup = t.setup || !ready; val empty = t.turns.isEmpty() && t.error == null
    fun hear() { t.quiet(); a.hear("Frag Deep Thought") { said -> if (said == null) t.talking = false else { t.talking = true; t.ask(said) } } }
    var heard by remember { mutableIntStateOf(t.listenAgain) }; LaunchedEffect(t.listenAgain) { if (t.listenAgain != heard) { heard = t.listenAgain; delay(300); if (t.talking) hear() } }
    DisposableEffect(Unit) { onDispose { t.talking = false; t.quiet() } }
    Box(Modifier.fillMaxSize().background(Color(0xFF050302)).clickable(enabled = false) {}) {
        if (!setup) Nebula(Modifier.fillMaxSize(), t.busy, !empty)
        Column(Modifier.fillMaxSize().statusBarsPadding().windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars))) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                IconBtn(Icons.back, "Zurück", color = Color.White) { if (t.setup && ready) t.setup = false else b.screen = Screen.WEB }
                Column(Modifier.weight(1f).padding(start = 2.dp)) { T("DEEP THOUGHT", size = 13.sp, color = Color.White, weight = 600, spacing = 3.sp, lines = 1); T(remember(v) { ai.source }, size = 12.sp, color = Amber.copy(alpha = .8f), lines = 1) }
                if (!setup) {
                    val loud = remember(v) { ai.readAloud }
                    if (t.speaking) IconBtn(Icons.stop, "Vorlesen beenden", color = Ember) { t.talking = false; t.quiet() } else IconBtn(if (loud) Icons.sound else Icons.mute, if (loud) "Antworten werden vorgelesen" else "Antworten vorlesen", color = if (loud) Amber else Color.White.copy(alpha = .7f)) { ai.readAloud = !loud; t.version++ }
                    if (t.turns.isNotEmpty()) IconBtn(Icons.fresh, "Neues Gespräch", color = Color.White.copy(alpha = .8f)) { t.clear() }
                }
                IconBtn(Icons.gear, "KI und Stimme einrichten", color = if (setup) Amber else Color.White.copy(alpha = .7f)) { t.setup = !t.setup }
            }
            if (setup) ThoughtSetup(b, ready) { t.setup = false } else { Chat(b, a, Modifier.weight(1f)); Ask(b) { hear() } }
        }
    }
}

@Composable
private fun Chat(b: Browser, a: MainActivity, modifier: Modifier) {
    val t = b.talk; val list = rememberLazyListState(); var line by remember { mutableIntStateOf(0) }
    LaunchedEffect(t.busy) { while (t.busy) { delay(2000); line++ } }
    LaunchedEffect(t.turns.size) { if (t.turns.isNotEmpty()) list.animateScrollToItem(t.turns.lastIndex) }
    if (t.turns.isEmpty() && t.error == null) Box(modifier.fillMaxWidth().padding(28.dp), Alignment.BottomCenter) { T(if (t.page != null) "Frag mich etwas zu dieser Seite.\nOder zu allem anderen." else "Frag ruhig. Die Antwort dauert keine siebeneinhalb Millionen Jahre.", color = Color.White.copy(alpha = .62f), modifier = Modifier.widthIn(max = 320.dp)) }
    else LazyColumn(modifier.fillMaxWidth(), list, PaddingValues(18.dp, 10.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        itemsIndexed(t.turns) { i, turn ->
            if (turn.me) Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(5.dp), Alignment.End) {
                Box(Modifier.padding(start = 48.dp).clip(RoundedCornerShape(18.dp, 18.dp, 5.dp, 18.dp)).background(Color.White.copy(alpha = .12f)).padding(horizontal = 15.dp, vertical = 10.dp)) { T(turn.text, color = Color.White, size = 16.sp) }
                if (turn.note.isNotEmpty()) T(turn.note, size = 12.sp, color = Color.White.copy(alpha = .5f), lines = 1)
            } else Column(Modifier.fillMaxWidth()) {
                val busy = t.busy && i == t.turns.lastIndex
                if (turn.text.isEmpty()) T(WAIT[line % WAIT.size], color = Amber) else SelectionContainer { Answer(turn.text) }
                if (!busy && turn.text.isNotEmpty()) Row(Modifier.padding(top = 4.dp).offset(x = (-13).dp)) { IconBtn(Icons.copy, "Kopieren", size = 18.dp, box = 44.dp, color = Color.White.copy(alpha = .55f)) { a.copy(turn.text) }; IconBtn(Icons.sound, "Vorlesen", size = 18.dp, box = 44.dp, color = Color.White.copy(alpha = .55f)) { if (t.speaking) t.quiet() else t.speak(turn.text) } }
            }
        }
        if (t.busy && t.turns.lastOrNull()?.me == true) item { T("Liest die Seite …", color = Amber) }
        t.error?.let { e -> item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(DeepRed.copy(alpha = .28f)).padding(16.dp, 12.dp)) { T(e.message ?: "", color = Color.White); if (e.setup) Btn("KI einrichten", Look.QUIET) { t.error = null; t.setup = true } } } }
    }
}

@Composable
private fun Ask(b: Browser, hear: () -> Unit) {
    val t = b.talk; val page = t.page; val dim = Color.White.copy(alpha = .75f); val glass = Color.White.copy(alpha = .09f)
    @Composable fun Pill(modifier: Modifier = Modifier, on: Boolean = true, click: () -> Unit, content: @Composable RowScope.() -> Unit) = Row(modifier.heightIn(min = 44.dp).clip(CircleShape).background(if (on) glass else Color.Transparent).border(1.dp, Color.White.copy(alpha = .14f), CircleShape).clickable(role = Role.Button, onClick = click).padding(horizontal = 16.dp), Arrangement.spacedBy(9.dp), Alignment.CenterVertically, content)
    Column(Modifier.fillMaxWidth().padding(bottom = 10.dp), Arrangement.spacedBy(9.dp)) {
        val quick = if (t.busy) emptyList() else if (t.selection != null) QUICK_SELECTION else if (page != null) QUICK else emptyList()
        if (quick.isNotEmpty()) Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp), Arrangement.spacedBy(8.dp)) { quick.forEach { (l, q) -> Pill(click = { t.ask(q, true) }) { T(l, size = 14.sp, color = Color.White, weight = 500) } } }
        Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).clip(RoundedCornerShape(26.dp)).background(Color(0xFF17110D)).border(1.dp, Ember.copy(alpha = .4f), RoundedCornerShape(26.dp)).padding(6.dp)) {
            val sel = t.selection
            if (sel != null) Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(start = 12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { Ic(Icons.quote, 16.dp, Amber); T(sel.replace(Regex("\\s+"), " "), Modifier.weight(1f), 13.sp, dim, lines = 1); IconBtn(Icons.close, "Auswahl entfernen", size = 15.dp, box = 44.dp, color = dim) { t.selection = null } }
            else if (page != null) Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(20.dp)).clickable(role = Role.Switch) { t.withPage = !t.withPage }.semantics { contentDescription = if (t.withPage) "Diese Seite geht mit der Frage an die KI" else "Die Seite wird nicht mitgeschickt" }.padding(horizontal = 12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { Ic(Icons.file, 16.dp, if (t.withPage) Amber else dim.copy(alpha = .4f)); T(if (t.withPage) page.name else "Ohne diese Seite fragen", Modifier.weight(1f), 13.sp, dim.copy(alpha = if (t.withPage) .75f else .45f), lines = 1); Ic(if (t.withPage) Icons.close else Icons.plus, 14.dp, dim) }
            Row(verticalAlignment = Alignment.Bottom) {
                BasicTextField(t.draft, { t.draft = it }, Modifier.weight(1f).padding(start = 12.dp, top = 12.dp, bottom = 12.dp).semantics { contentDescription = "Frage" }, textStyle = TextStyle(fontFamily = Inter, fontSize = 16.sp, lineHeight = 22.sp, color = Color.White), cursorBrush = SolidColor(Ember), maxLines = 5, keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences)) { inner -> if (t.draft.isEmpty()) T("Frag Deep Thought …", size = 16.sp, color = Color.White.copy(alpha = .4f), lines = 1); inner() }
                if (t.draft.isBlank() && !t.busy) IconBtn(Icons.mic, "Sprechen", color = if (t.talking) Ember else dim, onClick = hear)
                val can = t.busy || t.draft.isNotBlank()
                Box(Modifier.size(46.dp).clip(CircleShape).background(if (can) Ember else glass).clickable(can, role = Role.Button) { if (t.busy) t.stop() else { val q = t.draft; t.draft = ""; t.ask(q) } }.semantics { contentDescription = if (t.busy) "Anhalten" else "Fragen" }, Alignment.Center) { Ic(if (t.busy) Icons.stop else Icons.arrowUp, 20.dp, if (can) Color.Black else Color.White.copy(alpha = .35f)) }
            }
        }
    }
}

@Composable
private fun ThoughtSetup(b: Browser, ready: Boolean, done: () -> Unit) {
    val t = b.talk; val ai = t.ai; val v = t.version; val all = Thought.Provider.entries; val scope = rememberCoroutineScope()
    var pick by remember { mutableStateOf(ai.provider ?: Thought.Provider.CLAUDE) }; var key by remember { mutableStateOf("") }; var url by remember { mutableStateOf(ai.ownUrl) }; var busy by remember { mutableStateOf(false) }; var error by remember { mutableStateOf("") }
    var names by remember { mutableStateOf<List<String>>(emptyList()) }; var choose by remember { mutableStateOf(false) }; var voice by remember { mutableStateOf(ai.voice) }; var voiceKey by remember { mutableStateOf("") }
    val own = pick == Thought.Provider.OWN; val has = remember(v, pick) { ai.hasKey(pick.id) }; val active = remember(v, pick) { ai.ready && ai.provider == pick }
    fun connect() { if (busy) return; busy = true; error = ""; scope.launch { val r = withContext(Dispatchers.IO) { runCatching { ai.connect(pick, key, url) } }; busy = false; key = ""; t.version++; r.onSuccess { names = it; t.error = null; done() }.onFailure { error = it.message ?: "Das hat nicht geklappt." } } }
    val plain = KeyboardOptions(KeyboardCapitalization.None, false)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp, 8.dp), Arrangement.spacedBy(12.dp)) {
        T("Welche KI soll antworten?", size = 21.sp, weight = 600); T("Du brauchst einen eigenen Schlüssel. Der Anbieter rechnet nach Verbrauch ab.", color = c.muted)
        all.chunked(2).forEach { row -> Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) { row.forEach { p -> Btn(p.label, if (p == pick) Look.MAIN else Look.SOFT, Modifier.weight(1f)) { pick = p; error = ""; key = "" } } } }
        if (own) Field(url, { url = it }, "http://192.168.1.20:11434/v1", options = plain.copy(keyboardType = KeyboardType.Uri))
        Field(key, { key = it }, if (has) "Schlüssel ist gespeichert" else if (own) "Schlüssel (falls nötig)" else "Schlüssel von ${pick.label}", secret = true, options = plain.copy(keyboardType = KeyboardType.Password)) { connect() }
        if (!own && !has) Btn("Schlüssel bei ${pick.label} holen", Look.QUIET) { b.newTab(pick.keyUrl, false) }
        if (error.isNotEmpty()) T(error, color = c.danger)
        Btn(if (busy) "Prüfe …" else if (active) "Neu verbinden" else "Verbinden", Look.MAIN, Modifier.fillMaxWidth(), enabled = !busy && (own && url.isNotBlank() || !own && (has || key.isNotBlank()))) { connect() }
        if (active) Group { Row42("Modell", ai.model(pick), onClick = { choose = true; if (names.isEmpty()) scope.launch { withContext(Dispatchers.IO) { runCatching { ai.models(pick) } }.onSuccess { names = it }.onFailure { error = it.message ?: "" } } }) { Ic(Icons.chev, 16.dp, c.muted) } }
        T("Stimme zum Vorlesen", Modifier.padding(top = 10.dp), 13.sp, c.muted, 500)
        val voices = Thought.Voice.entries; Segments(voices.map { it.label }, voices.indexOf(voice)) { voice = voices[it]; if (voice == Thought.Voice.DEVICE || ai.hasKey(voice.id)) { ai.voice = voice; t.version++ } }
        if (voice != Thought.Voice.DEVICE && !remember(v, voice) { ai.hasKey(voice.id) }) { Field(voiceKey, { voiceKey = it }, "Schlüssel von ${voice.label}", secret = true, options = plain); Btn("Stimme sichern", enabled = voiceKey.isNotBlank()) { ai.setKey(voice.id, voiceKey); ai.voice = voice; voiceKey = ""; t.version++ } }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.spacedBy(8.dp)) { if (ready) Btn("Fertig", onClick = done); if (has) Btn("Schlüssel löschen", Look.QUIET) { ai.forget(pick); t.version++ } }
        T("Der Schlüssel liegt verschlüsselt auf diesem Handy. Eine Seite geht erst an die KI, wenn du fragst.", Modifier.padding(bottom = 16.dp), 13.sp, c.muted)
    }
    if (choose) Dialog42("Modell", { choose = false }) { Group { (listOf(ai.model(pick)) + names).distinct().forEach { m -> Row42(m, onClick = { ai.setModel(m); t.version++; choose = false }) { if (m == ai.model(pick)) Box(Modifier.size(10.dp).clip(CircleShape).background(c.brand)) } } } }
}
