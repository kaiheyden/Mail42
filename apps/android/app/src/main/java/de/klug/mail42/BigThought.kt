package de.klug.mail42

import android.graphics.Bitmap
import android.view.View
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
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
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.VolumeOff
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.AiChatTurn
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

private val Ember = Color(0xFFFF7A1A)
private val Amber = Color(0xFFFFB347)
private val DeepRed = Color(0xFFB8321A)

/** Bild des ganzen Bildschirms, damit er beim Öffnen von Deep Thought in Pixel zerfallen kann. */
fun snapshotOf(view: View): ImageBitmap? = runCatching {
    val root = view.rootView
    if (root.width <= 0 || root.height <= 0) return null
    val bmp = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
    root.draw(android.graphics.Canvas(bmp))
    bmp.asImageBitmap()
}.getOrNull()

/**
 * Knopf für Deep Thought. Auf der Startseite (groß) steht nur der Schriftzug, umgeben von einem leisen
 * Nebel wie um ein schwarzes Loch: dunkler Kern, ein orangener Nebelrand, der sich langsam dreht und
 * wabert, als wäre man in Deep Thought drin. Im seriösen Modus steht der Nebel still.
 * Klein (in anderen Leisten) bleibt das Zeichen mit Kern und Umlaufbahn.
 */
