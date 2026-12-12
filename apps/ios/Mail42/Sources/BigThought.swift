import UIKit
import SwiftUI

// Big Thought (Kai, 03.12.2026): der Knopf oben rechts auf der Startseite öffnet einen KI-Chat im Vollbild.
// Beim Öffnen zerfällt der ganze Bildschirm in Pixel, die nach oben wegtreiben. Darunter liegt ein fast
// schwarzer Raum mit einem orangenen Nebel, der in der Mitte wabert. Antworten kommen vorerst von Claude oder
// der eigenen KI, je nachdem, was in den Einstellungen unter „KI“ gewählt ist (Kern: ai_chat).

private let ember = Color(hex: "#FF7A1A")
private let emberLight = Color(hex: "#FFB37A")

/// Ein Beitrag im Gespräch.
struct ThoughtLine: Identifiable, Equatable {
    let id = UUID()
    let fromMe: Bool
    let text: String
    /// Wer geantwortet hat („Claude“, „Eigene KI“), leer bei eigenen Fragen.
    var source = ""
    /// true = Fehlermeldung statt Antwort.
    var failed = false
    /// Big Thought möchte etwas tun, das du bestätigen musst (z. B. Mail senden). Leer = nichts.
    var action = ""
    var actionText = ""
    /// Schon mit Ja oder Nein beantwortet.
    var decided = false
}

@MainActor
final class BigThoughtModel: ObservableObject {
    static let shared = BigThoughtModel()

    @Published var lines: [ThoughtLine] = []
    @Published var draft = ""
    @Published var thinking = false

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking else { return }
        draft = ""
        lines.append(ThoughtLine(fromMe: true, text: text))
        let turns = lines.filter { !$0.failed }.map { AiChatTurn(fromMe: $0.fromMe, text: $0.text) }
        thinking = true
        Task {
            do {
                let answer = try await AppCore.run { try $0.aiChat(turns: turns) }
                lines.append(ThoughtLine(fromMe: false, text: answer.text, source: answer.note.isEmpty ? answer.source : "\(answer.source) · \(answer.note)",
                                         action: answer.action, actionText: answer.actionText))
                if Voice.shared.on { Voice.shared.speak(answer.text) }
            } catch {
                Log.write("Big Thought: \(error.text)")
                lines.append(ThoughtLine(fromMe: false, text: error.text, failed: true))
            }
            thinking = false
        }
    }

    /// Antwort auf die Rückfrage („Ja, ausführen“ oder „Nein“). Erst bei Ja wird gesendet oder geändert.
    func decide(_ line: ThoughtLine, yes: Bool) {
        guard let index = lines.firstIndex(where: { $0.id == line.id }), !lines[index].decided, !thinking else { return }
        lines[index].decided = true
        guard yes else {
            lines.append(ThoughtLine(fromMe: false, text: "Gut, ich lasse es. Es wurde nichts gesendet oder geändert."))
            return
        }
        let action = line.action
        thinking = true
        Task {
            do {
                let result = try await AppCore.run { try $0.aiConfirm(action: action) }
                lines.append(ThoughtLine(fromMe: false, text: result))
                AppModel.shared.afterBigThought(action)
            } catch {
                Log.write("Big Thought ausführen: \(error.text)")
                lines.append(ThoughtLine(fromMe: false, text: error.text, failed: true))
            }
            thinking = false
        }
    }

    /// Nur für Testbilder: ein kurzes Beispielgespräch ohne echte KI.
    func showExample() {
        lines = [
            ThoughtLine(fromMe: true, text: "Was steht diese Woche bei mir an?"),
            ThoughtLine(fromMe: false, text: "Drei Dinge: Anna Schmidt wartet auf das Angebot für die Videoüberwachung, die Rechnung 2026-11873 von Elektro Großhandel Süd ist offen, und Donnerstag um 10 Uhr ist die Baubesprechung Neubau Kita.", source: "Beispiel"),
            ThoughtLine(fromMe: true, text: "Schreib Anna kurz, dass das Angebot bis Freitag kommt."),
            ThoughtLine(fromMe: false, text: "Ich habe einen Entwurf angelegt.", source: "Beispiel · Postfach",
                        action: "{}", actionText: "Mail jetzt senden an Anna Schmidt, Betreff „AW: Angebot Videoüberwachung Lagerhalle“."),
        ]
    }
}

