package de.klug.mail42

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.focus.onFocusEvent
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.imePadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.CleanupAction
import de.klug.mail42.core.CleanupChoice
import de.klug.mail42.core.CleanupGroup
import de.klug.mail42.core.CleanupPlan
import de.klug.mail42.core.SidebarItem
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val Glut = Color(0xFFFF7A1A)
private val GlutHell = Color(0xFFFFB37A)

/**
 * Knopf „Mails mit KI aufräumen“ mit orangem Schein wie bei Big Thought (Kai, 06.12.2026).
 * Steht auf der Startseite, nur wenn eine KI bereit ist. Ein Vorschlag steht als zweite Zeile dabei,
 * darunter leise „Letztes Aufräumen rückgängig“.
 */
@Composable
fun CleanupButton(model: AppModel, modifier: Modifier = Modifier) {
    if (!model.aiReady) return
    val moving = model.playful
    val breathe = if (moving) {
        val t = rememberInfiniteTransition(label = "aufraeumen")
        t.animateFloat(0f, 1f, infiniteRepeatable(tween(2600, easing = LinearEasing), RepeatMode.Reverse), label = "atmen").value
    } else 0.5f
    val hint = model.cleanupHint
    Column(modifier) {
        Row(
            Modifier.fillMaxWidth()
                .drawBehind {
                    val strength = 0.45f + 0.3f * breathe
                    // weicher Schein rund um den Knopf
                    for (i in 3 downTo 1) {
                        val grow = i * 4.dp.toPx() * (0.8f + 0.4f * breathe)
                        drawRoundRect(
                            Glut.copy(alpha = 0.07f * strength * (4 - i)),
                            topLeft = androidx.compose.ui.geometry.Offset(-grow, -grow),
                            size = androidx.compose.ui.geometry.Size(size.width + 2 * grow, size.height + 2 * grow),
                            cornerRadius = CornerRadius(14.dp.toPx() + grow),
                        )
                    }
                }
                .clip(RoundedCornerShape(14.dp))
                .background(Brush.linearGradient(listOf(Color(0xFF1B120B), Color(0xFF0C0C0E))))
                .border(1.dp, Glut.copy(alpha = 0.35f + 0.25f * breathe), RoundedCornerShape(14.dp))
                .clickable { model.openCleanup(hint) }
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            BigThoughtMark(Modifier.size(26.dp), if (moving) breathe * 360f else 40f, if (moving) 0.6f + 0.4f * breathe else 0.9f)
            Column(Modifier.padding(start = 12.dp).weight(1f)) {
                T("Mails mit KI aufräumen", size = 15f, color = Color.White.copy(alpha = 0.94f), weight = FontWeight.SemiBold, maxLines = 1)
                T(hint?.text ?: "Vorschläge zum Löschen und Einsortieren", size = 12.5f, color = if (hint == null) Color(0xFF8A8A90) else GlutHell, maxLines = 2)
            }
        }
        if (model.cleanupLast.count > 0u) {
            T(
                "Letztes Aufräumen rückgängig", size = 12.5f, color = P.text3,
                modifier = Modifier.padding(top = 4.dp).clip(RoundedCornerShape(8.dp)).clickable { model.undoCleanup() }.padding(horizontal = 6.dp, vertical = 8.dp),
            )
        }
    }
}

/**
 * Der Funke von Big Thought oben in der schwarzen Leiste (Kai, 11.12.2026: statt der großen Karte in der
 * Seitenleiste). Er pulsiert weich; ein Tipp klappt die KI-Funktionen auf. Nur, wenn eine KI bereit ist.
 */