@Composable
fun BigThoughtButton(model: AppModel, onBlack: Boolean = false, large: Boolean = false) {
    val view = androidx.compose.ui.platform.LocalView.current
    val t = rememberInfiniteTransition(label = "bt")
    val spin by t.animateFloat(0f, 360f, infiniteRepeatable(tween(if (large) 26000 else 5200, easing = LinearEasing)), label = "spin")
    val breathe by t.animateFloat(0.75f, 1f, infiniteRepeatable(tween(if (large) 3800 else 1600), RepeatMode.Reverse), label = "breathe")
    val open = { model.openBigThought(if (model.playful) snapshotOf(view) else null) }
    if (large) {
        val moving = model.playful
        val dark = P.dark || onBlack
        if (!dark) {
            // Heller Modus (Kai, 11.12.2026): kein Nebel, sondern ein kleiner oranger Kreis, der atmet und über den
            // ein Lichtfleck wandert. Gleich wie auf dem iPhone.
            Row(
                Modifier.clickable(remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) { open() }
                    .padding(start = 18.dp, top = 8.dp, bottom = 8.dp, end = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                OrangeOrb(Modifier.size(22.dp), moving)
                T("Deep Thought", size = 17f, color = P.text, weight = FontWeight.SemiBold, maxLines = 1, spacing = 0.3.sp,
                    modifier = Modifier.padding(start = 10.dp))
            }
            return
        }
        Box(
            Modifier.clickable(remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) { open() }
                .padding(start = 22.dp, top = 8.dp, bottom = 8.dp, end = 14.dp)
                .drawBehind { blackHoleMist(if (moving) spin else 40f, if (moving) breathe else 0.9f, dark) },
        ) {
            T("Deep Thought", size = 17f, color = if (onBlack) Color.White.copy(alpha = 0.92f) else P.text, weight = FontWeight.SemiBold, maxLines = 1, spacing = 0.3.sp)
        }
        return
    }
    Row(
        Modifier.clip(RoundedCornerShape(50))
            .clickable { open() }
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BigThoughtMark(Modifier.size(24.dp), spin, breathe, working = model.bigThinking)
        T("Deep Thought", size = 12.5f, color = if (onBlack) Color.White.copy(alpha = 0.85f) else P.text2, weight = FontWeight.Medium, modifier = Modifier.padding(start = 6.dp), maxLines = 1)
    }
}

/**
 * Der Nebel um den Schriftzug: ein flaches, gekipptes Ringfeld aus weichen Schwaden in Orange und
 * Bernstein, das sich langsam dreht; innen ein dunkler Kern, der das Licht schluckt. Die Schwaden
 * wabern einzeln (Größe und Abstand atmen gegeneinander), damit es lebendig wirkt, aber leise bleibt.
 */
private fun androidx.compose.ui.graphics.drawscope.DrawScope.blackHoleMist(spin: Float, breathe: Float, dark: Boolean) {
    val c = center
    val rx = size.width * 0.62f
    val ry = size.height * 0.95f
    // Im Hellen kräftiger orange und ohne dunklen Kern (Kai, 11.12.2026: wirkte schwärzlich).
    val k = if (dark) 1f else 1.5f
    // Kern: nur im Dunkeln ein tiefes Schwarz, das das Licht schluckt.
    if (dark) drawOval(
        Brush.radialGradient(
            0f to Color.Black.copy(alpha = 0.65f), 0.55f to Color.Black.copy(alpha = 0.32f), 1f to Color.Transparent,
            center = c, radius = rx * 0.9f,
        ),
        topLeft = Offset(c.x - rx * 0.9f, c.y - ry * 0.75f), size = androidx.compose.ui.geometry.Size(rx * 1.8f, ry * 1.5f),
    )
    // Ein dichter, warmer Dunst direkt um den Schriftzug, der leicht mitatmet.
    drawOval(
        Brush.radialGradient(listOf(Ember.copy(alpha = 0.10f * breathe * k), Amber.copy(alpha = 0.05f * k), Color.Transparent), center = c, radius = rx * 1.1f),
        topLeft = Offset(c.x - rx * 1.1f, c.y - ry * 0.9f), size = androidx.compose.ui.geometry.Size(rx * 2.2f, ry * 1.8f),
    )
    // Der Nebelrand: Schwaden auf einer gekippten Ellipse, die sich drehen.
    val tilt = Math.toRadians(-8.0)
    for (i in 0 until 14) {
        val phase = i * (360f / 14)
        val ang = Math.toRadians((spin + phase).toDouble())
        val wob = 1f + 0.12f * sin(Math.toRadians((spin * 3 + i * 77).toDouble())).toFloat()
        val x = rx * wob * cos(ang)
        val y = ry * 0.55f * wob * sin(ang)
        val p = c + Offset((x * cos(tilt) - y * sin(tilt)).toFloat(), (x * sin(tilt) + y * cos(tilt)).toFloat())
        // Vorne (unten) heller, hinten (oben) schwächer: wirkt wie eine Scheibe im Raum.
        val front = (0.55f + 0.45f * sin(ang).toFloat()).coerceIn(0.15f, 1f)
        val rr = size.height * (1.0f + 0.35f * ((i * 37) % 5) / 5f) * (0.9f + 0.1f * breathe)
        val col = when (i % 3) { 0 -> Ember; 1 -> Amber; else -> if (dark) DeepRed else Ember }
        drawCircle(Brush.radialGradient(listOf(col.copy(alpha = 0.26f * front * breathe * k), Color.Transparent), p, rr), rr, p)
    }
    // Ein feiner, heller Lichtbogen am Rand (die „Photonensphäre“), nur angedeutet.
    val arc = androidx.compose.ui.graphics.Path()
    for (j in 0..40) {
        val th = Math.toRadians((spin * 1.4 + j * 4.5).toDouble())
        val x = rx * 0.98 * cos(th); val y = ry * 0.5 * sin(th)
        val px = (x * cos(tilt) - y * sin(tilt)).toFloat() + c.x
        val py = (x * sin(tilt) + y * cos(tilt)).toFloat() + c.y
        if (j == 0) arc.moveTo(px, py) else arc.lineTo(px, py)
    }
    drawPath(arc, Brush.linearGradient(listOf(Color.Transparent, Amber.copy(alpha = 0.55f * breathe * k), Color.Transparent), start = Offset(c.x - rx, c.y), end = Offset(c.x + rx, c.y)), style = Stroke(1.dp.toPx(), cap = androidx.compose.ui.graphics.StrokeCap.Round))
}

/** Der orange Kreis für den hellen Modus: atmet in 3,2 s, ein heller Fleck wandert in 6 s um ihn herum. */
@Composable
internal fun OrangeOrb(modifier: Modifier, moving: Boolean) {
    val t = rememberInfiniteTransition(label = "orb")
    val scale by t.animateFloat(0.94f, 1.02f, infiniteRepeatable(tween(1600), RepeatMode.Reverse), label = "atmen")
    val turn by t.animateFloat(0f, 360f, infiniteRepeatable(tween(6000, easing = LinearEasing)), label = "licht")
    Canvas(modifier) {
        val c = center
        val r0 = size.minDimension / 2
        if (r0 <= 0f) return@Canvas
        val r = r0 * (if (moving) scale else 1f)
        // Weicher Schein außen.
        drawCircle(Brush.radialGradient(listOf(Ember.copy(alpha = 0.28f), Color.Transparent), c, r * 1.9f), r * 1.9f, c)
        // Die Kugel mit Verlauf, das Licht kommt von dort, wo der Fleck gerade steht.
        val a = Math.toRadians((if (moving) turn else 225f).toDouble())
        val spot = c + Offset((cos(a) * r * 0.45f).toFloat(), (sin(a) * r * 0.45f).toFloat())
        drawCircle(
            Brush.radialGradient(0f to Color(0xFFFFC27A), 0.55f to Color(0xFFFF7A1A), 1f to Color(0xFFC2410C), center = spot, radius = r * 1.5f),
            r, c,
        )
        drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha = 0.55f), Color.Transparent), spot, r * 0.42f), r * 0.42f, spot)
    }
}