// ---------- Knopf ----------

/// Das Zeichen: ein kleiner glühender Kern, darum ein schräger Ring, auf dem ein weißer Funke kreist.
struct BigThoughtMark: View {
    var size: CGFloat = 22
    var spin = true
    /// Kai 12.12.2026 (wie Android b2f9918): während Big Thought arbeitet, kreist der Punkt schneller
    /// (Umlauf 1,4 s) mit kleinem Schweif. `follow` hängt sich an das laufende Gespräch.
    var working = false
    var follow = false
    @ObservedObject private var talk = BigThoughtModel.shared

    var body: some View {
        let busy = working || (follow && talk.thinking)
        TimelineView(.animation(paused: !(spin || busy) || !animationsEnabled)) { time in
            Canvas { context, canvas in
                let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                let r = canvas.width / 2
                let tilt = -24.0 * Double.pi / 180
                let period = busy ? 1.4 : 2.4
                let angle = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 2 * .pi
                func onRing(_ a: Double) -> CGPoint {
                    let x = Double(r) * 0.92 * cos(a), y = Double(r) * 0.36 * sin(a)
                    return CGPoint(x: c.x + CGFloat(x * cos(tilt) - y * sin(tilt)), y: c.y + CGFloat(x * sin(tilt) + y * cos(tilt)))
                }
                let behind = sin(angle) < 0
                func spark() {
                    if busy {
                        // Kurzer Schweif hinter dem Punkt.
                        for k in 1...3 {
                            let t = onRing(angle - Double(k) * 0.25)
                            let d = r * 0.09
                            context.fill(Path(ellipseIn: CGRect(x: t.x - d, y: t.y - d, width: d * 2, height: d * 2)),
                                         with: .color(ember.opacity(0.4 / Double(k))))
                        }
                    }
                    let s = onRing(angle)
                    var glow = context
                    glow.addFilter(.blur(radius: r * 0.18))
                    glow.fill(Path(ellipseIn: CGRect(x: s.x - r * 0.15, y: s.y - r * 0.15, width: r * 0.3, height: r * 0.3)), with: .color(.white.opacity(0.45)))
                    context.fill(Path(ellipseIn: CGRect(x: s.x - r * 0.11, y: s.y - r * 0.11, width: r * 0.22, height: r * 0.22)),
                                 with: .color(.white.opacity(behind ? 0.55 : 1)))
                }
                if behind { spark() }
                // Glut um den Kern
                var halo = context
                // Nur ein Hauch Glut um den Kern (Kai, 04.12.2026: vorher zu viel oranger Nebel).
                halo.addFilter(.blur(radius: r * 0.16))
                halo.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.36, y: c.y - r * 0.36, width: r * 0.72, height: r * 0.72)), with: .color(ember.opacity(0.28)))
                // Ring
                var ring = Path()
                for i in 0...48 {
                    let p = onRing(Double(i) / 48 * 2 * .pi)
                    if i == 0 { ring.move(to: p) } else { ring.addLine(to: p) }
                }
                context.stroke(ring, with: .color(.white.opacity(0.3)), lineWidth: max(0.7, r * 0.05))
                // Kern
                let core = CGRect(x: c.x - r * 0.3, y: c.y - r * 0.3, width: r * 0.6, height: r * 0.6)
                context.fill(Path(ellipseIn: core), with: .radialGradient(
                    Gradient(colors: [Color(hex: "#FFE2C2"), ember, Color(hex: "#C2410C")]),
                    center: CGPoint(x: core.midX - r * 0.08, y: core.midY - r * 0.08), startRadius: 0, endRadius: r * 0.34))
                if !behind { spark() }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Oben rechts auf der Startseite, wo früher der Panik-Schalter saß.
struct BigThoughtButton: View {
    /// Groß links im Kopf der Startseite.
    var large = false
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p
    @State private var hover = false

