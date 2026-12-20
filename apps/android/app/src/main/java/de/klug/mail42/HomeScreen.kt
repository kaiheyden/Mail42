package de.klug.mail42

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.draw.drawBehind
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.ui.text.withStyle
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.animation.core.VectorConverter
import kotlinx.coroutines.launch
import kotlin.math.roundToInt
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.zIndex
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.OpenInFull
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.HomeSize
import de.klug.mail42.core.HomeWidget
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Die „42“ mit Umlaufbahn. Während Deep Thought arbeitet, kreist ein Lichtpunkt. Antippen öffnet das Spiel. */
@Composable
fun OrbitLogo(active: Boolean, size: Dp = 30.dp, color: Color = P.text, onClick: () -> Unit) {
    val p = P
    val motion = rememberInfiniteTransition(label = "bahn")
    val turn by motion.animateFloat(
        0f, 1f, infiniteRepeatable(tween(1600, easing = LinearEasing), RepeatMode.Restart), label = "punkt",
    )
    val breathe by motion.animateFloat(
        0.55f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "glut",
    )
    // Holt Mail42 gerade Mails, dreht sich der Kreis und glüht leicht rot (wie Deep Thought beim Rechnen).
    val glow by animateFloatAsState(if (active) 1f else 0f, tween(Motion.MS), label = "an")
    Box(
        Modifier.size(size).drawBehind {
            if (glow > 0f) {
                drawCircle(
                    Brush.radialGradient(
                        listOf(p.brand.copy(alpha = 0.42f * glow * breathe), p.brand.copy(alpha = 0.12f * glow * breathe), Color.Transparent),
                        center = center, radius = this.size.minDimension * 0.95f,
                    ),
                    radius = this.size.minDimension * 0.95f,
                )
            }
        }.clip(CircleShape).clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val r = this.size.minDimension / 2 - 2.dp.toPx()
            drawCircle(color.copy(alpha = 0.28f * (1f - glow) + 0.12f * glow), radius = r, style = Stroke(1.dp.toPx()))
            if (glow > 0f) {
                // Ein roter Bogen, der ausläuft und mitdreht.
                rotate(turn * 360f) {
                    drawArc(
                        Brush.sweepGradient(listOf(Color.Transparent, p.brand.copy(alpha = glow), Color.Transparent, Color.Transparent)),
                        startAngle = 0f, sweepAngle = 300f, useCenter = false,
                        topLeft = Offset(center.x - r, center.y - r), size = Size(r * 2, r * 2),
                        style = Stroke(1.6.dp.toPx(), cap = StrokeCap.Round),
                    )
                }
            }
            val a = (if (active) turn else 0.12f) * 2 * PI.toFloat() - PI.toFloat() / 2
            val dot = Offset(center.x + cos(a) * r, center.y + sin(a) * r)
            drawCircle(p.brand, radius = 2.6.dp.toPx(), center = dot)
        }
        T("42", size = size.value * 0.36f, family = Fonts.grotesk, weight = FontWeight.Bold, color = color)
    }
}

/** Kopfzeile der Startseite: Big Thought links, Abgleichen und Einstellungen rechts. */
@Composable
fun BrandBar(model: AppModel, actions: @Composable () -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().padding(start = 8.dp, end = 4.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Links sitzt Big Thought, etwas größer; rechts nur Abgleichen und Einstellungen.
        BigThoughtButton(model, large = true)
        Spacer(Modifier.weight(1f))
        actions()
    }
}