/**
 * Das Logo von Deep Thought (Kai, 11.12.2026: Entwurf „Funke“): ein vierzackiger Stern mit orangem Verlauf
 * (#FFB25C innen, #E86F00 außen) und ein kleiner Punkt oben rechts. Er pulsiert weich mit `breathe`
 * (0,6 bis 1); im seriösen Modus übergeben die Aufrufer einen festen Wert. `spin` bleibt für die Aufrufer
 * erhalten, der Funke dreht sich nicht.
 */
@Composable
fun BigThoughtMark(modifier: Modifier, @Suppress("UNUSED_PARAMETER") spin: Float, breathe: Float, working: Boolean = false) {
    // Kai 12.12.2026: Während Deep Thought arbeitet, kreist der kleine Punkt um den Funken.
    val angle = if (working) {
        val t = rememberInfiniteTransition(label = "kreisen")
        t.animateFloat(-45f, 315f, infiniteRepeatable(tween(1400, easing = LinearEasing)), label = "winkel").value
    } else -45f
    Canvas(modifier) {
        val r0 = size.minDimension / 2
        // Ein Verlauf mit Radius 0 lässt Android abstürzen (Kai, 06.12.2026: Absturz beim Öffnen der Mails).
        if (r0 <= 0f) return@Canvas
        val pulse = 0.9f + 0.12f * breathe.coerceIn(0f, 1f)
        val c = Offset(size.width * 0.46f, size.height * 0.54f)
        val r = r0 * 0.78f * pulse
        // Weicher Schein, der mitatmet.
        drawCircle(Brush.radialGradient(listOf(Color(0xFFFF9A3C).copy(alpha = 0.30f * breathe), Color.Transparent), c, r * 1.5f), r * 1.5f, c)
        val star = androidx.compose.ui.graphics.Path().apply {
            val w = r * 0.24f // wie schlank die Zacken sind
            moveTo(c.x, c.y - r)
            quadraticTo(c.x + w * 0.35f, c.y - w * 0.35f, c.x + r, c.y)
            quadraticTo(c.x + w * 0.35f, c.y + w * 0.35f, c.x, c.y + r)
            quadraticTo(c.x - w * 0.35f, c.y + w * 0.35f, c.x - r, c.y)
            quadraticTo(c.x - w * 0.35f, c.y - w * 0.35f, c.x, c.y - r)
            close()
        }
        drawPath(star, Brush.radialGradient(listOf(Color(0xFFFFB25C), Color(0xFFE86F00)), c, r))
        val a = Math.toRadians(angle.toDouble())
        val reach = r0 * 0.78f * 1.4142f * (if (working) 0.72f else 1f)
        val dot = Offset(c.x + (reach * cos(a)).toFloat(), c.y + (reach * sin(a)).toFloat())
        if (working) {
            // Kai 13.12.2026: Der Punkt zieht einen Schweif mit Nebel hinter sich her, wie ein Komet.
            val head = angle.toDouble()
            val wob = Math.toRadians(angle.toDouble() * 3)
            // Nebel: weiche Wolken, die hinter dem Punkt größer, dunkler und blasser werden
            // und ein wenig nach außen treiben.
            val n = 18
            for (k in n downTo 1) {
                val f = k / n.toFloat()
                val b = Math.toRadians(head - f * 150)
                val d = reach * (1f + 0.12f * f) + r0 * 0.05f * f * sin(wob + k).toFloat()
                val p = Offset(c.x + (d * cos(b)).toFloat(), c.y + (d * sin(b)).toFloat())
                val rad = r0 * (0.12f + 0.36f * f)
                val col = lerp(Color(0xFFFFC27A), Color(0xFFC2410C), f)
                drawCircle(Brush.radialGradient(listOf(col.copy(alpha = 0.06f + 0.46f * (1f - f).pow(1.2f)), Color.Transparent), p, rad), rad, p)
            }
            // Heller Kern des Schweifs: dicht hinter dem Punkt, schmaler werdend.
            for (k in 24 downTo 1) {
                val f = k / 24f
                val b = Math.toRadians(head - f * 85)
                val p = Offset(c.x + (reach * cos(b)).toFloat(), c.y + (reach * sin(b)).toFloat())
                drawCircle(Color(0xFFFFC27A).copy(alpha = 0.8f * (1f - f)), r0 * 0.12f * (1f - 0.7f * f), p)
            }
            // Glühen um den Kopf.
            drawCircle(
                Brush.radialGradient(listOf(Color(0xFFFFE7C2).copy(alpha = 0.75f), Color(0xFFFF9A3C).copy(alpha = 0.25f), Color.Transparent), dot, r0 * 0.34f),
                r0 * 0.34f, dot,
            )
        }
        drawCircle(Color(0xFFFF9A3C).copy(alpha = if (working) 1f else 0.55f + 0.45f * breathe), r0 * 0.13f, dot)
    }
}