    var body: some View {
        if large {
            // Startseite (Kai, 05.12.2026): nur der Schriftzug, etwas eingerückt, umgeben von einem warmen
            // Nebel wie um ein schwarzes Loch, der sich langsam dreht und wabert. Seriös: steht still.
            Button { app.openBigThought() } label: {
                if p.dark {
                    Text("Big Thought").font(Fonts.ui(15, .semibold)).tracking(0.3)
                        .foregroundColor(.white.opacity(hover ? 1 : 0.92))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(BlackHoleMist(moving: app.playful).padding(.horizontal, -34).padding(.vertical, -10))
                        .contentShape(Rectangle())
                } else {
                    // Hell (Kai 11.12.2026): kein Nebel, sondern ein oranger Kreis, der lebt; Schrift dunkel.
                    HStack(spacing: 9) {
                        OrangeOrb(moving: app.playful, size: 22)
                        Text("Big Thought").font(Fonts.ui(15, .semibold)).tracking(0.3)
                            .foregroundColor(Color(hex: "#2A1406"))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(FullTap())
            .onHover { hover = $0 }
            .padding(.leading, 22)
            .help("Big Thought: mit der KI sprechen (Claude oder eigene KI)")
            .accessibilityLabel("Big Thought öffnen")
        } else {
            Button { app.openBigThought() } label: {
                HStack(spacing: 6) {
                    BigThoughtMark(size: 18)
                    Text("Big Thought").font(Fonts.ui(11.5, .semibold)).foregroundColor(emberLight)
                }
                .padding(.leading, 5).padding(.trailing, 10).frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(hover ? 0.08 : 0.0)))
                .overlay(Capsule().stroke(ember.opacity(hover ? 0.45 : 0.22), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(FullTap())
            .onHover { hover = $0 }
            .padding(.leading, 4)
            .help("Big Thought: mit der KI sprechen (Claude oder eigene KI)")
            .accessibilityLabel("Big Thought öffnen")
        }
    }
}

/// Heller Modus: ein oranger Kreis statt Nebel. Er atmet leise, ein heller Lichtfleck wandert langsam
/// um ihn herum, außen ein weicher Schein. Seriös: steht still.
struct OrangeOrb: View {
    let moving: Bool
    var size: CGFloat = 22

    var body: some View {
        TimelineView(.animation(paused: !moving || !animationsEnabled)) { time in
            let t: Double = moving && animationsEnabled ? time.date.timeIntervalSinceReferenceDate : 0
            let breathe: Double = 0.5 + 0.5 * Foundation.sin(t * 2 * Double.pi / 3.2)
            let ang: Double = (t / 6).truncatingRemainder(dividingBy: 1) * 2 * Double.pi - Double.pi * 0.75
            let hx: Double = 0.5 + 0.28 * Foundation.cos(ang)
            let hy: Double = 0.5 + 0.28 * Foundation.sin(ang)
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: "#FF7A1A").opacity(0.35 + 0.15 * breathe), .clear],
                                         center: .center, startRadius: size * 0.3, endRadius: size * 0.95))
                    .frame(width: size * 2, height: size * 2)
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: "#FFC27A"), Color(hex: "#FF7A1A"), Color(hex: "#C2410C")],
                                         center: UnitPoint(x: hx, y: hy), startRadius: 0, endRadius: size * 0.75))
                    .frame(width: size, height: size)
                    .scaleEffect(0.94 + 0.08 * breathe)
            }
            .frame(width: size, height: size)
        }
        .allowsHitTesting(false)
    }
}

/// Der Nebel um den Schriftzug (wie Android): ein flaches, gekipptes Ringfeld aus weichen Schwaden in
/// Orange und Bernstein, das sich langsam dreht; innen ein dunkler Kern, der das Licht schluckt; vorn
/// heller als hinten, dazu ein feiner Lichtbogen am Rand.
struct BlackHoleMist: View {
    let moving: Bool
    /// Heller Hintergrund: der dunkle Kern wirkte dort wie ein grauer Fleck (Kai 11.12.2026).
    var light = false

