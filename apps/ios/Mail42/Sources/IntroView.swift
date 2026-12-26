import UIKit
import SwiftUI

/// Startbildschirm „42“: Sterne, ein Ring, Zahlen rattern und bleiben bei 42 stehen. Danach erscheint
/// der Start-Knopf dort, wo eben der Balken lief; das Intro bleibt stehen, bis jemand ihn drückt.
/// Enter, Leertaste oder Esc starten jederzeit (siehe AppModel.handleKey). Texte und Farben kommen
/// aus dem Kern, damit Windows und Mac dasselbe zeigen.
struct IntroView: View {
    let spec: IntroSpec
    let finished: () -> Void

    @State private var start = Date()
    @State private var closing = false
    /// Moduswahl unter „Mail42 starten“ (Kai 14.12.2026): ausgeblendet, sobald Panik gewählt ist.
    @State private var choiceGone = false
    @State private var mode = AppModel.shared.playful
    /// Im seriösen Modus steht das Bild still: kein Zahlenrattern, kein Funkeln, der Knopf ist sofort da.
    private var moving: Bool { animationsEnabled && AppModel.shared.playful }

    var body: some View {
        let text = Color(hex: spec.text)
        let accent = Color(hex: spec.accent)
        ZStack {
            Color(hex: spec.background).ignoresSafeArea()
            GeometryReader { geo in
                // Alles auf einer festen Zeichenfläche (1440 × 900). Am iPhone (hochkant) zählt nur die Mitte:
                // 560 Punkte rund um die 42 füllen die Breite.
                let scale = min(geo.size.width / 560, geo.size.height / 900)
                TimelineView(.animation(paused: !moving)) { context in
                    let t = moving ? context.date.timeIntervalSince(start) : 10
                    ZStack(alignment: .topLeading) {
                        Stars(time: t, scale: scale, size: geo.size)
                        stage(t: t, text: text, accent: accent)
                            .frame(width: 1440, height: 900, alignment: .topLeading)
                            .scaleEffect(scale, anchor: .topLeading)
                            .offset(x: geo.size.width / 2 - 720 * scale, y: (geo.size.height - 900 * scale) / 2)
                        modeChoice(accent: accent)
                            .opacity(choiceGone ? 0 : phase(t, 5.7, 0.7, ease: false))
                            .allowsHitTesting(!choiceGone && t * 1000 >= Double(spec.durationMs))
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    }
                }
            }
        }
        // Ein Klick daneben startet nichts.
        .contentShape(Rectangle())
        .onTapGesture {}
        .task { await run() }
    }

    /// Zwischenwert einer Animation: 0 vor `begin`, 1 nach `begin + duration`, dazwischen weich.
    private func phase(_ t: Double, _ begin: Double, _ duration: Double, ease: Bool = true) -> Double {
        let x = min(max((t - begin) / duration, 0), 1)
        return ease ? 1 - pow(1 - x, 3) : x
    }