/** Startseite: der Tag auf einen Blick, Kacheln wie im Leitstand, ruhig und aufgeräumt. */
@Composable
fun HomeScreen(model: AppModel) {
    // Tempo: nach Aktionen in der Liste baut sich die Startseite erst hier neu auf, wenn man sie sieht.
    androidx.compose.runtime.LaunchedEffect(Unit) { model.homeShown() }
    val p = P
    val home = model.home
    Column(Modifier.fillMaxSize().background(p.background).homeNebula(!model.animOff)) {
        BrandBar(model) {
            IconButton(onClick = { model.sync() }) { Icon(Icons.Outlined.Refresh, "Abgleichen", tint = p.text2) }
            IconButton(onClick = { model.go(Screen.Settings) }) { Icon(Icons.Outlined.Settings, "Einstellungen", tint = p.text2) }
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
        ) {
            if (home == null) return@Column
            // Kai: der Hinweis zum Mail-Index steht oben auf der Startseite, nicht über der Mailliste.
            model.indexInfo?.let { T(it, size = 12f, color = p.text3, modifier = Modifier.padding(top = 8.dp)) }
            Spacer(Modifier.height(10.dp))
            T(home.dateLabel, size = 13f, color = p.text2)
            // Ohne große Begrüßung (Kai): nur Datum und die kurze Lage, damit die Seite ruhig bleibt.
            T(home.brief, size = 14.5f, color = p.text2, modifier = Modifier.padding(top = 2.dp))

            // Schlicht statt dicker Knöpfe: drei ruhige Punkte in einer Reihe, sie passen immer auf den Schirm.
            Row(
                Modifier.padding(top = 12.dp, bottom = 12.dp).padding(start = 0.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                DustLink("Mails", Icons.Outlined.Email, strong = true) { model.openMailbox("all-inboxes") }
                DustLink("Neue Mail", Icons.Outlined.Edit) { model.newMail() }
            }

            // Mails mit KI aufräumen: nur wenn eine KI bereit ist, mit orangem Schein wie Big Thought.
            
            if (model.suggestionsOn && model.suggestions.isNotEmpty()) BigThoughtSuggestions(model)

            // Kai 09.12.2026: Mail42-Zeichen links in der Zeile von „Kacheln anpassen“, kein Hinweissatz mehr.
            HomeTiles(model, home)

            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * Die Kacheln der Startseite. Große und mittlere über die ganze Breite, kleine zu zweit nebeneinander.
 * Langes Drücken (oder „Anpassen“) startet das Bearbeiten: Kacheln mit dem Finger verschieben,
 * an der Ecke größer oder kleiner ziehen, mit × entfernen und unten neue hinzufügen.
 */
@Composable
private fun HomeTiles(model: AppModel, home: de.klug.mail42.core.HomeScreen) {
    val p = P
    var editing by remember { mutableStateOf(model.options.view == "kacheln") }
    // Zurück beendet zuerst das Anpassen der Kacheln.
    androidx.activity.compose.BackHandler(editing) { editing = false }
    // Reihenfolge und Größen leben während des Bearbeitens hier und werden bei jeder Änderung gespeichert.
    var order by remember(home) { mutableStateOf(home.widgets.map { it.kind }) }
    val sizes = remember(home) { mutableStateMapOf<String, HomeSize>().apply { home.widgets.forEach { put(it.kind, it.size) } } }
    val byKind = home.widgets.associateBy { it.kind }
    var dragging by remember { mutableStateOf<String?>(null) }
    var dragOffset by remember { mutableStateOf(Offset.Zero) }
    var dragBase by remember { mutableStateOf(IntOffset.Zero) }
    // Reihenfolge während des Ziehens: die anderen Kacheln rutschen sofort zur Seite und machen Platz.
    var live by remember { mutableStateOf<List<String>?>(null) }
    val tileScope = rememberCoroutineScope()

    fun save() = model.saveHomeLayout(order.map { de.klug.mail42.core.HomeLayoutItem(it, sizes[it] ?: HomeSize.SMALL) })

    // Raster wie auf dem Handy-Startbildschirm: zwei Spalten, kleine Kacheln teilen sich eine Reihe,
    // mittlere und große gehen über die ganze Breite. Jede Kachel gleitet animiert an ihren Platz.
    val density = androidx.compose.ui.platform.LocalDensity.current
    val gapPx = with(density) { 10.dp.roundToPx() }
    fun tileH(k: String) = with(density) { (if ((sizes[k] ?: HomeSize.SMALL) == HomeSize.LARGE) 210.dp else 128.dp).roundToPx() }
    val visible = (live ?: order).filter { byKind[it] != null }
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
        val full = constraints.maxWidth
        val half = (full - gapPx) / 2
        val slots = HashMap<String, IntRect>()
        var y = 0
        var pendingSmall: String? = null
        for (k in visible) {
            val small = (sizes[k] ?: HomeSize.SMALL) == HomeSize.SMALL
            if (small) {
                val left = pendingSmall
                if (left == null) {
                    slots[k] = IntRect(0, y, half, y + tileH(k)); pendingSmall = k
                } else {
                    slots[k] = IntRect(half + gapPx, y, full, y + tileH(k)); y += tileH(k) + gapPx; pendingSmall = null
                }
            } else {
                if (pendingSmall != null) { y += tileH(pendingSmall) + gapPx; pendingSmall = null }
                slots[k] = IntRect(0, y, full, y + tileH(k)); y += tileH(k) + gapPx
            }
        }
        if (pendingSmall != null) y += tileH(pendingSmall) + gapPx
        // Die letzte Reihe etwas höher, damit die Seite unten ruhig abschließt (Kai). Nicht beim Bearbeiten.
        if (!editing && slots.isNotEmpty()) {
            val lastTop = slots.values.maxOf { it.top }
            val extra = with(density) { 44.dp.roundToPx() }
            for ((k, r) in slots.toMap()) if (r.top == lastTop) slots[k] = IntRect(r.left, r.top, r.right, r.bottom + extra)
            y += extra
        }
        val slotState = androidx.compose.runtime.rememberUpdatedState(slots.toMap())
        // Beim ersten Zeigen stehen die Kacheln sofort an ihrem Platz, erst danach wird animiert.
        var animate by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) { androidx.compose.runtime.withFrameNanos { }; animate = true }
        Box(Modifier.fillMaxWidth().height(with(density) { y.toDp() })) {
            for (k in visible) {
                androidx.compose.runtime.key(k) {
                    val slot = slots.getValue(k)
                    val target = slot.topLeft
                    val w = byKind[k]!!.copy(size = sizes[k] ?: HomeSize.SMALL)
                    val isDragged = dragging == k
                    val pos = remember { androidx.compose.animation.core.Animatable(target, IntOffset.VectorConverter) }
                    LaunchedEffect(target, isDragged, animate) {
                        if (isDragged) return@LaunchedEffect
                        if (!animate) pos.snapTo(target)
                        else pos.animateTo(target, androidx.compose.animation.core.spring(dampingRatio = 0.78f, stiffness = 420f))
                    }
                    Box(
                        Modifier
                            .zIndex(if (isDragged) 2f else if (pos.isRunning) 1f else 0f)
                            .offset { if (isDragged) dragBase + IntOffset(dragOffset.x.roundToInt(), dragOffset.y.roundToInt()) else pos.value }
                            .width(with(density) { slot.width.toDp() })
                            .graphicsLayer { if (isDragged) { scaleX = 1.05f; scaleY = 1.05f; alpha = 0.92f; shadowElevation = 18f } }
                            // Gedrückt halten, dann ziehen: kommt die Kachel über eine andere, rutscht diese weg und macht Platz.
                            .pointerInput(k) {
                                detectDragGesturesAfterLongPress(
                                    onDragStart = {
                                        dragBase = pos.value; dragOffset = Offset.Zero
                                        live = order.filter { byKind[it] != null }
                                        dragging = k; editing = true
                                    },
                                    onDragEnd = {
                                        val finalOrder = live
                                        val at = dragBase + IntOffset(dragOffset.x.roundToInt(), dragOffset.y.roundToInt())
                                        tileScope.launch {
                                            pos.snapTo(at)
                                            if (finalOrder != null && finalOrder != order.filter { byKind[it] != null }) {
                                                order = finalOrder + order.filter { it !in finalOrder }
                                                save()
                                            }
                                            live = null; dragging = null; dragOffset = Offset.Zero
                                        }
                                    },
                                    onDragCancel = {
                                        val at = dragBase + IntOffset(dragOffset.x.roundToInt(), dragOffset.y.roundToInt())
                                        tileScope.launch { pos.snapTo(at); live = null; dragging = null; dragOffset = Offset.Zero }
                                    },
                                ) { change, amount ->
                                    change.consume()
                                    dragOffset += amount
                                    val cur = live ?: return@detectDragGesturesAfterLongPress
                                    val me = slotState.value[k] ?: return@detectDragGesturesAfterLongPress
                                    val cx = dragBase.x + dragOffset.x + me.width / 2f
                                    val cy = dragBase.y + dragOffset.y + me.height / 2f
                                    val over = slotState.value.entries.firstOrNull { (key, r) ->
                                        key != k && cx >= r.left && cx < r.right && cy >= r.top && cy < r.bottom
                                    }?.key ?: return@detectDragGesturesAfterLongPress
                                    val to = cur.indexOf(over)
                                    if (to >= 0) live = cur.toMutableList().apply { remove(k); add(to.coerceIn(0, size), k) }
                                }
                            },
                    ) {
                    Tile(model, w, Modifier.fillMaxWidth(), editing, highlight = false, tall = with(density) { slot.height.toDp() }) {
                        when {
                            editing -> {}
                            k == "calendar" -> model.go(Screen.Calendar)
                            w.mailboxKey.isNotEmpty() -> model.openMailbox(w.mailboxKey)
                        }
                    }
                    if (editing) {
                        // × zum Entfernen
                        Box(
                            Modifier.align(Alignment.TopEnd).padding(6.dp).size(26.dp).clip(CircleShape).background(p.surfaceStrong)
                                .clickable { order = order - k; save() },
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons.Outlined.Close, "Kachel entfernen", tint = p.text, modifier = Modifier.size(15.dp)) }
                        // Ecke zum Größer- und Kleinerziehen; Antippen schaltet weiter.
                        var pull by remember { mutableStateOf(0f) }
                        val step = with(androidx.compose.ui.platform.LocalDensity.current) { 56.dp.toPx() }
                        fun resize(up: Boolean) {
                            val all = listOf(HomeSize.SMALL, HomeSize.MEDIUM, HomeSize.LARGE)
                            val i = all.indexOf(sizes[k] ?: HomeSize.SMALL)
                            val n = (if (up) i + 1 else i - 1).coerceIn(0, 2)
                            if (n != i) { sizes[k] = all[n]; save() }
                        }
                        Box(
                            Modifier.align(Alignment.BottomEnd).padding(4.dp).size(34.dp).clip(CircleShape)
                                .pointerInput(k) {
                                    detectDragGestures(onDragEnd = { pull = 0f }) { change, amount ->
                                        change.consume()
                                        pull += amount.x + amount.y
                                        if (pull > step) { pull = 0f; resize(true) }
                                        if (pull < -step) { pull = 0f; resize(false) }
                                    }
                                }
                                .clickable {
                                    val s0 = sizes[k] ?: HomeSize.SMALL
                                    sizes[k] = when (s0) { HomeSize.SMALL -> HomeSize.MEDIUM; HomeSize.MEDIUM -> HomeSize.LARGE; HomeSize.LARGE -> HomeSize.SMALL }
                                    save()
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Outlined.OpenInFull, "Größe ändern", tint = p.text2, modifier = Modifier.size(16.dp))
                        }
                    }
                    }
                }
            }
        }
    }
    Spacer(Modifier.height(10.dp))

    if (editing) {
        // Kacheln hinzufügen: alles, was gerade nicht auf der Seite liegt.
        val missing = home.available.filter { it.kind !in order } +
            home.widgets.filter { it.kind !in order }.map { de.klug.mail42.core.HomeChoice(it.kind, it.title) }
        if (missing.isNotEmpty()) {
            Caps("Kachel hinzufügen", modifier = Modifier.padding(top = 6.dp, bottom = 8.dp))
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (c in missing.distinctBy { it.kind }) {
                    Row(
                        Modifier.height(36.dp).clip(RoundedCornerShape(50)).border(1.dp, p.separator, RoundedCornerShape(50))
                            .clickable {
                                order = order + c.kind
                                sizes[c.kind] = if (c.kind == "calendar") HomeSize.MEDIUM else HomeSize.SMALL
                                save()
                            }.padding(horizontal = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.Add, null, tint = p.text2, modifier = Modifier.size(16.dp))
                        T(c.title, size = 13.5f, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 6.dp))
                    }
                }
            }
        }
    }
    Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        // Die 42 (das Spiel dahinter) als Abschluss-Zeichen links.
        OrbitLogo(model.syncing, 22.dp, color = P.text3) { model.openGame() }
        T("Mail42", size = 12.5f, color = P.text3, spacing = 1.sp, modifier = Modifier.padding(start = 8.dp))
        Spacer(Modifier.weight(1f))
        T(
            if (editing) "Fertig" else "Kacheln anpassen", size = 13.5f, color = if (editing) p.brand else p.text3,
            weight = if (editing) FontWeight.SemiBold else FontWeight.Normal,
            modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { editing = !editing }.padding(horizontal = 8.dp, vertical = 6.dp),
        )
    }
}

