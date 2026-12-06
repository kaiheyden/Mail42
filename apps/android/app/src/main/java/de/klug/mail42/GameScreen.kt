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
import androidx.compose.ui.graphics.StrokeCap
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
import de.klug.mail42.core.GamePowerUp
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
import androidx.compose.material.icons.filled.LocalFireDepartment


/**
 * „Keine Panik“: das versteckte Spiel hinter der 42. Ein Postschiff verteidigt den Posteingang gegen
 * galaktische Bürokraten. Level für Level (jedes eine andere Abteilung) fliegen sie in Schleifen ein,
 * stellen sich auf, stürzen sich in Bögen herab und werfen gezielt Formulare. Jedes vierte Level kommt
 * ein Endgegner. Getroffene Gegner lassen manchmal Extras fallen (Fächer, Dauerfeuer, Schutz und der
 * Unwahrscheinlichkeitsdrive, der alles in Petunien und Pottwale verwandelt). Schnelle Treffer
 * hintereinander geben Kombos. Die Bestenliste bleibt auf dem Gerät.
 * Texte, Figuren und Töne kommen aus dem Kern (core/src/game.rs).
 */
class GameModel(val spec: GameSpec, private val audio: GameAudio, portrait: Boolean = false) {
    enum class Mode { READY, PLAYING, OVER }

    class Foe(val kind: GameEnemy, val col: Int, val row: Int, val boss: Boolean = false) {
        var x = 0.0; var y = 0.0
        var alive = true
        /** 0 = in der Formation, 1 = Sturzflug, 2 = fliegt zurück, 3 = fliegt ein. */
        var state = 3
        var t = 0.0
        var hp = 1
        var maxHp = 1
        var flash = 0.0
        var dir = 1.0
        var startX = 0.0; var startY = 0.0
        var fired = false
        val w = if (boss) 132.0 else 36.0
        val h = if (boss) 92.0 else 30.0
    }

    sealed interface Look {
        class Form(val label: String) : Look
        class Word(val word: String) : Look
        data object Towel : Look
        class Power(val power: GamePowerUp) : Look
    }

    class Drop(val look: Look, val w: Double, val h: Double, val vy: Double, val wiggle: Double = 0.0, val vx: Double = 0.0) {
        var x = 0.0; var y = 0.0; var baseX = 0.0; var t = 0.0; var spin = 0.0
    }

    class Shot(var x: Double, var y: Double, val vx: Double = 0.0) { val w = 12.0; val h = 18.0 }
    class Floater(val text: String, val x: Double, var y: Double, var life: Double, val big: Boolean = false, val color: Long = 0xFFF2F5FF)
    class Star(var x: Double, var y: Double, val speed: Double, val near: Boolean)
    class Spark(var x: Double, var y: Double, var vx: Double, var vy: Double, var life: Double, val max: Double, val color: Long, val size: Double)

    /** Der Bonus-Gast: hüpft in Bögen von einer Seite zur anderen, braucht drei Treffer. */
    class Hopper(var x: Double, var y: Double, val vx: Double) {
        var vy = 0.0; var hp = 3; var flash = 0.0; var squash = 0.0
        val w = 64.0; val h = 52.0
    }

    /** Ein Eintrag der Bestenliste. */
    data class Score(val points: Int, val level: Int)

    companion object {
        const val SHIP_W = 48.0
        const val SHIP_H = 34.0
        private val sparkColors = longArrayOf(0xFFFFE066, 0xFFFF6B6B, 0xFF8FB4FF, 0xFFFFFFFF, 0xFFB98CFF, 0xFF4DE0C3)

        /** „120:3,88:2“ → Bestenliste. */
        fun parseScores(s: String): List<Score> = s.split(',').mapNotNull { e ->
            val (p, l) = e.split(':').let { it.getOrNull(0) to it.getOrNull(1) }
            p?.toIntOrNull()?.let { Score(it, l?.toIntOrNull() ?: 1) }
        }.sortedByDescending { it.points }.take(8)

        fun formatScores(list: List<Score>) = list.joinToString(",") { "${it.points}:${it.level}" }
    }

    // Hochkant am Handy: schmaleres, höheres Feld, damit nichts winzig wird.
    val width = if (portrait) 660.0 else spec.fieldWidth.toDouble()
    val height = if (portrait) 1040.0 else spec.fieldHeight.toDouble()
    val playerY = height - 52
    private val formationTop = if (portrait) 120.0 else 96.0

    var mode = Mode.READY
        private set
    var score = 0
        private set
    var best = 0
    var scores: List<Score> = emptyList()
    /** Platz des letzten Spiels in der Bestenliste (−1 = nicht drin). */
    var lastRank = -1
        private set
    var lives = spec.lives.toInt()
        private set
    var level = 0
        private set
    val levelName get() = spec.levelNames.getOrNull((level - 1).mod(max(1, spec.levelNames.size))) ?: ""
    val foes = mutableListOf<Foe>()
    val shots = mutableListOf<Shot>()
    val drops = mutableListOf<Drop>()
    val towels = mutableListOf<Drop>()
    val floaters = mutableListOf<Floater>()
    val sparks = mutableListOf<Spark>()
    val stars = List(90) { i -> val near = i % 4 == 0; Star(Random.nextDouble(width), Random.nextDouble(height), if (near) 26.0 else 11.0, near) }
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
    /** Große Einblendung in der Mitte (Level, Endgegner). */
    var banner = ""
        private set
    var bannerSub = ""
        private set
    var bannerLeft = 0.0
        private set
    var heading = spec.title
        private set
    var body = spec.subtitle
        private set
    /** Wackeln des Bildes nach Treffern und Explosionen. */
    var shake = 0.0
        private set
    /** Weißer Blitz (Endgegner besiegt). */
    var flash = 0.0
        private set
    /** Sternenflug zwischen den Leveln. */
    var warp = 0.0
        private set
    var combo = 0
        private set
    /** Laufende Extras: Art → Restzeit. */
    val active = mutableMapOf<String, Double>()
    fun has(kind: String) = (active[kind] ?: 0.0) > 0
    val boss get() = foes.firstOrNull { it.boss && it.alive }
    var hopper: Hopper? = null
        private set
    private var hopperTimer = 0.0
    private var cannonTimer = 0.0

    /** Wohin der Finger das Schiff zieht (null = kein Finger auf dem Feld). */
    var target: Double? = null
    private var answered = false
    private var fireQueued = false
    private var cooldown = 0.0
    private var overSince = 0.0
    private var lastKill = -10.0
    private var fx = 0.0; private var fy = 0.0; private var fdir = 1.0
    private var diveTimer = 0.0; private var fireTimer = 0.0; private var towelTimer = 0.0; private var waveDelay = 0.0
    private var bossTimer = 0.0; private var bossSpawn = 0.0
    private val speedUp get() = 1 + (level - 1) * 0.11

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
    /** Neigung des Handys, -1 (ganz links) bis 1 (ganz rechts); null = Neigen aus. */
    var tilt: Double? = null

    fun nudge(dx: Double) {
        if (mode != Mode.PLAYING) return
        target = null
        px = (px + dx).coerceIn(30.0, width - 30)
    }

    fun start() {
        foes.clear(); shots.clear(); drops.clear(); towels.clear(); floaters.clear(); sparks.clear(); active.clear()
        mode = Mode.PLAYING
        score = 0
        lives = spec.lives.toInt()
        level = 0
        combo = 0
        answered = false
        fireQueued = false
        cooldown = 0.3
        invulnerable = 1.2
        messageLeft = 0.0
        lastRank = -1
        towelTimer = spec.towelSeconds.toDouble()
        hopper = null
        hopperTimer = spec.bonusSeconds.toDouble() * 0.6
        cannonTimer = spec.cannonsSeconds.toDouble() * 0.5
        px = width / 2
        nextLevel()
    }

    /** Nur für Bildschirmfotos: gleich in ein bestimmtes Level springen, Schiff unverwundbar. */
    fun demo(toLevel: Int, crazy: Boolean) {
        start()
        level = toLevel - 1
        nextLevel()
        lives = 5
        active["cannons"] = 30.0
        active["shield"] = 30.0
        if (crazy) active["improbable"] = 30.0
        fireHeld = true
        hopperTimer = if (crazy) 99.0 else 3.4
    }