    @ViewBuilder
    private func stage(t: Double, text: Color, accent: Color) -> some View {
        let ringBlue = Color(hex: "#8FB4FF")
        ZStack(alignment: .topLeading) {
            // Ring, der sich einmal ausbreitet
            let warp = phase(t, 0, 2.75, ease: false)
            let warpOpacity = t < 0.83 ? 0.9 * phase(t, 0, 0.83, ease: false) : 0.9 * (1 - phase(t, 0.83, 1.92, ease: false))
            Circle().stroke(ringBlue.opacity(0.35), lineWidth: 1)
                .frame(width: 600, height: 600)
                .scaleEffect(0.2 + 1.6 * warp)
                .opacity(warpOpacity)
                .position(x: 720, y: 450)

            Circle().stroke(ringBlue.opacity(0.18), lineWidth: 1)
                .frame(width: 350, height: 350).position(x: 720, y: 400)
            // Der Ring zeichnet sich
            Circle().trim(from: 0, to: phase(t, 0.25, 2.25))
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 350, height: 350)
                .opacity(phase(t, 0.25, 1, ease: false))
                .position(x: 720, y: 400)

            // Komet auf dem Ring, zweite schräge Bahn mit rotem Begleiter, Schockwelle beim Einrasten
            // (Kai, 04.12.2026: spaciger, dynamischer, schneller; Maße wie Android IntroScreen.kt).
            IntroOrbit(t: t, center: CGPoint(x: 720, y: 400), radius: 175, lockTime: IntroDigits.lockTime(column: spec.answer.count - 1),
                       playful: moving)
                .frame(width: 1440, height: 900)
                .allowsHitTesting(false)

            // Die Zahl rollt wie ein Zählwerk Spalte für Spalte ein, rastet ein und federt.
            IntroDigits(answer: spec.answer, t: t, color: text)
                .opacity(phase(t, 0.25, 0.5, ease: false))
                .position(x: 720, y: 388)

            // Schriftzug, Satz, Balken, Fußzeile
            Text(spec.wordmark)
                .font(Fonts.grotesk(30, .medium)).tracking(9.6)
                .foregroundColor(text)
                .opacity(phase(t, 2, 1, ease: false))
                .position(x: 725, y: 520 + 14 * (1 - phase(t, 2, 1)))
            Text(spec.tagline)
                .font(Fonts.ui(26, .light)).foregroundColor(Color(hex: "#C9D3F2"))
                .multilineTextAlignment(.center)
                .opacity(phase(t, 2.38, 1, ease: false))
                .frame(width: 520)
                .position(x: 720, y: 640 + 14 * (1 - phase(t, 2.38, 1)))
            ZStack(alignment: .leading) {
                Rectangle().fill(ringBlue.opacity(0.18))
                Rectangle().fill(accent).frame(width: 200 * phase(t, 2.5, 3.1, ease: false))
            }
            .frame(width: 200, height: 2)
            // Der Balken ist voll: Er macht dem Start-Knopf Platz.
            .opacity(phase(t, 2.38, 0.62, ease: false) * (1 - phase(t, 5.6, 0.3, ease: false)))
            .position(x: 720, y: 760)

            // Der Start-Knopf erscheint dort, wo eben noch der Balken lief.
            let appear = phase(t, 5.7, 0.7)
            // Das Leuchten atmet langsam zwischen 0,4 und 1 (mal 0,8).
            let halo = appear * 0.8 * (t < 6.4 ? 0.4 : 0.4 + 0.6 * (0.5 - 0.5 * cos((t - 6.4) / 1.6 * .pi)))
            StartButton(label: spec.startLabel, text: text, accent: accent, halo: halo) { close(toMail: true) }
                .scaleEffect(1.45)
                .opacity(phase(t, 5.7, 0.7, ease: false))
                .offset(y: 10 * (1 - appear))
                .allowsHitTesting(t * 1000 >= Double(spec.durationMs))
                .position(x: 720, y: 760)

            Text(spec.footer)
                .font(Fonts.ui(18)).tracking(0.8).foregroundColor(Color(hex: "#8E9BC4"))
                .multilineTextAlignment(.center)
                .opacity(phase(t, 2.75, 0.88, ease: false) * (choiceGone ? 1 : 1 - phase(t, 5.4, 0.4, ease: false)))
                .frame(width: 520)
                .position(x: 720, y: 846)
        }
    }

    /// Zwei gleiche Kästen: Panikmodus und Performance-Modus (wie Android e665b91).
    /// Kai 23.12.2026 (wie Android 944d571): keine Kreise mehr, nur die Worte „Normal“ und „Performance“,
    /// die sanft atmen (bei „Animationen aus“ stehend auf halber Stärke).
    private func modeChoice(accent: Color) -> some View {
        HStack(spacing: 36) {
            modeBox("Normal", on: mode) {
                mode = true
                AppModel.shared.setPlayfulQuiet(true)
                withAnimation(.easeOut(duration: 0.45)) { choiceGone = true }
            }
            modeBox("Performance", on: !mode) {
                mode = false
                AppModel.shared.setPlayfulQuiet(false)
                if animationsEnabled { AppModel.shared.introDust = Self.snapshot() }
                close(toMail: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 26)
    }

    private func modeBox(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { ModeWord(title: title, on: on) }
            .buttonStyle(FullTap())
    }

    /// Bild des ganzen Fensters für den Staub über der Startseite.
    static func snapshot() -> UIImage? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        guard let window else { return nil }
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        return renderer.image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
    }

    private func run() async {
        start = Date()
    }

    /// Nach dem Startbild geht es immer erst auf die Startseite mit den Kacheln (Kai, 03.12.2026), nie direkt ins Postfach.
    private func close(toMail: Bool = false) {
        if closing { return }
        closing = true
        if toMail && AppModel.shared.accountsCount > 0 { AppModel.shared.navigate("home") }
        finished()
    }
}

