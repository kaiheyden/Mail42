import AppKit
import AVFoundation
import SwiftUI

/// „Keine Panik“: das versteckte Mini-Spiel hinter der 42 in der Titelleiste.
/// Ein Postschiff verteidigt den Posteingang gegen galaktische Bürokraten: Level mit Abteilungsnamen,
/// Einflug in Schleifen, Sturzflüge, alle paar Level ein Endgegner, Extras (Kanonen, Dreifachstempel,
/// Turbotinte, Babelfisch, Unwahrscheinlichkeitsdrive), Kombos, der Bonus-Gast Rüsselrudi und eine
/// Bestenliste auf dem Gerät. Texte, Figuren und Töne kommen aus dem Kern (core/src/game.rs); Ablauf und
/// Zeichnung entsprechen der Android-App (GameScreen.kt).
final class GameModel: ObservableObject {
    enum Mode { case ready, playing, over }

    final class Foe {
        let kind: GameEnemy
        let col: Int, row: Int
        let boss: Bool
        var x = 0.0, y = 0.0
        var alive = true
        /// 0 = in der Formation, 1 = Sturzflug, 2 = fliegt zurück, 3 = fliegt ein.
        var state = 3
        var t = 0.0
        var hp = 1, maxHp = 1
        var flash = 0.0
        var dir = 1.0
        var startX = 0.0, startY = 0.0
        var fired = false
        var w: Double { boss ? 132 : 36 }
        var h: Double { boss ? 92 : 30 }
        init(_ kind: GameEnemy, _ col: Int, _ row: Int, boss: Bool = false) {
            self.kind = kind; self.col = col; self.row = row; self.boss = boss
        }
    }

    enum Look { case form(String), word(String), towel, power(GamePowerUp) }

    final class Drop {
        let look: Look
        let w: Double, h: Double, vy: Double, wiggle: Double, vx: Double
        var x = 0.0, y = 0.0, baseX = 0.0, t = 0.0, spin = 0.0
        init(_ look: Look, w: Double, h: Double, vy: Double, wiggle: Double = 0, vx: Double = 0) {
            self.look = look; self.w = w; self.h = h; self.vy = vy; self.wiggle = wiggle; self.vx = vx
        }
    }

    struct Shot { var x: Double, y: Double, vx: Double = 0; let w = 12.0, h = 18.0 }
    struct Floater { var text: String, x: Double, y: Double, life: Double, big: Bool = false, color: Color = GameModel.textColor }
    struct Star { var x: Double, y: Double, speed: Double, near: Bool }
    struct Spark { var x: Double, y: Double, vx: Double, vy: Double, life: Double, max: Double, color: Color, size: Double }

    /// Der Bonus-Gast: hüpft in Bögen von einer Seite zur anderen, braucht drei Treffer.
    final class Hopper {
        var x: Double, y: Double
        let vx: Double
        var vy = 0.0, hp = 3, flash = 0.0, squash = 0.0
        let w = 64.0, h = 52.0
        init(x: Double, y: Double, vx: Double) { self.x = x; self.y = y; self.vx = vx }
    }

    /// Ein Eintrag der Bestenliste.
    struct Score { let points: Int, level: Int; var id = UUID() }

    static let shipW = 48.0, shipH = 34.0
    static let textColor = Color(hex: "#F2F5FF")
    private static let sparkColors = ["#FFE066", "#FF6B6B", "#8FB4FF", "#FFFFFF", "#B98CFF", "#4DE0C3"].map { Color(hex: $0) }

    /// „120:3,88:2“ → Bestenliste.
    static func parseScores(_ s: String) -> [Score] {
        s.split(separator: ",").compactMap { e -> Score? in
            let parts = e.split(separator: ":")
            guard let p = parts.first.flatMap({ Int($0) }) else { return nil }
            return Score(points: p, level: parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }.sorted { $0.points > $1.points }.prefix(8).map { $0 }
    }

    static func formatScores(_ list: [Score]) -> String { list.map { "\($0.points):\($0.level)" }.joined(separator: ",") }

    let spec: GameSpec
    let demo: Bool
    let width: Double, height: Double
    let playerY: Double
    private let formationTop = 96.0
    var onClose: (() -> Void)?
    @Published private(set) var soundOn: Bool
    /// Bild des Hauptfensters für den Übergang ins Spiel (Pixel-Strudel), danach nil.
    @Published var warpImage: CGImage?
    /// Zählt die Bilder; das Spielfeld zeichnet bei jeder Änderung neu.
    @Published private(set) var frame = 0
    private var timer: Timer?

    private(set) var mode: Mode = .ready
    private(set) var score = 0, best = 0, lives = 0, level = 0
    private(set) var scores: [Score] = []
    /// Platz des letzten Spiels in der Bestenliste (−1 = nicht drin).
    private(set) var lastRank = -1
    var levelName: String {
        spec.levelNames.isEmpty ? "" : spec.levelNames[((level - 1) % spec.levelNames.count + spec.levelNames.count) % spec.levelNames.count]
    }
    private(set) var foes: [Foe] = []
    private(set) var shots: [Shot] = []
    private(set) var drops: [Drop] = []
    private(set) var towels: [Drop] = []
    private(set) var floaters: [Floater] = []
    private(set) var sparks: [Spark] = []
    private(set) var stars: [Star] = []
    private(set) var px: Double
    private(set) var time = 0.0
    private(set) var invulnerable = 0.0
    private(set) var message = ""
    private(set) var messageLeft = 0.0
    private(set) var banner = "", bannerSub = ""
    private(set) var bannerLeft = 0.0
    private(set) var heading = "", body = ""
    /// Wackeln nach Treffern und Explosionen, weißer Blitz, Sternenflug zwischen den Leveln.
    private(set) var shake = 0.0, flash = 0.0, warp = 0.0
    private(set) var combo = 0
    /// Laufende Extras: Art → Restzeit.
    private(set) var active: [String: Double] = [:]
    func has(_ kind: String) -> Bool { (active[kind] ?? 0) > 0 }
    private(set) var hopper: Hopper?

    private var keys: Set<UInt16> = []
    private var closing = false, answered = false, fireQueued = false
    private var last: Date?
    private var cooldown = 0.0, overSince = 0.0, lastKill = -10.0
    private var fx = 0.0, fy = 0.0, fdir = 1.0
    private var diveTimer = 0.0, fireTimer = 0.0, towelTimer = 0.0, waveDelay = 0.0
    private var bossTimer = 0.0, bossSpawn = 0.0, hopperTimer = 0.0, cannonTimer = 0.0
    private let demoLevel: Int

    init(spec: GameSpec, demo: Bool, demoLevel: Int = 0) {
        self.spec = spec
        self.demo = demo
        self.demoLevel = demoLevel
        width = Double(spec.fieldWidth)
        height = Double(spec.fieldHeight)
        playerY = height - 52
        px = width / 2
        lives = Int(spec.lives)
        best = Int(AppCore.engine.uiState(key: "game_highscore")) ?? 0
        scores = Self.parseScores(AppCore.engine.uiState(key: "game_scores"))
        if let top = scores.first, top.points > best { best = top.points }
        soundOn = !demo && AppCore.engine.uiState(key: "game_sound") != "0"
        GameAudio.shared.enabled = soundOn
        GameAudio.shared.prepare(spec.sounds)
        for i in 0..<90 {
            let near = i % 4 == 0
            stars.append(Star(x: .random(in: 0..<width), y: .random(in: 0..<height), speed: near ? 26 : 11, near: near))
        }
        showReady()
        if demo {
            startGame()
            if demoLevel > 0 {
                level = demoLevel - 1
                nextLevel()
                lives = 5
                active["cannons"] = 30
                active["shield"] = 30
                hopperTimer = 3.4
            }
        }
    }

    // ---------------------------------------------------------------- Bedienung

    func keyDown(_ event: NSEvent) {
        let code = event.keyCode
        let first = keys.insert(code).inserted && !event.isARepeat
        switch code {
        case 53: // Esc
            close()
        case 46: // M
            if first { toggleSound() }
        case 36, 76, 49: // Enter, Leertaste
            if mode == .ready {
                startGame()
            } else if mode == .playing && first && code == 49 {
                fireQueued = true // auch ein kurzes Antippen feuert
            } else if mode == .over && first && (code != 49 || time - overSince > 1.2) {
                startGame()
            }
        default:
            break
        }
    }

    func keyUp(_ event: NSEvent) {
        keys.remove(event.keyCode)
    }

    func pointerMoved(to x: Double) {
        if mode == .playing && !demo { px = min(max(x, 30), width - 30) }
    }

    func fieldPressed() {
        switch mode {
        case .playing: fireQueued = true
        case .ready: startGame()
        case .over: if time - overSince > 1.2 { startGame() }
        }
    }

    func toggleSound() {
        soundOn.toggle()
        GameAudio.shared.enabled = soundOn
        if soundOn { GameAudio.shared.play("towel") } else { GameAudio.shared.stop() }
        let value = soundOn ? "1" : "0"
        Task { await AppCore.quiet("Spielton") { try $0.setUiState(key: "game_sound", value: value) } }
    }

    /// Eigener Takt (60 Bilder pro Sekunde), damit das Spiel auch läuft, wenn SwiftUI die Zeitleiste anhält
    /// (Kai, 06.12.2026: „Leertaste drücken passiert nichts, bleibt stehen“).
    func run() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        step(to: Date())
        // Der Pixel-Strudel dauert 1,9 s; spätestens danach ist das Spielfeld frei.
        if warpImage != nil && time > 2.3 { warpImage = nil }
        frame &+= 1
    }