@Composable
fun AiSparkMenu(model: AppModel) {
    // Kai 13.12.2026: Stehen morgen Termine an, pulsiert der Funke orange im Nebel und links daneben steht kurz
    // „Morgen 2 Termine“. Antippen zeigt sie; danach lösen sich Text und Pulsieren auf (auch ohne KI).
    val day = model.tomorrow
    if (!model.aiReady && day == null) return
    var open by remember { mutableStateOf(false) }
    var showDay by remember { mutableStateOf(false) }
    val moving = model.playful && !model.animOff
    val t = rememberInfiniteTransition(label = "funke")
    val breathe = if (moving) t.animateFloat(0.55f, 1f, infiniteRepeatable(tween(if (day != null) 1100 else 2200), RepeatMode.Reverse), label = "atmen").value else 0.85f
    Row(verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.animation.AnimatedVisibility(
            visible = day != null,
            enter = androidx.compose.animation.fadeIn(Motion.spec()),
            exit = androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(if (Motion.off) 0 else 700)) +
                androidx.compose.animation.shrinkHorizontally(androidx.compose.animation.core.tween(if (Motion.off) 0 else 700)),
        ) {
            val n = day?.events?.size ?: 0
            T(if (n == 1) "Morgen 1 Termin" else "Morgen $n Termine", size = 12.5f, color = Color(0xFFFFB25C), maxLines = 1,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { showDay = true }.padding(horizontal = 6.dp, vertical = 6.dp))
        }
        Box {
            Box(
                Modifier.padding(start = 2.dp).clip(RoundedCornerShape(10.dp))
                    .clickable { if (model.tomorrow != null) showDay = true else open = true }
                    .padding(horizontal = 7.dp, vertical = 3.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (day != null) {
                    // Orangener Nebel hinter dem Funken, der mitatmet.
                    androidx.compose.foundation.Canvas(Modifier.size(34.dp)) {
                        val c = center
                        val r = size.minDimension / 2 * (0.75f + 0.25f * breathe)
                        drawCircle(androidx.compose.ui.graphics.Brush.radialGradient(
                            listOf(Color(0xFFFF8A1F).copy(alpha = 0.55f * breathe), Color(0xFFC2410C).copy(alpha = 0.18f * breathe), Color.Transparent), c, r), r, c)
                    }
                }
                BigThoughtMark(Modifier.size(24.dp), 0f, breathe, working = model.bigThinking)
            }
            Menu42(expanded = open, onDismissRequest = { open = false }) {
                val hint = model.cleanupHint
                if (model.aiReady) {
                    MenuItem("Mails mit KI aufräumen", Icons.Outlined.AutoAwesome) { open = false; model.openCleanup(hint) }
                    if (hint != null) {
                        T(hint.text, size = 12.5f, color = GlutHell, maxLines = 2, modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 6.dp).widthIn(max = 260.dp))
                    }
                    if (model.cleanupLast.count > 0u) {
                        MenuItem("Letztes Aufräumen rückgängig", Icons.AutoMirrored.Outlined.Undo) { open = false; model.undoCleanup() }
                    }
                    MenuItem("Big Thought fragen", Icons.Outlined.ChatBubbleOutline) { open = false; model.openBigThought(null) }
                }
            }
            Menu42(expanded = showDay, onDismissRequest = { showDay = false; model.tomorrowSeen() }) {
                val d = day
                T("Morgen", size = 12.5f, weight = FontWeight.SemiBold, color = Color(0xFFFFB25C),
                    modifier = Modifier.padding(start = 12.dp, end = 12.dp, top = 8.dp, bottom = 4.dp))
                for (ev in d?.events.orEmpty()) {
                    Column(
                        Modifier.widthIn(min = 220.dp, max = 300.dp).clip(RoundedCornerShape(12.dp))
                            .clickable { showDay = false; model.tomorrowSeen(); model.go(Screen.Calendar); model.openEvent(ev) }
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                    ) {
                        T(if (ev.allDay) "Ganztägig" else ev.timeLabel, size = 12f, color = P.text3, maxLines = 1)
                        T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 15f, weight = FontWeight.Medium, maxLines = 2, modifier = Modifier.padding(top = 1.dp))
                        if (ev.location.isNotBlank()) T(ev.location, size = 12.5f, color = P.text3, maxLines = 1)
                    }
                }
                T("Gesehen", size = 14f, weight = FontWeight.SemiBold, color = Color(0xFFFFB25C),
                    modifier = Modifier.padding(start = 6.dp, top = 2.dp, bottom = 6.dp).clip(RoundedCornerShape(8.dp))
                        .clickable { showDay = false; model.tomorrowSeen() }.padding(horizontal = 8.dp, vertical = 8.dp))
            }
        }
    }
}