/// Der Start-Knopf des Intros (Kai, 03.12.2026): dezent statt kräftig. Dunkle, leicht durchscheinende Kapsel,
/// feiner blauer Rand, „Mail42 starten“, dahinter ein weiches blaues Leuchten, das langsam atmet.
/// Beim Klick steht kurz „Keine Panik“ darauf, dann zerfällt der Knopf in blauen Pixelstaub,
/// danach geht es direkt zu den Mails.
private struct StartButton: View {
    let label: String
    let text: Color
    let accent: Color
    let halo: Double
    let action: () -> Void
    @State private var hover = false
    @State private var started: Date?
    /// Nach dem Klick steht kurz „Keine Panik“ auf dem Knopf, dann zerfällt er.
    @State private var panic = false

    static let blue = Color(hex: "#5B8CFF")
    static let duration = 0.55

    /// Im seriösen Modus steht alles still.
    private var moving: Bool { animationsEnabled && AppModel.shared.playful }

    var body: some View {
        // Neuer Knopf (Kai, 04.12.2026: der alte war „altbacken“; Maße wie Android IntroScreen.kt):
        // gläserne Fläche, Rand als Verlauf von Blau nach Rot, ein kleiner Komet läuft am Rand entlang,
        // Großbuchstaben mit weitem Abstand, der Pfeil wippt.
        let glow = Self.blue
        let red = Color(hex: "#FF4D6A")
        TimelineView(.animation(paused: !moving)) { time in
            let t = moving ? time.date.timeIntervalSinceReferenceDate : 0
            // Pfeil: 0,7 s hin, 0,7 s zurück, 0,9 s Pause.
            let cycle = t.truncatingRemainder(dividingBy: 2.3)
            let nudge = cycle < 0.7 ? sin(cycle / 0.7 * .pi / 2) : cycle < 1.4 ? cos((cycle - 0.7) / 0.7 * .pi / 2) : 0
            HStack(spacing: 14) {
                Text(panic ? "KEINE PANIK" : "MAIL42 STARTEN")
                    .font(Fonts.grotesk(13, .medium)).tracking(4)
                    .foregroundColor(.white.opacity(hover || panic ? 1 : 0.92))
                    .id(panic)
                    .transition(.opacity)
                if !panic {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "#9DBBFF"))
                        .offset(x: 4 * nudge + (hover ? 2 : 0))
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 30)
            .frame(height: 52)
            .background(Capsule().fill(LinearGradient(colors: [Color.white.opacity(hover ? 0.1 : 0.07), Color.white.opacity(0.015)],
                                                      startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().stroke(LinearGradient(colors: [glow.opacity(0.45), glow.opacity(0.18), red.opacity(0.35)],
                                                     startPoint: .leading, endPoint: .trailing), lineWidth: 1))
            .overlay {
                GeometryReader { geo in
                    // Etwas größer als der Knopf, damit der Schein am Rand nicht abgeschnitten wird.
                    Canvas { context, _ in
                        var c = context
                        c.translateBy(x: 10, y: 10)
                        comet(c, size: geo.size, t: t)
                    }
                    .frame(width: geo.size.width + 20, height: geo.size.height + 20)
                    .offset(x: -10, y: -10)
                }
                .allowsHitTesting(false)
                .opacity(moving ? 1 : 0)
            }
        }
        .contentShape(Capsule())
        .opacity(started == nil ? 1 : 0)
        .animation(.easeOut(duration: 0.18), value: hover)
        .animation(.easeOut(duration: 0.18), value: started == nil)
        .background(
            Ellipse()
                .fill(RadialGradient(colors: [glow.opacity(0.16), glow.opacity(0.04), glow.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 150))
                .frame(width: 340, height: 120)
                .opacity(started == nil ? halo : 0)
                .allowsHitTesting(false)
        )
        .overlay { if let started { dust(from: started) } }
        .onHover { hover = $0 }
        .onTapGesture {
            guard !panic else { return }
            // Seriöser Modus: ohne „Keine Panik“ und ohne Staub direkt weiter.
            if !AppModel.shared.playful { panic = true; action(); return }
            withAnimation(.easeOut(duration: 0.2)) { panic = true }
            // „Keine Panik“ kurz lesen lassen, dann zu Staub, dann zu den Mails.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                started = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { action() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Mail42 starten")
    }

    /// Punkt auf dem Rand der Kapsel, `f` von 0 bis 1 einmal herum (oben links beginnend, im Uhrzeigersinn).
    private static func onCapsule(_ f: Double, _ size: CGSize) -> CGPoint {
        let w = Double(size.width), h = Double(size.height), r = h / 2
        let straight = max(w - 2 * r, 0)
        let total = 2 * straight + 2 * .pi * r
        var d = (f - floor(f)) * total
        if d < straight { return CGPoint(x: r + d, y: 0) }
        d -= straight
        if d < .pi * r { let a = -Double.pi / 2 + d / r; return CGPoint(x: w - r + r * cos(a), y: r + r * sin(a)) }
        d -= .pi * r
        if d < straight { return CGPoint(x: w - r - d, y: h) }
        d -= straight
        let a = Double.pi / 2 + d / r
        return CGPoint(x: r + r * cos(a), y: r + r * sin(a))
    }

    /// Kleiner Komet am Rand: eine Runde in 2,6 s, weißer Kopf mit blauem Schein, Schweif aus 34 Punkten.
    private func comet(_ context: GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let total = 2 * max(w - h, 0) + .pi * h
        guard total > 0 else { return }
        let f = t / 2.6
        for i in stride(from: 34, through: 1, by: -1) {
            let p = Self.onCapsule(f - Double(i) * 2.4 / total, size)
            let fade = 1 - Double(i) / 35
            let side = 0.8 + 1.6 * fade
            context.fill(Path(ellipseIn: CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)),
                         with: .color(Self.blue.opacity(0.7 * fade)))
        }
        let head = Self.onCapsule(f, size)
        context.fill(Path(ellipseIn: CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14)),
                     with: .radialGradient(Gradient(colors: [Self.blue.opacity(0.8), Self.blue.opacity(0)]), center: head, startRadius: 0, endRadius: 7))
        context.fill(Path(ellipseIn: CGRect(x: head.x - 1.1, y: head.y - 1.1, width: 2.2, height: 2.2)), with: .color(.white))
    }

    /// Der Knopf zerfällt von links nach rechts in kleine blaue und weiße Körner, die nach oben rechts wehen.
    private func dust(from started: Date) -> some View {
        GeometryReader { geo in
            TimelineView(.animation) { time in
                Canvas { context, _ in
                    let t = min(max(time.date.timeIntervalSince(started) / Self.duration, 0), 1)
                    var seed: UInt64 = 42
                    func next() -> Double {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        return Double((seed >> 33) % 10_000) / 10_000
                    }
                    let w = Double(geo.size.width), h = Double(geo.size.height)
                    for i in 0..<160 {
                        let x0: Double = 40.0 + next() * w
                        let y0: Double = 40.0 + next() * h
                        let dx: Double = 20.0 + next() * 60.0
                        let dy: Double = -(6.0 + next() * 40.0)
                        let delay: Double = ((x0 - 40.0) / w) * 0.4
                        let local: Double = min(max((t - delay) / (1.0 - delay), 0.0), 1.0)
                        let side: Double = 1.5 + next() * 1.6
                        let rect = CGRect(x: x0 + dx * local, y: y0 + dy * local * local, width: side, height: side)
                        let color: Color = i % 4 == 0 ? .white : Self.blue
                        context.fill(Path(rect), with: .color(color.opacity((1 - local) * 0.95)))
                    }
                }
            }
            .frame(width: geo.size.width + 120, height: geo.size.height + 80)
            .offset(x: -40, y: -40)
        }
        .allowsHitTesting(false)
    }
}

/// Sterne, immer an denselben Stellen; sie funkeln leise.
private struct Stars: View {
    let time: Double
    let scale: CGFloat
    let size: CGSize