    func close() {
        if closing { return }
        closing = true
        timer?.invalidate()
        timer = nil
        GameAudio.shared.stop()
        saveBest()
        onClose?()
    }

    private func saveBest() {
        if demo { return }
        let value = String(best), list = Self.formatScores(scores)
        Task {
            await AppCore.quiet("Rekord") { e in
                try e.setUiState(key: "game_highscore", value: value)
                try e.setUiState(key: "game_scores", value: list)
            }
        }
    }

    // ---------------------------------------------------------------- Ablauf

    private func showReady() {
        mode = .ready
        heading = spec.title
        body = spec.subtitle
    }

    func startGame() {
        foes = []; shots = []; drops = []; towels = []; floaters = []; sparks = []; active = [:]
        mode = .playing
        score = 0
        lives = Int(spec.lives)
        level = 0
        combo = 0
        answered = false
        fireQueued = false
        cooldown = 0.3
        invulnerable = 1.2
        messageLeft = 0
        lastRank = -1
        towelTimer = Double(spec.towelSeconds)
        hopper = nil
        hopperTimer = Double(spec.bonusSeconds) * 0.6
        cannonTimer = Double(spec.cannonsSeconds) * 0.5
        waveDelay = 0
        px = width / 2
        nextLevel()
    }

    private func nextLevel() {
        level += 1
        let every = Int(spec.bossEvery)
        if every > 0 && level % every == 0 {
            let names = spec.bossNames
            let name = names.isEmpty ? "" : names[(level / every - 1) % names.count]
            showBanner("LEVEL \(level)", spec.bossMessage.replacingOccurrences(of: "{name}", with: name), 3)
            buildBoss()
        } else {
            showBanner("LEVEL \(level)", levelName, 2.6)
            buildFormation()
        }
        GameAudio.shared.play("wave")
    }

    private func gameOver() {
        mode = .over
        overSince = time
        foes = []; shots = []; drops = []; towels = []; active = [:]
        keys.removeAll()
        GameAudio.shared.play("over")
        var list = scores
        let entry = Score(points: score, level: level)
        list.append(entry)
        list.sort { $0.points > $1.points }
        list = Array(list.prefix(8))
        lastRank = score > 0 ? (list.firstIndex { $0.id == entry.id } ?? -1) : -1
        scores = list
        if score > best { best = score }
        saveBest()
        heading = spec.overTitle
        let record = lastRank == 0 && score > 0 ? "\(spec.newRecordMessage)\n" : ""
        body = "\(record)\(spec.overLines.randomElement() ?? "")\n\n\(spec.scoreLabel)  \(score)   ·   LEVEL  \(level)"
        messageLeft = 0
        bannerLeft = 0
    }

    private func buildFormation() {
        foes = []
        fx = 0; fy = 0; fdir = 1
        diveTimer = 3.2
        fireTimer = 2
        let cols = Int(spec.columns)
        let extra = min(2, (level - 1) / 3)
        var row = 0, i = 0
        for kind in spec.enemies {
            let rows = Int(kind.rows) + (kind.kind == "clerk" ? extra : 0)
            for _ in 0..<rows {
                for col in 0..<cols {
                    let f = Foe(kind, col, row)
                    // Einflug in Schleifen, abwechselnd von links und rechts, einer nach dem anderen.
                    let fromLeft = (row + col / (cols / 2 + 1)) % 2 == 0
                    f.dir = fromLeft ? 1 : -1
                    f.startX = fromLeft ? -40 : width + 40
                    f.startY = height * (0.25 + 0.1 * Double(row % 3))
                    f.t = -Double(i % (cols * 2)) * 0.09 - Double(row / 2) * 0.6
                    f.x = f.startX; f.y = f.startY
                    foes.append(f)
                    i += 1
                }
                row += 1
            }
        }
    }

    private func buildBoss() {
        foes = []
        fx = 0; fy = 0
        let chief = spec.enemies.first { $0.kind == "chief" } ?? spec.enemies[0]
        let b = Foe(chief, 0, 0, boss: true)
        b.maxHp = 36 + level * 5
        b.hp = b.maxHp
        b.x = width / 2; b.y = -120
        b.state = 0
        foes.append(b)
        bossTimer = 2.4
        bossSpawn = 5
    }

    private func slotX(_ f: Foe) -> Double { width / 2 - Double(spec.columns - 1) * 31 + Double(f.col) * 62 + fx }
    private func slotY(_ f: Foe) -> Double { formationTop + Double(f.row) * 44 + fy + sin(time * 2 + Double(f.col) * 0.7) * 4 }

    /// Ein Bild weiter. Wird von der Zeichenfläche bei jedem Bild aufgerufen.
    func step(to now: Date) {
        let dt = min(0.05, last.map { now.timeIntervalSince($0) } ?? 0)
        last = now
        guard dt > 0, !closing else { return }
        time += dt
        if animationsEnabled {
            let starSpeed = 1 + warp * 14
            for i in stars.indices {
                stars[i].y += stars[i].speed * dt * starSpeed
                if stars[i].y > height { stars[i].y -= height; stars[i].x = .random(in: 0..<width) }
            }
        }
        if mode == .playing { update(dt) }
        for i in floaters.indices.reversed() {
            floaters[i].life -= dt
            floaters[i].y -= 30 * dt
            if floaters[i].life <= 0 { floaters.remove(at: i) }
        }
        for i in sparks.indices.reversed() {
            sparks[i].life -= dt
            sparks[i].x += sparks[i].vx * dt; sparks[i].y += sparks[i].vy * dt
            sparks[i].vx *= 0.97; sparks[i].vy = sparks[i].vy * 0.97 + 60 * dt
            if sparks[i].life <= 0 { sparks.remove(at: i) }
        }
        if messageLeft > 0 { messageLeft -= dt }
        if bannerLeft > 0 { bannerLeft -= dt }
        shake = max(0, shake - dt * 30)
        flash = max(0, flash - dt * 2.5)
        warp = mode == .playing && waveDelay > 0 ? min(1, warp + dt * 1.5) : max(0, warp - dt * 1.2)
    }