/** Der wabernde orangene Nebel in der Mitte. Beim Nachdenken wird er schneller und heller. */
@Composable
private fun Nebula(modifier: Modifier, thinking: Boolean) {
    val t = rememberInfiniteTransition(label = "nebel")
    val time by t.animateFloat(0f, (2 * Math.PI).toFloat(), infiniteRepeatable(tween(if (thinking) 5000 else 14000, easing = LinearEasing)), label = "zeit")
    val glow by t.animateFloat(0.8f, 1f, infiniteRepeatable(tween(if (thinking) 700 else 2600), RepeatMode.Reverse), label = "glow")
    val blobs = remember { List(7) { FloatArray(5) { Random.nextFloat() } } }
    Canvas(modifier) {
        val c = center
        val base = size.minDimension * 0.34f
        val boost = if (thinking) 1.12f else 1f
        drawCircle(Brush.radialGradient(listOf(DeepRed.copy(alpha = 0.28f * glow), Color.Transparent), c, base * 2.1f), base * 2.1f, c)
        for ((i, b) in blobs.withIndex()) {
            val speed = 1 + (b[0] * 2).toInt()
            val ph = time * speed + b[1] * 6.28f
            val dist = base * (0.18f + b[2] * 0.42f)
            val p = c + Offset(cos(ph) * dist, sin(ph * 0.8f + i) * dist * 0.75f)
            val r = base * (0.55f + b[3] * 0.55f) * boost * (0.92f + 0.08f * sin(ph * 1.7f))
            val col = when (i % 3) { 0 -> Ember; 1 -> Amber; else -> DeepRed }
            drawCircle(Brush.radialGradient(listOf(col.copy(alpha = (0.30f + b[4] * 0.25f) * glow), Color.Transparent), p, r), r, p)
        }
        drawCircle(Brush.radialGradient(listOf(Color(0xFFFFE7C2).copy(alpha = 0.55f * glow), Ember.copy(alpha = 0.18f), Color.Transparent), c, base * 0.55f * boost), base * 0.55f * boost, c)
    }
}