@Composable
private fun Tile(model: AppModel, w: HomeWidget, modifier: Modifier, editing: Boolean, highlight: Boolean = false, tall: androidx.compose.ui.unit.Dp? = null, onClick: () -> Unit) {
    val p = P
    val shape = RoundedCornerShape(p.tileRadius)
    val large = w.size == HomeSize.LARGE
    val height = tall ?: when (w.size) {
        HomeSize.LARGE -> 210.dp
        else -> 128.dp
    }
    // Leises Wackeln beim Bearbeiten, damit man sieht: jetzt lässt sich alles verschieben.
    val wobble = if (editing && LocalPlayful.current) {
        val t = rememberInfiniteTransition(label = "wackeln")
        t.animateFloat(-0.6f, 0.6f, infiniteRepeatable(tween(Motion.MS, easing = LinearEasing), RepeatMode.Reverse), label = "w").value
    } else 0f
    Box(
        modifier.height(height).graphicsLayer { rotationZ = wobble }.clip(shape).background(p.card)
            .border(if (highlight) 2.dp else 1.dp, if (highlight) p.brand else if (editing) p.brand.copy(alpha = 0.45f) else p.separator, shape).clickable(onClick = onClick),
    ) {
        // Der Halo oben rechts wie im Leitstand, aber in Orange: taucht ab und zu auf und pulsiert sanft.
        if (large || w.kind == "news") OrangeHalo(Modifier.fillMaxSize(), phase = if (w.kind == "news") 0.5f else 0f)
        if (w.kind == "calendar") { CalendarTile(model, w); return@Box }
        if (w.kind == "news") { NewsTile(model, w); return@Box }
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            Caps(w.title)
            Spacer(Modifier.weight(1f))
            T(
                w.count.toString(), size = if (large) 64f else 34f, weight = FontWeight.Light,
                lineHeight = if (large) 68.sp else 38.sp, maxLines = 1,
            )
            val line = when {
                w.count == 0u && w.emptyText.isNotEmpty() -> w.emptyText
                large && w.caption.isNotEmpty() -> w.caption
                else -> w.hint
            }
            if (line.isNotEmpty()) T(line, size = if (large) 15f else 12.5f, color = if (large) p.text else p.text2, maxLines = 2)
            if (large && w.people.isNotEmpty()) {
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    w.faces.take(3).forEachIndexed { i, f ->
                        Box(
                            Modifier.offset(x = (-6 * i).dp).size(22.dp).clip(CircleShape).background(p.surfaceStrong)
                                .border(1.dp, p.card, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) { T(f, size = 8.5f, weight = FontWeight.SemiBold) }
                    }
                    T(w.people, size = 12.5f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 4.dp))
                }
            }
        }
    }
}

