package de.klug.mail42

import androidx.compose.foundation.Canvas
import kotlinx.coroutines.launch
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.animation.core.tween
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
 * Startbildschirm „42“: Sterne, ein Ring zeichnet sich, Zahlen rattern und bleiben bei 42 stehen.
 * Danach erscheint der Start-Knopf; das Intro bleibt, bis jemand ihn drückt. Texte und Farben kommen
 * aus dem Kern, damit es aussieht wie unter Windows und auf dem Mac – nur fürs Telefon hochkant angeordnet.
 */
@Composable
fun IntroScreen(onStart: () -> Unit, onGame: () -> Unit) {
    val spec = remember { Core.e.intro() }
    var t by remember { mutableFloatStateOf(0f) }
    var digits by remember { mutableStateOf("00") }
    var closing by remember { mutableStateOf(false) }
    // Seriöser Modus: dasselbe Bild, aber still – alles steht sofort da, ohne Zahlenrattern.
    val playful = LocalPlayful.current

    LaunchedEffect(Unit) {
        if (!playful) { t = 9f; digits = spec.answer; return@LaunchedEffect }
        val begin = withFrameNanos { it }
        while (true) {
            withFrameNanos { now -> t = (now - begin) / 1e9f }
        }
    }
    LaunchedEffect(Unit) {
        if (!playful) return@LaunchedEffect
        delay(380)
        repeat(34) {
            digits = Random.nextInt(10, 100).toString()
            delay(50)
        }
        digits = spec.answer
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
            // Punkt kreist
            val dotAlpha = phase(t, 0.5f, 0.75f, false)
            val a = (maxOf(t - 0.5f, 0f) / 6f * 2 * PI.toFloat()) - PI.toFloat() / 2
            val dot = Offset(center.x + cos(a) * r, center.y + sin(a) * r)
            drawCircle(
                Brush.radialGradient(listOf(ringBlue.copy(alpha = 0.7f * dotAlpha), Color.Transparent), dot, 22 * px),
                radius = 22 * px, center = dot,
            )
            drawCircle(Color.White.copy(alpha = dotAlpha), radius = 6 * px, center = dot)
        }

        // Die Zahl springt herein. Wer sie antippt, wenn sie steht, findet das Spiel.
        val pop = phase(t, 0.38f, 0.9f)
        val settle = phase(t, 1.28f, 0.6f, false)
        val digitScale = if (t < 1.28f) 0.6f + 0.46f * pop else 1.06f - 0.06f * settle
        Text(
            digits,
            color = text,
            fontFamily = Fonts.grotesk,
            fontWeight = FontWeight.Bold,
            fontSize = (ring * 0.46f).sp,
            letterSpacing = (-ring * 0.018f).sp,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .width(ring.dp)
                .offset { IntOffset(((cx - ring / 2) * density.density).roundToInt(), ((cy - ring * 0.33f) * density.density).roundToInt()) }
                .scale(digitScale)
                .alpha(phase(t, 0.38f, 0.9f, false))
                .clickable(remember { MutableInteractionSource() }, indication = null) { if (playful && t > 2f && !closing) onGame() },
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
            Modifier.fillMaxWidth().offset(y = (buttonY - 29 + 10 * (1 - appear)).dp).alpha(phase(t, 5.7f, 0.7f, false)),
            contentAlignment = Alignment.TopCenter,
        ) {
            Box(
                Modifier.size(320.dp, 120.dp).offset(y = (-31).dp).alpha(halo)
                    .background(Brush.radialGradient(listOf(hex("#5B8CFF").copy(alpha = 0.32f), hex("#5B8CFF").copy(alpha = 0.1f), Color.Transparent))),
            )
            StartButton("Mail42 starten", hex("#5B8CFF"), playful) {
                if (ready && !closing) {
                    closing = true
                    onStart()
                }
            }
        }

        Text(
            spec.footer, color = dim, fontFamily = Fonts.ui, fontSize = 12.sp, letterSpacing = 0.6.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(horizontal = 24.dp)
                .padding(bottom = 40.dp).alpha(phase(t, 2.75f, 0.88f, false)),
        )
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
            .height(46.dp)
            .clip(shape)
            .background(hex("#0B1430").copy(alpha = 0.72f))
            .border(1.dp, Brush.verticalGradient(listOf(glow.copy(alpha = 0.7f), glow.copy(alpha = 0.25f))), shape)
            .clickable(enabled = !busy) {
                busy = true
                if (!playful) { onClick(); return@clickable }
                scope.launch {
                    panic = true
                    delay(750)
                    progress.animateTo(1f, tween(550, easing = LinearEasing))
                    onClick()
                }
            }
            .padding(horizontal = 26.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            androidx.compose.animation.Crossfade(panic, label = "start") { on ->
                Text(
                    if (on) "Keine Panik" else label, color = Color.White.copy(alpha = 0.92f), fontFamily = Fonts.grotesk,
                    fontWeight = FontWeight.Medium, fontSize = 15.sp, letterSpacing = 2.2.sp,
                )
            }
            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, tint = hex("#9DBBFF"), modifier = Modifier.padding(start = 10.dp).size(16.dp))
        }
    }
}
