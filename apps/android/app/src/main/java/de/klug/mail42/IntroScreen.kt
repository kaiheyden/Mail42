package de.klug.mail42

import androidx.compose.foundation.Canvas
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import kotlinx.coroutines.launch
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/** Zwischenwert einer Animation: 0 vor `begin`, 1 nach `begin + duration`, dazwischen weich. */
private fun phase(t: Float, begin: Float, duration: Float, ease: Boolean = true): Float {
    val x = ((t - begin) / duration).coerceIn(0f, 1f)
    return if (ease) 1f - (1f - x).pow(3) else x
}

/** Feste Zufallsfolge, damit Sterne und Sternschnuppen bei jedem Start an derselben Stelle sind. */
private class Seeded(var seed: Long) {
    fun next(): Float {
        seed = seed * 16807 % 2147483647
        return (seed.toDouble() / 2147483647.0).toFloat()
    }
}

private class Star(val x: Float, val y: Float, val r: Float, val period: Float, val delay: Float)
private class Comet(val start: Float, val duration: Float, val x: Float, val y: Float, val dx: Float, val dy: Float, val length: Float)

private val stars: List<Star> = Seeded(42).let { s ->
    List(260) { Star(s.next(), s.next(), if (s.next() < 0.85f) 1.4f else 2.4f, 2f + s.next() * 3f, s.next()) }
}

private val comets: List<Comet> = Seeded(4242).let { s ->
    var at = 2.6f
    List(80) {
        val left = s.next() < 0.5f
        val length = 0.18f + s.next() * 0.12f
        val dx = (0.45f + s.next() * 0.3f) * if (left) -1 else 1
        val dy = 0.14f + s.next() * 0.14f
        val x = if (left) 0.5f + s.next() * 0.45f else 0.05f + s.next() * 0.45f
        val y = 0.03f + s.next() * 0.3f
        val duration = 0.9f + s.next() * 0.6f
        Comet(at, duration, x, y, dx, dy, length).also { at += 4.5f + s.next() * 6.5f }
    }
}

/**
 * Startbildschirm „42“: Sterne, ein Ring zeichnet sich, ein Punkt mit Kometenschweif jagt herum,
 * die Ziffern rollen wie ein Zählwerk und rasten auf 42 ein.
 * Danach erscheint der Start-Knopf; das Intro bleibt, bis jemand ihn drückt. Texte und Farben kommen
 * aus dem Kern, damit es aussieht wie unter Windows und auf dem Mac – nur fürs Telefon hochkant angeordnet.
 */