    private func update(_ dt: Double) {
        // Postschiff
        var left = keys.contains(123) || keys.contains(0)
        var right = keys.contains(124) || keys.contains(2)
        var fire = keys.contains(49) || fireQueued
        if demo {
            let target = width / 2 + sin(time * 0.9) * 260
            left = target < px - 6
            right = target > px + 6
            fire = true
        }
        if left { px -= 420 * dt }
        if right { px += 420 * dt }
        px = min(max(px, 30), width - 30)
        invulnerable -= dt
        for k in Array(active.keys) { active[k] = (active[k] ?? 0) - dt }
        if time - lastKill > 1.1 { combo = 0 }

        // Schneller feuern (Kai): kurze Pause, mehr Schüsse gleichzeitig.
        cooldown -= dt
        let rapid = has("rapid")
        if fire && cooldown <= 0 && shots.count < (rapid ? 18 : 9) {
            fireQueued = false
            cooldown = rapid ? 0.08 : 0.17
            let xs = has("cannons") ? [px - 24, px, px + 24] : [px]
            for x in xs {
                if has("spread") {
                    for vx in [-170.0, 0, 170] { shots.append(Shot(x: x, y: playerY - 26, vx: vx)) }
                } else {
                    shots.append(Shot(x: x, y: playerY - (x == px ? 26 : 14)))
                }
            }
            GameAudio.shared.play("shoot")
        }

        // Schüsse
        for i in shots.indices.reversed() {
            shots[i].y -= 560 * dt
            shots[i].x += shots[i].vx * dt
            let s = shots[i]
            let target = foes.first { $0.alive && $0.state != 3 && overlap(s.x, s.y, s.w, s.h, $0.x, $0.y, $0.w, $0.h) }
                ?? foes.first { $0.alive && $0.state == 3 && $0.t > 0 && overlap(s.x, s.y, s.w, s.h, $0.x, $0.y, $0.w, $0.h) }
            if let target { damage(target, s.x, s.y) }
            if target != nil || s.y < -12 || s.x < -20 || s.x > width + 20 { shots.remove(at: i) }
        }

        let living = foes.filter(\.alive)
        if living.isEmpty {
            if waveDelay <= 0 {
                waveDelay = 2
                drops.removeAll()
            } else {
                waveDelay -= dt
                if waveDelay <= 0 { nextLevel() }
            }
        } else if let b = living.first(where: \.boss) {
            updateBoss(b, dt)
        } else {
            let minCol = living.map(\.col).min() ?? 0
            let maxCol = living.map(\.col).max() ?? 0
            let speed = Double(26 + level * 6) * (1 + 1.4 * (1 - Double(living.count) / Double(max(1, foes.count))))
            fx += fdir * speed * dt
            let origin = width / 2 - Double(spec.columns - 1) * 31 + fx
            if fdir > 0 && origin + Double(maxCol) * 62 + 22 > width - 14 {
                fdir = -1; fy += 10
            } else if fdir < 0 && origin + Double(minCol) * 62 - 22 < 14 {
                fdir = 1; fy += 10
            }
            diveTimer -= dt
            if diveTimer <= 0 {
                diveTimer = max(0.7, 3.0 - Double(level) * 0.28) * (0.6 + .random(in: 0..<0.7))
                launchDive()
            }
            fireTimer -= dt
            if fireTimer <= 0 {
                fireTimer = max(0.35, 1.8 - Double(level) * 0.15) * (0.6 + .random(in: 0..<0.8))
                if let f = foes.filter({ $0.alive && $0.state == 0 && $0.y < height * 0.6 }).randomElement() { dropFrom(f, aimed: false) }
            }
        }

        var tooLow = false
        for f in foes where f.alive && !f.boss {
            f.flash = max(0, f.flash - dt)
            switch f.state {
            case 3:
                // Einflug: großer Bogen von der Seite, dann in die Lücke der Formation.
                f.t += dt
                if f.t > 0 {
                    let u = min(1, f.t / 1.7)
                    let loopX = f.startX + f.dir * (width * 0.55) * sin(u * .pi * 0.9)
                    let loopY = f.startY - 120 * sin(u * .pi) - u * 40
                    let e = u * u * (3 - 2 * u)
                    f.x = loopX * (1 - e) + slotX(f) * e
                    f.y = loopY * (1 - e) + slotY(f) * e
                    if u >= 1 { f.state = 0 }
                }
            case 0:
                f.x = slotX(f); f.y = slotY(f)
                if f.y > playerY - 70 { tooLow = true }
            case 1:
                // Sturzflug: Schleife, dann in Wellen aufs Schiff zu; unterwegs ein gezieltes Formular.
                f.t += dt
                let v = Double(170 + level * 14) * (f.kind.kind == "poet" ? 0.85 : 1)
                if f.t < 0.7 {
                    let a = max(0, f.t) / 0.7 * .pi * 1.3
                    f.x = f.startX + f.dir * (1 - cos(a)) * 46
                    f.y = f.startY - sin(a) * 46
                } else {
                    f.y += v * dt
                    let toward = min(1, max(-1, px - f.x))
                    f.x += sin(f.t * 3.4) * 170 * dt * f.dir + toward * 60 * dt
                    if !f.fired && f.y > height * 0.35 { f.fired = true; dropFrom(f, aimed: true) }
                }
                f.x = min(max(f.x, 20), width - 20)
                if f.y > height + 30 { f.y = -30; f.state = 2 }
            default:
                let dx = slotX(f) - f.x, dy = slotY(f) - f.y
                let dist = (dx * dx + dy * dy).squareRoot()
                let stepLen = 260 * dt
                if dist <= stepLen { f.state = 0 } else { f.x += dx / dist * stepLen; f.y += dy / dist * stepLen }
            }
            if (f.state == 1 || f.state == 3) && overlap(f.x, f.y, f.w, f.h, px, playerY, Self.shipW, Self.shipH) {
                if has("shield") { damage(f, f.x, f.y, power: 99); continue }
                if invulnerable <= 0 {
                    f.y = -30; f.state = 2
                    hit()
                    if mode != .playing { return }
                }
            }
        }
        if tooLow {
            fy = 0
            hit(force: true)
            if mode != .playing { return }
        }

        // Formulare, Gedichte und Extras
        var i = drops.count - 1
        while i >= 0 {
            if i >= drops.count { i = drops.count - 1; if i < 0 { break } }
            let d = drops[i]
            d.t += dt
            d.y += d.vy * dt
            d.baseX += d.vx * dt
            d.x = d.baseX + sin(d.t * 5) * d.wiggle
            d.spin += dt * 4
            let near = overlap(d.x, d.y, d.w, d.h, px, playerY, Self.shipW, Self.shipH)
            if case let .power(p) = d.look {
                if near { collect(p, d.x, d.y); drops.remove(at: i) } else if d.y > height + 20 { drops.remove(at: i) }
                i -= 1
                continue
            }
            if near && has("shield") { burst(d.x, d.y, 6, Color(hex: "#4DE0C3")); drops.remove(at: i); i -= 1; continue }
            let caught = invulnerable <= 0 && near
            if caught || d.y > height + 20 { drops.remove(at: i) }
            if caught {
                hit()
                if mode != .playing { return }
                break // hit() hat die Liste geleert
            }
            i -= 1
        }

        updateHopper(dt)

        // Kanonen-Extra: fällt ab und zu von oben, auch ohne dass man etwas trifft.
        cannonTimer -= dt
        if cannonTimer <= 0 {
            cannonTimer = Double(spec.cannonsSeconds) * (0.8 + .random(in: 0..<0.4))
            if let p = spec.powerUps.first(where: { $0.kind == "cannons" }) {
                let x = 60 + .random(in: 0..<(width - 120))
                let d = Drop(.power(p), w: 30, h: 30, vy: 110, wiggle: 30)
                d.baseX = x; d.x = x; d.y = -20
                drops.append(d)
            }
        }

        // Handtuch
        towelTimer -= dt
        if towelTimer <= 0 {
            towelTimer = Double(spec.towelSeconds)
            let tw = Drop(.towel, w: 30, h: 20, vy: 105, wiggle: 40)
            tw.y = -20
            tw.baseX = 80 + .random(in: 0..<(width - 160))
            tw.x = tw.baseX
            towels.append(tw)
        }
        for j in towels.indices.reversed() {
            let tw = towels[j]
            tw.t += dt
            tw.y += tw.vy * dt
            tw.x = tw.baseX + sin(tw.t * 2.4) * tw.wiggle
            let caught = overlap(tw.x, tw.y, tw.w, tw.h, px, playerY, Self.shipW, Self.shipH)
            if caught {
                if lives < Int(spec.maxLives) { lives += 1 } else { addScore(4, tw.x, tw.y) }
                showMessage(spec.towelMessage, 2.2)
                GameAudio.shared.play("towel")
            }
            if caught || tw.y > height + 20 { towels.remove(at: j) }
        }
    }

    private func updateHopper(_ dt: Double) {
        guard let h = hopper else {
            hopperTimer -= dt
            if hopperTimer <= 0 && waveDelay <= 0 {
                hopperTimer = Double(spec.bonusSeconds) * (0.8 + .random(in: 0..<0.5))
                let fromLeft = Bool.random()
                let h = Hopper(x: fromLeft ? -40 : width + 40, y: height * 0.55, vx: fromLeft ? 120 : -120)
                h.vy = -260
                hopper = h
                showMessage(spec.bonusHello, 2)
                GameAudio.shared.play("towel")
            }
            return
        }
        h.flash = max(0, h.flash - dt)
        h.squash = max(0, h.squash - dt * 4)
        h.x += h.vx * dt
        h.vy += 520 * dt
        h.y += h.vy * dt
        let floor = height * 0.62
        if h.y > floor { h.y = floor; h.vy = -(300 + .random(in: 0..<120)); h.squash = 1 }
        for i in shots.indices.reversed() {
            let s = shots[i]
            if overlap(s.x, s.y, s.w, s.h, h.x, h.y, h.w, h.h) {
                shots.remove(at: i)
                h.hp -= 1; h.flash = 0.1
                burst(s.x, s.y, 5, Color(hex: "#FF9EC7"))
                if h.hp <= 0 {
                    let pts = Int(spec.bonusPoints) + level * 6
                    addScore(pts, h.x, h.y)
                    showMessage(spec.bonusMessage.replacingOccurrences(of: "{n}", with: String(pts)), 2.6)
                    burst(h.x, h.y, 60, nil)
                    shake = 12
                    GameAudio.shared.play("wave")
                    hopper = nil
                    return
                }
            }
        }
        if h.x < -80 || h.x > width + 80 { hopper = nil }
    }

    /// Ein Abteilungsleiter stürzt sich mit zwei Sachbearbeitern als Begleitung herab, sonst einer allein.
    private func launchDive() {
        let ready = foes.filter { $0.alive && $0.state == 0 }
        guard let lead = ready.randomElement() else { return }
        var group = [lead]
        if lead.kind.kind == "chief" || lead.kind.kind == "poet" {
            group += ready.filter { $0 !== lead && $0.kind.kind == "clerk" && abs($0.col - lead.col) <= 1 }.prefix(2)
        } else if level >= 3 && Double.random(in: 0..<1) < 0.4,
                  let mate = ready.first(where: { $0 !== lead && $0.row == lead.row && abs($0.col - lead.col) == 1 }) {
            group.append(mate)
        }
        let dir: Double = lead.x < width / 2 ? 1 : -1
        for (i, f) in group.enumerated() {
            f.state = 1; f.t = -Double(i) * 0.12; f.dir = dir; f.fired = level < 2 && i > 0
            f.startX = f.x; f.startY = f.y
        }
    }

    private func updateBoss(_ b: Foe, _ dt: Double) {
        b.t += dt
        b.flash = max(0, b.flash - dt)
        let targetY = formationTop + 70
        if b.y < targetY - 1 && b.t < 3 {
            b.y += (targetY - b.y) * min(1, dt * 2.2)
        } else {
            b.x = width / 2 + sin(b.t * (0.7 + Double(level) * 0.02)) * (width / 2 - 100)
            b.y = targetY + sin(b.t * 1.9) * 24
        }
        bossTimer -= dt
        if bossTimer <= 0 {
            // Fächer aus Formularen, mit wenig Leben dichter und schneller.
            let angry = b.hp < b.maxHp / 2
            bossTimer = angry ? 1.0 : 1.5
            let n = angry ? 7 : 5
            for k in 0..<n {
                let vx = (Double(k) - Double(n - 1) / 2) * 70
                let d = Drop(.form(spec.formLabels.randomElement() ?? ""), w: 30, h: 18, vy: 170 + Double(level) * 8, vx: vx)
                d.baseX = b.x; d.x = b.x; d.y = b.y + 40
                drops.append(d)
            }
        }
        bossSpawn -= dt
        if bossSpawn <= 0 {
            bossSpawn = 5.5
            let clerk = spec.enemies.first { $0.kind == "clerk" } ?? spec.enemies[spec.enemies.count - 1]
            for side in [-1.0, 1.0] {
                let f = Foe(clerk, 0, 0)
                f.x = b.x + side * 50; f.y = b.y + 30; f.state = 1; f.t = 0.7; f.dir = side; f.startX = f.x; f.startY = f.y
                foes.append(f)
            }
        }
        if overlap(b.x, b.y, b.w, b.h, px, playerY, Self.shipW, Self.shipH) && invulnerable <= 0 && !has("shield") { hit() }
    }

