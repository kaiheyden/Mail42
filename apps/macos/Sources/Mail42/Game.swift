import AppKit
import AVFoundation
import SwiftUI

/// „Keine Panik“: das versteckte Mini-Spiel hinter der 42 in der Titelleiste.
/// Ein Postschiff verteidigt den Posteingang gegen galaktische Bürokraten. Texte, Figuren, Punkte und
/// Töne kommen aus dem Kern (core/src/game.rs), damit Windows und Mac dasselbe Spiel zeigen; Ablauf
/// und Zeichnung entsprechen apps/windows/Mail42.App/Views/GameView.cs.
final class GameModel: ObservableObject {
    enum Mode { case ready, playing, over }

    struct Foe {
        var kind: GameEnemy
        var col: Int, row: Int
        var x = 0.0, y = 0.0
        var alive = true
        /// 0 = in der Formation, 1 = Sturzflug, 2 = fliegt zurück an seinen Platz.
        var state = 0
        var t = 0.0
        let w = 36.0, h = 30.0
    }

    struct Drop {
        enum Look { case form(String), word(String), towel }
        var look: Look
        var x = 0.0, y = 0.0, w = 30.0, h = 18.0
        var vy = 0.0, wiggle = 0.0, baseX = 0.0, t = 0.0
    }

    struct Shot { var x: Double, y: Double; let w = 12.0, h = 18.0 }
    struct Floater { var text: String, x: Double, y: Double, life: Double }
    struct Star { var x: Double, y: Double, speed: Double, near: Bool }

    static let playerY = 548.0
    static let shipW = 48.0, shipH = 34.0

    let spec: GameSpec
    let demo: Bool
    let width: Double, height: Double
    var onClose: (() -> Void)?
    @Published private(set) var soundOn: Bool

    private(set) var mode: Mode = .ready
    private(set) var score = 0, best = 0, lives = 0, wave = 0
    private(set) var foes: [Foe] = []
    private(set) var shots: [Shot] = []
    private(set) var drops: [Drop] = []
    private(set) var towels: [Drop] = []
    private(set) var floaters: [Floater] = []
    private(set) var stars: [Star] = []
    private(set) var px: Double
    private(set) var time = 0.0
    private(set) var invulnerable = 0.0
    private(set) var message = ""
    private(set) var messageLeft = 0.0
    private(set) var heading = "", body = ""

    private var keys: Set<UInt16> = []
    private var closing = false, answered = false, fireQueued = false
    private var last: Date?
    private var cooldown = 0.0, overSince = 0.0
    private var fx = 0.0, fy = 0.0, fdir = 1.0, diveTimer = 0.0, fireTimer = 0.0, towelTimer = 0.0, waveDelay = 0.0

    init(spec: GameSpec, demo: Bool) {
        self.spec = spec
        self.demo = demo
        width = Double(spec.fieldWidth)
        height = Double(spec.fieldHeight)
        px = width / 2
        lives = Int(spec.lives)
        best = Int(AppCore.engine.uiState(key: "game_highscore")) ?? 0
        soundOn = !demo && AppCore.engine.uiState(key: "game_sound") != "0"
        GameAudio.shared.enabled = soundOn
        GameAudio.shared.prepare(spec.sounds)
        for i in 0..<70 {
            let near = i % 4 == 0
            stars.append(Star(x: .random(in: 0..<width), y: .random(in: 0..<height), speed: near ? 26 : 11, near: near))
        }
        showReady()
        if demo { startGame() }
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
        if mode == .playing { fireQueued = true } else if mode == .ready { startGame() }
    }

    func toggleSound() {
        soundOn.toggle()
        GameAudio.shared.enabled = soundOn
        if soundOn { GameAudio.shared.play("towel") } else { GameAudio.shared.stop() }
        let value = soundOn ? "1" : "0"
        Task { await AppCore.quiet("Spielton") { try $0.setUiState(key: "game_sound", value: value) } }
    }

    func close() {
        if closing { return }
        closing = true
        GameAudio.shared.stop()
        saveBest()
        onClose?()
    }

    private func saveBest() {
        let value = String(best)
        Task { await AppCore.quiet("Rekord") { try $0.setUiState(key: "game_highscore", value: value) } }
    }

    // ---------------------------------------------------------------- Ablauf

    private func showReady() {
        mode = .ready
        heading = spec.title
        body = spec.subtitle
    }