/**
 * Weicher oranger Schein in der oberen rechten Ecke (Vorlage: das rote Glühen im Leitstand). Er taucht alle
 * paar Sekunden auf, atmet kurz und verschwindet wieder. Im Modus „Seriös“ steht er still und ganz leise da.
 * Gezeichnet wird nur in der Zeichenphase, die Kachel selbst wird dafür nicht neu aufgebaut.
 */
@Composable
fun OrangeHalo(modifier: Modifier, phase: Float = 0f) {
    val orange = hex("#FF8A1F")
    val playful = LocalPlayful.current
    val level = if (playful) {
        val t = rememberInfiniteTransition(label = "halo")
        t.animateFloat(
            0f, 1f,
            infiniteRepeatable(
                androidx.compose.animation.core.keyframes {
                    durationMillis = 9000
                    0f at 0
                    0f at 1200
                    1f at 4200 using FastOutSlowInEasing
                    0.8f at 5200
                    0f at 8400 using androidx.compose.animation.core.LinearOutSlowInEasing
                },
                initialStartOffset = androidx.compose.animation.core.StartOffset((phase * 9000).toInt()),
            ),
            label = "atmen",
        )
    } else null
    Canvas(modifier) {
        val a = level?.value ?: 0.35f
        if (a <= 0.01f) return@Canvas
        val c = Offset(size.width * 0.86f, size.height * 0.08f)
        val r = minOf(size.height * 0.95f, size.width * 0.55f)
        drawCircle(
            Brush.radialGradient(listOf(orange.copy(alpha = 0.24f * a), orange.copy(alpha = 0.08f * a), Color.Transparent), c, r),
            radius = r, center = c,
        )
    }
}

