package de.klug.mail42

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.withFrameNanos
import de.klug.mail42.core.GameEnemy
import de.klug.mail42.core.GameSound
import de.klug.mail42.core.GameSpec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.RepeatMode
import androidx.compose.ui.unit.IntOffset
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.material3.Icon
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.LocalFireDepartment

/**
 * „Keine Panik“: das versteckte Mini-Spiel hinter der 42. Ein Postschiff verteidigt den Posteingang gegen
 * galaktische Bürokraten. Texte, Figuren, Punkte und Töne kommen aus dem Kern (core/src/game.rs), Ablauf und
 * Zeichnung wie unter Windows und auf dem Mac. Fürs Telefon: quer, und gesteuert wird mit dem Finger –
 * wo der Finger liegt, fliegt das Schiff hin, und solange er liegt, wird gefeuert.
 */
class GameModel(val spec: GameSpec, private val audio: GameAudio, portrait: Boolean = false) {
    enum class Mode { READY, PLAYING, OVER }

    class Foe(val kind: GameEnemy, val col: Int, val row: Int) {
        var x = 0.0; var y = 0.0
        var alive = true
        /** 0 = in der Formation, 1 = Sturzflug, 2 = fliegt zurück an seinen Platz. */
        var state = 0
        var t = 0.0
        val w = 36.0; val h = 30.0
    }

    sealed interface Look {
        class Form(val label: String) : Look
        class Word(val word: String) : Look
        data object Towel : Look
    }

    class Drop(val look: Look, val w: Double, val h: Double, val vy: Double, val wiggle: Double = 0.0) {
        var x = 0.0; var y = 0.0; var baseX = 0.0; var t = 0.0
    }

    class Shot(var x: Double, var y: Double) { val w = 12.0; val h = 18.0 }
    class Floater(val text: String, val x: Double, var y: Double, var life: Double)
    class Star(var x: Double, var y: Double, val speed: Double, val near: Boolean)

    companion object {
        const val SHIP_W = 48.0
        const val SHIP_H = 34.0
    }

    // Hochkant am Handy: schmaleres, höheres Feld, damit nichts winzig wird.
    val width = if (portrait) 660.0 else spec.fieldWidth.toDouble()
    val height = if (portrait) 1040.0 else spec.fieldHeight.toDouble()
    val playerY = height - 52

    var mode = Mode.READY

        private set
    var score = 0
        private set
    var best = 0
    var lives = spec.lives.toInt()
        private set
    var wave = 0
        private set
    val foes = mutableListOf<Foe>()
    val shots = mutableListOf<Shot>()
    val drops = mutableListOf<Drop>()
    val towels = mutableListOf<Drop>()
    val floaters = mutableListOf<Floater>()
    val stars = List(70) { i -> val near = i % 4 == 0; Star(Random.nextDouble(width), Random.nextDouble(height), if (near) 26.0 else 11.0, near) }
    var px = width / 2
        private set
    var time = 0.0
        private set
    var invulnerable = 0.0
        private set
    var message = ""
        private set
    var messageLeft = 0.0
        private set
    var heading = spec.title
        private set
    var body = spec.subtitle
        private set

    /** Wohin der Finger das Schiff zieht (null = kein Finger auf dem Feld). */
    var target: Double? = null
    private var answered = false
    private var fireQueued = false
    private var cooldown = 0.0
    private var overSince = 0.0
    private var fx = 0.0; private var fy = 0.0; private var fdir = 1.0
    private var diveTimer = 0.0; private var fireTimer = 0.0; private var towelTimer = 0.0; private var waveDelay = 0.0

    // ---------------------------------------------------------------- Bedienung

    fun touchDown(x: Double) {
        when (mode) {
            Mode.READY -> start()
            Mode.OVER -> if (time - overSince > 1.2) start()
            Mode.PLAYING -> { target = x; fireQueued = true }
        }
    }

    fun touchMove(x: Double) {
        if (mode == Mode.PLAYING) target = x
    }

    fun touchUp() {
        target = null
    }

    /** Feuerknopf rechts gedrückt halten: schießt, so schnell es geht. */
    var fireHeld = false

    /** Linker Daumen: wischen verschiebt das Schiff um die Strecke, die der Finger fährt. */
    fun nudge(dx: Double) {
        if (mode != Mode.PLAYING) return
        target = null
        px = (px + dx).coerceIn(30.0, width - 30)
    }