/** Der gelegentliche Vorschlag als schmale Zeile über der Mailliste. */
@Composable
fun CleanupHintStrip(model: AppModel) {
    val hint = model.cleanupHint ?: return
    val p = P
    Row(
        Modifier.fillMaxWidth().background(p.surface).padding(start = 16.dp, end = 6.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(6.dp).clip(CircleShape).background(p.brand))
        T(hint.text, size = 13f, color = p.text2, maxLines = 2, modifier = Modifier.padding(start = 8.dp).weight(1f))
        T("Aufräumen", size = 13.5f, color = p.brand, weight = FontWeight.SemiBold,
            modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { model.openCleanup(hint) }.padding(horizontal = 8.dp, vertical = 10.dp))
        T("✕", size = 13f, color = p.text3,
            modifier = Modifier.clip(CircleShape).clickable { model.dismissCleanupHint() }.padding(horizontal = 10.dp, vertical = 10.dp))
    }
}

private val presets = listOf("7" to "7 Tage", "30" to "30 Tage", "90" to "3 Monate", "alt" to "Älter als 3 Monate", "alles" to "Alles")

/**
 * Der Ablauf fürs Handy: Zeitraum wählen, Big Thought sieht sich den Eingang an, Vorschläge je Gruppe
 * bestätigen (Löschen, Einsortieren mit Ordnerwahl, Archiv, Nichts tun), einzelne Mails abwählbar.
 * Es passiert nichts ohne Bestätigung; danach lässt sich alles zurücknehmen.
 */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun CleanupScreen(model: AppModel, from: Long, to: Long) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val zone = ZoneId.systemDefault()
    val fmt = remember { DateTimeFormatter.ofPattern("d.M.yyyy") }
    var start by remember { mutableStateOf(LocalDate.now().minusDays(30)) }
    var end by remember { mutableStateOf(LocalDate.now()) }
    var preset by remember { mutableStateOf("30") }
    // Kai 12.12.2026: eigener Wunsch in Worten, zusätzlich zu dem, was Big Thought von sich aus vorschlägt.
    var wish by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var plan by remember { mutableStateOf<CleanupPlan?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val action = remember { mutableStateMapOf<String, CleanupAction>() }
    val folderKey = remember { mutableStateMapOf<String, String>() }
    val folderName = remember { mutableStateMapOf<String, String>() }
    val skipped = remember { mutableStateListOf<Long>() }
    val open = remember { mutableStateListOf<String>() }
    val targets = remember { mutableStateMapOf<Long, List<SidebarItem>>() }

    fun choose(id: String) {
        preset = id
        val now = LocalDate.now()
        when (id) {
            "7" -> { start = now.minusDays(7); end = now }
            "30" -> { start = now.minusDays(30); end = now }
            "90" -> { start = now.minusDays(90); end = now }
            "alt" -> { start = LocalDate.of(1970, 1, 1); end = now.minusDays(90) }
            else -> { start = LocalDate.of(1970, 1, 1); end = now }
        }
    }

    suspend fun loadTargets(g: CleanupGroup) {
        if (targets.containsKey(g.accountId)) return
        val first = g.messageIds.firstOrNull() ?: return
        targets[g.accountId] = Core.call { it.moveTargets(first) }.getOrDefault(emptyList())
    }

    fun ask(a: Long, b: Long) {
        loading = true
        error = null
        scope.launch {
            Core.call { it.cleanupPlanWith(a, b, wish.trim()) }
                .onSuccess { found ->
                    action.clear(); folderKey.clear(); folderName.clear(); skipped.clear(); open.clear()
                    plan = found
                    for (g in found.groups) if (g.action == CleanupAction.MOVE) loadTargets(g)
                }
                .onFailure { error = it.message ?: "Die KI hat nicht geantwortet." }
            loading = false
        }
    }

    fun askRange() {
        val lo = minOf(start, end); val hi = maxOf(start, end)
        ask(lo.atStartOfDay(zone).toEpochSecond(), hi.plusDays(1).atStartOfDay(zone).toEpochSecond() - 1)
    }

    LaunchedEffect(Unit) {
        if (from != 0L || to != 0L) {
            start = Instant.ofEpochSecond(minOf(from, to)).atZone(zone).toLocalDate()
            end = minOf(Instant.ofEpochSecond(maxOf(from, to)).atZone(zone).toLocalDate(), LocalDate.now())
            preset = ""
            ask(minOf(from, to), maxOf(from, to))
        }
    }

    fun current(g: CleanupGroup) = action[g.key] ?: g.action
    fun folderOf(g: CleanupGroup) = (folderKey[g.key] ?: g.folderKey) to (folderName[g.key] ?: g.folderName)
    fun choices(): List<CleanupChoice> = plan?.groups.orEmpty().mapNotNull { g ->
        val a = current(g)
        val ids = g.messageIds.filter { it !in skipped }
        val folder = folderOf(g).first
        if (a == CleanupAction.KEEP || ids.isEmpty() || (a == CleanupAction.MOVE && folder.isEmpty())) null
        else CleanupChoice(ids, a, if (a == CleanupAction.MOVE) folder else "")
    }

    // Zurück: aus den Vorschlägen erst zurück zum Zeitraum, dann aus dem Aufräumen heraus.
    BackHandler(plan != null && !loading) { plan = null; error = null }

    // Kai, 12.12.2026: Die Tastatur deckte das Freitextfeld zu. Jetzt schrumpft die Seite über der Tastatur,
    // und das Feld rollt beim Antippen in Sicht.
    val wishView = remember { androidx.compose.foundation.relocation.BringIntoViewRequester() }
    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { if (plan != null && !loading) { plan = null; error = null } else model.back() }) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text)
            }
            T("Mails mit KI aufräumen", size = 18f, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(start = 4.dp))
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
            val shown = plan
            when {
                loading || model.options.view == "aufraeumen-denken" -> Thinking(model)
                shown == null -> {
                    T("Für welchen Zeitraum soll Big Thought den Eingang ansehen? Es schlägt vor, was gelöscht, einsortiert oder liegen gelassen wird. Es passiert nichts, bevor du bestätigst. Markierte Mails sortiert es mit ein, kennzeichnet sie aber deutlich mit ⚑ Achtung.",
                        size = 14f, color = p.text2)
                    Row(Modifier.padding(top = 16.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for ((id, title) in presets) Pill(title, preset == id) { choose(id) }
                    }
                    Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        DateBox("Von", start.format(fmt), Modifier.weight(1f)) {
                            android.app.DatePickerDialog(context, { _, y, m, d -> start = LocalDate.of(y, m + 1, d); preset = "" }, start.year, start.monthValue - 1, start.dayOfMonth).show()
                        }
                        DateBox("Bis", end.format(fmt), Modifier.weight(1f)) {
                            android.app.DatePickerDialog(context, { _, y, m, d -> end = LocalDate.of(y, m + 1, d); preset = "" }, end.year, end.monthValue - 1, end.dayOfMonth).show()
                        }
                    }
                    OnlyTo(model)
                    T("Eigener Wunsch (freiwillig)", size = 13f, color = p.text2, weight = FontWeight.Medium, modifier = Modifier.padding(top = 20.dp, bottom = 6.dp))
                    Box(
                        Modifier.fillMaxWidth().bringIntoViewRequester(wishView).heightIn(min = 96.dp).clip(RoundedCornerShape(12.dp)).background(p.surface)
                            .border(1.dp, p.separator, RoundedCornerShape(12.dp)).padding(horizontal = 14.dp, vertical = 12.dp),
                    ) {
                        if (wish.isEmpty()) T("z. B. „Rechnungen in den Ordner Buchhaltung, Newsletter von Zalando löschen, alles von der Telekom archivieren“",
                            size = 14f, color = p.text3)
                        androidx.compose.foundation.text.BasicTextField(
                            wish, { wish = it.take(1500) },
                            textStyle = androidx.compose.ui.text.TextStyle(color = p.text, fontSize = 15.sp),
                            cursorBrush = androidx.compose.ui.graphics.SolidColor(p.brand),
                            modifier = Modifier.fillMaxWidth().onFocusEvent { f ->
                                if (f.isFocused) scope.launch { kotlinx.coroutines.delay(350); wishView.bringIntoView() }
                            },
                        )
                    }
                    T("Big Thought richtet sich danach und zeigt dir vorher alles zum Prüfen. Neue Ordner legt es erst an, wenn du zustimmst.",
                        size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 6.dp))
                    error?.let { T(it, size = 14f, color = p.danger, modifier = Modifier.padding(top = 14.dp)) }
                    if (model.cleanupLast.count > 0u) {
                        Row(Modifier.padding(top = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                            T("Zuletzt: ${model.cleanupLast.label}", size = 13f, color = p.text2, modifier = Modifier.weight(1f))
                            T("Rückgängig", size = 14f, color = p.brand, weight = FontWeight.SemiBold,
                                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { model.back(); model.undoCleanup() }.padding(horizontal = 8.dp, vertical = 10.dp))
                        }
                    }
                }
                shown.groups.isEmpty() -> {
                    T(shown.note.ifEmpty { "Big Thought hat ${shown.checked} Mails angesehen und nichts gefunden, das weg kann. Der Eingang ist in diesem Zeitraum aufgeräumt." },
                        size = 15f, modifier = Modifier.padding(top = 8.dp))
                }
                else -> {
                    T("${shown.checked} Mails angesehen, ${shown.kept} bleiben liegen. Jede Karte ist eine Gruppe: Die Zahl rechts sagt, wie viele Mails dazugehören, „Mails zeigen“ listet sie. Ändere, was nicht passt. Von: ${shown.source}.", size = 13f, color = p.text2)
                    if (shown.note.isNotEmpty()) T(shown.note, size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 4.dp))
                    Column(Modifier.padding(top = 12.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        for (g in shown.groups) {
                            GroupCard(
                                g, current(g), folderOf(g).second, g.key in open, skipped, targets[g.accountId].orEmpty(),
                                onAction = { a -> action[g.key] = a; if (a == CleanupAction.MOVE) scope.launch { loadTargets(g) } },
                                onFolder = { f -> folderKey[g.key] = f.key; folderName[g.key] = f.title },
                                onToggleOpen = { if (g.key in open) open.remove(g.key) else open.add(g.key) },
                                onToggleMail = { id -> if (id in skipped) skipped.remove(id) else skipped.add(id) },
                            )
                        }
                    }
                }
            }
        }
        // Unten fest: der eine Knopf, der gerade dran ist.
        val shown = plan
        if (!loading) {
            val list = if (shown != null) choices() else emptyList()
            val deleteCount = list.filter { it.action == CleanupAction.DELETE }.sumOf { it.messageIds.size }
            val fileCount = list.filter { it.action != CleanupAction.DELETE }.sumOf { it.messageIds.size }
            Column(Modifier.fillMaxWidth().background(p.background).navigationBarsPadding().padding(16.dp)) {
                if (shown != null && shown.groups.isNotEmpty()) {
                    val parts = buildList {
                        if (deleteCount > 0) add(if (deleteCount == 1) "1 Mail in den Papierkorb" else "$deleteCount Mails in den Papierkorb")
                        if (fileCount > 0) add(if (fileCount == 1) "1 Mail einsortieren" else "$fileCount Mails einsortieren")
                    }
                    T(if (parts.isEmpty()) "So bleibt alles, wie es ist." else parts.joinToString(", ") + ". Lässt sich danach zurücknehmen.",
                        size = 13f, color = p.text2, modifier = Modifier.padding(bottom = 10.dp))
                }
                val label = when {
                    shown == null -> "Vorschläge holen"
                    list.isEmpty() -> "Schließen"
                    // Kai 12.12.2026: Auf dem Knopf steht genau, was passiert (jede Karte ist eine Gruppe vieler Mails).
                    else -> listOfNotNull(
                        if (deleteCount > 0) "$deleteCount löschen" else null,
                        if (fileCount > 0) "$fileCount einsortieren" else null,
                    ).joinToString(" · ").ifEmpty { "Aufräumen" }
                }
                Box(
                    Modifier.fillMaxWidth().height(50.dp).clip(RoundedCornerShape(14.dp))
                        .background(if (shown == null || list.isNotEmpty()) Glut else p.surface)
                        .clickable {
                            when {
                                shown == null -> askRange()
                                list.isEmpty() -> model.back()
                                else -> model.applyCleanup(list)
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) { T(label, size = 15.5f, weight = FontWeight.SemiBold, color = if (shown == null || list.isNotEmpty()) Color.White else p.text) }
            }
        }
    }
}