    var body: some View {
        TimelineView(.animation(paused: !moving || !animationsEnabled)) { time in
            Canvas { ctx, size in
                let t: Double = moving ? time.date.timeIntervalSinceReferenceDate : 0
                BlackHoleMist.draw(ctx, size: size, t: t, moving: moving, light: light)
            }
        }
        // Weich nach außen auslaufen lassen, sonst sieht man den Rand des Zeichenfelds als Kasten.
        .mask(EllipticalGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black.opacity(0.85), location: 0.55),
                                         .init(color: .clear, location: 1)],
                                 center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
        .allowsHitTesting(false)
    }

    private static func pt(_ c: CGPoint, _ x: Double, _ y: Double, _ tilt: Double) -> CGPoint {
        let ct: Double = Foundation.cos(tilt), st: Double = Foundation.sin(tilt)
        return CGPoint(x: Double(c.x) + x * ct - y * st, y: Double(c.y) + x * st + y * ct)
    }

    private static func circle(_ p: CGPoint, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: Double(p.x) - r, y: Double(p.y) - r, width: r * 2, height: r * 2))
    }

    static func draw(_ ctx: GraphicsContext, size: CGSize, t: Double, moving: Bool, light: Bool = false) {
        let w = Double(size.width), h = Double(size.height)
        let spin: Double = (t / 26).truncatingRemainder(dividingBy: 1) * 360 + (moving ? 0 : 40)
        let breathe: Double = moving ? 0.875 + 0.125 * Foundation.sin(t * 2 * Double.pi / 7.6) : 0.9
        let c = CGPoint(x: w / 2, y: h / 2)
        let rx: Double = (w - 52) * 0.62
        let ry: Double = (h - 36) * 0.95
        let emberC = Color(hex: "#FF7A1A"), amber = Color(hex: "#FFB347"), deep = Color(hex: "#C2410C")
        let core = Path(ellipseIn: CGRect(x: w / 2 - rx * 0.9, y: h / 2 - ry * 0.75, width: rx * 1.8, height: ry * 1.5))
        let coreStops: [Gradient.Stop] = [.init(color: .black.opacity(0.65), location: 0),
                                          .init(color: .black.opacity(0.32), location: 0.55),
                                          .init(color: .clear, location: 1)]
        let lightStops: [Gradient.Stop] = [.init(color: emberC.opacity(0.30), location: 0),
                                           .init(color: amber.opacity(0.20), location: 0.55),
                                           .init(color: .clear, location: 1)]
        ctx.fill(core, with: .radialGradient(Gradient(stops: light ? lightStops : coreStops), center: c, startRadius: 0, endRadius: CGFloat(rx * 0.9)))
        let haze = Path(ellipseIn: CGRect(x: w / 2 - rx * 1.1, y: h / 2 - ry * 0.9, width: rx * 2.2, height: ry * 1.8))
        let hazeColors: [Color] = [emberC.opacity((light ? 0.26 : 0.10) * breathe), amber.opacity(light ? 0.14 : 0.05), .clear]
        ctx.fill(haze, with: .radialGradient(Gradient(colors: hazeColors), center: c, startRadius: 0, endRadius: CGFloat(rx * 1.1)))
        let tilt: Double = -8.0 * Double.pi / 180
        var mist = ctx
        mist.addFilter(.blur(radius: 2))
        for i in 0..<14 {
            let di = Double(i)
            let ang: Double = (spin + di * 360 / 14) * Double.pi / 180
            let wob: Double = 1 + 0.12 * Foundation.sin((spin * 3 + di * 77) * Double.pi / 180)
            let x: Double = rx * wob * Foundation.cos(ang)
            let y: Double = ry * 0.55 * wob * Foundation.sin(ang)
            let p = pt(c, x, y, tilt)
            let front: Double = min(1, max(0.15, 0.55 + 0.45 * Foundation.sin(ang)))
            let size5: Double = Double((i * 37) % 5) / 5
            let rr: Double = (h - 36) * (1.0 + 0.35 * size5) * (0.9 + 0.1 * breathe)
            let col: Color = i % 3 == 0 ? emberC : (i % 3 == 1 ? amber : deep)
            let colors: [Color] = [col.opacity((light ? 0.48 : 0.26) * front * breathe), .clear]
            mist.fill(circle(p, rr), with: .radialGradient(Gradient(colors: colors), center: p, startRadius: 0, endRadius: CGFloat(rr)))
        }
        var arc = Path()
        for j in 0...40 {
            let th: Double = (spin * 1.4 + Double(j) * 4.5) * Double.pi / 180
            let x: Double = rx * 0.98 * Foundation.cos(th)
            let y: Double = ry * 0.5 * Foundation.sin(th)
            let q = pt(c, x, y, tilt)
            if j == 0 { arc.move(to: q) } else { arc.addLine(to: q) }
        }
        let arcColors: [Color] = [.clear, (light ? emberC : amber).opacity((light ? 0.85 : 0.55) * breathe), .clear]
        ctx.stroke(arc, with: .linearGradient(Gradient(colors: arcColors),
                                              startPoint: CGPoint(x: w / 2 - rx, y: h / 2), endPoint: CGPoint(x: w / 2 + rx, y: h / 2)),
                   style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }
}