    private static let points: [(x: Double, y: Double, r: Double, period: Double, delay: Double)] = {
        var seed: Int64 = 42
        func next() -> Double {
            seed = seed * 16807 % 2147483647
            return Double(seed) / 2147483647.0
        }
        return (0..<420).map { _ in
            let x = next(), y = next()
            let r = next() < 0.85 ? 1.5 : 2.5
            return (x, y, r, 2 + next() * 3, next())
        }
    }()

    var body: some View {
        Canvas { context, canvas in
            let star = Color(hex: "#DDE6FF")
            for p in Self.points {
                let opacity: Double
                if animationsEnabled {
                    let phase = (time - p.delay) / p.period * 2 * .pi
                    opacity = time < p.delay ? 0.25 : 0.25 + 0.75 * (0.5 - 0.5 * cos(phase))
                } else {
                    opacity = 0.6
                }
                let rect = CGRect(x: p.x * canvas.width, y: p.y * canvas.height, width: p.r * scale, height: p.r * scale)
                context.fill(Path(ellipseIn: rect), with: .color(star.opacity(opacity)))
            }
            if animationsEnabled { drawComets(context, canvas) }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// Ab und zu zieht eine Sternschnuppe durch den Hintergrund: selten, kurz und zart. Die Flugbahnen stehen
    /// vorab fest (Zufall mit festem Startwert); gezeichnet wird, was zur aktuellen Zeit gerade fliegt.
    private static let comets: [(start: Double, duration: Double, x: Double, y: Double, dx: Double, dy: Double, length: Double)] = {
        var seed: Int64 = 4242
        func next() -> Double {
            seed = seed * 16807 % 2147483647
            return Double(seed) / 2147483647.0
        }
        var list: [(Double, Double, Double, Double, Double, Double, Double)] = []
        var at = 2.6
        for _ in 0..<80 {
            let left = next() < 0.5 // fliegt nach links unten statt nach rechts unten
            let length = 140 + next() * 100
            let dx = (380 + next() * 240) * (left ? -1 : 1)
            let dy = 120 + next() * 120
            let x = left ? 700 + next() * 680 : 60 + next() * 680
            let y = 30 + next() * 300
            let duration = 0.9 + next() * 0.6
            list.append((at, duration, x, y, dx, dy, length))
            at += 4.5 + next() * 6.5
        }
        return list
    }()

    private func drawComets(_ base: GraphicsContext, _ canvas: CGSize) {
        var context = base
        // Die Bahnen gelten für die Bühne von 1440 × 900 und werden auf das Fenster umgerechnet.
        let sx = canvas.width / 1440, sy = canvas.height / 900
        for c in Self.comets where time >= c.start && time <= c.start + c.duration {
            let p = (time - c.start) / c.duration
            let glow: Double = p < 0.2 ? 0.85 * p / 0.2 : p < 0.65 ? 0.85 - 0.15 * (p - 0.2) / 0.45 : 0.7 * (1 - (p - 0.65) / 0.35)
            let head = CGPoint(x: (c.x + c.dx * p) * sx, y: (c.y + c.dy * p) * sy)
            let angle = atan2(c.dy, c.dx)
            let tail = CGPoint(x: head.x - cos(angle) * c.length * sx, y: head.y - sin(angle) * c.length * sy)
            var path = Path()
            path.move(to: tail)
            path.addLine(to: head)
            let gradient = Gradient(stops: [
                .init(color: Color(red: 190 / 255, green: 215 / 255, blue: 1).opacity(0), location: 0),
                .init(color: Color(red: 200 / 255, green: 222 / 255, blue: 1).opacity(0.43), location: 0.75),
                .init(color: .white, location: 1),
            ])
            context.opacity = glow
            context.stroke(path, with: .linearGradient(gradient, startPoint: tail, endPoint: head),
                           style: StrokeStyle(lineWidth: 2 * min(sx, sy), lineCap: .round))
            context.opacity = 1
        }
    }
}


/// Die 42 als Zählwerk (Kai, 04.12.2026, statt wildem Zahlenrattern): Jede Spalte rollt Ziffern nach oben
/// durch, bremst mit leichtem Überschwingen ab und rastet ein. Beim Einrasten leuchtet die Ziffer kurz blau,
/// nach der letzten federt die ganze Zahl. Werte wie Android (IntroScreen.kt).
struct IntroDigits: View {
    let answer: String
    let t: Double
    let color: Color

    static let lineHeight: CGFloat = 176
    static func startTime(column n: Int) -> Double { 0.3 + 0.12 * Double(n) }
    static func lockTime(column n: Int) -> Double { 1.75 + 0.55 * Double(n) }

    private static func easeOutBack(_ x: Double) -> Double {
        let c1 = 1.1, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }

    /// Wie weit die Spalte gerollt ist (in Ziffern) zur Zeit `time`.
    private static func position(column n: Int, target: Int, at time: Double) -> Double {
        let total = Double((3 + 2 * n) * 10 + target)
        let s = startTime(column: n), e = lockTime(column: n)
        if time <= s { return 0 }
        if time >= e { return total }
        return easeOutBack((time - s) / (e - s)) * total
    }

    var body: some View {
        let chars = Array(answer)
        let last = Self.lockTime(column: max(chars.count - 1, 0))
        let bump = t > last && t < last + 0.35 ? 0.07 * sin((t - last) / 0.35 * .pi) : 0
        HStack(spacing: -12) {
            ForEach(Array(chars.enumerated()), id: \.offset) { n, ch in
                column(n, target: Int(String(ch)) ?? 0)
            }
        }
        .scaleEffect(1 + bump)
    }

    private func column(_ n: Int, target: Int) -> some View {
        let h = Self.lineHeight
        let p = Self.position(column: n, target: target, at: t)
        let speed = abs(Self.position(column: n, target: target, at: t + 0.016) - p) / 0.016
        let blur = min(max(speed / 30, 0), 1)
        let lock = Self.lockTime(column: n)
        let flash = t >= lock && t < lock + 0.6 ? 1 - (t - lock) / 0.6 : 0
        let base = Int(floor(p))
        return ZStack {
            ForEach((base - 1)...(base + 2), id: \.self) { k in
                let dy = (Double(k) - p) * Double(h)
                let alpha = max(0, 1 - abs(dy) / (0.85 * Double(h)))
                if alpha > 0.01 {
                    let digit = Text("\(((k % 10) + 10) % 10)").font(Fonts.grotesk(168, .bold))
                    ZStack {
                        if blur > 0.05 {
                            digit.foregroundColor(color.opacity(0.25 * blur * alpha))
                                .offset(y: CGFloat(dy) + 0.12 * h * CGFloat(blur))
                        }
                        digit.foregroundColor(color.opacity(alpha)).offset(y: CGFloat(dy))
                        if flash > 0 && k == base {
                            digit.foregroundColor(Color(hex: "#8FB4FF").opacity(flash)).offset(y: CGFloat(dy))
                                .shadow(color: Color(hex: "#8FB4FF").opacity(0.8 * flash), radius: 18)
                        }
                    }
                }
            }
        }
        .frame(width: 108, height: h)
    }
}

/// Komet auf dem Ring: läuft schnell an (1,4 Extra-Runden in 1,6 s), dann eine Runde in 1,9 s, mit langem
/// Schweif, Funken und Schein. Dazu eine schräge zweite Bahn mit rotem, gegenläufigem Begleiter und
/// eine Schockwelle, sobald die Zahl eingerastet ist.
struct IntroOrbit: View {
    let t: Double
    let center: CGPoint
    let radius: CGFloat
    let lockTime: Double
    /// Seriöser Modus: alles steht ruhig und bleibt sichtbar.
    var playful = true

    private static let blue = Color(hex: "#8FB4FF")
    private static let red = Color(hex: "#FF4D6A")
    /// Kai, 04.12.2026: erst schnell, dann immer langsamer, bei 5 s steht alles, dann verschwindet es.
    private static let spinEnd = 5.0

    private static func ease(_ x: Double) -> Double { 1 - pow(1 - min(max(x, 0), 1), 3) }
    /// 0 = Anfang, 1 = steht.
    private func spin(_ at: Double, _ begin: Double) -> Double { Self.ease((at - begin) / (Self.spinEnd - begin)) }
    private func angle(_ at: Double) -> Double { 3.5 * 2 * .pi * spin(at, 0.5) - .pi / 2 }
    private func moonAngle(_ at: Double) -> Double { -1.6 * 2 * .pi * spin(at, 1.2) }

    var body: some View {
        Canvas { context, _ in
            let r = Double(radius)
            let cx = Double(center.x), cy = Double(center.y)
            let fadeK = playful ? min(max((t - Self.spinEnd - 0.4) / 0.8, 0), 1) : 0
            let gone = 1 - fadeK
            let appear = min(max((t - 0.5) / 0.5, 0), 1) * gone

            // Zweite Bahn: geneigte Ellipse, darauf ein roter Begleiter gegenläufig.
            let tilt = -28.0 * .pi / 180
            let ax = 1.32 * r, ay = 0.42 * r
            func onEllipse(_ a: Double) -> CGPoint {
                let x = ax * cos(a), y = ay * sin(a)
                return CGPoint(x: cx + x * cos(tilt) - y * sin(tilt), y: cy + x * sin(tilt) + y * cos(tilt))
            }
            var ellipse = Path()
            for i in 0...96 {
                let pt = onEllipse(Double(i) / 96 * 2 * .pi)
                if i == 0 { ellipse.move(to: pt) } else { ellipse.addLine(to: pt) }
            }
            let moonAlpha = min(max((t - 1.2) / 1.2, 0), 1) * gone
            context.stroke(ellipse, with: .color(Self.blue.opacity(0.14 * moonAlpha)), lineWidth: 1)
            for i in stride(from: 13, through: 0, by: -1) {
                let pt = onEllipse(moonAngle(t - Double(i) * 0.02))
                let size = 5.0 * (1 - Double(i) / 16)
                let a = (1 - Double(i) / 14) * 0.8 * moonAlpha
                context.fill(Path(ellipseIn: CGRect(x: pt.x - size / 2, y: pt.y - size / 2, width: size, height: size)), with: .color(Self.red.opacity(a)))
            }

            // Schockwelle nach dem Einrasten der letzten Ziffer.
            if t > lockTime && t < lockTime + 1.1 {
                let x = (t - lockTime) / 1.1
                let wr = r * (1 + 0.9 * (1 - pow(1 - x, 3)))
                context.stroke(Path(ellipseIn: CGRect(x: cx - wr, y: cy - wr, width: wr * 2, height: wr * 2)),
                               with: .color(Self.blue.opacity(0.7 * (1 - x))), lineWidth: 2 + 6 * (1 - x))
            }

            guard appear > 0 else { return }
            let theta = angle(t)
            func onRing(_ a: Double) -> CGPoint { CGPoint(x: cx + r * cos(a), y: cy + r * sin(a)) }

            // Funken lösen sich vom Punkt und treiben nach außen, solange er Tempo hat.
            let newest = Int(floor((t - 0.5) / 0.05))
            if newest >= 0 {
                for k in max(0, newest - 18)...newest {
                    let born = 0.5 + Double(k) * 0.05
                    let age = t - born
                    guard age >= 0, age < 0.9 else { continue }
                    let bornSpeed = 1 - min(max((born - 0.5) / (Self.spinEnd - 0.5), 0), 1)
                    guard bornSpeed > 0.05 else { continue }
                    var seed = UInt64(k + 1) &* 2654435761
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let jitter = Double((seed >> 33) % 1000) / 1000 - 0.5
                    let a = angle(born) + jitter * 0.3
                    let out = r + age * (40 + 30 * abs(jitter))
                    let pt = CGPoint(x: cx + out * cos(a), y: cy + out * sin(a))
                    let size = 2.6 * (1 - age / 0.9) + 0.6
                    context.fill(Path(ellipseIn: CGRect(x: pt.x - size / 2, y: pt.y - size / 2, width: size, height: size)),
                                 with: .color(Color.white.opacity((1 - age / 0.9) * 0.8 * appear * bornSpeed)))
                }
            }

            // Kometenschweif folgt der echten Bahn: schnell lang, langsam kurz, im Stand weg.
            for i in stride(from: 55, through: 1, by: -1) {
                let pt = onRing(angle(t - Double(i) * 0.006))
                let fade = 1 - Double(i) / 56
                let size = 2 + 7 * fade
                context.fill(Path(ellipseIn: CGRect(x: pt.x - size / 2, y: pt.y - size / 2, width: size, height: size)),
                             with: .color(Self.blue.opacity(0.55 * fade * fade * appear)))
            }
            // Schein und Kopf; beim Verschwinden glimmt der Punkt kurz auf und wird kleiner.
            let head = onRing(theta)
            let glowR = 30 + 26 * fadeK * (1 - fadeK) * 4
            let dotAlpha = min(max((t - 0.5) / 0.5, 0), 1) * gone
            context.fill(Path(ellipseIn: CGRect(x: head.x - glowR, y: head.y - glowR, width: glowR * 2, height: glowR * 2)),
                         with: .radialGradient(Gradient(colors: [Self.blue.opacity(0.85 * dotAlpha), Self.blue.opacity(0.25 * dotAlpha), Self.blue.opacity(0)]),
                                               center: head, startRadius: 0, endRadius: glowR))
            let d = 11 * (1 - 0.6 * fadeK)
            context.fill(Path(ellipseIn: CGRect(x: head.x - d / 2, y: head.y - d / 2, width: d, height: d)), with: .color(.white.opacity(dotAlpha)))
        }
    }
}

/// Das Startbild zerfällt über der Startseite in feinen Pixelstaub (Performance-Modus gewählt):
/// 90 Spalten, 1100 ms, die Zellen gehen von links nach rechts mit etwas Zufall weg und wehen leicht davon.
struct FineDustOverlay: View {
    let image: UIImage
    let done: () -> Void
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation) { tl in
                let t = min(tl.date.timeIntervalSince(start) / 1.1, 1)
                Canvas { ctx, size in
                    let cols = 90
                    let cell = size.width / CGFloat(cols)
                    let rows = Int(ceil(size.height / cell))
                    var seed: UInt64 = 42
                    func next() -> Double {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        return Double((seed >> 33) % 10_000) / 10_000
                    }
                    var keep = Path()
                    for r in 0..<rows {
                        for c in 0..<cols {
                            let delay = Double(c) / Double(cols) * 0.45 + next() * 0.3
                            let local = min(max((t - delay) / 0.25, 0), 1)
                            if local >= 1 { continue }
                            let dx = CGFloat(local * local) * cell * 6
                            let dy = -CGFloat(local * local) * cell * 3
                            let side = cell * CGFloat(1 - 0.5 * local)
                            keep.addRect(CGRect(x: CGFloat(c) * cell + dx, y: CGFloat(r) * cell + dy, width: side, height: side))
                        }
                    }
                    ctx.clip(to: keep)
                    ctx.draw(Image(uiImage: image), in: CGRect(origin: .zero, size: size))
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_150_000_000)
            done()
        }
    }
}

/// Ein Wort der Moduswahl im Startbild: weiß, aktiv 62 % / sonst 38 % Deckkraft, atmet um +30 % (2,6 s hin und zurück).
private struct ModeWord: View {
    let title: String
    let on: Bool
    @State private var up = false

    var body: some View {
        let base: Double = on ? 0.62 : 0.38
        let moving = animationsEnabled
        let extra: Double = moving ? (up ? 0.30 : 0) : 0.15
        Text(title).font(Fonts.ui(13, exact: true)).tracking(1.2).foregroundColor(.white)
            .opacity(min(1, base + extra))
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 16)
            .contentShape(Rectangle())
            .animation(moving ? .easeInOut(duration: 2.6).repeatForever(autoreverses: true) : nil, value: up)
            .onAppear { if moving { up = true } }
    }
}