@Composable
private fun Thinking(model: AppModel) {
    val t = rememberInfiniteTransition(label = "denken")
    val spin by t.animateFloat(0f, 360f, infiniteRepeatable(tween(6000, easing = LinearEasing)), label = "drehen")
    val breathe by t.animateFloat(0f, 1f, infiniteRepeatable(tween(2200), RepeatMode.Reverse), label = "atmen")
    Column(
        Modifier.padding(top = 12.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.Black).padding(vertical = 48.dp, horizontal = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BigThoughtMark(Modifier.size(72.dp), if (model.playful) spin else 40f, if (model.playful) 0.6f + 0.4f * breathe else 0.9f, working = true)
        T("Big Thought sieht sich den Eingang an …", size = 15f, weight = FontWeight.SemiBold, color = Color.White, modifier = Modifier.padding(top = 16.dp))
        T("Das dauert je nach Menge einen Moment. Noch wird nichts verändert.", size = 13f, color = Color(0xFF8A8A90), modifier = Modifier.padding(top = 6.dp))
    }
}

@Composable
private fun Pill(text: String, on: Boolean, onClick: () -> Unit) {
    val p = P
    T(
        text, size = 14f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) Color.White else p.text, maxLines = 1,
        modifier = Modifier.clip(RoundedCornerShape(50)).background(if (on) Color(0xFF151517) else p.surface)
            .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 9.dp),
    )
}