    fun start() {
        foes.clear(); shots.clear(); drops.clear(); towels.clear(); floaters.clear()
        mode = Mode.PLAYING
        score = 0
        lives = spec.lives.toInt()
        wave = 1
        answered = false
        fireQueued = false
        cooldown = 0.3
        invulnerable = 1.2
        messageLeft = 0.0
        towelTimer = spec.towelSeconds.toDouble()
        waveDelay = 0.0
        px = width / 2
        buildFormation()
    }

    private fun gameOver() {
        mode = Mode.OVER
        overSince = time
        foes.clear(); shots.clear(); drops.clear(); towels.clear(); floaters.clear()
        target = null
        audio.play("over")
        heading = spec.overTitle
        body = "${spec.overLines.randomOrNull() ?: ""}\n\n${spec.scoreLabel}  $score   ·   ${spec.bestLabel}  $best"
        messageLeft = 0.0
    }

    private fun buildFormation() {
        foes.clear()
        fx = 0.0; fy = 0.0; fdir = 1.0
        diveTimer = 4.0
        fireTimer = 2.0
        var row = 0
        for (kind in spec.enemies) {
            repeat(kind.rows.toInt()) {
                for (col in 0 until spec.columns.toInt()) {
                    val f = Foe(kind, col, row)
                    f.x = slotX(f); f.y = slotY(f)
                    foes.add(f)
                }
                row++
            }
        }
    }

    private fun slotX(f: Foe) = width / 2 - (spec.columns.toInt() - 1) * 31.0 + f.col * 62.0 + fx
    private fun slotY(f: Foe) = 96 + f.row * 44.0 + fy + sin(time * 2 + f.col * 0.7) * 4

    /** Ein Bild weiter. */
    fun step(dt: Double) {
        if (dt <= 0) return
        time += dt
        for (s in stars) {
            s.y += s.speed * dt
            if (s.y > height) s.y -= height
        }
        if (mode == Mode.PLAYING) update(dt)
        val it = floaters.iterator()
        while (it.hasNext()) {
            val f = it.next()
            f.life -= dt
            f.y -= 30 * dt
            if (f.life <= 0) it.remove()
        }
        if (messageLeft > 0) messageLeft -= dt
    }