@Composable
fun IntroScreen(onStart: () -> Unit, onGame: () -> Unit, onPanik: () -> Unit = {}, onPerformance: () -> Unit = {}) {
    val spec = remember { Core.e.intro() }
    var t by remember { mutableFloatStateOf(0f) }
    var closing by remember { mutableStateOf(false) }
    // Seriöser Modus: dasselbe Bild, aber still – alles steht sofort da, ohne Zahlenrattern.
    val playful = LocalPlayful.current

    LaunchedEffect(Unit) {
        if (!playful) { t = 9f; return@LaunchedEffect }
        val begin = withFrameNanos { it }
        while (true) {
            withFrameNanos { now -> t = (now - begin) / 1e9f }
        }
    }
    val text = hex(spec.text)
    val accent = hex(spec.accent)
    val ringBlue = hex("#8FB4FF")
    val dim = hex("#8E9BC4")
    val ready = t * 1000 >= spec.durationMs.toFloat()

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .background(hex(spec.background))
            .clickable(remember { MutableInteractionSource() }, indication = null) {},
    ) {
        val density = LocalDensity.current
        val w = maxWidth.value
        val h = maxHeight.value
        val landscape = w > h
        val ring = if (landscape) min(h * 0.42f, 360f) else min(w * 0.74f, 360f)
        val cx = w / 2
        val cy = if (landscape) h * 0.36f else h * 0.36f
        val belowRing = cy + ring / 2

        // Sterne, Sternschnuppen, Ringe und der kreisende Punkt
        Canvas(Modifier.fillMaxSize()) {
            val px = density.density
            val starColor = hex("#DDE6FF")
            for (s in stars) {
                val alpha = if (t < s.delay) 0.25f else 0.25f + 0.75f * (0.5f - 0.5f * cos((t - s.delay) / s.period * 2 * PI.toFloat()))
                drawCircle(starColor.copy(alpha = alpha), radius = s.r * px / 2, center = Offset(s.x * size.width, s.y * size.height))
            }
            for (c in comets) {
                if (t < c.start || t > c.start + c.duration) continue
                val p = (t - c.start) / c.duration
                val glow = when {
                    p < 0.2f -> 0.85f * p / 0.2f
                    p < 0.65f -> 0.85f - 0.15f * (p - 0.2f) / 0.45f
                    else -> 0.7f * (1 - (p - 0.65f) / 0.35f)
                }
                val head = Offset((c.x + c.dx * p) * size.width, (c.y + c.dy * p) * size.height)
                val angle = atan2(c.dy * size.height, c.dx * size.width)
                val len = c.length * size.width
                val tail = Offset(head.x - cos(angle) * len, head.y - sin(angle) * len)
                drawLine(
                    Brush.linearGradient(listOf(Color(0x00BED7FF), Color(0x6EC8DEFF), Color.White), tail, head),
                    tail, head, strokeWidth = 2 * px, cap = StrokeCap.Round, alpha = glow,
                )
            }
            val center = Offset(cx * px, cy * px)
            val r = ring / 2 * px
            // Welle, die sich einmal ausbreitet
            val warp = phase(t, 0f, 2.75f, ease = false)
            val warpAlpha = if (t < 0.83f) 0.9f * phase(t, 0f, 0.83f, false) else 0.9f * (1 - phase(t, 0.83f, 1.92f, false))
            drawCircle(ringBlue.copy(alpha = 0.35f * warpAlpha), radius = r * 1.7f * (0.2f + 1.6f * warp), center = center, style = Stroke(px))
            drawCircle(ringBlue.copy(alpha = 0.18f), radius = r, center = center, style = Stroke(px))
            // Der Ring zeichnet sich
            val sweep = 360f * phase(t, 0.25f, 2.25f)
            drawArc(
                accent.copy(alpha = phase(t, 0.25f, 1f, false)), -90f, sweep, false,
                topLeft = Offset(center.x - r, center.y - r), size = Size(2 * r, 2 * r),
                style = Stroke(2 * px, cap = StrokeCap.Round),
            )
            // Schockwelle, wenn die 42 einrastet
            val land = rollEnd(spec.answer.length - 1)
            if (t > land && t < land + 1.1f) {
                val q = (t - land) / 1.1f
                drawCircle(ringBlue.copy(alpha = 0.5f * (1 - q)), radius = r * (1f + 0.9f * q), center = center, style = Stroke((2.5f - 1.5f * q) * px))
                drawCircle(
                    Brush.radialGradient(listOf(ringBlue.copy(alpha = 0.22f * (1 - q)), Color.Transparent), center, r),
                    radius = r, center = center,
                )
            }
            // Alles, was kreist, startet schnell, wird immer langsamer, bleibt stehen und verschwindet (Kai).
            // Im seriösen Modus bleibt der Punkt ruhig stehen.
            val spinEnd = 5.0f
            val gone = if (playful) 1f - phase(t, spinEnd + 0.4f, 0.8f, false) else 1f
            /** 0 = Anfang, 1 = steht. */
            fun spin(at: Float, begin: Float) = phase(at, begin, spinEnd - begin)
            // Zweite, geneigte Bahn: ein kleiner Begleiter kreist gegenläufig, wie ein Mond
            val moonAlpha = phase(t, 1.2f, 1.2f, false) * gone
            fun moonAngle(at: Float) = -1.6f * 2 * PI.toFloat() * spin(at, 1.2f)
            if (moonAlpha > 0f) {
                rotate(-28f, center) {
                    val rx = r * 1.32f
                    val ry = r * 0.42f
                    drawOval(ringBlue.copy(alpha = 0.10f * moonAlpha), Offset(center.x - rx, center.y - ry), Size(2 * rx, 2 * ry), style = Stroke(px))
                    for (i in 0 until 14) {
                        val am = moonAngle(t - i * 0.02f)
                        val pm = Offset(center.x + cos(am) * rx, center.y + sin(am) * ry)
                        val k = 1f - i / 14f
                        drawCircle(accent.copy(alpha = 0.55f * k * k * moonAlpha), radius = (1.2f + 1.6f * k) * px, center = pm)
                    }
                }
            }
            // Der Punkt kreist erst schnell, mit Kometenschweif und Funken, und läuft dann aus
            val dotAlpha = phase(t, 0.5f, 0.5f, false) * gone
            fun angle(at: Float): Float = 3.5f * 2 * PI.toFloat() * spin(at, 0.5f) - PI.toFloat() / 2
            val a = angle(t)
            val trail = 56
            for (i in trail downTo 1) {
                // Der Schweif folgt der echten Bahn: schnell lang, langsam kurz, im Stand weg.
                val ai = angle(t - i * 0.006f)
                val k = 1f - i / trail.toFloat()
                val p = Offset(center.x + cos(ai) * r, center.y + sin(ai) * r)
                drawCircle(ringBlue.copy(alpha = 0.6f * k * k * dotAlpha), radius = (1f + 4.5f * k) * px, center = p)
            }
            // Funken lösen sich vom Punkt und treiben nach außen, solange er Tempo hat
            if (t > 0.6f) {
                val every = 0.05f
                val last = (t / every).toInt()
                for (n in last downTo maxOf(last - 18, 0)) {
                    val born = n * every
                    if (born < 0.6f) break
                    val life = (t - born) / 0.9f
                    if (life !in 0f..1f) continue
                    val bornSpeed = (1f - ((born - 0.5f) / (spinEnd - 0.5f)).coerceIn(0f, 1f))
                    if (bornSpeed <= 0.05f) continue
                    val jitter = ((n * 7919) % 100) / 100f
                    val ab = angle(born) + (jitter - 0.5f) * 0.12f
                    val out = r + (6 + 26 * jitter) * px * life
                    val sp = Offset(center.x + cos(ab) * out, center.y + sin(ab) * out)
                    drawCircle(Color.White.copy(alpha = 0.7f * (1 - life) * dotAlpha * bornSpeed), radius = (0.6f + 1.2f * (1 - life)) * px, center = sp)
                }
            }
            val dot = Offset(center.x + cos(a) * r, center.y + sin(a) * r)
            // Beim Verschwinden glimmt der Punkt kurz auf und wird dabei kleiner.
            val fadeK = if (playful) phase(t, spinEnd + 0.4f, 0.8f, false) else 0f
            val glowR = (30 + 26 * fadeK * (1 - fadeK) * 4) * px
            drawCircle(
                Brush.radialGradient(listOf(ringBlue.copy(alpha = 0.85f * dotAlpha), ringBlue.copy(alpha = 0.25f * dotAlpha), Color.Transparent), dot, glowR),
                radius = glowR, center = dot,
            )
            drawCircle(Color.White.copy(alpha = dotAlpha), radius = 5.5f * px * (1f - 0.6f * fadeK), center = dot)
        }

        // Die Zahl rollt wie ein Zählwerk ein und rastet auf 42 ein. Wer sie antippt, wenn sie steht, findet das Spiel.
        val land = rollEnd(spec.answer.length - 1)
        val bump = if (t < land) 0f else (1 - phase(t, land, 0.45f, false))
        RollingNumber(
            answer = spec.answer,
            t = t,
            color = text,
            glow = ringBlue,
            size = ring * 0.46f,
            modifier = Modifier
                .width(ring.dp)
                .height((ring * 0.8f).dp)
                .offset { IntOffset(((cx - ring / 2) * density.density).roundToInt(), ((cy - ring * 0.44f) * density.density).roundToInt()) }
                .scale((0.86f + 0.14f * phase(t, 0.3f, 0.7f)) * (1f + 0.07f * bump * bump))
                .alpha(phase(t, 0.3f, 0.5f, false))
                .clickable(remember { MutableInteractionSource() }, indication = null) { if (playful && t > 2.5f && !closing) onGame() },
        )

        // Schriftzug und Satz
        Below(belowRing, w) {
            Text(
                spec.wordmark, color = text, fontFamily = Fonts.grotesk, fontWeight = FontWeight.Medium,
                fontSize = 24.sp, letterSpacing = 7.sp, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth()
                    .offset(y = (40 + 10 * (1 - phase(t, 2f, 1f))).dp)
                    .alpha(phase(t, 2f, 1f, false)),
            )
            Text(
                spec.tagline, color = hex("#C9D3F2"), fontFamily = Fonts.ui, fontWeight = FontWeight.Light,
                fontSize = 16.sp, lineHeight = 22.sp, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 32.dp)
                    .offset(y = (62 + 10 * (1 - phase(t, 2.38f, 1f))).dp)
                    .alpha(phase(t, 2.38f, 1f, false)),
            )
        }

        // Balken, der dem Start-Knopf Platz macht
        val buttonY = if (landscape) h * 0.80f else h * 0.76f
        Box(
            Modifier
                .offset(x = (cx - 100).dp, y = buttonY.dp)
                .size(200.dp, 2.dp)
                .alpha(phase(t, 2.38f, 0.62f, false) * (1 - phase(t, 5.6f, 0.3f, false)))
                .background(ringBlue.copy(alpha = 0.18f)),
        ) {
            Box(Modifier.size((200 * phase(t, 2.5f, 3.1f, false)).dp, 2.dp).background(accent))
        }

        val appear = phase(t, 5.7f, 0.7f)
        val halo = appear * 0.8f * if (t < 6.4f) 0.4f else 0.4f + 0.6f * (0.5f - 0.5f * cos((t - 6.4f) / 1.6f * PI.toFloat()))
        Box(
            Modifier.fillMaxWidth().offset(y = (buttonY - 32 + 10 * (1 - appear)).dp).alpha(phase(t, 5.7f, 0.7f, false)),
            contentAlignment = Alignment.TopCenter,
        ) {
            Box(
                Modifier.size(320.dp, 120.dp).offset(y = (-31).dp).alpha(halo)
                    .background(Brush.radialGradient(listOf(hex("#5B8CFF").copy(alpha = 0.16f), hex("#5B8CFF").copy(alpha = 0.05f), Color.Transparent))),
            )
            StartButton("Mail42 starten", hex("#5B8CFF"), playful) {
                if (ready && !closing) {
                    closing = true
                    onStart()
                }
            }
        }

        // Kai 14.12.2026: Modus gleich hier wählen. Panik: nur die Wahl blendet aus. Performance: Seriös,
        // das Startbild zerfällt in feinem Pixelstaub und es geht auf die Kachelseite.
        var picked by remember { mutableStateOf(false) }
        val pickGone by androidx.compose.animation.core.animateFloatAsState(if (picked) 0f else 1f, tween(450), label = "wahl")
        val modeAppear = phase(t, 6.0f, 0.7f, false) * pickGone
        // Kai 21.12.2026: keine Kreise mehr, nur die Worte, die leicht pulsieren (atmen).
        val breath = rememberInfiniteTransition(label = "wahl-atmen")
        val pulse by breath.animateFloat(
            0f, 1f,
            infiniteRepeatable(tween(2600, easing = androidx.compose.animation.core.FastOutSlowInEasing), RepeatMode.Reverse),
            label = "puls",
        )
        val glow = if (Motion.off) 0.5f else pulse
        if (modeAppear > 0.01f) Row(
            Modifier.fillMaxWidth().offset(y = (buttonY + 62).dp).alpha(modeAppear),
            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(36.dp, Alignment.CenterHorizontally),
        ) {
            @Composable
            fun Mode(title: String, on: Boolean, click: () -> Unit) {
                val base = if (on) 0.62f else 0.38f
                Box(
                    Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                        .clickable(enabled = !picked && !closing) { click() }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(title, color = Color.White.copy(alpha = base + 0.3f * glow), fontFamily = Fonts.ui,
                        fontSize = 13.sp, letterSpacing = 1.2.sp, maxLines = 1)
                }
            }
            Mode("Normal", playful) { picked = true; onPanik() }
            Mode("Performance", !playful) {
                if (!ready) return@Mode
                picked = true; closing = true; onPerformance()
            }
        }

        Text(
            spec.footer, color = dim, fontFamily = Fonts.ui, fontSize = 12.sp, letterSpacing = 0.6.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(horizontal = 24.dp)
                .padding(bottom = 40.dp).alpha(phase(t, 2.75f, 0.88f, false) * (1f - modeAppear)),
        )
    }
}