    private fun nextLevel() {
        level++
        val bossLevel = spec.bossEvery.toInt() > 0 && level % spec.bossEvery.toInt() == 0
        if (bossLevel) {
            val name = spec.bossNames.getOrNull((level / spec.bossEvery.toInt() - 1).mod(max(1, spec.bossNames.size))) ?: ""
            showBanner("LEVEL $level", spec.bossMessage.replace("{name}", name), 3.0)
            buildBoss()
        } else {
            showBanner("LEVEL $level", levelName, 2.6)
            buildFormation()
        }
        audio.play("wave")
    }

    private fun gameOver() {
        mode = Mode.OVER
        overSince = time
        foes.clear(); shots.clear(); drops.clear(); towels.clear(); active.clear()
        target = null
        audio.play("over")
        val entry = Score(score, level)
        val list = (scores + entry).sortedByDescending { it.points }.take(8)
        lastRank = if (score > 0) list.indexOfFirst { it === entry } else -1
        scores = list
        if (score > best) best = score
        heading = spec.overTitle
        val record = if (lastRank == 0 && score > 0) "${spec.newRecordMessage}\n" else ""
        body = "$record${spec.overLines.randomOrNull() ?: ""}\n\n${spec.scoreLabel}  $score   ·   LEVEL  $level"
        messageLeft = 0.0
        bannerLeft = 0.0
    }

    private fun buildFormation() {
        foes.clear()
        fx = 0.0; fy = 0.0; fdir = 1.0
        diveTimer = 3.2
        fireTimer = 2.0
        val cols = spec.columns.toInt()
        val extra = min(2, (level - 1) / 3)
        var row = 0
        var i = 0
        for (kind in spec.enemies) {
            val rows = kind.rows.toInt() + if (kind.kind == "clerk") extra else 0
            repeat(rows) {
                for (col in 0 until cols) {
                    val f = Foe(kind, col, row)
                    // Einflug in Schleifen, abwechselnd von links und rechts, einer nach dem anderen.
                    val fromLeft = (row + col / (cols / 2 + 1)) % 2 == 0
                    f.dir = if (fromLeft) 1.0 else -1.0
                    f.startX = if (fromLeft) -40.0 else width + 40
                    f.startY = height * (0.25 + 0.1 * (row % 3))
                    f.t = -(i % (cols * 2)) * 0.09 - row / 2 * 0.6
                    f.x = f.startX; f.y = f.startY
                    foes.add(f)
                    i++
                }
                row++
            }
        }
    }

    private fun buildBoss() {
        foes.clear()
        fx = 0.0; fy = 0.0
        val chief = spec.enemies.firstOrNull { it.kind == "chief" } ?: spec.enemies.first()
        val b = Foe(chief, 0, 0, boss = true)
        b.maxHp = 36 + level * 5
        b.hp = b.maxHp
        b.x = width / 2; b.y = -120.0
        b.state = 0
        foes.add(b)
        bossTimer = 2.4
        bossSpawn = 5.0
    }

    private fun slotX(f: Foe) = width / 2 - (spec.columns.toInt() - 1) * 31.0 + f.col * 62.0 + fx
    private fun slotY(f: Foe) = formationTop + f.row * 44.0 + fy + sin(time * 2 + f.col * 0.7) * 4

    /** Ein Bild weiter. */
    fun step(dt: Double) {
        if (dt <= 0) return
        time += dt
        val starSpeed = 1 + warp * 14
        for (s in stars) {
            s.y += s.speed * dt * starSpeed
            if (s.y > height) { s.y -= height; s.x = Random.nextDouble(width) }
        }
        if (mode == Mode.PLAYING) update(dt)
        val it = floaters.iterator()
        while (it.hasNext()) {
            val f = it.next()
            f.life -= dt
            f.y -= 30 * dt
            if (f.life <= 0) it.remove()
        }
        val sp = sparks.iterator()
        while (sp.hasNext()) {
            val s = sp.next()
            s.life -= dt
            s.x += s.vx * dt; s.y += s.vy * dt
            s.vx *= 0.97; s.vy = s.vy * 0.97 + 60 * dt
            if (s.life <= 0) sp.remove()
        }
        if (messageLeft > 0) messageLeft -= dt
        if (bannerLeft > 0) bannerLeft -= dt
        shake = max(0.0, shake - dt * 30)
        flash = max(0.0, flash - dt * 2.5)
        warp = if (mode == Mode.PLAYING && waveDelay > 0) min(1.0, warp + dt * 1.5) else max(0.0, warp - dt * 1.2)
    }