    private fun update(dt: Double) {
        // Postschiff: folgt dem Finger, schnell, aber nicht sprunghaft
        target?.let { tx ->
            val d = tx - px
            val maxStep = 900 * dt
            px += d.coerceIn(-maxStep, maxStep)
        }
        px = px.coerceIn(30.0, width - 30)
        invulnerable -= dt

        cooldown -= dt
        val fire = target != null || fireQueued || fireHeld
        if (fire && cooldown <= 0 && shots.size < 3) {
            fireQueued = false
            cooldown = 0.28
            shots.add(Shot(px, playerY - 26))
            audio.play("shoot")
        }

        // Schüsse
        val si = shots.iterator()
        while (si.hasNext()) {
            val s = si.next()
            s.y -= 540 * dt
            val hit = foes.firstOrNull { it.alive && overlap(s.x, s.y, s.w, s.h, it.x, it.y, it.w, it.h) }
            if (hit != null) kill(hit)
            if (hit != null || s.y < -12) si.remove()
        }

        // Formation
        val living = foes.filter { it.alive }
        if (living.isEmpty()) {
            if (waveDelay <= 0) {
                wave++
                waveDelay = 1.6
                showMessage(spec.waveMessage.replace("{n}", wave.toString()), 2.6)
                audio.play("wave")
            } else {
                waveDelay -= dt
                if (waveDelay <= 0) buildFormation()
            }
        } else {
            val minCol = living.minOf { it.col }
            val maxCol = living.maxOf { it.col }
            val speed = (26 + wave * 7) * (1 + 1.6 * (1 - living.size.toDouble() / max(1, foes.size)))
            fx += fdir * speed * dt
            val origin = width / 2 - (spec.columns.toInt() - 1) * 31.0 + fx
            if (fdir > 0 && origin + maxCol * 62 + 22 > width - 14) {
                fdir = -1.0; fy += 12
            } else if (fdir < 0 && origin + minCol * 62 - 22 < 14) {
                fdir = 1.0; fy += 12
            }

            diveTimer -= dt
            if (diveTimer <= 0) {
                diveTimer = max(1.1, 3.4 - wave * 0.3) * (0.7 + Random.nextDouble(0.6))
                foes.filter { it.alive && it.state == 0 }.randomOrNull()?.let { it.state = 1; it.t = 0.0 }
            }
            fireTimer -= dt
            if (fireTimer <= 0) {
                fireTimer = max(0.5, 2.0 - wave * 0.16) * (0.6 + Random.nextDouble(0.8))
                foes.filter { it.alive && it.y > 0 && it.y < 440 }.randomOrNull()?.let { dropFrom(it) }
            }
        }

        var tooLow = false
        for (f in foes) {
            if (!f.alive) continue
            when (f.state) {
                0 -> {
                    f.x = slotX(f); f.y = slotY(f)
                    if (f.y > 478) tooLow = true
                }
                1 -> {
                    f.t += dt
                    f.y += (150 + wave * 12) * dt
                    val toward = if (px > f.x) 1.0 else if (px < f.x) -1.0 else 0.0
                    f.x += cos(f.t * 3.2) * 150 * dt + toward * 30 * dt
                    f.x = f.x.coerceIn(20.0, width - 20)
                    if (f.y > height + 30) { f.y = -30.0; f.state = 2 }
                }
                else -> {
                    val dx = slotX(f) - f.x
                    val dy = slotY(f) - f.y
                    val dist = sqrt(dx * dx + dy * dy)
                    val stepLen = 240 * dt
                    if (dist <= stepLen) f.state = 0 else { f.x += dx / dist * stepLen; f.y += dy / dist * stepLen }
                }
            }
            if (f.state == 1 && invulnerable <= 0 && overlap(f.x, f.y, f.w, f.h, px, playerY, SHIP_W, SHIP_H)) {
                f.y = -30.0; f.state = 2
                hit()
                if (mode != Mode.PLAYING) return
            }
        }
        if (tooLow) {
            fy = 0.0
            hit(force = true)
            if (mode != Mode.PLAYING) return
        }

        // Formulare und Gedichte
        val di = drops.iterator()
        while (di.hasNext()) {
            val d = di.next()
            d.t += dt
            d.y += d.vy * dt
            d.x = d.baseX + sin(d.t * 5) * d.wiggle
            val caught = invulnerable <= 0 && overlap(d.x, d.y, d.w, d.h, px, playerY, SHIP_W, SHIP_H)
            if (caught || d.y > height + 20) di.remove()
            if (caught) {
                hit()
                if (mode != Mode.PLAYING) return
                break // hit() hat die Liste geleert
            }
        }

        // Handtuch
        towelTimer -= dt
        if (towelTimer <= 0) {
            towelTimer = spec.towelSeconds.toDouble()
            towels.add(Drop(Look.Towel, 30.0, 20.0, 105.0, 40.0).apply {
                y = -20.0; baseX = 80 + Random.nextDouble(width - 160); x = baseX
            })
        }
        val ti = towels.iterator()
        while (ti.hasNext()) {
            val tw = ti.next()
            tw.t += dt
            tw.y += tw.vy * dt
            tw.x = tw.baseX + sin(tw.t * 2.4) * tw.wiggle
            val caught = overlap(tw.x, tw.y, tw.w, tw.h, px, playerY, SHIP_W, SHIP_H)
            if (caught) {
                if (lives < spec.maxLives.toInt()) lives++ else addScore(4, tw.x, tw.y)
                showMessage(spec.towelMessage, 2.2)
                audio.play("towel")
            }
            if (caught || tw.y > height + 20) ti.remove()
        }
    }

    private fun dropFrom(f: Foe) {
        val word = spec.poemWords.randomOrNull()
        val d = if (f.kind.kind == "poet" && word != null) {
            Drop(Look.Word(word), max(20.0, word.length * 7.2), 16.0, 120.0 + wave * 10, 26.0)
        } else {
            Drop(Look.Form(spec.formLabels.randomOrNull() ?: ""), 30.0, 18.0, 150.0 + wave * 14)
        }
        d.baseX = f.x; d.x = f.x; d.y = f.y + 20
        drops.add(d)
    }