/** Wann eine Ziffernspalte startet und wann sie einrastet (Sekunden ab Start). */
private fun rollStart(col: Int) = 0.3f + 0.12f * col
private fun rollEnd(col: Int) = 1.75f + 0.55f * col

/** Weiches Abbremsen mit kleinem Überschwingen, wie ein Zählwerk, das einrastet. */
private fun easeOutBack(x: Float): Float {
    val c1 = 1.1f
    val c3 = c1 + 1
    val y = x - 1
    return 1 + c3 * y * y * y + c1 * y * y
}

/**
 * Die 42 als Zählwerk: Jede Spalte rollt von unten nach oben durch die Ziffern, schnell und leicht
 * verwischt, bremst dann ab und rastet mit kleinem Federn ein – erst die 4, kurz danach die 2.
 */
@Composable
private fun RollingNumber(answer: String, t: Float, color: Color, glow: Color, size: Float, modifier: Modifier) {
    val measurer = rememberTextMeasurer()
    val style = TextStyle(color = color, fontFamily = Fonts.grotesk, fontWeight = FontWeight.Bold, fontSize = size.sp)
    val glyphs = remember(size) { List(10) { measurer.measure(it.toString(), style) } }
    Canvas(modifier) {
        val cellH = glyphs[0].size.height.toFloat()
        val cellW = glyphs.maxOf { it.size.width }.toFloat() * 0.92f
        val totalW = cellW * answer.length
        val top = (this.size.height - cellH) / 2
        answer.forEachIndexed { col, ch ->
            val target = ch.digitToIntOrNull() ?: 0
            val rounds = 3 + 2 * col
            val total = (rounds * 10 + target).toFloat()
            val x0 = rollStart(col)
            val x1 = rollEnd(col)
            val x = ((t - x0) / (x1 - x0)).coerceIn(0f, 1f)
            val pos = total * easeOutBack(x)
            // Geschwindigkeit in Ziffern pro Sekunde, für die Unschärfe
            val dx = 0.016f
            val speed = kotlin.math.abs(total * (easeOutBack(((t + dx - x0) / (x1 - x0)).coerceIn(0f, 1f)) - easeOutBack(x))) / dx
            val blur = (speed / 30f).coerceIn(0f, 1f)
            val k = kotlin.math.floor(pos).toInt()
            val frac = pos - k
            val left = (this.size.width - totalW) / 2 + col * cellW
            for (j in -1..1) {
                val d = Math.floorMod(k + j, 10)
                val g = glyphs[d]
                val y = top + (j - frac) * cellH
                val gx = left + (cellW - g.size.width) / 2
                // Je weiter eine Ziffer von der Mitte weg ist, desto blasser: sie kommt aus dem Nichts.
                val near = (1f - kotlin.math.abs(y - top) / (cellH * 0.85f)).coerceIn(0f, 1f)
                if (near <= 0f) continue
                val base = (1f - 0.6f * blur) * near
                drawText(g, topLeft = Offset(gx, y), alpha = base)
                if (blur > 0.05f) {
                    // ein Nachzieher statt echter Bewegungsunschärfe
                    drawText(g, topLeft = Offset(gx, y + cellH * 0.12f * blur), alpha = 0.25f * blur * near)
                }
            }
            // Kurzes Aufleuchten beim Einrasten
            if (t > x1 && t < x1 + 0.6f) {
                val q = 1f - (t - x1) / 0.6f
                drawText(glyphs[target], color = glow, topLeft = Offset(left + (cellW - glyphs[target].size.width) / 2, top), alpha = 0.55f * q)
            }
        }
    }
}