    private func dropFrom(_ f: Foe, aimed: Bool) {
        let speed = 150 + Double(level) * 12
        let d: Drop
        if f.kind.kind == "poet", let word = spec.poemWords.randomElement() {
            d = Drop(.word(word), w: max(20, Double(word.count) * 7.2), h: 16, vy: 120 + Double(level) * 9, wiggle: 26)
        } else {
            // Gezielt: Das Formular fliegt dahin, wo das Schiff gerade ist.
            let vx = aimed ? min(160, max(-160, (px - f.x) / max(1, (playerY - f.y) / speed))) : 0
            d = Drop(.form(spec.formLabels.randomElement() ?? ""), w: 30, h: 18, vy: speed, vx: vx)
        }
        d.baseX = f.x; d.x = f.x; d.y = f.y + 20
        drops.append(d)
    }

    private func damage(_ f: Foe, _ x: Double, _ y: Double, power: Int = 1) {
        f.hp -= power
        f.flash = 0.08
        if f.hp > 0 {
            burst(x, y, 3, Color(hex: "#FFE066"))
            return
        }
        f.alive = false
        if time - lastKill < 1.1 { combo += 1 } else { combo = 1 }
        lastKill = time
        let mult = min(5, max(1, combo - 1))
        let base = f.boss ? 50 + level * 5 : Int(f.kind.points) * (f.state == 1 ? 2 : 1)
        addScore(base * mult * (has("improbable") ? 2 : 1), f.x, f.y)
        if combo >= 3 && combo % 2 == 1 { showMessage(spec.comboMessage.replacingOccurrences(of: "{n}", with: String(mult)), 1.2) }
        burst(f.x, f.y, f.boss ? 90 : 16, nil)
        shake = f.boss ? 22 : max(shake, 4)
        GameAudio.shared.play("hit")
        if f.boss {
            flash = 1
            showBanner("BUMM!", spec.bossDownMessage, 2.6)
            for k in 0..<2 { dropPower(f.x + Double(k * 2 - 1) * 40, f.y) }
        } else if Double.random(in: 0..<1) < 0.07 + min(0.05, Double(level) * 0.005) {
            dropPower(f.x, f.y)
        }
    }

    private func dropPower(_ x: Double, _ y: Double) {
        guard let p = spec.powerUps.randomElement() else { return }
        let d = Drop(.power(p), w: 30, h: 30, vy: 95, wiggle: 22)
        d.baseX = x; d.x = x; d.y = y
        drops.append(d)
    }

    private func collect(_ p: GamePowerUp, _ x: Double, _ y: Double) {
        active[p.kind] = Double(p.seconds)
        showMessage(p.message, 2.4)
        burst(x, y, 24, Color(hex: p.color))
        GameAudio.shared.play("towel")
        if p.kind == "improbable" { flash = 0.6; shake = 10 }
    }

    private func burst(_ x: Double, _ y: Double, _ n: Int, _ color: Color?) {
        for _ in 0..<n {
            let a = Double.random(in: 0..<(2 * .pi))
            let v = 60 + Double.random(in: 0..<(n > 40 ? 420 : 220))
            let life = 0.35 + Double.random(in: 0..<(n > 40 ? 1.1 : 0.5))
            sparks.append(Spark(x: x, y: y, vx: cos(a) * v, vy: sin(a) * v, life: life, max: life,
                                color: color ?? Self.sparkColors.randomElement()!, size: 1.5 + .random(in: 0..<2.5)))
        }
        if sparks.count > 600 { sparks.removeFirst(sparks.count - 600) }
    }

    private func addScore(_ points: Int, _ x: Double, _ y: Double) {
        if !answered && score < 42 && score + points >= 42 {
            // Das Universum rundet auf die Antwort.
            score = 42
            answered = true
            showMessage(spec.answerMessage, 4)
        } else {
            score += points
        }
        if score > best { best = score }
        floaters.append(Floater(text: "+\(points)", x: x, y: y, life: 0.7, big: points >= 10,
                                color: points >= 10 ? Color(hex: "#FFE066") : Self.textColor))
    }

    private func hit(force: Bool = false) {
        if invulnerable > 0 && !force { return }
        if has("shield") && !force { return }
        lives -= 1
        drops.removeAll()
        shake = 16
        burst(px, playerY, 30, Color(hex: "#FF6B6B"))
        combo = 0
        active = [:]
        if lives <= 0 {
            gameOver()
            return
        }
        invulnerable = 1.8
        showMessage(spec.hitMessage, 2.2)
        GameAudio.shared.play("lost")
    }

    private func showMessage(_ text: String, _ seconds: Double) {
        message = text
        messageLeft = seconds
    }

    private func showBanner(_ title: String, _ sub: String, _ seconds: Double) {
        banner = title; bannerSub = sub; bannerLeft = seconds
    }

    private func overlap(_ ax: Double, _ ay: Double, _ aw: Double, _ ah: Double,
                         _ bx: Double, _ by: Double, _ bw: Double, _ bh: Double) -> Bool {
        abs(ax - bx) < (aw + bw) / 2 - 3 && abs(ay - by) < (ah + bh) / 2 - 3
    }
}

// ---------------------------------------------------------------- Ansicht

struct GameView: View {
    @ObservedObject var model: GameModel