    private fun kill(f: Foe) {
        f.alive = false
        addScore(f.kind.points.toInt() * if (f.state == 1) 2 else 1, f.x, f.y)
        audio.play("hit")
    }

    private fun addScore(points: Int, x: Double, y: Double) {
        if (!answered && score < 42 && score + points >= 42) {
            // Das Universum rundet auf die Antwort.
            score = 42
            answered = true
            showMessage(spec.answerMessage, 4.0)
        } else {
            score += points
        }
        if (score > best) best = score
        floaters.add(Floater("+$points", x, y, 0.7))
    }

    private fun hit(force: Boolean = false) {
        if (invulnerable > 0 && !force) return
        lives--
        drops.clear()
        if (lives <= 0) {
            gameOver()
            return
        }
        invulnerable = 1.8
        showMessage(spec.hitMessage, 2.2)
        audio.play("lost")
    }

    private fun showMessage(text: String, seconds: Double) {
        message = text
        messageLeft = seconds
    }

    private fun overlap(ax: Double, ay: Double, aw: Double, ah: Double, bx: Double, by: Double, bw: Double, bh: Double) =
        abs(ax - bx) < (aw + bw) / 2 - 3 && abs(ay - by) < (ah + bh) / 2 - 3
}

private val textColor = Color(0xFFF2F5FF)
private val dimColor = Color(0xFF8E9BC4)
private val accentColor = Color(0xFF8FB4FF)
private val darkColor = Color(0xFF141A2C)