/**
 * „Neu und wichtig“ wie im Leitstand: oben „KONTO · NEU & WICHTIG“ mit Punkten zum Blättern je Konto,
 * darunter ein paar Zeilen mit Konto-Zeichen, Absender fett, Betreff und Uhrzeit. Antippen öffnet die Mail.
 */
@Composable
private fun NewsTile(model: AppModel, w: HomeWidget) {
    val p = P
    // Seiten: erst alle zusammen, dann je Konto, das gerade etwas Neues hat.
    val withNews = model.accounts.filter { a -> w.cards.any { it.accountId == a.id } }
    val pages: List<de.klug.mail42.core.Account?> = if (withNews.size > 1) listOf(null) + withNews else withNews.ifEmpty { listOf(null) }
    var page by remember(pages.size) { mutableStateOf(0) }
    val account = pages.getOrNull(page)
    val cards = w.cards.filter { account == null || it.accountId == account.id }
    // So viele Zeilen, wie in die Kachel passen (Kai: bis unten gefüllt, nicht nur zwei).
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
    val rows = ((maxHeight - 18.dp - 24.dp) / 38.dp).toInt().coerceAtLeast(1)
    Column(Modifier.fillMaxSize().padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.height(24.dp)) {
            val label = (account?.label ?: if (withNews.size == 1) withNews[0].label else "")
            Caps(if (label.isEmpty()) "Neu & wichtig" else "$label · Neu & wichtig", modifier = Modifier.weight(1f))
            if (pages.size > 1) {
                Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    pages.indices.forEach { i ->
                        Box(
                            Modifier.size(18.dp).clip(CircleShape).clickable { page = i },
                            contentAlignment = Alignment.Center,
                        ) { Box(Modifier.size(6.dp).clip(CircleShape).background(if (i == page) p.text else p.text3.copy(alpha = 0.5f))) }
                    }
                }
            }
        }
        if (cards.isEmpty()) {
            Spacer(Modifier.weight(1f))
            T(w.emptyText, size = 13.5f, color = p.text2, maxLines = 1)
            Spacer(Modifier.weight(1f))
            return@Column
        }
        cards.take(rows).forEach { c ->
            Box(Modifier.fillMaxWidth().height(0.7.dp).background(p.separator))
            Row(
                Modifier.fillMaxWidth().height(37.dp).clickable { model.go(Screen.Reader(c.messageId)) },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ProviderMark(model.accounts.firstOrNull { it.id == c.accountId }, 20.dp)
                val line = androidx.compose.ui.text.buildAnnotatedString {
                    withStyle(androidx.compose.ui.text.SpanStyle(fontWeight = FontWeight.SemiBold, color = p.text)) { append(c.sender) }
                    withStyle(androidx.compose.ui.text.SpanStyle(color = p.text2)) { append("  ·  " + c.title) }
                }
                androidx.compose.material3.Text(
                    line, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    fontFamily = Fonts.ui, fontSize = (14f * p.scale).sp, modifier = Modifier.weight(1f).padding(start = 10.dp),
                )
                T(c.time, size = 12.5f, color = p.text3, maxLines = 1, modifier = Modifier.padding(start = 8.dp))
            }
        }
    }
    }
}