    private fun update(dt: Double) {
        // Postschiff: folgt dem Finger, schnell, aber nicht sprunghaft
        target?.let { tx ->
            val d = tx - px
            val maxStep = 900 * dt
            px += d.coerceIn(-maxStep, maxStep)
        }
        // Neigen: je schräger, desto schneller, mit kleiner Ruhezone in der Mitte.
        tilt?.let { t -> if (mode == Mode.PLAYING && abs(t) > 0.06) { target = null; px += t * 820 * dt } }
        px = px.coerceIn(30.0, width - 30)
        invulnerable -= dt
        for (k in active.keys.toList()) active[k] = (active[k] ?: 0.0) - dt
        if (time - lastKill > 1.1) combo = 0

        cooldown -= dt
        val rapid = has("rapid")
        val fire = target != null || fireQueued || fireHeld
        if (fire && cooldown <= 0 && shots.size < (if (rapid) 18 else 9)) {
            fireQueued = false
            cooldown = if (rapid) 0.08 else 0.17
            val xs = if (has("cannons")) listOf(px - 24, px, px + 24) else listOf(px)
            for (x in xs) {
                if (has("spread")) {
                    for (vx in listOf(-170.0, 0.0, 170.0)) shots.add(Shot(x, playerY - 26, vx))
                } else shots.add(Shot(x, playerY - (if (x == px) 26 else 14)))
            }
            audio.play("shoot")
        }

        // Schüsse
        val si = shots.iterator()
        while (si.hasNext()) {
            val s = si.next()
            s.y -= 560 * dt
            s.x += s.vx * dt
            val hit = foes.firstOrNull { it.alive && it.state != 3 && overlap(s.x, s.y, s.w, s.h, it.x, it.y, it.w, it.h) }
                ?: foes.firstOrNull { it.alive && it.state == 3 && it.t > 0 && overlap(s.x, s.y, s.w, s.h, it.x, it.y, it.w, it.h) }
            if (hit != null) damage(hit, s.x, s.y)
            if (hit != null || s.y < -12 || s.x < -20 || s.x > width + 20) si.remove()
        }

        val living = foes.filter { it.alive }
        if (living.isEmpty()) {
            if (waveDelay <= 0) {
                waveDelay = 2.0
                drops.clear()
            } else {
                waveDelay -= dt
                if (waveDelay <= 0) nextLevel()
            }
        } else if (living.any { it.boss }) {
            updateBoss(living.first { it.boss }, dt)
        } else {
            val minCol = living.minOf { it.col }
            val maxCol = living.maxOf { it.col }
            val speed = (26 + level * 6) * (1 + 1.4 * (1 - living.size.toDouble() / max(1, foes.size)))
            fx += fdir * speed * dt
            val origin = width / 2 - (spec.columns.toInt() - 1) * 31.0 + fx
            if (fdir > 0 && origin + maxCol * 62 + 22 > width - 14) {
                fdir = -1.0; fy += 10
            } else if (fdir < 0 && origin + minCol * 62 - 22 < 14) {
                fdir = 1.0; fy += 10
            }

            diveTimer -= dt
            if (diveTimer <= 0) {
                diveTimer = max(0.7, 3.0 - level * 0.28) * (0.6 + Random.nextDouble(0.7))
                launchDive()
            }
            fireTimer -= dt
            if (fireTimer <= 0) {
                fireTimer = max(0.35, 1.8 - level * 0.15) * (0.6 + Random.nextDouble(0.8))
                foes.filter { it.alive && it.state == 0 && it.y < height * 0.6 }.randomOrNull()?.let { dropFrom(it, aimed = false) }
            }
        }

        var tooLow = false
        for (f in foes) {
            if (!f.alive || f.boss) continue
            f.flash = max(0.0, f.flash - dt)
            when (f.state) {
                3 -> {
                    // Einflug: großer Bogen von der Seite, dann in die Lücke der Formation.
                    f.t += dt
                    if (f.t > 0) {
                        val u = min(1.0, f.t / 1.7)
                        val loopX = f.startX + f.dir * (width * 0.55) * sin(u * PI * 0.9)
                        val loopY = f.startY - 120 * sin(u * PI) - u * 40
                        val e = u * u * (3 - 2 * u)
                        f.x = loopX * (1 - e) + slotX(f) * e
                        f.y = loopY * (1 - e) + slotY(f) * e
                        if (u >= 1) f.state = 0
                    }
                }
                0 -> {
                    f.x = slotX(f); f.y = slotY(f)
                    if (f.y > playerY - 70) tooLow = true
                }
                1 -> {
                    // Sturzflug: Schleife, dann in Wellen aufs Schiff zu; unterwegs ein gezieltes Formular.
                    f.t += dt
                    val v = (170 + level * 14) * if (f.kind.kind == "poet") 0.85 else 1.0
                    if (f.t < 0.7) {
                        val a = f.t / 0.7 * PI * 1.3
                        f.x = f.startX + f.dir * (1 - cos(a)) * 46
                        f.y = f.startY - sin(a) * 46
                    } else {
                        f.y += v * dt
                        val toward = (px - f.x).coerceIn(-1.0, 1.0)
                        f.x += sin(f.t * 3.4) * 170 * dt * f.dir + toward * 60 * dt
                        if (!f.fired && f.y > height * 0.35) { f.fired = true; dropFrom(f, aimed = true) }
                    }
                    f.x = f.x.coerceIn(20.0, width - 20)
                    if (f.y > height + 30) { f.y = -30.0; f.state = 2 }
                }
                else -> {
                    val dx = slotX(f) - f.x
                    val dy = slotY(f) - f.y
                    val dist = sqrt(dx * dx + dy * dy)
                    val stepLen = 260 * dt
                    if (dist <= stepLen) f.state = 0 else { f.x += dx / dist * stepLen; f.y += dy / dist * stepLen }
                }
            }
            if ((f.state == 1 || f.state == 3) && overlap(f.x, f.y, f.w, f.h, px, playerY, SHIP_W, SHIP_H)) {
                if (has("shield")) { damage(f, f.x, f.y, power = 99); continue }
                if (invulnerable <= 0) {
                    f.y = -30.0; f.state = 2
                    hit()
                    if (mode != Mode.PLAYING) return
                }
            }
        }
        if (tooLow) {
            fy = 0.0
            hit(force = true)
            if (mode != Mode.PLAYING) return
        }

        // Formulare, Gedichte und Extras
        val di = drops.iterator()
        while (di.hasNext()) {
            val d = di.next()
            d.t += dt
            d.y += d.vy * dt
            d.baseX += d.vx * dt
            d.x = d.baseX + sin(d.t * 5) * d.wiggle
            d.spin += dt * 4
            val near = overlap(d.x, d.y, d.w, d.h, px, playerY, SHIP_W, SHIP_H)
            val look = d.look
            if (look is Look.Power) {
                if (near) { collect(look.power, d.x, d.y); di.remove(); continue }
                if (d.y > height + 20) di.remove()
                continue
            }
            if (near && has("shield")) { burst(d.x, d.y, 6, 0xFF4DE0C3); di.remove(); continue }
            val caught = invulnerable <= 0 && near
            if (caught || d.y > height + 20) di.remove()
            if (caught) {
                hit()
                if (mode != Mode.PLAYING) return
                break // hit() hat die Liste geleert
            }
        }

        updateHopper(dt)

        // Kanonen-Extra: fällt ab und zu von oben, auch ohne dass man etwas trifft.
        cannonTimer -= dt
        if (cannonTimer <= 0) {
            cannonTimer = spec.cannonsSeconds.toDouble() * (0.8 + Random.nextDouble(0.4))
            spec.powerUps.firstOrNull { it.kind == "cannons" }?.let { p ->
                val x = 60 + Random.nextDouble(width - 120)
                drops.add(Drop(Look.Power(p), 30.0, 30.0, 110.0, 30.0).apply { baseX = x; this.x = x; y = -20.0 })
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

    private fun updateHopper(dt: Double) {
        val h = hopper
        if (h == null) {
            hopperTimer -= dt
            if (hopperTimer <= 0 && waveDelay <= 0) {
                hopperTimer = spec.bonusSeconds.toDouble() * (0.8 + Random.nextDouble(0.5))
                val fromLeft = Random.nextBoolean()
                hopper = Hopper(if (fromLeft) -40.0 else width + 40, height * 0.55, if (fromLeft) 120.0 else -120.0).apply { vy = -260.0 }
                showMessage(spec.bonusHello, 2.0)
                audio.play("towel")
            }
            return
        }
        h.flash = max(0.0, h.flash - dt)
        h.squash = max(0.0, h.squash - dt * 4)
        h.x += h.vx * dt
        h.vy += 520 * dt
        h.y += h.vy * dt
        val floor = height * 0.62
        if (h.y > floor) { h.y = floor; h.vy = -(300 + Random.nextDouble(120.0)); h.squash = 1.0 }
        val si = shots.iterator()
        while (si.hasNext()) {
            val s = si.next()
            if (overlap(s.x, s.y, s.w, s.h, h.x, h.y, h.w, h.h)) {
                si.remove()
                h.hp--; h.flash = 0.1
                burst(s.x, s.y, 5, 0xFFFF9EC7)
                if (h.hp <= 0) {
                    val pts = spec.bonusPoints.toInt() + level * 6
                    addScore(pts, h.x, h.y)
                    showMessage(spec.bonusMessage.replace("{n}", pts.toString()), 2.6)
                    burst(h.x, h.y, 60, null)
                    shake = 12.0
                    audio.play("wave")
                    hopper = null
                    return
                }
            }
        }
        if (h.x < -80 || h.x > width + 80) hopper = null
    }

    /** Ein Abteilungsleiter stürzt sich mit zwei Sachbearbeitern als Begleitung herab, sonst einer allein. */
    private fun launchDive() {
        val ready = foes.filter { it.alive && it.state == 0 }
        val lead = ready.randomOrNull() ?: return
        val group = mutableListOf(lead)
        if (lead.kind.kind == "chief" || lead.kind.kind == "poet") {
            group += ready.filter { it !== lead && it.kind.kind == "clerk" && abs(it.col - lead.col) <= 1 }.take(2)
        } else if (level >= 3 && Random.nextDouble() < 0.4) {
            ready.filter { it !== lead && it.row == lead.row && abs(it.col - lead.col) == 1 }.firstOrNull()?.let { group += it }
        }
        val dir = if (lead.x < width / 2) 1.0 else -1.0
        group.forEachIndexed { i, f ->
            f.state = 1; f.t = -i * 0.12; f.dir = dir; f.fired = level < 2 && i > 0
            f.startX = f.x; f.startY = f.y
        }
    }

    private fun updateBoss(b: Foe, dt: Double) {
        b.t += dt
        b.flash = max(0.0, b.flash - dt)
        val targetY = formationTop + 70
        if (b.y < targetY - 1 && b.t < 3) {
            b.y += (targetY - b.y) * min(1.0, dt * 2.2)
        } else {
            b.x = width / 2 + sin(b.t * (0.7 + level * 0.02)) * (width / 2 - 100)
            b.y = targetY + sin(b.t * 1.9) * 24
        }
        bossTimer -= dt
        if (bossTimer <= 0) {
            // Fächer aus Formularen, mit wenig Leben dichter und schneller.
            val angry = b.hp < b.maxHp / 2
            bossTimer = if (angry) 1.0 else 1.5
            val n = if (angry) 7 else 5
            for (k in 0 until n) {
                val vx = (k - (n - 1) / 2.0) * 70
                drops.add(Drop(Look.Form(spec.formLabels.randomOrNull() ?: ""), 30.0, 18.0, 170.0 + level * 8, 0.0, vx).apply {
                    baseX = b.x; x = b.x; y = b.y + 40
                })
            }
            if (b.t > 3) b.y += 0.0
        }
        bossSpawn -= dt
        if (bossSpawn <= 0) {
            bossSpawn = 5.5
            val clerk = spec.enemies.firstOrNull { it.kind == "clerk" } ?: spec.enemies.last()
            for (side in listOf(-1.0, 1.0)) {
                foes.add(Foe(clerk, 0, 0).apply {
                    x = b.x + side * 50; y = b.y + 30; state = 1; t = 0.7; dir = side; startX = x; startY = y
                })
            }
        }
        if (overlap(b.x, b.y, b.w, b.h, px, playerY, SHIP_W, SHIP_H) && invulnerable <= 0 && !has("shield")) hit()
    }

    private fun dropFrom(f: Foe, aimed: Boolean) {
        val word = spec.poemWords.randomOrNull()
        val speed = 150.0 + level * 12
        val d = if (f.kind.kind == "poet" && word != null) {
            Drop(Look.Word(word), max(20.0, word.length * 7.2), 16.0, 120.0 + level * 9, 26.0)
        } else {
            // Gezielt: Das Formular fliegt dahin, wo das Schiff gerade ist.
            val vx = if (aimed) ((px - f.x) / max(1.0, (playerY - f.y) / speed)).coerceIn(-160.0, 160.0) else 0.0
            Drop(Look.Form(spec.formLabels.randomOrNull() ?: ""), 30.0, 18.0, speed, 0.0, vx)
        }
        d.baseX = f.x; d.x = f.x; d.y = f.y + 20
        drops.add(d)
    }

    private fun damage(f: Foe, x: Double, y: Double, power: Int = 1) {
        f.hp -= power
        f.flash = 0.08
        if (f.hp > 0) {
            burst(x, y, 3, 0xFFFFE066)
            return
        }
        f.alive = false
        if (time - lastKill < 1.1) combo++ else combo = 1
        lastKill = time
        val mult = min(5, max(1, combo - 1))
        val base = if (f.boss) 50 + level * 5 else f.kind.points.toInt() * if (f.state == 1) 2 else 1
        val improbable = has("improbable")
        addScore(base * mult * (if (improbable) 2 else 1), f.x, f.y)
        if (combo >= 3 && combo % 2 == 1) showMessage(spec.comboMessage.replace("{n}", mult.toString()), 1.2)
        burst(f.x, f.y, if (f.boss) 90 else 16, null)
        shake = if (f.boss) 22.0 else max(shake, 4.0)
        audio.play("hit")
        if (f.boss) {
            flash = 1.0
            showBanner("BUMM!", spec.bossDownMessage, 2.6)
            repeat(2) { dropPower(f.x + (it * 2 - 1) * 40, f.y) }
        } else if (Random.nextDouble() < 0.07 + min(0.05, level * 0.005)) {
            dropPower(f.x, f.y)
        }
    }

    private fun dropPower(x: Double, y: Double) {
        val p = spec.powerUps.randomOrNull() ?: return
        drops.add(Drop(Look.Power(p), 30.0, 30.0, 95.0, 22.0).apply { baseX = x; this.x = x; this.y = y })
    }

    private fun collect(p: GamePowerUp, x: Double, y: Double) {
        active[p.kind] = p.seconds.toDouble()
        showMessage(p.message, 2.4)
        burst(x, y, 24, hexLong(p.color))
        audio.play("towel")
        if (p.kind == "improbable") { flash = 0.6; shake = 10.0 }
    }

    private fun burst(x: Double, y: Double, n: Int, color: Long?) {
        repeat(n) {
            val a = Random.nextDouble(PI * 2)
            val v = 60 + Random.nextDouble(if (n > 40) 420.0 else 220.0)
            val life = 0.35 + Random.nextDouble(if (n > 40) 1.1 else 0.5)
            sparks.add(Spark(x, y, cos(a) * v, sin(a) * v, life, life, color ?: sparkColors.random(), 1.5 + Random.nextDouble(2.5)))
        }
        if (sparks.size > 600) repeat(sparks.size - 600) { sparks.removeAt(0) }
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
        floaters.add(Floater("+$points", x, y, 0.7, big = points >= 10, color = if (points >= 10) 0xFFFFE066 else 0xFFF2F5FF))
    }

    private fun hit(force: Boolean = false) {
        if (invulnerable > 0 && !force) return
        if (has("shield") && !force) return
        lives--
        drops.clear()
        shake = 16.0
        burst(px, playerY, 30, 0xFFFF6B6B)
        combo = 0
        active.clear()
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

    private fun showBanner(title: String, sub: String, seconds: Double) {
        banner = title; bannerSub = sub; bannerLeft = seconds
    }

    private fun overlap(ax: Double, ay: Double, aw: Double, ah: Double, bx: Double, by: Double, bw: Double, bh: Double) =
        abs(ax - bx) < (aw + bw) / 2 - 3 && abs(ay - by) < (ah + bh) / 2 - 3

    private fun hexLong(s: String): Long = runCatching { 0xFF000000 or s.trimStart('#').toLong(16) }.getOrDefault(0xFFFFFFFF)
}


private val textColor = Color(0xFFF2F5FF)
private val dimColor = Color(0xFF8E9BC4)
private val accentColor = Color(0xFF8FB4FF)
private val darkColor = Color(0xFF141A2C)

@Composable
fun GameScreen(demo: String = "", intro: androidx.compose.ui.graphics.ImageBitmap? = null, onIntroDone: () -> Unit = {}, onClose: () -> Unit) {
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
    // Steuern durch Neigen des Handys (Kai, 06.12.2026), umschaltbar; gemerkt in UiState „game_tilt“.
    val context = androidx.compose.ui.platform.LocalContext.current
    val sensors = remember { context.getSystemService(android.content.Context.SENSOR_SERVICE) as? android.hardware.SensorManager }
    val gravity = remember { sensors?.getDefaultSensor(android.hardware.Sensor.TYPE_GRAVITY) ?: sensors?.getDefaultSensor(android.hardware.Sensor.TYPE_ACCELEROMETER) }
    val tiltOn = remember { androidx.compose.runtime.mutableStateOf(false) }
    LaunchedEffect(Unit) {
        tiltOn.value = gravity != null && withContext(Dispatchers.IO) { runCatching { Core.e.uiState("game_tilt") }.getOrDefault("") } == "1"
    }
    DisposableEffect(tiltOn.value, gravity) {
        val sensor = gravity
        if (!tiltOn.value || sensor == null || sensors == null) {
            model.tilt = null
            return@DisposableEffect onDispose {}
        }
        @Suppress("DEPRECATION")
        val display = (context.getSystemService(android.content.Context.WINDOW_SERVICE) as android.view.WindowManager).defaultDisplay
        val listener = object : android.hardware.SensorEventListener {
            var smooth = 0.0
            override fun onSensorChanged(e: android.hardware.SensorEvent) {
                // Seitliche Neigung in Bildschirmrichtung, je nach Drehung des Geräts.
                val side = when (display?.rotation ?: android.view.Surface.ROTATION_0) {
                    android.view.Surface.ROTATION_90 -> e.values[1].toDouble()
                    android.view.Surface.ROTATION_270 -> -e.values[1].toDouble()
                    android.view.Surface.ROTATION_180 -> e.values[0].toDouble()
                    else -> -e.values[0].toDouble()
                }
                val raw = (side / 4.5).coerceIn(-1.0, 1.0)
                smooth += (raw - smooth) * 0.35
                model.tilt = smooth
            }
            override fun onAccuracyChanged(s: android.hardware.Sensor?, a: Int) {}
        }
        sensors.registerListener(listener, sensor, android.hardware.SensorManager.SENSOR_DELAY_GAME)
        onDispose { sensors.unregisterListener(listener); model.tilt = null }
    }

    LaunchedEffect(model) {
        val stored = withContext(Dispatchers.IO) {
            runCatching { Triple(Core.e.uiState("game_highscore"), Core.e.uiState("game_sound"), Core.e.uiState("game_scores")) }.getOrDefault(Triple("", "", ""))
        }
        model.scores = GameModel.parseScores(stored.third)
        model.best = max(stored.first.toIntOrNull() ?: 0, model.scores.firstOrNull()?.points ?: 0)
        soundOn.value = stored.second != "0"
        audio.enabled = soundOn.value
        // Bildschirmfotos: mitten im Spiel (Endgegner oder Unwahrscheinlichkeitsdrive).
        if (demo == "spiel-boss" || demo == "spiel-wahnsinn") {
            audio.enabled = false
            model.demo(if (demo == "spiel-boss") 4 else 2, crazy = demo == "spiel-wahnsinn")
            repeat(if (demo == "spiel-boss") 260 else 200) { model.step(1 / 60.0) }
        }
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
        val list = GameModel.formatScores(model.scores)
        scope.launch { Core.quiet("Rekord") { it.setUiState("game_highscore", best); it.setUiState("game_scores", list) } }
        onClose()
    }

    DisposableEffect(Unit) {
        onDispose {
            audio.release()
            val best = model.best.toString()
            val list = GameModel.formatScores(model.scores)
            Thread { runCatching { Core.e.setUiState("game_highscore", best); Core.e.setUiState("game_scores", list) } }.start()
        }
    }
    BackHandler { close() }

    Box(Modifier.fillMaxSize().background(Color(0xFF04060D)).safeDrawingPadding()) {
        BoxWithConstraints(Modifier.fillMaxSize().padding(bottom = 48.dp), contentAlignment = Alignment.Center) {
            val density = androidx.compose.ui.platform.LocalDensity.current
            val availW = with(density) { maxWidth.toPx() }
            val availH = with(density) { maxHeight.toPx() }
            // Unter dem Spielfeld bleibt ein Streifen für Pfeile und Feuerknopf frei.
            val controlsH = with(density) { 104.dp.toPx() }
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
            val btn = 80.dp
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
                    .background(red.copy(alpha = if (pressed) 0.75f else 0.42f))
                    .border(3.dp, red.copy(alpha = if (fired) 0.9f else 0.65f + 0.35f * glow), androidx.compose.foundation.shape.CircleShape)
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
                Icon(Icons.Filled.LocalFireDepartment, "Feuer", tint = Color.White, modifier = Modifier.size(40.dp))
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
            if (gravity != null) {
                GamePill(if (tiltOn.value) "Neigen an" else "Neigen aus") {
                    tiltOn.value = !tiltOn.value
                    if (tiltOn.value) steered = true
                    val v = if (tiltOn.value) "1" else "0"
                    scope.launch { Core.quiet("Neigen") { it.setUiState("game_tilt", v) } }
                }
            }
            GamePill("Zurück zu den Mails") { close() }
        }
        intro?.let { WarpIn(it, onIntroDone) }
    }
}

/**
 * Übergang ins Spiel: Der alte Bildschirm zerfällt in Pixel, die in einem Strudel zur Mitte gesogen
 * werden (wie in ein schwarzes Loch), dort blitzt es auf, und die Pixel schießen als Sternenstreifen
 * nach außen, während dahinter das Spielfeld auftaucht.
 */
@Composable
private fun WarpIn(image: androidx.compose.ui.graphics.ImageBitmap, onDone: () -> Unit) {
    val progress = remember { androidx.compose.animation.core.Animatable(0f) }
    val cols = 30
    val cellW = image.width / cols.toFloat()
    val rows = (image.height / cellW).toInt().coerceAtLeast(1)
    val cellH = image.height / rows.toFloat()
    val seeds = remember(image) { List(cols * rows) { FloatArray(4) { Random.nextFloat() } } }
    LaunchedEffect(image) {
        progress.animateTo(1f, tween(1900, easing = androidx.compose.animation.core.LinearEasing))
        onDone()
    }
    Canvas(Modifier.fillMaxSize()) {
        val t = progress.value
        val sx = size.width / image.width
        val sy = size.height / image.height
        val c = Offset(size.width / 2, size.height * 0.45f)
        val maxR = sqrt(size.width * size.width + size.height * size.height) / 2
        // Dunkler Hintergrund, der das alte Bild ersetzt und dann das Spiel freigibt.
        val veil = when {
            t < 0.55f -> 1f
            else -> (1f - (t - 0.55f) / 0.3f).coerceIn(0f, 1f)
        }
        // Erst bleibt das alte Bild unter den Pixeln kurz stehen, dann ist da nur noch All.
        drawRect(Color(0xFF04060D).copy(alpha = veil))
        val suck = (t / 0.55f).coerceIn(0f, 1f)
        for (row in 0 until rows) {
            for (col in 0 until cols) {
                val s = seeds[row * cols + col]
                val x0 = col * cellW * sx + cellW * sx / 2
                val y0 = row * cellH * sy + cellH * sy / 2
                val dx0 = x0 - c.x; val dy0 = y0 - c.y
                val r0 = sqrt(dx0 * dx0 + dy0 * dy0)
                val a0 = kotlin.math.atan2(dy0, dx0)
                if (t < 0.55f) {
                    // Strudel: außen fangen die Pixel später an, innen früher; dann drehen sie sich zur Mitte.
                    val start = (r0 / maxR) * 0.25f + s[0] * 0.12f
                    val u = ((suck - start) / (1f - start)).coerceIn(0f, 1f)
                    val e = u * u * u
                    val r = r0 * (1f - e)
                    val a = a0 + e * (3.2f + s[1] * 1.5f)
                    val px = c.x + cos(a) * r
                    val py = c.y + sin(a) * r
                    val scale = (1f - e * 0.85f)
                    val w = cellW * sx * scale; val h = cellH * sy * scale
                    withTransform({ rotate(Math.toDegrees((a - a0).toDouble()).toFloat(), Offset(px, py)) }) {
                        drawImage(
                            image,
                            srcOffset = IntOffset((col * cellW).toInt(), (row * cellH).toInt()),
                            srcSize = androidx.compose.ui.unit.IntSize(cellW.toInt().coerceAtLeast(1), cellH.toInt().coerceAtLeast(1)),
                            dstOffset = IntOffset((px - w / 2).toInt(), (py - h / 2).toInt()),
                            dstSize = androidx.compose.ui.unit.IntSize(w.toInt().coerceAtLeast(1), h.toInt().coerceAtLeast(1)),
                            alpha = (1f - e * 0.4f),
                        )
                    }
                    // Glühen, je näher sie dem Kern kommen.
                    if (e > 0.4f) drawCircle(Color(0xFFFFB347).copy(alpha = (e - 0.4f) * 0.5f), 2.5f + 3f * e, Offset(px, py))
                } else if ((row * cols + col) % 3 == 0) {
                    // Ausbruch: jeder dritte Pixel schießt als Sternenstreifen nach außen.
                    val u = ((t - 0.55f) / 0.45f).coerceIn(0f, 1f)
                    val e = 1f - (1f - u) * (1f - u)
                    val a = a0 + s[2] * 0.6f
                    val r = maxR * 1.2f * e * (0.5f + s[3] * 0.7f)
                    val tail = 18f + 90f * (1f - u)
                    val head = Offset(c.x + cos(a) * r, c.y + sin(a) * r)
                    val back = Offset(c.x + cos(a) * max(0f, r - tail), c.y + sin(a) * max(0f, r - tail))
                    val col2 = if (s[1] < 0.2f) Color(0xFFFFB347) else if (s[1] < 0.35f) Color(0xFF8FB4FF) else Color(0xFFF2F5FF)
                    drawLine(col2.copy(alpha = (1f - u) * 0.9f), back, head, strokeWidth = 1.5f + 2f * s[0], cap = androidx.compose.ui.graphics.StrokeCap.Round)
                }
            }
        }
        // Kern: wächst während des Sogs, blitzt beim Umschlag auf, dann Schockwelle.
        if (t < 0.6f) {
            val g = (t / 0.55f).coerceIn(0f, 1f)
            drawCircle(Brush.radialGradient(listOf(Color.Black, Color.Black.copy(alpha = 0.8f), Color.Transparent), c, 30f + 90f * g), 30f + 90f * g, c)
            drawCircle(Color(0xFFFF7A1A).copy(alpha = 0.6f * g), 34f + 92f * g, c, style = Stroke(2f + 3f * g))
        }
        val f = 1f - kotlin.math.abs(t - 0.56f) / 0.08f
        if (f > 0f) drawRect(Color.White.copy(alpha = f.coerceIn(0f, 1f) * 0.85f))
        if (t > 0.55f) {
            val u = ((t - 0.55f) / 0.4f).coerceIn(0f, 1f)
            drawCircle(Color(0xFF8FB4FF).copy(alpha = (1f - u) * 0.7f), maxR * u, c, style = Stroke(6f * (1f - u) + 1f))
            drawCircle(Color(0xFFFFB347).copy(alpha = (1f - u) * 0.5f), maxR * u * 0.8f, c, style = Stroke(3f * (1f - u) + 1f))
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
    val w = m.width.toFloat()
    val crazy = m.has("improbable")
    // Unwahrscheinlichkeitsfeld: der Himmel schimmert in wechselnden Farben.
    if (crazy) {
        val hue = ((m.time * 90) % 360).toFloat()
        drawRect(Color.hsv(hue, 0.55f, 0.22f), size = Size(w, m.height.toFloat()))
    }
    val sx = if (m.shake > 0) (Random.nextDouble(-1.0, 1.0) * m.shake).toFloat() else 0f
    val sy = if (m.shake > 0) (Random.nextDouble(-1.0, 1.0) * m.shake).toFloat() else 0f
    translate(sx, sy) {
        val star = Color(0xFFDDE6FF)
        for (s in m.stars) {
            val r = if (s.near) 1.2f else 0.7f
            val o = Offset(s.x.toFloat(), s.y.toFloat())
            if (m.warp > 0.05) {
                val len = (s.speed * m.warp * 1.6).toFloat()
                drawLine(star.copy(alpha = if (s.near) 0.85f else 0.45f), o, Offset(o.x, o.y - len), strokeWidth = r * 1.4f)
            } else drawCircle(star.copy(alpha = if (s.near) 0.8f else 0.4f), r, o)
        }
        for (f in m.foes) {
            if (!f.alive) continue
            if (f.boss) {
                boss(f, m.time, measurer)
                continue
            }
            val o = Offset((f.x - f.w / 2).toFloat(), (f.y - f.h / 2).toFloat())
            if (crazy) {
                val thing = m.spec.improbableThings.getOrNull((f.col + f.row) % max(1, m.spec.improbableThings.size)) ?: ""
                improbable(thing, Offset(f.x.toFloat(), f.y.toFloat()), m.time + f.col)
            } else {
                // Im Sturzflug drehen sie sich leicht in die Flugrichtung.
                val tilt = if (f.state == 1 || f.state == 3) (sin(f.t * 3.4) * 18).toFloat() else 0f
                withTransform({ rotate(tilt, Offset(f.x.toFloat(), f.y.toFloat())) }) { enemy(f.kind, o) }
            }
            if (f.flash > 0) drawOval(Color.White.copy(alpha = 0.7f), Offset(o.x + 3, o.y + 5), Size(30f, 23f))
        }
        for (d in m.drops + m.towels) {
            val o = Offset((d.x - d.w / 2).toFloat(), (d.y - d.h / 2).toFloat())
            when (val look = d.look) {
                is GameModel.Look.Form -> withTransform({ rotate((sin(d.spin) * 14).toFloat(), Offset(d.x.toFloat(), d.y.toFloat())) }) { form(measurer, look.label, o) }
                is GameModel.Look.Word -> text(measurer, look.word, Offset(d.x.toFloat(), d.y.toFloat()), 13f, Color(0xFFD9B8F5), italic = true)
                GameModel.Look.Towel -> towel(o, Size(d.w.toFloat(), d.h.toFloat()))
                is GameModel.Look.Power -> power(look.power, Offset(d.x.toFloat(), d.y.toFloat()), m.time, measurer)
            }
        }
        m.hopper?.let { hopper(it, m.time) }
        val shotColor = if (m.has("rapid")) Color(0xFFFFC34D) else if (m.has("spread")) Color(0xFFFF5FA2) else accentColor
        for (s in m.shots) laser(s.x.toFloat(), s.y.toFloat(), s.vx.toFloat(), shotColor)
        for (s in m.sparks) {
            val a = (s.life / s.max).toFloat().coerceIn(0f, 1f)
            drawCircle(Color(s.color).copy(alpha = a), s.size.toFloat(), Offset(s.x.toFloat(), s.y.toFloat()))
        }
        if (m.mode == GameModel.Mode.PLAYING) {
            val blink = m.invulnerable > 0 && (m.time * 10).toInt() % 2 == 0
            val shipO = Offset((m.px - GameModel.SHIP_W / 2).toFloat(), (m.playerY - GameModel.SHIP_H / 2).toFloat())
            if (m.has("cannons")) {
                // Zwei kleine Kanonen links und rechts am Schiff.
                val a = if (blink) 0.35f else 1f
                for (dx in listOf(-24f, 24f)) {
                    val cx = m.px.toFloat() + dx; val cy = m.playerY.toFloat()
                    drawRoundRect(Color(0xFF5BD1FF), Offset(cx - 5f, cy - 14f), Size(10f, 22f), CornerRadius(3f), alpha = a)
                    drawRoundRect(textColor, Offset(cx - 2f, cy - 20f), Size(4f, 8f), CornerRadius(1.5f), alpha = a)
                }
            }
            ship(shipO, if (blink) 0.35f else 1f, m.time)
            if (m.has("shield")) {
                val pulse = (0.5 + 0.3 * sin(m.time * 8)).toFloat()
                drawCircle(Color(0xFF4DE0C3).copy(alpha = pulse * 0.35f), 42f, Offset(m.px.toFloat(), m.playerY.toFloat()))
                drawCircle(Color(0xFF4DE0C3).copy(alpha = pulse), 42f, Offset(m.px.toFloat(), m.playerY.toFloat()), style = Stroke(2f))
            }
        }
        for (f in m.floaters) text(measurer, f.text, Offset(f.x.toFloat(), f.y.toFloat()), if (f.big) 17f else 13f, Color(f.color), FontWeight.SemiBold, alpha = (f.life / 0.7).toFloat().coerceIn(0f, 1f))
    }
    if (m.flash > 0) drawRect(Color.White.copy(alpha = (m.flash * 0.7).toFloat().coerceIn(0f, 1f)), size = Size(w, m.height.toFloat()))

    // Anzeige oben
    text(measurer, "${m.spec.scoreLabel}  ${m.score}", Offset(80f, 24f), 13f, weight = FontWeight.SemiBold)
    text(measurer, if (m.mode == GameModel.Mode.PLAYING) "LEVEL ${m.level}" else "${m.spec.bestLabel}  ${m.best}", Offset(w / 2, 24f), 13f, dimColor, FontWeight.SemiBold)
    for (i in 0 until max(0, m.lives)) towel(Offset(w - 40f - i * 22f, 18f), Size(18f, 12f))
    // Laufende Extras als kleine Balken unter der Anzeige
    var ex = 20f
    for (p in m.spec.powerUps) {
        val left = m.active[p.kind] ?: 0.0
        if (left <= 0) continue
        val c = hex(p.color)
        drawRoundRect(c.copy(alpha = 0.25f), Offset(ex, 40f), Size(90f, 6f), CornerRadius(3f))
        drawRoundRect(c, Offset(ex, 40f), Size((90 * (left / p.seconds.toDouble())).toFloat().coerceIn(0f, 90f), 6f), CornerRadius(3f))
        ex += 100f
    }
    if (m.combo >= 3 && m.mode == GameModel.Mode.PLAYING) {
        text(measurer, "x${min(5, m.combo - 1)}", Offset(w - 40f, 50f), 18f, Color(0xFFFFE066), FontWeight.Bold)
    }
    if (m.messageLeft > 0) {
        text(measurer, m.message, Offset(w / 2, 70f), 15f, width = w - 60f, alpha = (m.messageLeft / 0.4).toFloat().coerceIn(0f, 1f))
    }
    if (m.bannerLeft > 0 && m.mode == GameModel.Mode.PLAYING) {
        val a = min(1.0, min(m.bannerLeft / 0.5, 1.0)).toFloat()
        val zoom = (1 + max(0.0, m.bannerLeft - 2.2) * 0.6).toFloat()
        withTransform({ scale(zoom, zoom, Offset(w / 2, m.height.toFloat() * 0.45f)) }) {
            text(measurer, m.banner, Offset(w / 2, m.height.toFloat() * 0.42f), 44f, Color(0xFFFFE066), FontWeight.Bold, alpha = a, spacing = 4f)
        }
        text(measurer, m.bannerSub, Offset(w / 2, m.height.toFloat() * 0.42f + 46f), 17f, textColor, FontWeight.SemiBold, width = w - 80f, alpha = a)
    }

    // Tafel vor dem Start und nach dem Ende, mit Bestenliste
    if (m.mode != GameModel.Mode.PLAYING) {
        val top = 110f
        val boardH = 520f
        drawRoundRect(Color(0xE6070A14), Offset(w / 2 - 300, top), Size(600f, boardH), CornerRadius(16f))
        drawRoundRect(accentColor.copy(alpha = 0.3f), Offset(w / 2 - 300, top), Size(600f, boardH), CornerRadius(16f), style = Stroke(1.5f))
        text(measurer, m.heading, Offset(w / 2, top + 48f), 38f, weight = FontWeight.Bold, spacing = 3f)
        text(measurer, m.body, Offset(w / 2, top + 120f), 15f, Color(0xFFC9D3F2), width = 520f)
        var y = top + 190f
        if (m.mode == GameModel.Mode.READY) {
            val n = m.spec.enemies.size
            m.spec.enemies.forEachIndexed { i, e ->
                val cx = w / 2 + (i - (n - 1) / 2f) * 170f
                withTransform({ rotate((sin(m.time * 3 + i) * 10).toFloat(), Offset(cx, y + 15f)) }) { enemy(e, Offset(cx - 18f, y)) }
                text(measurer, "${e.name}  ·  ${e.points}", Offset(cx, y + 48f), 12f, dimColor)
            }
            y += 80f
        }
        text(measurer, m.spec.highscoreTitle, Offset(w / 2, y + 10f), 13f, accentColor, FontWeight.Bold, spacing = 3f)
        y += 34f
        if (m.scores.isEmpty()) {
            text(measurer, "Noch leer. Das ändert sich gleich.", Offset(w / 2, y + 6f), 13f, dimColor)
            y += 30f
        }
        m.scores.take(if (m.mode == GameModel.Mode.READY) 5 else 8).forEachIndexed { i, s ->
            val mine = m.mode == GameModel.Mode.OVER && i == m.lastRank
            val c = if (mine) Color(0xFFFFE066) else if (i == 0) textColor else Color(0xFFC9D3F2)
            text(measurer, "${i + 1}.", Offset(w / 2 - 150f, y), 14f, c, FontWeight.SemiBold)
            text(measurer, "${s.points}", Offset(w / 2 - 30f, y), 14f, c, FontWeight.SemiBold)
            text(measurer, "Level ${s.level}", Offset(w / 2 + 110f, y), 13f, if (mine) c else dimColor)
            y += 24f
        }
        val pulse = (0.55 + 0.45 * sin(m.time * 4)).toFloat()
        val prompt = if (m.mode == GameModel.Mode.READY) "Keine Panik. Zum Starten tippen." else "Tippen für eine neue Runde"
        text(measurer, prompt, Offset(w / 2, top + boardH - 30f), 16f, accentColor, FontWeight.SemiBold, alpha = pulse)
    }
}

/**
 * Rüsselrudi: ein dickes, rosa Alien mit Bauch, drei Augen auf Stielen, kurzen Beinen und einem langen
 * Rüssel, der beim Hüpfen schlenkert. Beim Aufkommen wird es kurz platt.
 */
private fun DrawScope.hopper(h: GameModel.Hopper, time: Double) {
    val cx = h.x.toFloat(); val cy = h.y.toFloat()
    val sq = h.squash.toFloat()
    val body = Color(0xFFFF8FC0)
    val dark = Color(0xFF7A2E55)
    val dir = if (h.vx > 0) 1f else -1f
    withTransform({ scale(1f + 0.25f * sq, 1f - 0.25f * sq, Offset(cx, cy + 24f)) }) {
        // Beine
        for (lx in listOf(-14f, 14f)) drawRoundRect(dark, Offset(cx + lx - 6f, cy + 14f), Size(12f, 14f), CornerRadius(5f))
        // Bauch
        drawOval(body, Offset(cx - 30f, cy - 22f), Size(60f, 46f))
        drawOval(Color(0xFFFFC2DC), Offset(cx - 16f, cy - 4f), Size(32f, 24f))
        // Augen auf Stielen
        for ((i, ex) in listOf(-14f, 0f, 14f).withIndex()) {
            val wob = (sin(time * 9 + i) * 3).toFloat()
            val top = Offset(cx + ex + wob, cy - 38f - (if (i == 1) 6f else 0f))
            drawLine(body, Offset(cx + ex, cy - 18f), top, strokeWidth = 3f)
            drawCircle(Color.White, 6f, top)
            drawCircle(darkColor, 2.6f, Offset(top.x + 1.5f * dir, top.y + 0.5f))
        }
        // Rüssel: schlenkert in einer Kurve nach vorn
        val swing = (sin(time * 6) * 10).toFloat()
        val trunk = Path().apply {
            moveTo(cx + 22f * dir, cy - 4f)
            cubicTo(cx + 40f * dir, cy + 2f, cx + 44f * dir, cy + 20f + swing, cx + 34f * dir, cy + 28f + swing)
        }
        drawPath(trunk, body, style = Stroke(9f, cap = androidx.compose.ui.graphics.StrokeCap.Round))
        drawCircle(dark, 3.5f, Offset(cx + 34f * dir, cy + 28f + swing))
        // Wangen
        drawCircle(Color(0xFFFF5FA2).copy(alpha = 0.6f), 4f, Offset(cx - 18f * dir, cy + 2f))
    }
    if (h.flash > 0) drawOval(Color.White.copy(alpha = 0.6f), Offset(cx - 30f, cy - 22f), Size(60f, 46f))
}

/** Der Endgegner: ein riesiger Abteilungsleiter mit Lebensbalken und Namen. */
private fun DrawScope.boss(f: GameModel.Foe, time: Double, measurer: TextMeasurer) {
    val s = 3.4f
    val cx = f.x.toFloat(); val cy = f.y.toFloat()
    val angry = f.hp < f.maxHp / 2
    drawCircle(Brush.radialGradient(listOf((if (angry) Color(0xFFFF3B4E) else Color(0xFFE0A64B)).copy(alpha = 0.35f), Color.Transparent), center = Offset(cx, cy), radius = 110f), 110f, Offset(cx, cy))
    withTransform({
        rotate((sin(time * 2.2) * if (angry) 9 else 4).toFloat(), Offset(cx, cy))
        scale(s, s, Offset(cx, cy))
    }) {
        enemy(f.kind, Offset(cx - 18f, cy - 15f))
    }
    if (f.flash > 0) drawCircle(Color.White.copy(alpha = 0.45f), 52f, Offset(cx, cy))
    val barW = 160f
    val frac = (f.hp.toFloat() / f.maxHp).coerceIn(0f, 1f)
    drawRoundRect(Color(0x55FFFFFF), Offset(cx - barW / 2, cy - 78f), Size(barW, 7f), CornerRadius(3.5f))
    drawRoundRect(if (angry) Color(0xFFFF3B4E) else Color(0xFFFFC34D), Offset(cx - barW / 2, cy - 78f), Size(barW * frac, 7f), CornerRadius(3.5f))
}

/** Ein Extra: leuchtende Kapsel mit Anfangsbuchstaben. */
private fun DrawScope.power(p: GamePowerUp, c: Offset, time: Double, measurer: TextMeasurer) {
    val color = hex(p.color)
    val pulse = (1 + 0.12 * sin(time * 9)).toFloat()
    drawCircle(Brush.radialGradient(listOf(color.copy(alpha = 0.55f), Color.Transparent), center = c, radius = 30f * pulse), 30f * pulse, c)
    drawCircle(color, 14f * pulse, c)
    drawCircle(Color.White.copy(alpha = 0.8f), 14f * pulse, c, style = Stroke(2f))
    text(measurer, p.name.take(1), c, 14f, darkColor, FontWeight.Bold)
}

/** Was im Unwahrscheinlichkeitsfeld aus einem Gegner wird. */
private fun DrawScope.improbable(thing: String, c: Offset, time: Double) {
    val hue = ((time * 120) % 360).toFloat()
    val col = Color.hsv(hue, 0.6f, 1f)
    when (thing) {
        "Petunie" -> {
            rect(c, -7f, 4f, 14f, 10f, Color(0xFFB5651D), 2f)
            for (k in 0 until 5) {
                val a = k * 2 * PI / 5 + time * 2
                drawCircle(col, 5f, Offset(c.x + (cos(a) * 7).toFloat(), c.y - 6 + (sin(a) * 7).toFloat()))
            }
            drawCircle(Color(0xFFFFE066), 3f, Offset(c.x, c.y - 6))
        }
        "Pottwal" -> {
            drawOval(Color(0xFF6C8EBF), Offset(c.x - 18, c.y - 9), Size(36f, 18f))
            val tail = Path().apply { moveTo(c.x + 16, c.y); lineTo(c.x + 24, c.y - 8); lineTo(c.x + 24, c.y + 8); close() }
            drawPath(tail, Color(0xFF6C8EBF))
            drawCircle(Color.White, 2f, Offset(c.x - 10, c.y - 2))
        }
        "Teetasse" -> {
            rect(c, -10f, -6f, 18f, 14f, Color.White, 4f)
            drawCircle(Color.White, 5f, Offset(c.x + 10, c.y), style = Stroke(2.5f))
            rect(c, -8f, -5f, 14f, 3f, Color(0xFFB5651D), 1f)
        }
        "Sofa" -> {
            rect(c, -16f, -4f, 32f, 12f, col, 3f)
            rect(c, -16f, -10f, 6f, 18f, col, 3f)
            rect(c, 10f, -10f, 6f, 18f, col, 3f)
        }
        else -> {
            drawOval(Color(0xFFFFD43B), Offset(c.x - 12, c.y - 4), Size(22f, 14f))
            drawCircle(Color(0xFFFFD43B), 7f, Offset(c.x + 6, c.y - 7))
            rect(c, 11f, -8f, 6f, 3f, Color(0xFFFF8C1A), 1f)
        }
    }
}


private fun DrawScope.rect(o: Offset, x: Float, y: Float, w: Float, h: Float, c: Color, r: Float = 0f, alpha: Float = 1f) {
    drawRoundRect(c, Offset(o.x + x, o.y + y), Size(w, h), CornerRadius(r), alpha = alpha)
}

private fun DrawScope.oval(o: Offset, x: Float, y: Float, w: Float, h: Float, c: Color) {
    drawOval(c, Offset(o.x + x, o.y + y), Size(w, h))
}

/** Ein Laserstrahl: heller weißer Kern, farbiger Schein, in Flugrichtung ausgerichtet. */
private fun DrawScope.laser(x: Float, y: Float, vx: Float, c: Color) {
    val len = kotlin.math.sqrt(vx * vx + 560f * 560f)
    val dx = vx / len * 13f; val dy = -560f / len * 13f
    val a = Offset(x - dx, y - dy); val b = Offset(x + dx, y + dy)
    drawLine(c.copy(alpha = 0.18f), a, b, strokeWidth = 11f, cap = StrokeCap.Round)
    drawLine(c.copy(alpha = 0.45f), a, b, strokeWidth = 6f, cap = StrokeCap.Round)
    drawLine(c, a, b, strokeWidth = 3.5f, cap = StrokeCap.Round)
    drawLine(Color.White, Offset(x - dx * 0.8f, y - dy * 0.8f), Offset(x + dx * 0.9f, y + dy * 0.9f), strokeWidth = 1.6f, cap = StrokeCap.Round)
}

/** Das eigene Schiff: schlanker Pfeil mit gepfeilten Flügeln, leuchtender Kanzel und zwei Plasmadüsen. */
private fun DrawScope.ship(o: Offset, alpha: Float, time: Double = 0.0) {
    fun pt(x: Float, y: Float) = Offset(o.x + x, o.y + y)
    val orange = Color(0xFFFF9A3C)
    // Plasmaflammen der zwei Düsen, flackernd, mit weichem Schein
    val flick = (10 + 6 * kotlin.math.abs(sin(time * 29))).toFloat()
    for (ex in listOf(17f, 31f)) {
        drawOval(Color(0xFF4FA8FF).copy(alpha = 0.28f * alpha), pt(ex - 5.5f, 27f), Size(11f, flick + 8f))
        val f = Path().apply { moveTo(o.x + ex - 3.2f, o.y + 28f); lineTo(o.x + ex, o.y + 28f + flick); lineTo(o.x + ex + 3.2f, o.y + 28f); close() }
        drawPath(f, Brush.verticalGradient(listOf(Color.White, Color(0xFF7CC8FF), Color(0x004FA8FF)), o.y + 28f, o.y + 28f + flick), alpha = alpha)
    }
    // Flügel: weit nach hinten gepfeilt, dunkler als der Rumpf
    val wings = Path().apply {
        moveTo(o.x + 24f, o.y + 6f); lineTo(o.x + 47f, o.y + 27f); lineTo(o.x + 44f, o.y + 30f)
        lineTo(o.x + 30f, o.y + 25f); lineTo(o.x + 18f, o.y + 25f)
        lineTo(o.x + 4f, o.y + 30f); lineTo(o.x + 1f, o.y + 27f); close()
    }
    drawPath(wings, Brush.verticalGradient(listOf(Color(0xFF8E9BB8), Color(0xFF3B4560)), o.y + 6f, o.y + 30f), alpha = alpha)
    // Orange Streifen an den Flügelkanten
    drawLine(orange, pt(8f, 25.5f), pt(18f, 20f), 1.8f, StrokeCap.Round, alpha = alpha)
    drawLine(orange, pt(40f, 25.5f), pt(30f, 20f), 1.8f, StrokeCap.Round, alpha = alpha)
    // Rumpf: spitze Nase, hell metallisch
    val hull = Path().apply {
        moveTo(o.x + 24f, o.y - 6f)
        cubicTo(o.x + 28.5f, o.y + 4f, o.x + 31f, o.y + 16f, o.x + 31f, o.y + 28f)
        lineTo(o.x + 17f, o.y + 28f)
        cubicTo(o.x + 17f, o.y + 16f, o.x + 19.5f, o.y + 4f, o.x + 24f, o.y - 6f); close()
    }
    drawPath(hull, Brush.horizontalGradient(listOf(Color(0xFF9FAAC4), Color(0xFFF2F5FF), Color(0xFF7D88A6)), o.x + 17f, o.x + 31f), alpha = alpha)
    // Düsenringe
    for (ex in listOf(17f, 31f)) drawRoundRect(Color(0xFF2A3146), pt(ex - 3.5f, 24f), Size(7f, 5f), CornerRadius(1.5f), alpha = alpha)
    // Kanzel: dunkles Glas mit türkisem Leuchten
    drawOval(Color(0xFF5BE3FF).copy(alpha = 0.35f * alpha), pt(19.5f, 3f), Size(9f, 14f))
    drawOval(Brush.verticalGradient(listOf(Color(0xFF9BF0FF), Color(0xFF16324F)), o.y + 5f, o.y + 15f), pt(21f, 5f), Size(6f, 10f), alpha = alpha)
    drawOval(Color.White.copy(alpha = 0.8f * alpha), pt(22.2f, 6.5f), Size(1.8f, 3.5f))
    // Positionslichter an den Flügelspitzen, abwechselnd blinkend
    val on = (time * 3).toInt() % 2 == 0
    drawCircle(Color(0xFFFF4D4D).copy(alpha = (if (on) 1f else 0.3f) * alpha), 1.7f, pt(2.5f, 27.5f))
    drawCircle(Color(0xFF4DFF9A).copy(alpha = (if (on) 0.3f else 1f) * alpha), 1.7f, pt(45.5f, 27.5f))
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