    static let text = Color(hex: "#F2F5FF")
    static let dim = Color(hex: "#8E9BC4")
    static let accent = Color(hex: "#8FB4FF")
    static let dark = Color(hex: "#141A2C")

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let w = model.width, h = model.height
                let scale = max(0.1, min((geo.size.width - 40) / w, (geo.size.height - 26) / h))
                field
                    .frame(width: w, height: h)
                    .background(Color(hex: "#070A14"))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Self.accent.opacity(0.24), lineWidth: 1))
                    .scaleEffect(scale)
                    .frame(width: w * scale, height: h * scale)
                    .position(x: geo.size.width / 2, y: 16 + (geo.size.height - 26) / 2)
            }
            ZStack {
                Text(model.spec.hint).font(Fonts.grotesk(12)).foregroundColor(Self.dim)
                HStack(spacing: 8) {
                    Spacer()
                    GamePill(text: model.soundOn ? "Ton an (M)" : "Ton aus (M)", filled: false) { model.toggleSound() }
                    GamePill(text: model.spec.closeLabel, filled: false) { model.close() }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 24, bottom: 16, trailing: 24))
        }
        .background(Color(hex: "#04060D"))
        .overlay {
            // Übergang (Kai, 05.12.2026): der Bildschirm zerfällt in Pixel, wird zur Mitte gesogen und
            // schießt als Sternenstreifen ins Spiel.
            if let image = model.warpImage {
                WarpIn(image: image) { model.warpImage = nil }
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var field: some View {
        // Der Takt kommt aus dem Modell (run); hier wird nur bei jedem neuen Bild gezeichnet.
        let _ = model.frame
        return Canvas { gc, _ in Self.draw(&gc, model) }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case let .active(point) = phase { model.pointerMoved(to: point.x) }
        }
        .onTapGesture { model.fieldPressed() }
    }

    /// Text mittig an einer Stelle; mit `width` umbrochen und Zeile für Zeile zentriert.
    private static func label(_ gc: inout GraphicsContext, _ s: String, _ at: CGPoint, _ size: Double, _ color: Color = GameModel.textColor,
                              _ weight: Font.Weight = .regular, italic: Bool = false, width: Double? = nil, alpha: Double = 1, spacing: Double = 0) {
        var font = Fonts.grotesk(CGFloat(size), weight)
        if italic { font = font.italic() }
        func make(_ line: String) -> Text {
            let t = Text(line).font(font).foregroundColor(color.opacity(alpha))
            return spacing != 0 ? t.tracking(spacing) : t
        }
        guard let width else {
            gc.draw(make(s), at: at, anchor: .center)
            return
        }
        var lines: [String] = []
        for para in s.components(separatedBy: "\n") {
            var current = ""
            for word in para.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let candidate = current.isEmpty ? word : current + " " + word
                if !current.isEmpty && gc.resolve(make(candidate)).measure(in: CGSize(width: 10_000, height: 1000)).width > width {
                    lines.append(current)
                    current = word
                } else {
                    current = candidate
                }
            }
            lines.append(current)
        }
        let lh = size * 1.35
        var y = at.y - lh * Double(lines.count - 1) / 2
        for line in lines {
            if !line.isEmpty { gc.draw(make(line), at: CGPoint(x: at.x, y: y), anchor: .center) }
            y += lh
        }
    }

    static func draw(_ gc: inout GraphicsContext, _ m: GameModel) {
        let w = m.width, h = m.height
        let crazy = m.has("improbable")
        // Unwahrscheinlichkeitsfeld: der Himmel schimmert in wechselnden Farben.
        if crazy {
            let hue = (m.time * 90).truncatingRemainder(dividingBy: 360) / 360
            gc.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(Color(hue: hue, saturation: 0.55, brightness: 0.22)))
        }
        var g = gc
        if m.shake > 0 {
            g.translateBy(x: Double.random(in: -1...1) * m.shake, y: Double.random(in: -1...1) * m.shake)
        }
        let star = Color(hex: "#DDE6FF")
        for s in m.stars {
            let r = s.near ? 1.2 : 0.7
            if m.warp > 0.05 {
                var line = Path()
                line.move(to: CGPoint(x: s.x, y: s.y))
                line.addLine(to: CGPoint(x: s.x, y: s.y - s.speed * m.warp * 1.6))
                g.stroke(line, with: .color(star.opacity(s.near ? 0.85 : 0.45)), lineWidth: r * 1.4)
            } else {
                g.fill(Path(ellipseIn: CGRect(x: s.x - r, y: s.y - r, width: r * 2, height: r * 2)), with: .color(star.opacity(s.near ? 0.8 : 0.4)))
            }
        }
        for f in m.foes where f.alive {
            if f.boss {
                GameFigures.boss(&g, f, m.time)
                continue
            }
            let o = CGPoint(x: f.x - f.w / 2, y: f.y - f.h / 2)
            if crazy, !m.spec.improbableThings.isEmpty {
                let thing = m.spec.improbableThings[(f.col + f.row) % m.spec.improbableThings.count]
                GameFigures.improbable(&g, thing, CGPoint(x: f.x, y: f.y), m.time + Double(f.col))
            } else {
                // Im Sturzflug drehen sie sich leicht in die Flugrichtung.
                let tilt = f.state == 1 || f.state == 3 ? sin(f.t * 3.4) * 18 : 0
                var e = g
                e.translateBy(x: f.x, y: f.y)
                e.rotate(by: .degrees(tilt))
                e.translateBy(x: -f.x, y: -f.y)
                GameFigures.enemy(&e, f.kind, at: o)
            }
            if f.flash > 0 {
                g.fill(Path(ellipseIn: CGRect(x: o.x + 3, y: o.y + 5, width: 30, height: 23)), with: .color(.white.opacity(0.7)))
            }
        }
        for d in m.drops + m.towels {
            let o = CGPoint(x: d.x - d.w / 2, y: d.y - d.h / 2)
            switch d.look {
            case let .form(label):
                var e = g
                e.translateBy(x: d.x, y: d.y)
                e.rotate(by: .degrees(sin(d.spin) * 14))
                e.translateBy(x: -d.x, y: -d.y)
                GameFigures.form(&e, label, CGRect(origin: o, size: CGSize(width: d.w, height: d.h)))
            case let .word(word):
                label(&g, word, CGPoint(x: d.x, y: d.y), 13, Color(hex: "#D9B8F5"), italic: true)
            case .towel:
                GameFigures.towel(&g, CGRect(origin: o, size: CGSize(width: d.w, height: d.h)))
            case let .power(p):
                GameFigures.power(&g, p, CGPoint(x: d.x, y: d.y), m.time)
            }
        }
        if let hop = m.hopper { GameFigures.hopper(&g, hop, m.time) }
        let shotColor = m.has("rapid") ? Color(hex: "#FFC34D") : m.has("spread") ? Color(hex: "#FF5FA2") : accent
        for s in m.shots { GameFigures.laser(&g, x: s.x, y: s.y, vx: s.vx, color: shotColor) }
        for s in m.sparks {
            let a = min(1, max(0, s.life / s.max))
            g.fill(Path(ellipseIn: CGRect(x: s.x - s.size, y: s.y - s.size, width: s.size * 2, height: s.size * 2)), with: .color(s.color.opacity(a)))
        }
        if m.mode == .playing {
            let blink = m.invulnerable > 0 && Int(m.time * 10) % 2 == 0
            var ship = g
            ship.opacity = blink ? 0.35 : 1
            if m.has("cannons") {
                // Zwei kleine Kanonen links und rechts am Schiff.
                for dx in [-24.0, 24] {
                    let cx = m.px + dx, cy = m.playerY
                    ship.fill(Path(roundedRect: CGRect(x: cx - 5, y: cy - 14, width: 10, height: 22), cornerRadius: 3), with: .color(Color(hex: "#5BD1FF")))
                    ship.fill(Path(roundedRect: CGRect(x: cx - 2, y: cy - 20, width: 4, height: 8), cornerRadius: 1.5), with: .color(text))
                }
            }
            GameFigures.ship(&ship, at: CGPoint(x: m.px - GameModel.shipW / 2, y: m.playerY - GameModel.shipH / 2), time: m.time)
            if m.has("shield") {
                let pulse = 0.5 + 0.3 * sin(m.time * 8)
                let r = CGRect(x: m.px - 42, y: m.playerY - 42, width: 84, height: 84)
                g.fill(Path(ellipseIn: r), with: .color(Color(hex: "#4DE0C3").opacity(pulse * 0.35)))
                g.stroke(Path(ellipseIn: r), with: .color(Color(hex: "#4DE0C3").opacity(pulse)), lineWidth: 2)
            }
        }
        for f in m.floaters {
            label(&g, f.text, CGPoint(x: f.x, y: f.y), f.big ? 17 : 13, f.color, .semibold, alpha: min(1, max(0, f.life / 0.7)))
        }
        if m.flash > 0 {
            gc.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(.white.opacity(min(1, max(0, m.flash * 0.7)))))
        }

        // Anzeige oben
        label(&gc, "\(m.spec.scoreLabel)  \(m.score)", CGPoint(x: 80, y: 24), 13, text, .semibold)
        label(&gc, m.mode == .playing ? "LEVEL \(m.level)" : "\(m.spec.bestLabel)  \(m.best)", CGPoint(x: w / 2, y: 24), 13, dim, .semibold)
        for i in 0..<max(0, m.lives) {
            GameFigures.towel(&gc, CGRect(x: w - 40 - Double(i) * 22, y: 18, width: 18, height: 12))
        }
        // Laufende Extras als kleine Balken unter der Anzeige
        var ex = 20.0
        for p in m.spec.powerUps {
            let left = m.active[p.kind] ?? 0
            if left <= 0 { continue }
            let c = Color(hex: p.color)
            gc.fill(Path(roundedRect: CGRect(x: ex, y: 40, width: 90, height: 6), cornerRadius: 3), with: .color(c.opacity(0.25)))
            gc.fill(Path(roundedRect: CGRect(x: ex, y: 40, width: min(90, max(0, 90 * left / Double(p.seconds))), height: 6), cornerRadius: 3), with: .color(c))
            ex += 100
        }
        if m.combo >= 3 && m.mode == .playing {
            label(&gc, "x\(min(5, m.combo - 1))", CGPoint(x: w - 40, y: 50), 18, Color(hex: "#FFE066"), .bold)
        }
        if m.messageLeft > 0 {
            label(&gc, m.message, CGPoint(x: w / 2, y: 70), 15, text, width: w - 60, alpha: min(1, max(0, m.messageLeft / 0.4)))
        }
        if m.bannerLeft > 0 && m.mode == .playing {
            let a = min(1, m.bannerLeft / 0.5)
            let zoom = 1 + max(0, m.bannerLeft - 2.2) * 0.6
            var b = gc
            b.translateBy(x: w / 2, y: h * 0.45)
            b.scaleBy(x: zoom, y: zoom)
            b.translateBy(x: -w / 2, y: -h * 0.45)
            label(&b, m.banner, CGPoint(x: w / 2, y: h * 0.42), 44, Color(hex: "#FFE066"), .bold, alpha: a, spacing: 4)
            label(&gc, m.bannerSub, CGPoint(x: w / 2, y: h * 0.42 + 46), 17, text, .semibold, width: w - 80, alpha: a)
        }

        // Tafel vor dem Start und nach dem Ende, mit Bestenliste
        if m.mode != .playing {
            let top = 70.0, boardH = 470.0
            let board = CGRect(x: w / 2 - 300, y: top, width: 600, height: boardH)
            gc.fill(Path(roundedRect: board, cornerRadius: 16), with: .color(Color(hex: "#070A14").opacity(0.9)))
            gc.stroke(Path(roundedRect: board, cornerRadius: 16), with: .color(accent.opacity(0.3)), lineWidth: 1.5)
            label(&gc, m.heading, CGPoint(x: w / 2, y: top + 44), 38, text, .bold, spacing: 3)
            label(&gc, m.body, CGPoint(x: w / 2, y: top + 112), 15, Color(hex: "#C9D3F2"), width: 520)
            var y = top + 178
            if m.mode == .ready {
                let n = Double(m.spec.enemies.count)
                for (i, e) in m.spec.enemies.enumerated() {
                    let cx = w / 2 + (Double(i) - (n - 1) / 2) * 170
                    var f = gc
                    f.translateBy(x: cx, y: y + 15)
                    f.rotate(by: .degrees(sin(m.time * 3 + Double(i)) * 10))
                    f.translateBy(x: -cx, y: -(y + 15))
                    GameFigures.enemy(&f, e, at: CGPoint(x: cx - 18, y: y))
                    label(&gc, "\(e.name)  ·  \(e.points)", CGPoint(x: cx, y: y + 48), 12, dim)
                }
                y += 76
            }
            label(&gc, m.spec.highscoreTitle, CGPoint(x: w / 2, y: y + 10), 13, accent, .bold, spacing: 3)
            y += 34
            if m.scores.isEmpty {
                label(&gc, "Noch leer. Das ändert sich gleich.", CGPoint(x: w / 2, y: y + 6), 13, dim)
                y += 30
            }
            for (i, s) in m.scores.prefix(m.mode == .ready ? 5 : 8).enumerated() {
                let mine = m.mode == .over && i == m.lastRank
                let c = mine ? Color(hex: "#FFE066") : i == 0 ? text : Color(hex: "#C9D3F2")
                label(&gc, "\(i + 1).", CGPoint(x: w / 2 - 150, y: y), 14, c, .semibold)
                label(&gc, "\(s.points)", CGPoint(x: w / 2 - 30, y: y), 14, c, .semibold)
                label(&gc, "Level \(s.level)", CGPoint(x: w / 2 + 110, y: y), 13, mine ? c : dim)
                y += 22
            }
            let pulse = 0.55 + 0.45 * sin(m.time * 4)
            let prompt = m.mode == .ready ? m.spec.startMessage : "Klick oder Enter für eine neue Runde"
            label(&gc, prompt, CGPoint(x: w / 2, y: top + boardH - 28), 16, accent, .semibold, alpha: pulse)
        }
    }
}