    func startGame() {
        foes = []; shots = []; drops = []; towels = []; floaters = []
        mode = .playing
        score = 0
        lives = Int(spec.lives)
        wave = 1
        answered = false
        fireQueued = false
        cooldown = 0.3
        invulnerable = 1.2
        messageLeft = 0
        towelTimer = Double(spec.towelSeconds)
        waveDelay = 0
        px = width / 2
        buildFormation()
    }

    private func gameOver() {
        mode = .over
        overSince = time
        foes = []; shots = []; drops = []; towels = []; floaters = [] // die Tafel steht dann frei vor den Sternen
        keys.removeAll()
        saveBest()
        GameAudio.shared.play("over")
        heading = spec.overTitle
        let line = spec.overLines.randomElement() ?? ""
        body = "\(line)\n\n\(spec.scoreLabel)  \(score)   ·   \(spec.bestLabel)  \(best)"
        messageLeft = 0
    }

    private func buildFormation() {
        foes = []
        fx = 0; fy = 0; fdir = 1
        diveTimer = 4
        fireTimer = 2
        var row = 0
        for kind in spec.enemies {
            for _ in 0..<Int(kind.rows) {
                for col in 0..<Int(spec.columns) {
                    var foe = Foe(kind: kind, col: col, row: row)
                    foe.x = slotX(foe)
                    foe.y = slotY(foe)
                    foes.append(foe)
                }
                row += 1
            }
        }
    }

    private func slotX(_ foe: Foe) -> Double { width / 2 - Double(spec.columns - 1) * 31 + Double(foe.col) * 62 + fx }
    private func slotY(_ foe: Foe) -> Double { 96 + Double(foe.row) * 44 + fy + sin(time * 2 + Double(foe.col) * 0.7) * 4 }