@Composable
private fun DateBox(label: String, value: String, modifier: Modifier, onClick: () -> Unit) {
    val p = P
    Column(modifier.clip(RoundedCornerShape(12.dp)).border(1.dp, p.separator, RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp)) {
        T(label, size = 12.5f, color = p.text3)
        T(value, size = 15.5f, modifier = Modifier.padding(top = 2.dp))
    }
}

@Composable
private fun GroupCard(
    g: CleanupGroup,
    now: CleanupAction,
    folder: String,
    shown: Boolean,
    skipped: List<Long>,
    targets: List<SidebarItem>,
    onAction: (CleanupAction) -> Unit,
    onFolder: (SidebarItem) -> Unit,
    onToggleOpen: () -> Unit,
    onToggleMail: (Long) -> Unit,
) {
    val p = P
    val left = g.messageIds.count { it !in skipped }
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.surface).padding(14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            T(g.title, size = 15.5f, weight = FontWeight.SemiBold, maxLines = 1, color = if (now == CleanupAction.KEEP) p.text3 else p.text, modifier = Modifier.weight(1f, fill = false))
            T(if (left == 1) "  1 Mail" else "  $left Mails", size = 13f, weight = FontWeight.SemiBold,
                color = if (now == CleanupAction.DELETE) p.danger else p.text2)
        }
        T(g.accountName, size = 12f, color = p.text3, maxLines = 1)
        if (g.reason.isNotEmpty()) T(g.reason, size = 13.5f, color = p.text2, modifier = Modifier.padding(top = 4.dp))
        // Die vier Möglichkeiten; Einsortieren steht vorn, weil es auf dem Handy am meisten hilft.
        Row(Modifier.padding(top = 10.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            ActionChip("Einsortieren", now == CleanupAction.MOVE, p.brand) { onAction(CleanupAction.MOVE) }
            ActionChip("Löschen", now == CleanupAction.DELETE, p.danger) { onAction(CleanupAction.DELETE) }
            ActionChip("Archiv", now == CleanupAction.ARCHIVE, p.brand) { onAction(CleanupAction.ARCHIVE) }
            ActionChip("Nichts tun", now == CleanupAction.KEEP, Color(0xFF6E6E74)) { onAction(CleanupAction.KEEP) }
        }
        if (now == CleanupAction.MOVE) {
            var menu by remember { mutableStateOf(false) }
            Box(Modifier.padding(top = 10.dp)) {
                Row(
                    Modifier.clip(RoundedCornerShape(10.dp)).border(1.dp, p.separator, RoundedCornerShape(10.dp)).clickable { menu = true }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    T("nach ", size = 14f, color = p.text2)
                    T(folder.ifEmpty { "Ordner wählen" }, size = 14.5f, weight = FontWeight.Medium, color = if (folder.isEmpty()) p.brand else p.text, maxLines = 1)
                    T("  ▾", size = 13f, color = p.text3)
                }
                Menu42(expanded = menu, onDismissRequest = { menu = false }, containerColor = p.card, modifier = Modifier.heightIn(max = 420.dp)) {
                    if (targets.isEmpty()) DropdownMenuItem(text = { T("Ordner werden geladen …", size = 14f, color = p.text3) }, onClick = { menu = false })
                    for (f in targets) {
                        DropdownMenuItem(
                            text = { T("    ".repeat(f.depth.toInt()) + f.title, size = 15f, maxLines = 1) },
                            onClick = { onFolder(f); menu = false },
                        )
                    }
                }
            }
        }
        T(
            if (shown) "Mails verbergen" else "Mails zeigen", size = 13.5f, color = p.link,
            modifier = Modifier.padding(top = 6.dp).clip(RoundedCornerShape(8.dp)).clickable(onClick = onToggleOpen).padding(vertical = 8.dp, horizontal = 2.dp),
        )
        if (shown) {
            for ((id, line) in g.messageIds.zip(g.lines)) {
                val on = id !in skipped
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(8.dp)).clickable { onToggleMail(id) }.padding(horizontal = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier.size(20.dp).clip(RoundedCornerShape(5.dp))
                            .background(if (on) p.brand else Color.Transparent)
                            .border(1.5.dp, if (on) p.brand else p.text3, RoundedCornerShape(5.dp)),
                        contentAlignment = Alignment.Center,
                    ) { if (on) Icon(Icons.Outlined.Check, null, tint = Color.White, modifier = Modifier.size(15.dp)) }
                    T(line, size = 13.5f, color = if (on) p.text else p.text3, maxLines = 2, modifier = Modifier.padding(start = 10.dp))
                }
            }
        }
    }
}

