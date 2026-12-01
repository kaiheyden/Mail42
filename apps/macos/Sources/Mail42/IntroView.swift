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
            let halo = t < 6.4 ? 0 : 0.55 * (0.5 - 0.5 * cos((t - 6.4) / 1.4 * .pi))
            StartButton(label: spec.startLabel, text: text, accent: accent, halo: halo) { close() }
                .opacity(phase(t, 5.7, 0.7, ease: false))
                .offset(y: 10 * (1 - appear))
                .allowsHitTesting(t * 1000 >= Double(spec.durationMs))
                .position(x: 720, y: 743)

            Text(spec.footer)
                .font(Fonts.ui(13)).tracking(0.8).foregroundColor(Color(hex: "#8E9BC4"))
                .opacity(phase(t, 2.75, 0.88, ease: false))
                .frame(width: 1440)
                .position(x: 720, y: 800)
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

/// Der Start-Knopf des Intros: zart gefüllt in der Akzentfarbe, beim Überfahren kräftiger, mit pulsierendem Ring.
private struct StartButton: View {
    let label: String
    let text: Color
    let accent: Color
    let halo: Double
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Fonts.grotesk(14, .semibold)).tracking(2.2)
                .foregroundColor(text)
                .padding(.horizontal, 32)
                .frame(height: 46)
                .background(Capsule().fill(accent.opacity(hover ? 0.38 : 0.18)))
                .overlay(Capsule().stroke(accent, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .background(Capsule().stroke(accent, lineWidth: 1).padding(-7).opacity(halo))
        .accessibilityLabel(label)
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
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}