@Composable
fun GameScreen(onClose: () -> Unit) {
    val spec = remember { Core.e.game() }
    val audio = remember { GameAudio(spec.sounds) }
    val portrait = androidx.compose.ui.platform.LocalConfiguration.current.orientation != android.content.res.Configuration.ORIENTATION_LANDSCAPE
    val model = remember(portrait) { GameModel(spec, audio, portrait) }
    var frame by remember { mutableLongStateOf(0L) }
    val measurer = rememberTextMeasurer()
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val soundOn = remember { androidx.compose.runtime.mutableStateOf(true) }
    var steered by remember { androidx.compose.runtime.mutableStateOf(false) }
    var fired by remember { androidx.compose.runtime.mutableStateOf(false) }

    LaunchedEffect(model) {
        val stored = withContext(Dispatchers.IO) {
            runCatching { Core.e.uiState("game_highscore") to Core.e.uiState("game_sound") }.getOrDefault("" to "")
        }
        model.best = stored.first.toIntOrNull() ?: 0
        soundOn.value = stored.second != "0"
        audio.enabled = soundOn.value
        var last = withFrameNanos { it }
        while (true) {
            withFrameNanos { now ->
                model.step(min(0.05, (now - last) / 1e9))
                last = now
                frame = now
            }
        }
    }

    fun close() {
        audio.stop()
        val best = model.best.toString()
        scope.launch { Core.quiet("Rekord") { it.setUiState("game_highscore", best) } }
        onClose()
    }

    DisposableEffect(Unit) {
        onDispose {
            audio.release()
            val best = model.best.toString()
            Thread { runCatching { Core.e.setUiState("game_highscore", best) } }.start()
        }
    }
    BackHandler { close() }

    Box(Modifier.fillMaxSize().background(Color(0xFF04060D)).safeDrawingPadding()) {
        BoxWithConstraints(Modifier.fillMaxSize().padding(bottom = 48.dp), contentAlignment = Alignment.Center) {
            val density = androidx.compose.ui.platform.LocalDensity.current
            val availW = with(density) { maxWidth.toPx() }
            val availH = with(density) { maxHeight.toPx() }
            // Unter dem Spielfeld bleibt ein Streifen für Pfeile und Feuerknopf frei.
            val controlsH = with(density) { 84.dp.toPx() }
            val scale = min(availW / model.width, (availH - controlsH) / model.height).toFloat()
            val fieldW = (model.width * scale).toFloat()
            val fieldH = (model.height * scale).toFloat()
            val left = (availW - fieldW) / 2
            val top = (availH - controlsH - fieldH) / 2
            Canvas(
                Modifier.fillMaxSize().pointerInput(left, top, scale) {
                    // Steuerung wie auf einem Gamepad: Wischen links/rechts bewegt das Schiff, gefeuert wird rechts.
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        if (model.mode != GameModel.Mode.PLAYING) {
                            model.touchDown(((down.position.x - left) / scale).toDouble())
                        }
                        var last = down.position
                        do {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                            val dx = change.position.x - last.x
                            if (dx != 0f) { model.nudge(dx / scale * 1.35); steered = true }
                            last = change.position
                            change.consume()
                        } while (change.pressed)
                    }
                },
            ) {
                frame // bei jedem Bild neu zeichnen
                translate(left, top) {
                    clipRect(0f, 0f, fieldW, fieldH) {
                        drawRoundRect(Color(0xFF070A14), size = Size(fieldW, fieldH), cornerRadius = CornerRadius(12 * scale))
                        withTransform({ scale(scale, scale, pivot = Offset.Zero) }) {
                            drawField(model, measurer)
                        }
                    }
                    drawRoundRect(accentColor.copy(alpha = 0.24f), size = Size(fieldW, fieldH), cornerRadius = CornerRadius(12 * scale), style = Stroke(1.dp.toPx()))
                }
            }
            // Bedienhilfen direkt unter dem Spielfeld: links blaue Pfeile zum Wischen, rechts ein roter Feuerknopf.
            // Beide leuchten und bewegen sich leicht, bis man sie zum ersten Mal benutzt.
            val pulse = rememberInfiniteTransition(label = "hilfe")
            val glow by pulse.animateFloat(0.35f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "glow")
            val sway by pulse.animateFloat(-1f, 1f, infiniteRepeatable(tween(1100), RepeatMode.Reverse), label = "sway")
            val btn = 58.dp
            val btnPx = with(density) { btn.toPx() }
            val edge = with(density) { 18.dp.toPx() }
            val red = Color(0xFFFF3B4E)
            val blue = Color(0xFF5B8CFF)
            val rowY = (top + fieldH + with(density) { 14.dp.toPx() }).roundToInt()
            // Pfeile links (nur Anzeige, das Wischen nimmt das Feld darunter an)
            Row(
                Modifier.align(Alignment.TopStart)
                    .offset { IntOffset((left + edge + if (steered) 0f else sway * 10f * density.density).roundToInt(), rowY + ((btnPx - 40f * density.density) / 2).roundToInt()) }
                    .drawBehind {
                        val a = if (steered) 0.12f else 0.35f * glow
                        drawCircle(Brush.radialGradient(listOf(blue.copy(alpha = a), Color.Transparent), center = center, radius = size.width * 0.75f), radius = size.width * 0.75f, center = center)
                    }
                    .alpha(if (steered) 0.35f else 0.6f + 0.4f * glow),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Outlined.ChevronLeft, null, tint = blue, modifier = Modifier.size(40.dp))
                Icon(Icons.Outlined.ChevronRight, null, tint = blue, modifier = Modifier.size(40.dp))
            }
            // Feuerknopf rechts, gedrückt halten schießt weiter
            var pressed by remember { androidx.compose.runtime.mutableStateOf(false) }
            Box(
                Modifier.align(Alignment.TopStart)
                    .offset { IntOffset((left + fieldW - edge - btnPx).roundToInt(), rowY) }
                    .size(btn)
                    .drawBehind {
                        val a = when { pressed -> 0.7f; fired -> 0.22f; else -> 0.55f * glow }
                        drawCircle(Brush.radialGradient(listOf(red.copy(alpha = a), Color.Transparent), center = center, radius = size.width), radius = size.width, center = center)
                    }
                    .clip(androidx.compose.foundation.shape.CircleShape)
                    .background(red.copy(alpha = if (pressed) 0.55f else 0.22f))
                    .border(1.5.dp, red.copy(alpha = if (fired) 0.7f else 0.5f + 0.5f * glow), androidx.compose.foundation.shape.CircleShape)
                    .pointerInput(Unit) {
                        awaitEachGesture {
                            awaitFirstDown().consume()
                            if (model.mode != GameModel.Mode.PLAYING) model.touchDown(model.px)
                            pressed = true
                            fired = true
                            model.fireHeld = true
                            waitForUpOrCancellation()
                            model.fireHeld = false
                            pressed = false
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.LocalFireDepartment, "Feuer", tint = Color.White, modifier = Modifier.size(26.dp))
            }
        }
        Row(
            Modifier.align(Alignment.BottomCenter).height(48.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            GamePill(if (soundOn.value) "Ton an" else "Ton aus") {
                soundOn.value = !soundOn.value
                audio.enabled = soundOn.value
                if (soundOn.value) audio.play("towel")
                val v = if (soundOn.value) "1" else "0"
                scope.launch { Core.quiet("Spielton") { it.setUiState("game_sound", v) } }
            }
            GamePill("Zurück zu den Mails") { close() }
        }
    }
}