/** Die Kalender-Kachel: klein die Zahl und der nächste Termin, mittel und groß die nächsten Termine mit Uhrzeit. */
@Composable
private fun CalendarTile(model: AppModel, w: HomeWidget) {
    val p = P
    var agenda by remember { mutableStateOf<List<de.klug.mail42.core.AgendaDay>>(emptyList()) }
    LaunchedEffect(model.calendarVersion, w.size) {
        agenda = Core.call { it.calendarAgenda(7u) }.getOrDefault(emptyList())
    }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.CalendarMonth, null, tint = p.brand, modifier = Modifier.size(15.dp))
            Caps(w.title, modifier = Modifier.padding(start = 6.dp))
        }
        if (w.size == HomeSize.SMALL) {
            Spacer(Modifier.weight(1f))
            T(w.count.toString(), size = 34f, weight = FontWeight.Light, lineHeight = 38.sp, maxLines = 1)
            T(if (w.count == 0u) w.emptyText else w.hint, size = 12.5f, color = p.text2, maxLines = 2)
            return@Column
        }
        val max = if (w.size == HomeSize.LARGE) 5 else 2
        val events = agenda.flatMap { d -> d.events.map { d.title to it } }.take(max)
        if (events.isEmpty()) {
            Spacer(Modifier.weight(1f))
            T(w.emptyText, size = 13.5f, color = p.text2, maxLines = 2)
            return@Column
        }
        Spacer(Modifier.height(8.dp))
        var lastDay = ""
        for ((day, ev) in events) {
            if (day != lastDay && w.size == HomeSize.LARGE) {
                T(day, size = 11.5f, color = if (day == "Heute") p.brand else p.text3, weight = FontWeight.Medium, modifier = Modifier.padding(top = 4.dp))
            }
            Row(Modifier.padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(6.dp).clip(CircleShape).background(hex(ev.color)))
                val time = if (ev.allDay) "ganztägig" else ev.timeLabel.substringBefore('–')
                val label = if (w.size == HomeSize.MEDIUM && day != "Heute") "$day $time" else time
                T(label, size = 12f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 8.dp).width(if (w.size == HomeSize.MEDIUM) 108.dp else 66.dp))
                T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 13.5f, maxLines = 1, modifier = Modifier.weight(1f))
            }
            lastDay = day
        }
    }
}