/// Pixel-Strudel ins Spiel: das Bild des Hauptfensters zerfällt in Kacheln, die sich zur Mitte drehen
/// und eingesogen werden; dann ein Blitz, und jede dritte Kachel schießt als Sternenstreifen nach außen.
private struct WarpIn: View {
    let image: CGImage
    let onDone: () -> Void
    @State private var start = Date()
    private let cells: [(Image, Int, Int)]
    private let cols = 30
    private let rows: Int
    private let seeds: [[Double]]

    init(image: CGImage, onDone: @escaping () -> Void) {
        self.image = image
        self.onDone = onDone
        let cw = Double(image.width) / 30
        let r = max(1, Int(Double(image.height) / cw))
        rows = r
        let ch = Double(image.height) / Double(r)
        var list: [(Image, Int, Int)] = []
        for row in 0..<r {
            for col in 0..<30 {
                let rect = CGRect(x: Double(col) * cw, y: Double(row) * ch, width: max(1, cw), height: max(1, ch)).integral
                if let part = image.cropping(to: rect) {
                    list.append((Image(decorative: part, scale: 1), col, row))
                }
            }
        }
        cells = list
        seeds = (0..<(30 * r)).map { _ in (0..<4).map { _ in Double.random(in: 0..<1) } }
    }

    var body: some View {
        TimelineView(.animation) { ctx in
            Canvas { gc, size in
                let t = min(1, ctx.date.timeIntervalSince(start) / 1.9)
                let cw = size.width / Double(cols), ch = size.height / Double(rows)
                let c = CGPoint(x: size.width / 2, y: size.height * 0.45)
                let maxR = (size.width * size.width + size.height * size.height).squareRoot() / 2
                let veil = t < 0.55 ? 1 : min(1, max(0, 1 - (t - 0.55) / 0.3))
                gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: "#04060D").opacity(veil)))
                let suck = min(1, t / 0.55)
                for (img, col, row) in cells {
                    let s = seeds[row * cols + col]
                    let x0 = Double(col) * cw + cw / 2, y0 = Double(row) * ch + ch / 2
                    let dx0 = x0 - c.x, dy0 = y0 - c.y
                    let r0 = (dx0 * dx0 + dy0 * dy0).squareRoot()
                    let a0 = atan2(dy0, dx0)
                    if t < 0.55 {
                        // Strudel: außen fangen die Pixel später an, innen früher; dann drehen sie sich zur Mitte.
                        let st = (r0 / maxR) * 0.25 + s[0] * 0.12
                        let u = min(1, max(0, (suck - st) / (1 - st)))
                        let e = u * u * u
                        let r = r0 * (1 - e)
                        let a = a0 + e * (3.2 + s[1] * 1.5)
                        let px = c.x + cos(a) * r, py = c.y + sin(a) * r
                        let scale = 1 - e * 0.85
                        var g = gc
                        g.opacity = 1 - e * 0.4
                        g.translateBy(x: px, y: py)
                        g.rotate(by: .radians(a - a0))
                        g.draw(img, in: CGRect(x: -cw * scale / 2, y: -ch * scale / 2, width: cw * scale + 0.5, height: ch * scale + 0.5))
                        if e > 0.4 {
                            let rr = 2.5 + 3 * e
                            gc.fill(Path(ellipseIn: CGRect(x: px - rr, y: py - rr, width: rr * 2, height: rr * 2)),
                                    with: .color(Color(hex: "#FFB347").opacity((e - 0.4) * 0.5)))
                        }
                    } else if (row * cols + col) % 3 == 0 {
                        // Ausbruch: jeder dritte Pixel schießt als Sternenstreifen nach außen.
                        let u = min(1, max(0, (t - 0.55) / 0.45))
                        let e = 1 - (1 - u) * (1 - u)
                        let a = Double(a0) + Double(s[2]) * 0.6
                        let r = Double(maxR) * 1.2 * Double(e) * (0.5 + Double(s[3]) * 0.7)
                        let tail = 18 + 90 * (1 - Double(u))
                        let r0 = max(0, r - tail)
                        let cx = Double(c.x), cy = Double(c.y)
                        var line = Path()
                        line.move(to: CGPoint(x: cx + Foundation.cos(a) * r0, y: cy + Foundation.sin(a) * r0))
                        line.addLine(to: CGPoint(x: cx + Foundation.cos(a) * r, y: cy + Foundation.sin(a) * r))
                        let col2 = s[1] < 0.2 ? Color(hex: "#FFB347") : s[1] < 0.35 ? Color(hex: "#8FB4FF") : Color(hex: "#F2F5FF")
                        gc.stroke(line, with: .color(col2.opacity((1 - u) * 0.9)), style: StrokeStyle(lineWidth: 1.5 + 2 * s[0], lineCap: .round))
                    }
                }
                // Kern: wächst während des Sogs, blitzt beim Umschlag auf, dann Schockwelle.
                if t < 0.6 {
                    let g2 = min(1, t / 0.55)
                    let rr = 30 + 90 * g2
                    gc.fill(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                            with: .radialGradient(Gradient(colors: [.black, .black.opacity(0.8), .clear]), center: c, startRadius: 0, endRadius: rr))
                    let ring = 34 + 92 * g2
                    gc.stroke(Path(ellipseIn: CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2)),
                              with: .color(Color(hex: "#FF7A1A").opacity(0.6 * g2)), lineWidth: 2 + 3 * g2)
                }
                let f = 1 - abs(t - 0.56) / 0.08
                if f > 0 { gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(min(1, f) * 0.85))) }
                if t > 0.55 {
                    let u = min(1, (t - 0.55) / 0.4)
                    let r1 = maxR * u, r2 = maxR * u * 0.8
                    gc.stroke(Path(ellipseIn: CGRect(x: c.x - r1, y: c.y - r1, width: r1 * 2, height: r1 * 2)),
                              with: .color(Color(hex: "#8FB4FF").opacity((1 - u) * 0.7)), lineWidth: 6 * (1 - u) + 1)
                    gc.stroke(Path(ellipseIn: CGRect(x: c.x - r2, y: c.y - r2, width: r2 * 2, height: r2 * 2)),
                              with: .color(Color(hex: "#FFB347").opacity((1 - u) * 0.5)), lineWidth: 3 * (1 - u) + 1)
                }
                if t >= 1 { DispatchQueue.main.async { onDone() } }
            }
        }
        .onAppear { start = Date() }
    }
}