// ---------- Nebel ----------

/// Orangener Nebel, der langsam wabert. Beim Nachdenken schneller und heller.
struct ThoughtNebula: View {
    let thinking: Bool

    var body: some View {
        TimelineView(.animation(paused: !animationsEnabled)) { time in
            Canvas { context, size in
                let t = time.date.timeIntervalSinceReferenceDate * (thinking ? 2.4 : 1)
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let base = Double(min(size.width, size.height))
                context.addFilter(.blur(radius: CGFloat(base * 0.09)))
                context.blendMode = .plusLighter
                let blobs: [(Color, Double, Double, Double, Double)] = [
                    (Color(hex: "#FF5A00"), 0.34, 0.21, 0.17, 0.0),
                    (Color(hex: "#FF8A1F"), 0.27, 0.13, 0.23, 1.7),
                    (Color(hex: "#FFB347"), 0.19, 0.29, 0.11, 3.1),
                    (Color(hex: "#E03A00"), 0.3, 0.17, 0.31, 4.4),
                    (Color(hex: "#FFD08A"), 0.12, 0.37, 0.19, 5.2),
                ]
                let glow = thinking ? 0.62 : 0.42
                for (color, radius, sx, sy, phase) in blobs {
                    let wobble = 1 + 0.12 * sin(t * 0.9 + phase * 2)
                    let r = CGFloat(base * radius * wobble * (thinking ? 1.08 : 1))
                    let x = c.x + CGFloat(base * 0.13 * sin(t * sx + phase))
                    let y = c.y + CGFloat(base * 0.1 * cos(t * sy + phase * 1.3))
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.82, width: r * 2, height: r * 1.64)),
                                 with: .radialGradient(Gradient(colors: [color.opacity(glow), color.opacity(0)]),
                                                       center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// ---------- Vollbild ----------

struct BigThoughtView: View {
    @ObservedObject var model: BigThoughtModel
    @EnvironmentObject var app: AppModel
    @FocusState private var focused: Bool
    @ObservedObject private var voice = Voice.shared

    var body: some View {
        ZStack {
            Color(hex: "#050506").ignoresSafeArea()
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height) * 0.78
                ThoughtNebula(thinking: model.thinking)
                    .frame(width: side, height: side)
                    .opacity(model.lines.isEmpty ? 1 : 0.55)
                    .position(x: geo.size.width / 2, y: geo.size.height * (model.lines.isEmpty ? 0.44 : 0.4))
                    .animation(.easeInOut(duration: 0.8), value: model.lines.isEmpty)
            }
            VStack(spacing: 0) {
                topBar
                conversation
                footer
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { Voice.shared.load(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focused = true } }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()
            BigThoughtMark(size: 20, working: model.thinking)
            Text("BIG THOUGHT").font(Fonts.ui(12, .semibold)).tracking(3).foregroundColor(.white.opacity(0.85))
            Spacer()
        }
        .overlay(alignment: .trailing) {
          HStack(spacing: 8) {
            // Lautsprecher: Big Thought liest die Antworten vor (wie Android/Mac).
            Button { Voice.shared.toggle() } label: {
                Image(systemName: voice.on ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(voice.on ? Color(hex: "#FF9A3C") : .white.opacity(0.6))
                    .frame(width: 34, height: 28)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                    .contentShape(Capsule())
            }
            .buttonStyle(FullTap())
            .accessibilityLabel(voice.on ? "Vorlesen aus" : "Vorlesen an")
            Button { Voice.shared.stop(); app.back() } label: {
                HStack(spacing: 6) {
                    Text("Schließen").font(Fonts.ui(12))
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(.white.opacity(0.6))
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .contentShape(Capsule())
            }
            .buttonStyle(FullTap())
                      }
          .padding(.trailing, 18)
        }
        .frame(height: 52)
        .padding(.top, 4)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(model.lines) { line in
                        lineView(line).id(line.id)
                    }
                    if model.thinking {
                        Text("…").font(Fonts.ui(22, .light)).foregroundColor(emberLight.opacity(0.8)).id("thinking")
                    }
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, 28).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            .onChange(of: model.lines.count) { _ in
                guard let last = model.lines.last?.id else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func lineView(_ line: ThoughtLine) -> some View {
        if line.fromMe {
            HStack {
                Spacer(minLength: 80)
                Text(line.text).font(Fonts.ui(14.5)).foregroundColor(.white.opacity(0.92))
                    .textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.08)))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !line.text.isEmpty {
                    Text(line.text).font(Fonts.ui(15)).lineSpacing(5)
                        .foregroundColor(line.failed ? Color(hex: "#FF8A7A") : .white.opacity(0.9))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !line.action.isEmpty { confirmCard(line) }
                if !line.source.isEmpty {
                    Text(line.source).font(Fonts.ui(11.5)).foregroundColor(.white.opacity(0.4))
                }
            }
            .padding(.trailing, 60)
        }
    }

    /// Rückfrage, bevor Big Thought etwas sendet, löscht oder verschiebt.
    private func confirmCard(_ line: ThoughtLine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                BigThoughtMark(size: 16, spin: false)
                Text("Big Thought fragt nach").font(Fonts.ui(12, .semibold)).foregroundColor(emberLight)
            }
            Text(line.actionText).font(Fonts.ui(14)).foregroundColor(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            if line.decided {
                Text("Beantwortet").font(Fonts.ui(12)).foregroundColor(.white.opacity(0.4))
            } else {
                HStack(spacing: 8) {
                    Button { model.decide(line, yes: true) } label: {
                        Text("Ja, ausführen").font(Fonts.ui(13, .semibold)).foregroundColor(.black)
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(ember))
                    }
                    .buttonStyle(FullTap())
                    Button { model.decide(line, yes: false) } label: {
                        Text("Nein").font(Fonts.ui(13)).foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(FullTap())
                }
                .disabled(model.thinking)
            }
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(ember.opacity(0.35), lineWidth: 1))
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Text(model.thinking ? "Big Thought denkt nach …" : model.lines.isEmpty ? "Big Thought wartet auf deine Frage." : "Big Thought hört zu.")
                .font(Fonts.ui(13)).italic().foregroundColor(.white.opacity(0.5))
                .animation(.easeOut(duration: 0.2), value: model.thinking)
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    if model.draft.isEmpty {
                        Text("Frag Big Thought …").font(Fonts.ui(14.5)).foregroundColor(.white.opacity(0.35)).allowsHitTesting(false)
                    }
                    TextField("", text: $model.draft)
                        .textFieldStyle(.plain).font(Fonts.ui(14.5)).foregroundColor(.white)
                        .focused($focused)
                        .onSubmit { model.send() }
                }
                .padding(.leading, 20)
                Button { model.send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundColor(.black)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(ember))
                        .shadow(color: ember.opacity(0.55), radius: 8)
                }
                .buttonStyle(FullTap())
                .disabled(model.thinking || model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(model.thinking || model.draft.trimmingCharacters(in: .whitespaces).isEmpty ? 0.55 : 1)
                .padding(.trailing, 6)
                            }
            .frame(height: 46)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
            .frame(maxWidth: 720)
            .padding(.horizontal, 28)
        }
        .padding(.bottom, 12)
    }
}

