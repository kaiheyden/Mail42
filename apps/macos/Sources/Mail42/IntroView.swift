import AppKit
import SwiftUI

/// Startbildschirm „42“: Sterne, ein Ring, Zahlen rattern und bleiben bei 42 stehen. Danach erscheint
/// der Start-Knopf dort, wo eben der Balken lief; das Intro bleibt stehen, bis jemand ihn drückt.
/// Enter, Leertaste oder Esc starten jederzeit (siehe AppModel.handleKey). Texte und Farben kommen
/// aus dem Kern, damit Windows und Mac dasselbe zeigen.
struct IntroView: View {
    let spec: IntroSpec
    let finished: () -> Void

    @State private var start = Date()
    @State private var digits = "00"
    @State private var closing = false

    var body: some View {
        let text = Color(hex: spec.text)
        let accent = Color(hex: spec.accent)
        ZStack {
            Color(hex: spec.background)
            GeometryReader { geo in
                // Alles auf einer festen Zeichenfläche (1440 × 900), die sich an die Fenstergröße anpasst.
                let scale = min(geo.size.width / 1440, geo.size.height / 900)
                TimelineView(.animation(paused: !animationsEnabled)) { context in
                    let t = animationsEnabled ? context.date.timeIntervalSince(start) : 10
                    ZStack(alignment: .topLeading) {
                        Stars(time: t, scale: scale, size: geo.size)
                        stage(t: t, text: text, accent: accent)
                            .frame(width: 1440, height: 900, alignment: .topLeading)
                            .scaleEffect(scale, anchor: .topLeading)
                            .offset(x: (geo.size.width - 1440 * scale) / 2, y: (geo.size.height - 900 * scale) / 2)
                    }
                }
            }
            TimelineView(.animation(paused: !animationsEnabled)) { context in
                let t = animationsEnabled ? context.date.timeIntervalSince(start) : 10
                Text(spec.startHint)
                    .font(Fonts.ui(12)).foregroundColor(Color(hex: "#8E9BC4"))
                    .opacity(phase(t, 5.7, 0.7, ease: false))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 28).padding(.bottom, 24)
            }
            .allowsHitTesting(false)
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

            // Punkt kreist
            ZStack {
                Circle().fill(RadialGradient(colors: [ringBlue.opacity(0.7), ringBlue.opacity(0)], center: .center, startRadius: 0, endRadius: 22))
                    .frame(width: 44, height: 44)
                Circle().fill(Color.white).frame(width: 12, height: 12)
            }
            .offset(y: -175)
            .rotationEffect(.degrees(max(t - 0.5, 0) / 6 * 360))
            .opacity(phase(t, 0.5, 0.75, ease: false))
            .position(x: 720, y: 400)

            // Die Zahl springt herein
            let pop = phase(t, 0.38, 0.9)
            let settle = phase(t, 1.28, 0.6, ease: false)
            Text(digits)
                .font(Fonts.grotesk(168, .bold)).tracking(-6.7)
                .foregroundColor(text)
                .scaleEffect(t < 1.28 ? 0.6 + 0.46 * pop : 1.06 - 0.06 * settle)
                .opacity(phase(t, 0.38, 0.9, ease: false))
                .position(x: 720, y: 388)

            // Schriftzug, Satz, Balken, Fußzeile
            Text(spec.wordmark)
                .font(Fonts.grotesk(30, .medium)).tracking(9.6)
                .foregroundColor(text)
                .opacity(phase(t, 2, 1, ease: false))
                .position(x: 725, y: 520 + 14 * (1 - phase(t, 2, 1)))
            Text(spec.tagline)
                .font(Fonts.ui(19, .light)).foregroundColor(Color(hex: "#C9D3F2"))
                .opacity(phase(t, 2.38, 1, ease: false))
                .frame(width: 1440)
                .position(x: 720, y: 690 + 14 * (1 - phase(t, 2.38, 1)))
            ZStack(alignment: .leading) {
                Rectangle().fill(ringBlue.opacity(0.18))
                Rectangle().fill(accent).frame(width: 200 * phase(t, 2.5, 3.1, ease: false))
            }
            .frame(width: 200, height: 2)
            // Der Balken ist voll: Er macht dem Start-Knopf Platz.
            .opacity(phase(t, 2.38, 0.62, ease: false) * (1 - phase(t, 5.6, 0.3, ease: false)))
            .position(x: 720, y: 743)

            // Der Start-Knopf erscheint dort, wo eben noch der Balken lief.
            let appear = phase(t, 5.7, 0.7)
            // Das Leuchten atmet langsam zwischen 0,4 und 1 (mal 0,8).
            let halo = appear * 0.8 * (t < 6.4 ? 0.4 : 0.4 + 0.6 * (0.5 - 0.5 * cos((t - 6.4) / 1.6 * .pi)))
            StartButton(label: spec.startLabel, text: text, accent: accent, halo: halo) { close() }
                .opacity(phase(t, 5.7, 0.7, ease: false))
                .offset(y: 10 * (1 - appear))
                .allowsHitTesting(t * 1000 >= Double(spec.durationMs))
                .position(x: 720, y: 743)

            Text(spec.footer)
                .font(Fonts.ui(13)).tracking(0.8).foregroundColor(Color(hex: "#8E9BC4"))
                .opacity(phase(t, 2.75, 0.88, ease: false))
                .frame(width: 1440)
                .position(x: 720, y: 814)
        }
    }

    private func run() async {
        start = Date()
        if animationsEnabled {
            // Gut anderthalb Sekunden rattern zufällige Zahlen, dann steht die Antwort.
            try? await Task.sleep(nanoseconds: 380_000_000)
            for _ in 0..<34 {
                digits = String(Int.random(in: 10..<100))
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        digits = spec.answer
    }

    private func close() {
        if closing { return }
        closing = true
        finished()
    }
}

/// Der Start-Knopf des Intros: kräftiger Verlauf in der Akzentfarbe, oben ein feiner Lichtrand, rechts ein weißer
/// Kreis mit Pfeil. Dahinter atmet ein weiches Leuchten; beim Überfahren wächst der Knopf ein wenig.
private struct StartButton: View {
    let label: String
    let text: Color
    let accent: Color
    let halo: Double
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let warm = Self.warm(accent)
        Button(action: action) {
            HStack(spacing: 20) {
                Text(label)
                    .font(Fonts.grotesk(17, .bold)).tracking(4)
                    .foregroundColor(.white)
                ZStack {
                    Circle().fill(Color.white)
                    Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold)).foregroundColor(accent)
                }
                .frame(width: 42, height: 42)
            }
            .padding(.leading, 32).padding(.trailing, 8)
            .frame(height: 58)
            .background(Capsule().fill(LinearGradient(colors: [accent, warm], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(Capsule().stroke(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .contentShape(Capsule())
            .scaleEffect(hover ? 1.05 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .background(
            Ellipse()
                .fill(RadialGradient(colors: [accent.opacity(0.59), accent.opacity(0.2), accent.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 190))
                .frame(width: 440, height: 150)
                .opacity(halo)
                .allowsHitTesting(false)
        )
        .accessibilityLabel(label)
    }

    /// Das warme Ende des Verlaufs, wie unter Windows aus der Akzentfarbe abgeleitet.
    private static func warm(_ color: Color) -> Color {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .systemRed
        return Color(.sRGB, red: min(1, c.redComponent + 25 / 255), green: min(1, c.greenComponent + 105 / 255),
                     blue: min(1, c.blueComponent + 50 / 255), opacity: 1)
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