/// Runder Knopf im Spiel.
private struct GamePill: View {
    let text: String
    let filled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let accent = Color(hex: "#8FB4FF")
        Button(action: action) {
            Text(text).font(Fonts.ui(12, .semibold)).foregroundColor(Color(hex: "#F2F5FF"))
                .padding(.horizontal, 16).frame(height: 32)
                .background(Capsule().fill(accent.opacity(hover ? 0.43 : filled ? 0.27 : 0)))
                .overlay(Capsule().stroke(accent.opacity(hover ? 1 : 0.47), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
    }
}

/// Die Figuren des Spiels, gezeichnet wie auf Android.
enum GameFigures {
    private static let text = Color(hex: "#F2F5FF")
    private static let dark = Color(hex: "#141A2C")
    private static let accent = Color(hex: "#8FB4FF")

    private static func rect(_ gc: inout GraphicsContext, _ o: CGPoint, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                             _ color: Color, radius: Double = 0) {
        let r = CGRect(x: o.x + x, y: o.y + y, width: w, height: h)
        gc.fill(radius > 0 ? Path(roundedRect: r, cornerRadius: radius) : Path(r), with: .color(color))
    }

    private static func oval(_ gc: inout GraphicsContext, _ o: CGPoint, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: Color) {
        gc.fill(Path(ellipseIn: CGRect(x: o.x + x, y: o.y + y, width: w, height: h)), with: .color(color))
    }

    private static func circle(_ gc: inout GraphicsContext, _ c: CGPoint, _ r: Double, _ shading: GraphicsContext.Shading) {
        gc.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: shading)
    }

    /// Das Postschiff: ein Briefumschlag mit flackernden Düsen.
    /// Ein Laserstrahl: heller weißer Kern, farbiger Schein, in Flugrichtung ausgerichtet (wie Android).
    static func laser(_ gc: inout GraphicsContext, x: Double, y: Double, vx: Double, color c: Color) {
        let len: Double = (vx * vx + 560.0 * 560.0).squareRoot()
        let dx: Double = vx / len * 13.0, dy: Double = -560.0 / len * 13.0
        func line(_ f0: Double, _ f1: Double, _ col: Color, _ w: Double) {
            var p = Path()
            p.move(to: CGPoint(x: x - dx * f0, y: y - dy * f0))
            p.addLine(to: CGPoint(x: x + dx * f1, y: y + dy * f1))
            gc.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
        line(1, 1, c.opacity(0.18), 11)
        line(1, 1, c.opacity(0.45), 6)
        line(1, 1, c, 3.5)
        line(0.8, 0.9, .white, 1.6)
    }

    /// Das eigene Schiff (wie Android, 06.12.2026): schlanker Pfeil mit gepfeilten Flügeln,
    /// leuchtender Kanzel und zwei Plasmadüsen.
    static func ship(_ gc: inout GraphicsContext, at o: CGPoint, time: Double = 0) {
        let ox = Double(o.x), oy = Double(o.y)
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x, y: oy + y) }
        shipFlames(&gc, ox, oy, time)
        var wings = Path()
        wings.move(to: pt(24, 6)); wings.addLine(to: pt(47, 27)); wings.addLine(to: pt(44, 30))
        wings.addLine(to: pt(30, 25)); wings.addLine(to: pt(18, 25))
        wings.addLine(to: pt(4, 30)); wings.addLine(to: pt(1, 27)); wings.closeSubpath()
        gc.fill(wings, with: .linearGradient(Gradient(colors: [Color(hex: "#8E9BB8"), Color(hex: "#3B4560")]),
                                             startPoint: pt(24, 6), endPoint: pt(24, 30)))
        let orange = Color(hex: "#FF9A3C")
        for (a, b) in [(pt(8, 25.5), pt(18, 20)), (pt(40, 25.5), pt(30, 20))] {
            var l = Path(); l.move(to: a); l.addLine(to: b)
            gc.stroke(l, with: .color(orange), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        var hull = Path()
        hull.move(to: pt(24, -6))
        hull.addCurve(to: pt(31, 28), control1: pt(28.5, 4), control2: pt(31, 16))
        hull.addLine(to: pt(17, 28))
        hull.addCurve(to: pt(24, -6), control1: pt(17, 16), control2: pt(19.5, 4))
        hull.closeSubpath()
        gc.fill(hull, with: .linearGradient(Gradient(colors: [Color(hex: "#9FAAC4"), Color(hex: "#F2F5FF"), Color(hex: "#7D88A6")]),
                                            startPoint: pt(17, 10), endPoint: pt(31, 10)))
        for ex in [17.0, 31.0] {
            gc.fill(Path(roundedRect: CGRect(x: ox + ex - 3.5, y: oy + 24, width: 7, height: 5), cornerRadius: 1.5), with: .color(Color(hex: "#2A3146")))
        }
        gc.fill(Path(ellipseIn: CGRect(x: ox + 19.5, y: oy + 3, width: 9, height: 14)), with: .color(Color(hex: "#5BE3FF").opacity(0.35)))
        gc.fill(Path(ellipseIn: CGRect(x: ox + 21, y: oy + 5, width: 6, height: 10)),
                with: .linearGradient(Gradient(colors: [Color(hex: "#9BF0FF"), Color(hex: "#16324F")]), startPoint: pt(24, 5), endPoint: pt(24, 15)))
        gc.fill(Path(ellipseIn: CGRect(x: ox + 22.2, y: oy + 6.5, width: 1.8, height: 3.5)), with: .color(.white.opacity(0.8)))
        let on = Int(time * 3) % 2 == 0
        gc.fill(Path(ellipseIn: CGRect(x: ox + 0.8, y: oy + 25.8, width: 3.4, height: 3.4)), with: .color(Color(hex: "#FF4D4D").opacity(on ? 1 : 0.3)))
        gc.fill(Path(ellipseIn: CGRect(x: ox + 43.8, y: oy + 25.8, width: 3.4, height: 3.4)), with: .color(Color(hex: "#4DFF9A").opacity(on ? 0.3 : 1)))
    }

    /// Plasmaflammen der zwei Düsen, flackernd, mit weichem Schein.
    private static func shipFlames(_ gc: inout GraphicsContext, _ ox: Double, _ oy: Double, _ time: Double) {
        let flick: Double = 10.0 + 6.0 * abs(Foundation.sin(time * 29.0))
        for ex in [17.0, 31.0] {
            gc.fill(Path(ellipseIn: CGRect(x: ox + ex - 5.5, y: oy + 27, width: 11, height: flick + 8)), with: .color(Color(hex: "#4FA8FF").opacity(0.28)))
            var f = Path()
            f.move(to: CGPoint(x: ox + ex - 3.2, y: oy + 28))
            f.addLine(to: CGPoint(x: ox + ex, y: oy + 28 + flick))
            f.addLine(to: CGPoint(x: ox + ex + 3.2, y: oy + 28))
            f.closeSubpath()
            gc.fill(f, with: .linearGradient(Gradient(colors: [.white, Color(hex: "#7CC8FF"), Color(hex: "#4FA8FF").opacity(0)]),
                                             startPoint: CGPoint(x: ox + ex, y: oy + 28), endPoint: CGPoint(x: ox + ex, y: oy + 28 + flick)))
        }
    }

    /// Ein Bürokrat: runder Körper mit Augen, je nach Sorte mit Krawatte, Hut oder Dichtermütze.
    static func enemy(_ gc: inout GraphicsContext, _ enemy: GameEnemy, at o: CGPoint) {
        let body = Color(hex: enemy.color)
        for x in [9.0, 16.5, 24.0] { rect(&gc, o, x, 25, 3, 5, body, radius: 1) }
        oval(&gc, o, 3, 5, 30, 23, body)
        let glasses = enemy.kind == "clerk"
        for x in [9.0, 19.0] {
            oval(&gc, o, x, 10, 8, 8, .white)
            if glasses {
                gc.stroke(Path(ellipseIn: CGRect(x: o.x + x, y: o.y + 10, width: 8, height: 8)), with: .color(dark), lineWidth: 1.5)
            }
            oval(&gc, o, x + 3, 13.5, 3, 3, dark)
        }
        switch enemy.kind {
        case "clerk":
            rect(&gc, o, 17, 13, 2, 1.5, dark)
            var tie = Path()
            tie.move(to: CGPoint(x: o.x + 18, y: o.y + 20))
            tie.addLine(to: CGPoint(x: o.x + 15.5, y: o.y + 26))
            tie.addLine(to: CGPoint(x: o.x + 18, y: o.y + 29))
            tie.addLine(to: CGPoint(x: o.x + 20.5, y: o.y + 26))
            tie.closeSubpath()
            gc.fill(tie, with: .color(Color(hex: "#D9534F")))
        case "chief":
            rect(&gc, o, 11, -3, 14, 8, dark, radius: 1)
            rect(&gc, o, 7, 4, 22, 3, dark, radius: 1)
            rect(&gc, o, 8, 8.5, 20, 2, dark)
            rect(&gc, o, 14, 22, 8, 1.5, dark)
        default:
            let cap = Color(hex: "#3A2A55")
            oval(&gc, o, 5, 1, 22, 8, cap)
            rect(&gc, o, 17, -2, 2, 4, cap)
            oval(&gc, o, 14.5, 20, 7, 6, dark)
        }
    }

    /// Der Endgegner: ein riesiger Abteilungsleiter mit Lebensbalken.
    static func boss(_ gc: inout GraphicsContext, _ f: GameModel.Foe, _ time: Double) {
        let cx = f.x, cy = f.y
        let angry = f.hp < f.maxHp / 2
        let glow = (angry ? Color(hex: "#FF3B4E") : Color(hex: "#E0A64B")).opacity(0.35)
        circle(&gc, CGPoint(x: cx, y: cy), 110, .radialGradient(Gradient(colors: [glow, .clear]), center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: 110))
        var g = gc
        g.translateBy(x: cx, y: cy)
        g.rotate(by: .degrees(sin(time * 2.2) * (angry ? 9 : 4)))
        g.scaleBy(x: 3.4, y: 3.4)
        g.translateBy(x: -cx, y: -cy)
        enemy(&g, f.kind, at: CGPoint(x: cx - 18, y: cy - 15))
        if f.flash > 0 { circle(&gc, CGPoint(x: cx, y: cy), 52, .color(.white.opacity(0.45))) }
        let barW = 160.0
        let frac = min(1, max(0, Double(f.hp) / Double(f.maxHp)))
        gc.fill(Path(roundedRect: CGRect(x: cx - barW / 2, y: cy - 78, width: barW, height: 7), cornerRadius: 3.5), with: .color(.white.opacity(0.33)))
        gc.fill(Path(roundedRect: CGRect(x: cx - barW / 2, y: cy - 78, width: barW * frac, height: 7), cornerRadius: 3.5),
                with: .color(angry ? Color(hex: "#FF3B4E") : Color(hex: "#FFC34D")))
    }

    /// Ein Extra: leuchtende Kapsel mit Anfangsbuchstaben.
    static func power(_ gc: inout GraphicsContext, _ p: GamePowerUp, _ c: CGPoint, _ time: Double) {
        let color = Color(hex: p.color)
        let pulse = 1 + 0.12 * sin(time * 9)
        circle(&gc, c, 30 * pulse, .radialGradient(Gradient(colors: [color.opacity(0.55), .clear]), center: c, startRadius: 0, endRadius: 30 * pulse))
        circle(&gc, c, 14 * pulse, .color(color))
        let r = 14 * pulse
        gc.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.8)), lineWidth: 2)
        gc.draw(Text(String(p.name.prefix(1))).font(Fonts.grotesk(14, .bold)).foregroundColor(dark), at: c, anchor: .center)
    }

    /// Rüsselrudi: ein dickes, rosa Alien mit Bauch, drei Augen auf Stielen, kurzen Beinen und einem
    /// langen Rüssel, der beim Hüpfen schlenkert. Beim Aufkommen wird es kurz platt.
    static func hopper(_ gc: inout GraphicsContext, _ h: GameModel.Hopper, _ time: Double) {
        let cx = h.x, cy = h.y
        let sq = h.squash
        let body = Color(hex: "#FF8FC0"), deep = Color(hex: "#7A2E55")
        let dir: Double = h.vx > 0 ? 1 : -1
        var g = gc
        g.translateBy(x: cx, y: cy + 24)
        g.scaleBy(x: 1 + 0.25 * sq, y: 1 - 0.25 * sq)
        g.translateBy(x: -cx, y: -(cy + 24))
        for lx in [-14.0, 14] { g.fill(Path(roundedRect: CGRect(x: cx + lx - 6, y: cy + 14, width: 12, height: 14), cornerRadius: 5), with: .color(deep)) }
        g.fill(Path(ellipseIn: CGRect(x: cx - 30, y: cy - 22, width: 60, height: 46)), with: .color(body))
        g.fill(Path(ellipseIn: CGRect(x: cx - 16, y: cy - 4, width: 32, height: 24)), with: .color(Color(hex: "#FFC2DC")))
        for (i, ex) in [-14.0, 0, 14].enumerated() {
            let wob = sin(time * 9 + Double(i)) * 3
            let top = CGPoint(x: cx + ex + wob, y: cy - 38 - (i == 1 ? 6 : 0))
            var stalk = Path()
            stalk.move(to: CGPoint(x: cx + ex, y: cy - 18))
            stalk.addLine(to: top)
            g.stroke(stalk, with: .color(body), lineWidth: 3)
            circle(&g, top, 6, .color(.white))
            circle(&g, CGPoint(x: top.x + 1.5 * dir, y: top.y + 0.5), 2.6, .color(dark))
        }
        let swing = sin(time * 6) * 10
        var trunk = Path()
        trunk.move(to: CGPoint(x: cx + 22 * dir, y: cy - 4))
        trunk.addCurve(to: CGPoint(x: cx + 34 * dir, y: cy + 28 + swing),
                       control1: CGPoint(x: cx + 40 * dir, y: cy + 2), control2: CGPoint(x: cx + 44 * dir, y: cy + 20 + swing))
        g.stroke(trunk, with: .color(body), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        circle(&g, CGPoint(x: cx + 34 * dir, y: cy + 28 + swing), 3.5, .color(deep))
        circle(&g, CGPoint(x: cx - 18 * dir, y: cy + 2), 4, .color(Color(hex: "#FF5FA2").opacity(0.6)))
        if h.flash > 0 { gc.fill(Path(ellipseIn: CGRect(x: cx - 30, y: cy - 22, width: 60, height: 46)), with: .color(.white.opacity(0.6))) }
    }

    /// Was im Unwahrscheinlichkeitsfeld aus einem Gegner wird.
    static func improbable(_ gc: inout GraphicsContext, _ thing: String, _ c: CGPoint, _ time: Double) {
        let hue = (time * 120).truncatingRemainder(dividingBy: 360) / 360
        let col = Color(hue: hue, saturation: 0.6, brightness: 1)
        switch thing {
        case "Petunie":
            rect(&gc, c, -7, 4, 14, 10, Color(hex: "#B5651D"), radius: 2)
            for k in 0..<5 {
                let a = Double(k) * 2 * .pi / 5 + time * 2
                circle(&gc, CGPoint(x: c.x + cos(a) * 7, y: c.y - 6 + sin(a) * 7), 5, .color(col))
            }
            circle(&gc, CGPoint(x: c.x, y: c.y - 6), 3, .color(Color(hex: "#FFE066")))
        case "Pottwal":
            let whale = Color(hex: "#6C8EBF")
            gc.fill(Path(ellipseIn: CGRect(x: c.x - 18, y: c.y - 9, width: 36, height: 18)), with: .color(whale))
            var tail = Path()
            tail.move(to: CGPoint(x: c.x + 16, y: c.y)); tail.addLine(to: CGPoint(x: c.x + 24, y: c.y - 8))
            tail.addLine(to: CGPoint(x: c.x + 24, y: c.y + 8)); tail.closeSubpath()
            gc.fill(tail, with: .color(whale))
            circle(&gc, CGPoint(x: c.x - 10, y: c.y - 2), 2, .color(.white))
        case "Teetasse":
            rect(&gc, c, -10, -6, 18, 14, .white, radius: 4)
            gc.stroke(Path(ellipseIn: CGRect(x: c.x + 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white), lineWidth: 2.5)
            rect(&gc, c, -8, -5, 14, 3, Color(hex: "#B5651D"), radius: 1)
        case "Sofa":
            rect(&gc, c, -16, -4, 32, 12, col, radius: 3)
            rect(&gc, c, -16, -10, 6, 18, col, radius: 3)
            rect(&gc, c, 10, -10, 6, 18, col, radius: 3)
        default:
            gc.fill(Path(ellipseIn: CGRect(x: c.x - 12, y: c.y - 4, width: 22, height: 14)), with: .color(Color(hex: "#FFD43B")))
            circle(&gc, CGPoint(x: c.x + 6, y: c.y - 7), 7, .color(Color(hex: "#FFD43B")))
            rect(&gc, c, 11, -8, 6, 3, Color(hex: "#FF8C1A"), radius: 1)
        }
    }

    /// Ein Formular mit Aufschrift und Stempel.
    static func form(_ gc: inout GraphicsContext, _ label: String, _ r: CGRect) {
        let o = r.origin
        rect(&gc, o, 0, 0, 30, 18, Color(hex: "#F4F1E6"), radius: 2)
        gc.draw(Text(label).font(.system(size: 8, weight: .semibold)).foregroundColor(dark), at: CGPoint(x: o.x + 15, y: o.y + 6.5), anchor: .center)
        rect(&gc, o, 3, 13, 18, 1, Color(hex: "#9AA0B0"))
        oval(&gc, o, 23, 11, 5, 5, Color(hex: "#D9534F"))
    }

    /// Das Handtuch: blau mit zwei hellen Streifen.
    static func towel(_ gc: inout GraphicsContext, _ r: CGRect) {
        let o = r.origin
        rect(&gc, o, 0, 0, r.width, r.height, Color(hex: "#5FA8E8"), radius: 2)
        rect(&gc, o, 0, r.height * 0.22, r.width, r.height * 0.12, text.opacity(0.85))
        rect(&gc, o, 0, r.height * 0.66, r.width, r.height * 0.12, text.opacity(0.85))
    }
}

/// Die Töne des Spiels: kurze, gleitende Pieptöne wie aus einem alten Spielautomaten.
/// Sie werden einmal berechnet; es klingt immer nur einer.
final class GameAudio {
    static let shared = GameAudio()
    var enabled = true

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var lengths: [String: Double] = [:]
    private var importantUntil = Date.distantPast
    private var ready = false

    func prepare(_ sounds: [GameSound]) {
        if !ready {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            ready = true
        }
        for sound in sounds where buffers[sound.name] == nil {
            if let buffer = wave(sound) {
                buffers[sound.name] = buffer
                lengths[sound.name] = Double(sound.millis) / 1000
            }
        }
    }

    func play(_ name: String) {
        guard enabled, let buffer = buffers[name] else { return }
        let now = Date()
        // Der eigene Schuss fällt keinem wichtigeren Ton ins Wort.
        if name == "shoot" && now < importantUntil { return }
        if name != "shoot" { importantUntil = now.addingTimeInterval(lengths[name] ?? 0) }
        do {
            if !engine.isRunning { try engine.start() }
            player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            if !player.isPlaying { player.play() }
        } catch {
            // Ohne Ton spielt es sich genauso.
            Log.write("Spielton: \(error.localizedDescription)")
            enabled = false
        }
    }

    func stop() {
        if player.isPlaying { player.stop() }
    }

    private func wave(_ sound: GameSound) -> AVAudioPCMBuffer? {
        let rate = 22050.0
        let count = max(1, Int(rate * Double(sound.millis) / 1000))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        var phase = 0.0
        let steps = sound.square && sound.millis >= 250
        for i in 0..<count {
            var progress = Double(i) / Double(count)
            if steps { progress = (progress * 8).rounded(.down) / 8 }
            let hz = Double(sound.fromHz) + (Double(sound.toHz) - Double(sound.fromHz)) * progress
            phase += 2 * .pi * hz / rate
            let value = sound.square ? (sin(phase) >= 0 ? 0.14 : -0.14) : sin(phase) * 0.28
            let envelope = min(1, Double(i) / (rate * 0.005)) * min(1, Double(count - i) / (Double(count) * 0.3))
            data[i] = Float(value * envelope)
        }
        return buffer
    }
}

/// Eigenes Fenster für das Spiel, etwas größer als das Spielfeld und mittig über dem Hauptfenster.
final class GameWindow: NSObject, NSWindowDelegate {
    private static var current: GameWindow?
    private let window: NSWindow
    private let model: GameModel

    @MainActor
    static func show(_ model: GameModel) {
        closeCurrent()
        let w = GameWindow(model: model)
        current = w
        NSApp.activate(ignoringOtherApps: true)
        w.window.makeKeyAndOrderFront(nil)
        w.window.makeFirstResponder(w.window.contentView)
        model.run()
    }

    /// Gehört das Ereignis zum Spielfenster? (Auch wenn ein anderes Fenster gerade Schlüsselfenster ist.)
    @MainActor
    static func owns(_ event: NSEvent) -> Bool {
        guard let w = current?.window else { return false }
        return event.window === w || NSApp.keyWindow === w
    }

    @MainActor
    static func focus() { current?.window.makeKeyAndOrderFront(nil) }

    @MainActor
    static func closeCurrent() {
        guard let w = current else { return }
        current = nil
        w.window.close()
    }

    @MainActor
    private init(model: GameModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Keine Panik · Mail42"
        window.identifier = NSUserInterfaceItemIdentifier("game")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 520)
        window.backgroundColor = NSColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: GameView(model: model))
        window.delegate = self
        if let main = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            let f = main.frame
            window.setFrameOrigin(NSPoint(x: f.midX - 500, y: f.midY - 390))
        } else {
            window.center()
        }
    }

    /// Schließen über den roten Knopf: wie „Schließen“ im Spiel (Rekord sichern, Ton aus).
    func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            if GameWindow.current === self { GameWindow.current = nil }
            model.close()
        }
    }
}