/** Das alte Bild zerfällt in Pixelblöcke, die nach oben wegwehen und verglühen. */
@Composable
internal fun PixelDissolve(image: ImageBitmap, cols: Int = 36, millis: Int = 1250, onDone: () -> Unit) {
    val progress = remember { Animatable(0f) }
    val cellW = image.width / cols.toFloat()
    val rows = (image.height / cellW).toInt().coerceAtLeast(1)
    val cellH = image.height / rows.toFloat()
    val seeds = remember(image) { List(cols * rows) { FloatArray(3) { Random.nextFloat() } } }
    LaunchedEffect(image) {
        progress.animateTo(1f, tween(millis, easing = LinearEasing))
        onDone()
    }
    Canvas(Modifier.fillMaxSize()) {
        val t = progress.value
        val sx = size.width / image.width
        val sy = size.height / image.height
        for (row in 0 until rows) {
            for (col in 0 until cols) {
                val s = seeds[row * cols + col]
                // Von unten nach oben, mit Zufall, damit es nicht wie ein Vorhang aussieht.
                val start = (1f - row / rows.toFloat()) * 0.45f + s[0] * 0.25f
                val life = ((t - start) / 0.3f).coerceIn(0f, 1f)
                if (life >= 1f) continue
                val x = col * cellW
                val y = row * cellH
                val dx = (s[1] - 0.5f) * 140f * life
                val dy = -(40f + s[2] * 220f) * life
                val shrink = 1f - life * 0.6f
                drawImage(
                    image,
                    srcOffset = IntOffset(x.toInt(), y.toInt()),
                    srcSize = IntSize(cellW.toInt().coerceAtLeast(1), cellH.toInt().coerceAtLeast(1)),
                    dstOffset = IntOffset(((x + dx) * sx + cellW * sx * (1 - shrink) / 2).toInt(), ((y + dy) * sy + cellH * sy * (1 - shrink) / 2).toInt()),
                    dstSize = IntSize((cellW * sx * shrink).toInt().coerceAtLeast(1), (cellH * sy * shrink).toInt().coerceAtLeast(1)),
                    alpha = 1f - life,
                )
            }
        }
    }
}

private val waiting = listOf(
    "Deep Thought wartet auf deine Frage.",
    "Deep Thought ist bereit. Frag ruhig.",
    "Stell die Frage. Die Antwort kommt hoffentlich schneller als in siebeneinhalb Millionen Jahren.",
)
private val thinkingLines = listOf("Deep Thought denkt nach …", "Rechnet …", "Wägt ab …", "Fast so weit …")