    /// Ein Bild weiter. Wird von der Zeichenfläche bei jedem Bild aufgerufen.
    func step(to now: Date) {
        let dt = min(0.05, last.map { now.timeIntervalSince($0) } ?? 0)
        last = now
        guard dt > 0, !closing else { return }
        time += dt
        if animationsEnabled {
            for i in stars.indices {
                stars[i].y += stars[i].speed * dt
                if stars[i].y > height { stars[i].y -= height }
            }
        }
        if mode == .playing { update(dt) }
        for i in floaters.indices.reversed() {
            floaters[i].life -= dt
            floaters[i].y -= 30 * dt
            if floaters[i].life <= 0 { floaters.remove(at: i) }
        }
        if messageLeft > 0 { messageLeft -= dt }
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
        if left { px -= 380 * dt }
        if right { px += 380 * dt }
        px = min(max(px, 30), width - 30)
        invulnerable -= dt

        cooldown -= dt
        if fire && cooldown <= 0 && shots.count < 3 {
            fireQueued = false
            cooldown = 0.28
            shots.append(Shot(x: px, y: Self.playerY - 26))
            GameAudio.shared.play("shoot")
        }

        // Schüsse
        for i in shots.indices.reversed() {
            shots[i].y -= 540 * dt
            let s = shots[i]
            var hit: Int?
            for j in foes.indices where foes[j].alive && overlap(s.x, s.y, s.w, s.h, foes[j].x, foes[j].y, foes[j].w, foes[j].h) {
                hit = j
                break
            }
            if let hit { kill(hit) }
            if hit != nil || s.y < -12 { shots.remove(at: i) }
        }

        // Formation
        let living = foes.filter(\.alive)
        if living.isEmpty {
            if waveDelay <= 0 {
                wave += 1
                waveDelay = 1.6
                showMessage(spec.waveMessage.replacingOccurrences(of: "{n}", with: String(wave)), 2.6)
                GameAudio.shared.play("wave")
            } else {
                waveDelay -= dt
                if waveDelay <= 0 { buildFormation() }
            }
        } else {
            let minCol = living.map(\.col).min() ?? 0
            let maxCol = living.map(\.col).max() ?? 0
            let speed = Double(26 + wave * 7) * (1 + 1.6 * (1 - Double(living.count) / Double(max(1, foes.count))))
            fx += fdir * speed * dt
            let origin = width / 2 - Double(spec.columns - 1) * 31 + fx
            if fdir > 0 && origin + Double(maxCol) * 62 + 22 > width - 14 {
                fdir = -1
                fy += 12
            } else if fdir < 0 && origin + Double(minCol) * 62 - 22 < 14 {
                fdir = 1
                fy += 12
            }

            diveTimer -= dt
            if diveTimer <= 0 {
                diveTimer = max(1.1, 3.4 - Double(wave) * 0.3) * (0.7 + .random(in: 0..<0.6))
                let waiting = foes.indices.filter { foes[$0].alive && foes[$0].state == 0 }
                if let j = waiting.randomElement() {
                    foes[j].state = 1
                    foes[j].t = 0
                }
            }

            fireTimer -= dt
            if fireTimer <= 0 {
                fireTimer = max(0.5, 2.0 - Double(wave) * 0.16) * (0.6 + .random(in: 0..<0.8))
                let shooters = foes.indices.filter { foes[$0].alive && foes[$0].y > 0 && foes[$0].y < 440 }
                if let j = shooters.randomElement() { dropFrom(foes[j]) }
            }
        }

        var tooLow = false
        for j in foes.indices where foes[j].alive {
            switch foes[j].state {
            case 0:
                foes[j].x = slotX(foes[j])
                foes[j].y = slotY(foes[j])
                if foes[j].y > 478 { tooLow = true }
            case 1:
                foes[j].t += dt
                foes[j].y += Double(150 + wave * 12) * dt
                let toward: Double = px > foes[j].x ? 1 : (px < foes[j].x ? -1 : 0)
                foes[j].x += cos(foes[j].t * 3.2) * 150 * dt + toward * 30 * dt
                foes[j].x = min(max(foes[j].x, 20), width - 20)
                if foes[j].y > height + 30 {
                    foes[j].y = -30
                    foes[j].state = 2
                }
            default:
                let dx = slotX(foes[j]) - foes[j].x
                let dy = slotY(foes[j]) - foes[j].y
                let distance = (dx * dx + dy * dy).squareRoot()
                let stepLength = 240 * dt
                if distance <= stepLength {
                    foes[j].state = 0
                } else {
                    foes[j].x += dx / distance * stepLength
                    foes[j].y += dy / distance * stepLength
                }
            }
            if foes[j].state == 1 && invulnerable <= 0
                && overlap(foes[j].x, foes[j].y, foes[j].w, foes[j].h, px, Self.playerY, Self.shipW, Self.shipH) {
                foes[j].y = -30
                foes[j].state = 2
                hit()
                if mode != .playing { return }
            }
        }
        if tooLow {
            fy = 0
            hit(force: true)
            if mode != .playing { return }
        }

        // Formulare und Gedichte
        for i in drops.indices.reversed() {
            drops[i].t += dt
            drops[i].y += drops[i].vy * dt
            drops[i].x = drops[i].baseX + sin(drops[i].t * 5) * drops[i].wiggle
            let d = drops[i]
            let caught = invulnerable <= 0 && overlap(d.x, d.y, d.w, d.h, px, Self.playerY, Self.shipW, Self.shipH)
            if caught || d.y > height + 20 { drops.remove(at: i) }
            if caught {
                hit()
                if mode != .playing { return }
                break // hit() hat die Liste geleert
            }
        }

        // Handtuch
        towelTimer -= dt
        if towelTimer <= 0 {
            towelTimer = Double(spec.towelSeconds)
            var towel = Drop(look: .towel, w: 30, h: 20, vy: 105, wiggle: 40)
            towel.y = -20
            towel.baseX = 80 + .random(in: 0..<(width - 160))
            towel.x = towel.baseX
            towels.append(towel)
        }
        for i in towels.indices.reversed() {
            towels[i].t += dt
            towels[i].y += towels[i].vy * dt
            towels[i].x = towels[i].baseX + sin(towels[i].t * 2.4) * towels[i].wiggle
            let tw = towels[i]
            let caught = overlap(tw.x, tw.y, tw.w, tw.h, px, Self.playerY, Self.shipW, Self.shipH)
            if caught {
                if lives < Int(spec.maxLives) { lives += 1 } else { addScore(4, tw.x, tw.y) }
                showMessage(spec.towelMessage, 2.2)
                GameAudio.shared.play("towel")
            }
            if caught || tw.y > height + 20 { towels.remove(at: i) }
        }
    }

    private func dropFrom(_ foe: Foe) {
        var drop: Drop
        if foe.kind.kind == "poet", let word = spec.poemWords.randomElement() {
            drop = Drop(look: .word(word), w: max(20, Double(word.count) * 7.2), h: 16, vy: Double(120 + wave * 10), wiggle: 26)
        } else {
            drop = Drop(look: .form(spec.formLabels.randomElement() ?? ""), w: 30, h: 18, vy: Double(150 + wave * 14))
        }
        drop.baseX = foe.x
        drop.x = foe.x
        drop.y = foe.y + 20
        drops.append(drop)
    }

    private func kill(_ j: Int) {
        foes[j].alive = false
        addScore(Int(foes[j].kind.points) * (foes[j].state == 1 ? 2 : 1), foes[j].x, foes[j].y)
        GameAudio.shared.play("hit")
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
        floaters.append(Floater(text: "+\(points)", x: x, y: y, life: 0.7))
    }