/** Erster Start ohne Konto: Konto hinzufügen oder erst mal mit Beispielmails schauen. */
@Composable
fun WelcomeScreen(model: AppModel) {
    val p = P
    Column(
        Modifier.fillMaxSize().background(p.background).statusBarsPadding().navigationBarsPadding().padding(28.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        OrbitLogo(active = true, size = 64.dp) { model.openGame() }
        T("Willkommen bei Mail42", size = 28f, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 20.dp), lineHeight = 34.sp)
        T(
            "Füge dein E-Mail-Konto hinzu. Deine Mails werden direkt vom Server auf dieses Telefon geladen, ohne Umweg über fremde Dienste.",
            size = 16f, color = p.text2, modifier = Modifier.padding(top = 10.dp), lineHeight = 22.sp,
        )
        Column(Modifier.padding(top = 26.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill("Konto hinzufügen", filled = true, icon = Icons.Outlined.Add) { model.go(Screen.AddAccount) }
            Pill("Erst mal mit Beispielmails ansehen") { model.addDemo() }
        }
    }
}

/**
 * Big Thought schlägt vor: höchstens drei ruhige Zeilen über den Kacheln. Antippen der Zeile öffnet die Mail,
 * der Knopf rechts führt aus (Eintragen, Antworten), das × blendet den Vorschlag aus.
 */
@Composable
private fun BigThoughtSuggestions(model: AppModel) {
    val p = P
    val orange = hex("#FF8A3D")
    Column(
        Modifier.fillMaxWidth().padding(bottom = 14.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(Brush.verticalGradient(listOf(orange.copy(alpha = 0.10f), orange.copy(alpha = 0.03f))))
            .border(1.dp, orange.copy(alpha = 0.22f), RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(9.dp).clip(CircleShape).background(orange))
            T("BIG THOUGHT SCHLÄGT VOR", size = 11f, color = orange, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 8.dp), spacing = 1.6.sp)
        }
        for (sg in model.suggestions) {
            run {
                Row(
                    Modifier.fillMaxWidth().padding(top = 10.dp).clickable { model.go(Screen.Reader(sg.messageId)) },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        T(sg.title, size = 14f, weight = FontWeight.SemiBold, maxLines = 2)
                        T(sg.detail, size = 12f, color = p.text2, maxLines = 2)
                    }
                    Box(
                        Modifier.padding(start = 8.dp).clip(RoundedCornerShape(50))
                            .border(1.dp, orange.copy(alpha = 0.5f), RoundedCornerShape(50))
                            .clickable { model.actOnSuggestion(sg) }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    ) { T(sg.actionLabel, size = 12.5f, color = p.text, weight = FontWeight.Medium) }
                    IconButton(onClick = { model.dismissSuggestion(sg.key) }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Outlined.Close, "Ausblenden", tint = p.text3, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/** „Fehler melden“: nur ein Feld für die Beschreibung. Die Adresse ist eingebaut; nur ohne eingebaute
 *  Adresse (eigener Build) erscheint zusätzlich ein Adressfeld. */
@Composable
internal fun BugAddressDialog(model: AppModel) {
    val p = P
    var text by remember { mutableStateOf("") }
    var address by remember { mutableStateOf(model.bugAddress) }
    val needsAddress = model.builtInBugAddress.isEmpty()
    val fieldMod = Modifier.fillMaxWidth().clip(RoundedCornerShape(9.dp))
        .border(1.dp, p.separator, RoundedCornerShape(9.dp)).padding(horizontal = 12.dp, vertical = 10.dp)
    val style = androidx.compose.ui.text.TextStyle(color = p.text, fontSize = 15.sp, fontFamily = Fonts.ui)
    androidx.compose.material3.AlertDialog(
        onDismissRequest = { model.askBugAddress = false },
        containerColor = p.card,
        title = { T("Fehler melden", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column {
                T("Was ist passiert? Version und Gerät schickt Mail42 automatisch mit.", size = 13.5f, color = p.text2)
                Box(Modifier.padding(top = 12.dp)) {
                    androidx.compose.foundation.text.BasicTextField(
                        value = text, onValueChange = { text = it }, minLines = 4, maxLines = 10,
                        textStyle = style, cursorBrush = androidx.compose.ui.graphics.SolidColor(p.brand),
                        modifier = fieldMod.heightIn(min = 110.dp),
                    )
                    if (text.isEmpty()) T("Fehler beschreiben …", size = 15f, color = p.text3, modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp))
                }
                if (needsAddress) {
                    T("Senden an", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 12.dp))
                    androidx.compose.foundation.text.BasicTextField(
                        value = address, onValueChange = { address = it.trim() }, singleLine = true,
                        textStyle = style, cursorBrush = androidx.compose.ui.graphics.SolidColor(p.brand),
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Email),
                        modifier = Modifier.padding(top = 6.dp).then(fieldMod),
                    )
                }
            }
        },
        confirmButton = {
            androidx.compose.material3.TextButton(
                enabled = text.isNotBlank(),
                onClick = { model.sendBugReport(text, address) },
            ) { T("Senden", size = 14.5f, weight = FontWeight.SemiBold, color = if (text.isNotBlank()) p.link else p.text3) }
        },
        dismissButton = { androidx.compose.material3.TextButton(onClick = { model.askBugAddress = false }) { T("Abbrechen", size = 14.5f, color = p.text2) } },
    )
}


/** Kleiner Käfer als Linienzeichnung (wie die anderen Symbole oben). */
@Composable
internal fun BugIcon(c: Color) {
    Canvas(Modifier.size(22.dp).semantics { contentDescription = "Fehler melden" }) {
        val u = size.width / 24f
        val st = Stroke(1.8f * u, cap = StrokeCap.Round)
        // Körper und Kopf
        drawOval(c, Offset(7f * u, 8f * u), Size(10f * u, 13f * u), style = st)
        drawArc(c, 180f, 180f, false, Offset(9f * u, 4.5f * u), Size(6f * u, 6f * u), style = st)
        drawLine(c, Offset(12f * u, 10f * u), Offset(12f * u, 20f * u), 1.4f * u)
        // Fühler
        drawLine(c, Offset(10.2f * u, 5.2f * u), Offset(8.5f * u, 3f * u), 1.6f * u, StrokeCap.Round)
        drawLine(c, Offset(13.8f * u, 5.2f * u), Offset(15.5f * u, 3f * u), 1.6f * u, StrokeCap.Round)
        // Beine
        for (y in listOf(11.5f, 15f, 18.5f)) {
            drawLine(c, Offset(7.2f * u, y * u), Offset(3.5f * u, (y - 1.2f) * u), 1.6f * u, StrokeCap.Round)
            drawLine(c, Offset(16.8f * u, y * u), Offset(20.5f * u, (y - 1.2f) * u), 1.6f * u, StrokeCap.Round)
        }
    }
}

/**
 * Kai 19.12.2026: Über die Startseite mit den Kacheln wabert ein leiser blau-oranger Nebel (wie Mac 0.9.194):
 * vier weiche runde Verläufe, die langsam wandern. Auch im Seriös-Modus; nur „Animationen aus“ hält ihn an.
 * Läuft nur, solange die Startseite sichtbar ist, und zeichnet nur (kein Neuaufbau der Kacheln).
 */
@Composable
private fun Modifier.homeNebula(moving: Boolean): Modifier {
    val t = if (moving) {
        val inf = rememberInfiniteTransition(label = "nebel")
        inf.animateFloat(0f, 1f, infiniteRepeatable(tween(24000, easing = LinearEasing), RepeatMode.Restart), label = "zeit")
    } else null
    return this.drawBehind {
        val ph = (t?.value ?: 0.15f) * 2f * PI.toFloat()
        val w = size.width
        val h = size.height
        val dark = true
        fun blob(color: Color, alpha: Float, cx: Float, cy: Float, r: Float) {
            val c = Offset(cx * w, cy * h)
            drawCircle(Brush.radialGradient(listOf(color.copy(alpha = alpha), color.copy(alpha = alpha * 0.35f), Color.Transparent), c, r), r, c)
        }
        val k = if (dark) 1f else 0.7f
        blob(Color(0xFF58B4FF), 0.20f * k, 0.18f + 0.10f * sin(ph), 0.30f + 0.06f * cos(ph * 1f), w * 0.70f)
        blob(Color(0xFF3B7BFF), 0.16f * k, 0.80f + 0.08f * cos(ph + 1.3f), 0.62f + 0.08f * sin(ph * 2f + 0.4f), w * 0.62f)
        blob(Color(0xFFFF8A1F), 0.18f * k, 0.72f + 0.10f * sin(ph * 1f + 2.1f), 0.22f + 0.07f * cos(ph + 0.8f), w * 0.60f)
        blob(Color(0xFFFFB25C), 0.12f * k, 0.30f + 0.09f * cos(ph * 2f + 3.0f), 0.82f + 0.05f * sin(ph + 1.7f), w * 0.66f)
    }
}