@Composable
private fun GamePill(text: String, onClick: () -> Unit) {
    Box(
        Modifier.height(34.dp).clip(RoundedCornerShape(50)).border(1.dp, accentColor.copy(alpha = 0.47f), RoundedCornerShape(50))
            .clickable(onClick = onClick).padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center,
    ) { Text(text, color = textColor, fontFamily = Fonts.ui, fontWeight = FontWeight.SemiBold, fontSize = 12.sp) }
}

private fun DrawScope.text(
    measurer: TextMeasurer,
    text: String,
    center: Offset,
    size: Float,
    color: Color = textColor,
    weight: FontWeight = FontWeight.Normal,
    italic: Boolean = false,
    width: Float? = null,
    alpha: Float = 1f,
    spacing: Float = 0f,
) {
    val style = TextStyle(
        color = color, fontSize = size.sp, fontFamily = Fonts.grotesk, fontWeight = weight,
        fontStyle = if (italic) FontStyle.Italic else FontStyle.Normal, textAlign = TextAlign.Center,
        letterSpacing = spacing.sp,
    )
    // Die Schrift wird im gedachten Spielfeld (800 × 600) gesetzt; sp ist dort ein Punkt.
    val layout = measurer.measure(
        text, style,
        constraints = if (width != null) Constraints(maxWidth = width.roundToInt().coerceAtLeast(1)) else Constraints(),
        density = androidx.compose.ui.unit.Density(1f, 1f),
    )
    drawText(layout, topLeft = Offset(center.x - layout.size.width / 2f, center.y - layout.size.height / 2f), alpha = alpha)
}

private fun DrawScope.drawField(m: GameModel, measurer: TextMeasurer) {
    val star = Color(0xFFDDE6FF)
    for (s in m.stars) {
        val r = if (s.near) 1.2f else 0.7f
        drawCircle(star.copy(alpha = if (s.near) 0.8f else 0.4f), r, Offset(s.x.toFloat(), s.y.toFloat()))
    }
    for (f in m.foes) if (f.alive) enemy(f.kind, Offset((f.x - f.w / 2).toFloat(), (f.y - f.h / 2).toFloat()))
    for (d in m.drops + m.towels) {
        val o = Offset((d.x - d.w / 2).toFloat(), (d.y - d.h / 2).toFloat())
        when (val look = d.look) {
            is GameModel.Look.Form -> form(measurer, look.label, o)
            is GameModel.Look.Word -> text(measurer, look.word, Offset(d.x.toFloat(), d.y.toFloat()), 13f, Color(0xFFD9B8F5), italic = true)
            GameModel.Look.Towel -> towel(o, Size(d.w.toFloat(), d.h.toFloat()))
        }
    }
    for (s in m.shots) text(measurer, "@", Offset(s.x.toFloat(), s.y.toFloat()), 16f, accentColor, FontWeight.SemiBold)
    if (m.mode == GameModel.Mode.PLAYING) {
        val blink = m.invulnerable > 0 && (m.time * 10).toInt() % 2 == 0
        ship(Offset((m.px - GameModel.SHIP_W / 2).toFloat(), (m.playerY - GameModel.SHIP_H / 2).toFloat()), if (blink) 0.35f else 1f)
    }
    for (f in m.floaters) text(measurer, f.text, Offset(f.x.toFloat(), f.y.toFloat()), 13f, weight = FontWeight.SemiBold, alpha = (f.life / 0.7).toFloat().coerceIn(0f, 1f))

    // Anzeige oben
    val w = m.width.toFloat()
    text(measurer, "${m.spec.scoreLabel}  ${m.score}", Offset(80f, 24f), 13f, weight = FontWeight.SemiBold)
    text(measurer, "${m.spec.bestLabel}  ${m.best}", Offset(w / 2, 24f), 13f, dimColor, FontWeight.SemiBold)
    text(measurer, m.spec.livesLabel, Offset(w - 120f - m.lives * 11f, 24f), 13f, dimColor, FontWeight.SemiBold)
    for (i in 0 until max(0, m.lives)) towel(Offset(w - 40f - i * 22f, 18f), Size(18f, 12f))
    if (m.messageLeft > 0) {
        text(measurer, m.message, Offset(w / 2, 58f), 15f, alpha = (m.messageLeft / 0.4).toFloat().coerceIn(0f, 1f))
    }

    // Tafel vor dem Start und nach dem Ende
    if (m.mode != GameModel.Mode.PLAYING) {
        drawRoundRect(Color(0xE0070A14), Offset(w / 2 - 320, 130f), Size(640f, 340f), CornerRadius(14f))
        text(measurer, m.heading, Offset(w / 2, 180f), 40f, weight = FontWeight.Bold, spacing = 3f)
        text(measurer, m.body, Offset(w / 2, 250f), 16f, Color(0xFFC9D3F2), width = 540f)
        if (m.mode == GameModel.Mode.READY) {
            val n = m.spec.enemies.size
            m.spec.enemies.forEachIndexed { i, e ->
                val cx = w / 2 + (i - (n - 1) / 2f) * 180f
                enemy(e, Offset(cx - 18f, 318f))
                text(measurer, "${e.name}  ·  ${e.points}", Offset(cx, 368f), 12f, dimColor)
            }
            val pulse = (0.55 + 0.45 * sin(m.time * 4)).toFloat()
            text(measurer, "Keine Panik. Zum Starten tippen.", Offset(w / 2, 420f), 16f, accentColor, FontWeight.SemiBold, alpha = pulse)
        } else {
            text(measurer, "Tippen für eine neue Runde", Offset(w / 2, 420f), 16f, accentColor, FontWeight.SemiBold)
        }
    }
}