    private func hit(force: Bool = false) {
        if invulnerable > 0 && !force { return }
        lives -= 1
        drops.removeAll()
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

    private func overlap(_ ax: Double, _ ay: Double, _ aw: Double, _ ah: Double,
                         _ bx: Double, _ by: Double, _ bw: Double, _ bh: Double) -> Bool {
        abs(ax - bx) < (aw + bw) / 2 - 3 && abs(ay - by) < (ah + bh) / 2 - 3
    }
}

// ---------------------------------------------------------------- Ansicht

struct GameView: View {
    @ObservedObject var model: GameModel

    private static let text = Color(hex: "#F2F5FF")
    private static let dim = Color(hex: "#8E9BC4")
    private static let accent = Color(hex: "#8FB4FF")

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
        .environment(\.colorScheme, .dark)
    }

    private var field: some View {
        TimelineView(.animation) { context in
            let _ = model.step(to: context.date)
            ZStack(alignment: .topLeading) {
                Canvas { gc, _ in draw(&gc) }
                hud
                if model.messageLeft > 0 {
                    Text(model.message).font(Fonts.grotesk(15)).foregroundColor(Self.text)
                        .opacity(min(1, max(0, model.messageLeft / 0.4)))
                        .frame(width: model.width)
                        .offset(y: 46)
                        .allowsHitTesting(false)
                }
                if model.mode != .playing {
                    panel
                        .frame(width: 640)
                        .offset(x: (model.width - 640) / 2, y: 130)
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case let .active(point) = phase { model.pointerMoved(to: point.x) }
        }
        .onTapGesture { model.fieldPressed() }
    }

    private var hud: some View {
        ZStack {
            HStack {
                Text("\(model.spec.scoreLabel)  \(model.score)").font(Fonts.grotesk(13, .semibold)).foregroundColor(Self.text)
                Spacer()
            }
            Text("\(model.spec.bestLabel)  \(model.best)").font(Fonts.grotesk(13, .semibold)).foregroundColor(Self.dim)
            HStack(spacing: 4) {
                Spacer()
                Text(model.spec.livesLabel).font(Fonts.grotesk(13, .semibold)).foregroundColor(Self.dim).padding(.trailing, 4)
                ForEach(0..<max(0, model.lives), id: \.self) { _ in
                    Canvas { gc, _ in GameFigures.towel(&gc, CGRect(x: 0, y: 0, width: 18, height: 12)) }.frame(width: 18, height: 12)
                }
            }
        }
        .frame(width: model.width - 40, height: 24)
        .offset(x: 20, y: 12)
        .allowsHitTesting(false)
    }

    private var panel: some View {
        VStack(spacing: 14) {
            Text(model.heading).font(Fonts.grotesk(44, .bold)).tracking(3.5).foregroundColor(Self.text)
            Text(model.body).font(Fonts.grotesk(16)).foregroundColor(Color(hex: "#C9D3F2"))
                .multilineTextAlignment(.center).frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
            if model.mode == .ready {
                HStack(spacing: 28) {
                    ForEach(Array(model.spec.enemies.enumerated()), id: \.offset) { _, enemy in
                        VStack(spacing: 6) {
                            Canvas { gc, _ in GameFigures.enemy(&gc, enemy, at: .zero) }.frame(width: 36, height: 34)
                            Text("\(enemy.name)  ·  \(enemy.points)").font(Fonts.grotesk(12)).foregroundColor(Self.dim)
                        }
                    }
                }
                .padding(.top, 14)
                Text(model.spec.startMessage).font(Fonts.grotesk(16, .semibold)).foregroundColor(Self.accent)
                    .opacity(0.55 + 0.45 * sin(model.time * 4))
                    .padding(.top, 10)
            } else {
                HStack(spacing: 12) {
                    GamePill(text: model.spec.againLabel, filled: true) { model.startGame() }
                    GamePill(text: model.spec.closeLabel, filled: false) { model.close() }
                }
                .padding(.top, 10)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 24, bottom: 24, trailing: 24))
        .frame(width: 640)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: "#070A14").opacity(0.88)))
        .onTapGesture { model.fieldPressed() }
    }

    private func draw(_ gc: inout GraphicsContext) {
        let m = model
        let star = Color(hex: "#DDE6FF")
        for s in m.stars {
            let size = s.near ? 2.4 : 1.4
            gc.fill(Path(ellipseIn: CGRect(x: s.x, y: s.y, width: size, height: size)), with: .color(star.opacity(s.near ? 0.8 : 0.4)))
        }
        for foe in m.foes where foe.alive {
            GameFigures.enemy(&gc, foe.kind, at: CGPoint(x: foe.x - foe.w / 2, y: foe.y - foe.h / 2))
        }
        for drop in m.drops + m.towels {
            let rect = CGRect(x: drop.x - drop.w / 2, y: drop.y - drop.h / 2, width: drop.w, height: drop.h)
            switch drop.look {
            case let .form(label): GameFigures.form(&gc, label, rect)
            case .towel: GameFigures.towel(&gc, rect)
            case let .word(word):
                gc.draw(Text(word).font(Fonts.grotesk(13).italic()).foregroundColor(Color(hex: "#D9B8F5")),
                        at: CGPoint(x: drop.x, y: drop.y), anchor: .center)
            }
        }
        for shot in m.shots {
            gc.draw(Text("@").font(Fonts.grotesk(16, .semibold)).foregroundColor(Self.accent), at: CGPoint(x: shot.x, y: shot.y), anchor: .center)
        }
        if m.mode == .playing {
            var ship = gc
            ship.opacity = m.invulnerable > 0 && Int(m.time * 10) % 2 == 0 ? 0.35 : 1
            GameFigures.ship(&ship, at: CGPoint(x: m.px - GameModel.shipW / 2, y: GameModel.playerY - GameModel.shipH / 2))
        }
        for f in m.floaters {
            var g = gc
            g.opacity = min(1, max(0, f.life / 0.7))
            g.draw(Text(f.text).font(Fonts.grotesk(13, .semibold)).foregroundColor(Self.text), at: CGPoint(x: f.x, y: f.y), anchor: .center)
        }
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

/// Die Figuren des Spiels, gezeichnet wie unter Windows.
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

    /// Das Postschiff: ein Briefumschlag mit Düsen.
    static func ship(_ gc: inout GraphicsContext, at o: CGPoint) {
        let flame = Color(hex: "#FFB347")
        rect(&gc, o, 9, 27, 6, 7, flame, radius: 2)
        rect(&gc, o, 33, 27, 6, 7, flame, radius: 2)
        rect(&gc, o, 22, -3, 4, 8, accent, radius: 1)
        rect(&gc, o, 2, 4, 44, 26, text, radius: 4)
        var flap = Path()
        flap.move(to: CGPoint(x: o.x + 3, y: o.y + 6))
        flap.addLine(to: CGPoint(x: o.x + 24, y: o.y + 20))
        flap.addLine(to: CGPoint(x: o.x + 45, y: o.y + 6))
        gc.stroke(flap, with: .color(Color(hex: "#5C7FD6")), lineWidth: 2)
    }

    /// Ein Bürokrat: runder Körper mit Augen, je nach Sorte mit Krawatte, Hut oder Dichtermütze.
    static func enemy(_ gc: inout GraphicsContext, _ enemy: GameEnemy, at origin: CGPoint) {
        // Platz für Hut und Mütze, die über den Körper hinausragen.
        let o = CGPoint(x: origin.x, y: origin.y + (origin == .zero ? 4 : 0))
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
            // Brille mit Steg und eine rote Krawatte
            rect(&gc, o, 17, 13, 2, 1.5, dark)
            var tie = Path()
            tie.move(to: CGPoint(x: o.x + 18, y: o.y + 20))
            tie.addLine(to: CGPoint(x: o.x + 15.5, y: o.y + 26))
            tie.addLine(to: CGPoint(x: o.x + 18, y: o.y + 29))
            tie.addLine(to: CGPoint(x: o.x + 20.5, y: o.y + 26))
            tie.closeSubpath()
            gc.fill(tie, with: .color(Color(hex: "#D9534F")))
        case "chief":
            // Zylinder und eine strenge Augenbraue
            rect(&gc, o, 11, -3, 14, 8, dark, radius: 1)
            rect(&gc, o, 7, 4, 22, 3, dark, radius: 1)
            rect(&gc, o, 8, 8.5, 20, 2, dark)
            rect(&gc, o, 14, 22, 8, 1.5, dark)
        default:
            // Dichtermütze und ein Mund, der gerade ein Gedicht vorträgt
            let cap = Color(hex: "#3A2A55")
            oval(&gc, o, 5, 1, 22, 8, cap)
            rect(&gc, o, 17, -2, 2, 4, cap)
            oval(&gc, o, 14.5, 20, 7, 6, dark)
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
        w.window.makeKeyAndOrderFront(nil)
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