@Composable
private fun ActionChip(text: String, on: Boolean, color: Color, onClick: () -> Unit) {
    val p = P
    T(
        text, size = 14f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) Color.White else p.text, maxLines = 1,
        modifier = Modifier.clip(RoundedCornerShape(10.dp)).background(if (on) color else p.background)
            .border(1.dp, if (on) color else p.separator, RoundedCornerShape(10.dp))
            .clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 9.dp),
    )
}

/**
 * „Nur Mails an“ (Kai 12.12.2026, Familienpostfach): je Konto mit mehreren Empfänger-Adressen die eigenen
 * anhaken. Die Wahl gilt gleich und bleibt gemerkt, auch für Big Thought und den Reiter „An mich“.
 */
@Composable
private fun OnlyTo(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    var lists by remember { mutableStateOf<List<Pair<de.klug.mail42.core.Account, List<de.klug.mail42.core.AddressCount>>>>(emptyList()) }
    var version by remember { mutableStateOf(0) }
    LaunchedEffect(model.accounts, version) {
        lists = model.accounts.mapNotNull { a ->
            val found = Core.call { it.recipientAddresses(a.id) }.getOrDefault(emptyList())
            if (found.size >= 2) a to found else null
        }
    }
    if (lists.isEmpty()) return
    T("Nur Mails an", size = 13f, color = p.text2, weight = FontWeight.Medium, modifier = Modifier.padding(top = 20.dp, bottom = 2.dp))
    T("Hak deine Adressen an. Mails an andere (z. B. die Familie) bleiben unberührt. Nichts angehakt = alle.",
        size = 12.5f, color = p.text3, modifier = Modifier.padding(bottom = 6.dp))
    for ((account, found) in lists) {
        if (lists.size > 1) T(account.label.ifBlank { account.email }, size = 12.5f, color = p.text2, modifier = Modifier.padding(top = 6.dp, bottom = 4.dp))
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (a in found.take(12)) {
                Pill("${a.address} (${a.count})", a.mine) {
                    val now = found.filter { it.mine }.map { it.address }.toMutableList()
                    if (a.mine) now.remove(a.address) else now.add(a.address)
                    scope.launch {
                        Core.call { it.setMyAddresses(account.id, now) }
                        version++
                        model.refreshAll()
                    }
                }
            }
        }
    }
}