@Composable
private fun Below(top: Float, width: Float, content: @Composable () -> Unit) {
    Box(Modifier.width(width.dp).offset(y = top.dp)) {
        androidx.compose.foundation.layout.Column { content() }
    }
}

/**
 * Der Start-Knopf: dunkel und schlicht, feiner blauer Rand mit leichtem Schein. Beim Antippen zerfällt
 * erst „Keine Panik“ da, dann zerfällt er von links nach rechts zu Pixelstaub, danach geht es zu den Mails.
 */
@Composable
private fun StartButton(label: String, glow: Color, playful: Boolean, onClick: () -> Unit) {
    val scope = rememberCoroutineScope()
    val progress = remember { Animatable(0f) }
    var busy by remember { mutableStateOf(false) }
    var panic by remember { mutableStateOf(false) }
    val grains = remember { List(160) { FloatArray(4) { Random.nextFloat() } } }
    val shape = RoundedCornerShape(50)
    val red = hex("#FF4D6A")
    val orbit = remember { Animatable(0f) }
    val nudge = remember { Animatable(0f) }
    LaunchedEffect(playful) {
        if (!playful) return@LaunchedEffect
        launch { while (true) { orbit.snapTo(0f); orbit.animateTo(1f, tween(2600, easing = LinearEasing)) } }
        while (true) { nudge.animateTo(1f, tween(700)); nudge.animateTo(0f, tween(700)); delay(900) }
    }
    Box(
        Modifier
            .drawWithContent {
                val t = progress.value
                if (t <= 0f) {
                    drawContent()
                    return@drawWithContent
                }
                val front = size.width * (t / 0.7f)
                clipRect(left = front.coerceAtMost(size.width)) { this@drawWithContent.drawContent() }
                grains.forEachIndexed { i, g ->
                    val born = g[0] * 0.7f
                    val life = (t - born) / 0.3f
                    if (life <= 0f || life >= 1f) return@forEachIndexed
                    val drift = Offset((8 + g[2] * 34).dp.toPx() * life, -(6 + g[3] * 30).dp.toPx() * life)
                    val c = if (i % 4 == 0) Color.White else glow
                    drawCircle(
                        c.copy(alpha = (1f - life) * 0.9f),
                        radius = (0.8f + g[3] * 1.3f).dp.toPx(),
                        center = Offset(g[0] * size.width, size.height * (0.15f + g[1] * 0.7f)) + drift,
                    )
                }
            }
            .drawBehind {
                // Ein kleiner Komet läuft am Rand entlang, wie der Punkt um die 42.
                val h = size.height
                val rr = h / 2
                val straight = size.width - 2 * rr
                val perimeter = 2 * straight + 2 * PI.toFloat() * rr
                fun at(d0: Float): Offset {
                    var d = ((d0 % perimeter) + perimeter) % perimeter
                    if (d < straight) return Offset(rr + d, 0f)
                    d -= straight
                    val arc = PI.toFloat() * rr
                    if (d < arc) { val a = -PI.toFloat() / 2 + d / rr; return Offset(size.width - rr + cos(a) * rr, rr + sin(a) * rr) }
                    d -= arc
                    if (d < straight) return Offset(size.width - rr - d, h)
                    d -= straight
                    val a = PI.toFloat() / 2 + d / rr
                    return Offset(rr + cos(a) * rr, rr + sin(a) * rr)
                }
                drawRoundRect(
                    Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.07f), Color.White.copy(alpha = 0.015f))),
                    cornerRadius = CornerRadius(rr, rr),
                )
                drawRoundRect(
                    Brush.horizontalGradient(listOf(glow.copy(alpha = 0.45f), glow.copy(alpha = 0.18f), red.copy(alpha = 0.35f))),
                    cornerRadius = CornerRadius(rr, rr), style = Stroke(1.dp.toPx()),
                )
                val head = orbit.value * perimeter
                val trail = 34
                for (i in trail downTo 1) {
                    val k = 1f - i / trail.toFloat()
                    drawCircle(glow.copy(alpha = 0.75f * k * k), radius = (0.6f + 1.6f * k).dp.toPx(), center = at(head - i * 2.4f.dp.toPx()))
                }
                val p = at(head)
                drawCircle(Brush.radialGradient(listOf(glow.copy(alpha = 0.7f), Color.Transparent), p, 14.dp.toPx()), radius = 14.dp.toPx(), center = p)
                drawCircle(Color.White, radius = 2.2f.dp.toPx(), center = p)
            }
            .height(52.dp)
            .clip(shape)
            .clickable(enabled = !busy) {
                busy = true
                if (!playful) { onClick(); return@clickable }
                scope.launch {
                    panic = true
                    delay(520)
                    progress.animateTo(1f, tween(800, easing = androidx.compose.animation.core.FastOutSlowInEasing))
                    onClick()
                }
            }
            .padding(horizontal = 30.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // Kai 14.12.2026: Der Knopf schrumpfte kurz, weil „Keine Panik“ kürzer ist. Jetzt hält der
            // unsichtbare Originaltext die Breite, der Text blendet nur über und geht fließend in den Staub.
            Box(contentAlignment = Alignment.Center) {
                Text(label.uppercase(), color = Color.Transparent, fontFamily = Fonts.grotesk,
                    fontWeight = FontWeight.Medium, fontSize = 13.sp, letterSpacing = 4.sp)
                androidx.compose.animation.Crossfade(panic, animationSpec = tween(380), label = "start") { on ->
                    Text(
                        (if (on) "Keine Panik" else label).uppercase(), color = Color.White.copy(alpha = 0.94f), fontFamily = Fonts.grotesk,
                        fontWeight = FontWeight.Medium, fontSize = 13.sp, letterSpacing = 4.sp,
                    )
                }
            }
            Icon(
                Icons.AutoMirrored.Filled.ArrowForward, null, tint = hex("#9DBBFF"),
                modifier = Modifier.padding(start = 12.dp).offset(x = (4 * nudge.value).dp).size(15.dp).alpha(0.6f + 0.4f * nudge.value),
            )
        }
    }
}