@Composable
fun BigThoughtScreen(model: AppModel) {
    val p = P
    val playful = LocalPlayful.current
    var input by remember { mutableStateOf("") }
    val list = rememberLazyListState()
    val turns = model.bigThoughtTurns
    val thinking = model.bigThinking
    var line by remember { mutableStateOf(0) }
    LaunchedEffect(thinking) {
        while (thinking) { kotlinx.coroutines.delay(1800); line++ }
    }
    LaunchedEffect(turns.size, thinking) { if (turns.isNotEmpty()) list.animateScrollToItem(turns.size - 1 + if (thinking) 1 else 0) }
    BackHandler { model.stopSpeaking(); model.back() }

    // Gespräch: Mikrofon → Frage → Deep Thought antwortet laut → hört wieder zu, bis man abbricht.
    var talking by remember { mutableStateOf(false) }
    var heard by remember { mutableStateOf(false) }
    val listen = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult(),
    ) { r ->
        val spoken = r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        if (spoken.isNullOrBlank()) { talking = false; return@rememberLauncherForActivityResult }
        talking = true
        if (!model.voiceOn) model.changeVoiceOn(true)
        model.askBigThought(spoken.trim())
    }
    fun startListening() {
        model.stopSpeaking()
        val intent = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "de-DE")
            .putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Frag Deep Thought")
        try { listen.launch(intent) } catch (_: android.content.ActivityNotFoundException) { model.toast("Keine Spracheingabe auf diesem Gerät") }
    }
    LaunchedEffect(model.speaking) {
        if (model.speaking) heard = true
        else if (heard && talking && model.bigThoughtAction == null) { heard = false; kotlinx.coroutines.delay(350); startListening() }
    }


    Box(Modifier.fillMaxSize().background(Color(0xFF050302))) {
        val empty = turns.isEmpty()
        Nebula(
            if (empty) Modifier.align(Alignment.Center).fillMaxWidth().height(420.dp)
            else Modifier.align(Alignment.TopCenter).padding(top = 40.dp).fillMaxWidth().height(260.dp),
            thinking,
        )
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = Color.White.copy(alpha = 0.8f)) }
                Column(Modifier.weight(1f)) {
                    T("DEEP THOUGHT", size = 13f, color = Color.White, weight = FontWeight.SemiBold, spacing = 3.sp)
                    T(model.bigThoughtSource, size = 11f, color = Amber.copy(alpha = 0.75f))
                }
                IconButton(onClick = { if (model.speaking) model.stopSpeaking() else model.changeVoiceOn(!model.voiceOn) }) {
                    Icon(
                        if (model.voiceOn) Icons.AutoMirrored.Outlined.VolumeUp else Icons.AutoMirrored.Outlined.VolumeOff,
                        if (model.voiceOn) "Vorlesen aus" else "Vorlesen an",
                        tint = if (model.speaking) Ember else Color.White.copy(alpha = if (model.voiceOn) 0.8f else 0.45f),
                    )
                }
                if (turns.isNotEmpty()) IconButton(onClick = { model.clearBigThought() }) { Icon(Icons.Outlined.DeleteSweep, "Neues Gespräch", tint = Color.White.copy(alpha = 0.6f)) }
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                if (empty) item { Spacer(Modifier.height(1.dp)) }
                itemsIndexed(turns) { _, turn ->
                    if (turn.fromMe) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                            Box(Modifier.widthIn(max = 300.dp).clip(RoundedCornerShape(18.dp, 18.dp, 4.dp, 18.dp)).background(Color.White.copy(alpha = 0.10f)).padding(horizontal = 14.dp, vertical = 10.dp)) {
                                T(turn.text, size = 15f, color = Color.White)
                            }
                        }
                    } else {
                        SelectionContainer {
                            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.Black.copy(alpha = 0.35f)).padding(horizontal = 4.dp, vertical = 4.dp)) {
                                T(turn.text, size = 15.5f, color = Color(0xFFF6EDE4), lineHeight = 23.sp)
                            }
                        }
                    }
                }
                if (thinking) item {
                    Row(Modifier.padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        BigThoughtMark(Modifier.size(22.dp), 0f, 1f, working = true)
                        T(thinkingLines[line % thinkingLines.size], size = 13.5f, color = Amber, modifier = Modifier.padding(start = 8.dp))
                    }
                }
            }
            if (model.bigThoughtNote.isNotEmpty()) {
                T(model.bigThoughtNote, size = 12f, color = Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(horizontal = 20.dp, vertical = 2.dp))
            }
            // Rückfrage, bevor Deep Thought etwas sendet, löscht oder verschiebt.
            model.bigThoughtAction?.let { (_, what) ->
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp).clip(RoundedCornerShape(16.dp))
                        .background(Color.White.copy(alpha = 0.06f)).border(1.dp, Ember.copy(alpha = 0.5f), RoundedCornerShape(16.dp)).padding(14.dp),
                ) {
                    T("Deep Thought fragt nach", size = 12f, color = Amber, weight = FontWeight.SemiBold, spacing = 1.sp)
                    T(what, size = 15f, color = Color.White, modifier = Modifier.padding(top = 6.dp))
                    Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(
                            Modifier.clip(RoundedCornerShape(50)).background(Ember).clickable { model.confirmBigThought() }.padding(horizontal = 18.dp, vertical = 9.dp),
                        ) { T("Ja, ausführen", size = 14f, color = Color.Black, weight = FontWeight.SemiBold) }
                        Box(
                            Modifier.clip(RoundedCornerShape(50)).border(1.dp, Color.White.copy(alpha = 0.3f), RoundedCornerShape(50)).clickable { model.declineBigThought() }.padding(horizontal = 18.dp, vertical = 9.dp),
                        ) { T("Nein", size = 14f, color = Color.White) }
                    }
                }
            }
            model.bigThoughtError?.let { err ->
                Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp).clip(RoundedCornerShape(12.dp)).background(DeepRed.copy(alpha = 0.22f)).padding(12.dp)) {
                    T(err, size = 13.5f, color = Color.White)
                    T("KI einrichten", size = 13.5f, color = Amber, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp).clickable { model.go(Screen.Settings) })
                }
            }
            if (empty && !thinking) {
                T(
                    if (playful) waiting[(System.currentTimeMillis() / 60000 % waiting.size).toInt()] else waiting[0],
                    size = 14f, color = Color.White.copy(alpha = 0.55f),
                    modifier = Modifier.align(Alignment.CenterHorizontally).padding(horizontal = 24.dp, vertical = 10.dp),
                )
            }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp)
                    .clip(RoundedCornerShape(26.dp)).background(Color.White.copy(alpha = 0.07f))
                    .border(1.dp, Ember.copy(alpha = 0.35f), RoundedCornerShape(26.dp))
                    .padding(start = 18.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.weight(1f).padding(vertical = 8.dp)) {
                    if (input.isEmpty()) T("Frag Deep Thought …", size = 15.5f, color = Color.White.copy(alpha = 0.35f))
                    BasicTextField(
                        input, { input = it },
                        textStyle = TextStyle(color = Color.White, fontSize = 15.5.sp, fontFamily = Fonts.ui),
                        cursorBrush = SolidColor(Ember),
                        maxLines = 5,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                val can = input.isNotBlank() && !thinking
                if (input.isBlank()) {
                    Box(
                        Modifier.padding(end = 6.dp).size(42.dp).clip(CircleShape).background(if (talking) Ember.copy(alpha = 0.25f) else Color.White.copy(alpha = 0.08f))
                            .clickable(enabled = !thinking) { startListening() },
                        contentAlignment = Alignment.Center,
                    ) { Icon(Icons.Outlined.Mic, "Sprechen", tint = if (talking) Ember else Color.White.copy(alpha = 0.75f), modifier = Modifier.size(21.dp)) }
                }
                Box(
                    Modifier.size(42.dp).clip(CircleShape).background(if (can) Ember else Color.White.copy(alpha = 0.08f))
                        .clickable(enabled = can) { model.askBigThought(input.trim()); input = "" },
                    contentAlignment = Alignment.Center,
                ) { Icon(Icons.AutoMirrored.Outlined.Send, "Fragen", tint = if (can) Color.Black else Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }
            }
        }
        model.bigThoughtSnapshot?.let { snap -> PixelDissolve(snap) { model.bigThoughtSnapshot = null } }
    }
}

/** Damit ein Gesprächsbeitrag sich leicht bauen lässt. */
fun turn(fromMe: Boolean, text: String) = AiChatTurn(fromMe, text)