private fun DrawScope.rect(o: Offset, x: Float, y: Float, w: Float, h: Float, c: Color, r: Float = 0f, alpha: Float = 1f) {
    drawRoundRect(c, Offset(o.x + x, o.y + y), Size(w, h), CornerRadius(r), alpha = alpha)
}

private fun DrawScope.oval(o: Offset, x: Float, y: Float, w: Float, h: Float, c: Color) {
    drawOval(c, Offset(o.x + x, o.y + y), Size(w, h))
}

/** Das Postschiff: ein Briefumschlag mit Düsen. */
private fun DrawScope.ship(o: Offset, alpha: Float) {
    val flame = Color(0xFFFFB347)
    rect(o, 9f, 27f, 6f, 7f, flame, 2f, alpha)
    rect(o, 33f, 27f, 6f, 7f, flame, 2f, alpha)
    rect(o, 22f, -3f, 4f, 8f, accentColor, 1f, alpha)
    rect(o, 2f, 4f, 44f, 26f, textColor, 4f, alpha)
    val flap = Path().apply {
        moveTo(o.x + 3, o.y + 6); lineTo(o.x + 24, o.y + 20); lineTo(o.x + 45, o.y + 6)
    }
    drawPath(flap, Color(0xFF5C7FD6), alpha = alpha, style = Stroke(2f))
}

/** Ein Bürokrat: runder Körper mit Augen, je nach Sorte mit Krawatte, Hut oder Dichtermütze. */
private fun DrawScope.enemy(e: GameEnemy, origin: Offset) {
    val o = origin
    val body = hex(e.color)
    for (x in listOf(9f, 16.5f, 24f)) rect(o, x, 25f, 3f, 5f, body, 1f)
    oval(o, 3f, 5f, 30f, 23f, body)
    val glasses = e.kind == "clerk"
    for (x in listOf(9f, 19f)) {
        oval(o, x, 10f, 8f, 8f, Color.White)
        if (glasses) drawOval(darkColor, Offset(o.x + x, o.y + 10), Size(8f, 8f), style = Stroke(1.5f))
        oval(o, x + 3, 13.5f, 3f, 3f, darkColor)
    }
    when (e.kind) {
        "clerk" -> {
            rect(o, 17f, 13f, 2f, 1.5f, darkColor)
            val tie = Path().apply {
                moveTo(o.x + 18, o.y + 20); lineTo(o.x + 15.5f, o.y + 26); lineTo(o.x + 18, o.y + 29); lineTo(o.x + 20.5f, o.y + 26); close()
            }
            drawPath(tie, Color(0xFFD9534F))
        }
        "chief" -> {
            rect(o, 11f, -3f, 14f, 8f, darkColor, 1f)
            rect(o, 7f, 4f, 22f, 3f, darkColor, 1f)
            rect(o, 8f, 8.5f, 20f, 2f, darkColor)
            rect(o, 14f, 22f, 8f, 1.5f, darkColor)
        }
        else -> {
            val cap = Color(0xFF3A2A55)
            oval(o, 5f, 1f, 22f, 8f, cap)
            rect(o, 17f, -2f, 2f, 4f, cap)
            oval(o, 14.5f, 20f, 7f, 6f, darkColor)
        }
    }
}

/** Ein Formular mit Aufschrift und Stempel. */
private fun DrawScope.form(measurer: TextMeasurer, label: String, o: Offset) {
    rect(o, 0f, 0f, 30f, 18f, Color(0xFFF4F1E6), 2f)
    text(measurer, label, Offset(o.x + 15, o.y + 6.5f), 8f, darkColor, FontWeight.SemiBold)
    rect(o, 3f, 13f, 18f, 1f, Color(0xFF9AA0B0))
    oval(o, 23f, 11f, 5f, 5f, Color(0xFFD9534F))
}

/** Das Handtuch: blau mit zwei hellen Streifen. */
private fun DrawScope.towel(o: Offset, s: Size) {
    rect(o, 0f, 0f, s.width, s.height, Color(0xFF5FA8E8), 2f)
    rect(o, 0f, s.height * 0.22f, s.width, s.height * 0.12f, textColor.copy(alpha = 0.85f))
    rect(o, 0f, s.height * 0.66f, s.width, s.height * 0.12f, textColor.copy(alpha = 0.85f))
}

/** Die Töne des Spiels: kurze, gleitende Pieptöne wie aus einem alten Spielautomaten. */
class GameAudio(sounds: List<GameSound>) {
    var enabled = true
    private val rate = 22050
    private val tracks = mutableMapOf<String, AudioTrack>()
    private val lengths = mutableMapOf<String, Long>()
    private var importantUntil = 0L

    init {
        for (s in sounds) {
            try {
                val pcm = wave(s)
                val track = AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .setBufferSizeInBytes(pcm.size * 2)
                    .build()
                track.write(pcm, 0, pcm.size)
                tracks[s.name] = track
                lengths[s.name] = s.millis.toLong()
            } catch (e: Exception) {
                Core.log("Spielton ${s.name}: ${e.message}")
            }
        }
    }

    fun play(name: String) {
        if (!enabled) return
        val track = tracks[name] ?: return
        val now = System.currentTimeMillis()
        // Der eigene Schuss fällt keinem wichtigeren Ton ins Wort.
        if (name == "shoot" && now < importantUntil) return
        if (name != "shoot") importantUntil = now + (lengths[name] ?: 0)
        try {
            track.pause()
            track.flush()
            track.stop()
            track.reloadStaticData()
            track.play()
        } catch (e: Exception) {
            Core.log("Spielton: ${e.message}")
        }
    }

    fun stop() {
        tracks.values.forEach { runCatching { it.pause() } }
    }

    fun release() {
        tracks.values.forEach { runCatching { it.release() } }
        tracks.clear()
    }

    private fun wave(s: GameSound): ShortArray {
        val count = max(1, (rate * s.millis.toDouble() / 1000).toInt())
        val data = ShortArray(count)
        var phase = 0.0
        val steps = s.square && s.millis >= 250u
        for (i in 0 until count) {
            var progress = i.toDouble() / count
            if (steps) progress = kotlin.math.floor(progress * 8) / 8
            val hz = s.fromHz.toDouble() + (s.toHz.toDouble() - s.fromHz.toDouble()) * progress
            phase += 2 * PI * hz / rate
            val value = if (s.square) (if (sin(phase) >= 0) 0.14 else -0.14) else sin(phase) * 0.28
            val envelope = min(1.0, i / (rate * 0.005)) * min(1.0, (count - i) / (count * 0.3))
            data[i] = (value * envelope * Short.MAX_VALUE).toInt().toShort()
        }
        return data
    }
}
