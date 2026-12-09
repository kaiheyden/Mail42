import SwiftUI
import UIKit

/// Text in der Schrift der App (Inter), mit der eingestellten Schriftgröße.
struct T: View {
    let text: String
    var size: CGFloat = 15
    var color: Color?
    var weight: Font.Weight = .regular
    var lines: Int? = nil
    var tracking: CGFloat = 0

    init(_ text: String, size: CGFloat = 15, color: Color? = nil, weight: Font.Weight = .regular, lines: Int? = nil, tracking: CGFloat = 0) {
        self.text = text
        self.size = size
        self.color = color
        self.weight = weight
        self.lines = lines
        self.tracking = tracking
    }

    @Environment(\.palette) private var p

    var body: some View {
        Text(text)
            .font(Fonts.ui(size, weight))
            .tracking(tracking)
            .foregroundColor(color ?? p.text)
            .lineLimit(lines)
            .truncationMode(.tail)
    }
}

/// Kleine Überschrift in Großbuchstaben, wie im Leitstand („WICHTIG“).
struct Caps: View {
    let text: String
    var color: Color?
    init(_ text: String, color: Color? = nil) { self.text = text; self.color = color }
    @Environment(\.palette) private var p
    var body: some View {
        Text(text.uppercased())
            .font(Fonts.ui(11, .semibold)).tracking(1.2)
            .foregroundColor(color ?? p.text2)
            .lineLimit(1)
    }
}

/// Runder Knopf: gefüllt oder nur umrandet.
struct Pill: View {
    let text: String
    var filled = false
    var icon: String?
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .medium)) }
                Text(text).font(Fonts.ui(13.5, .medium)).lineLimit(1)
            }
            .foregroundColor(filled ? p.onAccent : p.text)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(filled ? p.accent : Color.clear))
            .overlay(Capsule().stroke(filled ? Color.clear : p.separator, lineWidth: 1))
        }
        .buttonStyle(FullTap())
    }
}

/// Schlanker Schalter (Kai: nicht so fett, dezentes Hellblau).
struct SlimToggleStyle: ToggleStyle {
    @Environment(\.palette) private var p
    func makeBody(configuration: Configuration) -> some View {
        let on = p.dark ? Color(hex: "#7FA8E0") : Color(hex: "#9CC3F5")
        HStack {
            configuration.label
            Spacer(minLength: 12)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? on : p.separator).frame(width: 36, height: 20)
                Circle().fill(Color.white).frame(width: 14, height: 14).padding(.horizontal, 3)
            }
            .animation(.easeOut(duration: 0.16), value: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

/// Kurzname des Anbieters aus der Adresse: „GMAIL“, „OUTLOOK“, sonst der Name vor der Endung.
func providerName(_ email: String) -> String {
    guard let at = email.lastIndex(of: "@") else { return "" }
    let domain = email[email.index(after: at)...].lowercased()
    if domain == "gmail.com" || domain == "googlemail.com" { return "GMAIL" }
    if ["outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de"].contains(domain) { return "OUTLOOK" }
    if domain == "icloud.com" || domain == "me.com" { return "ICLOUD" }
    let parts = domain.split(separator: ".")
    return parts.count >= 2 ? String(parts[parts.count - 2]).uppercased() : domain.uppercased()
}

/// Hauptfarbe eines Anbieterzeichens (für das Leuchten der gewählten Kontokarte).
func brandColor(_ brand: String, account: Account) -> Color {
    switch brand {
    case "google": return Color(hex: "#4285F4")
    case "microsoft": return Color(hex: "#00A4EF")
    case "strato": return Color(hex: "#FF8800")
    case "klug": return Color(hex: "#E30613")
    default: return Color(hex: account.color)
    }
}

/// Dezentes, farbiges Zeichen des Anbieters ohne Kreis und Hintergrund (Kai: Kreise wirken billig).
/// Eigenes Logo hat Vorrang; ohne Konto das Mail42-Zeichen.
struct ProviderMark: View {
    let account: Account?
    var size: CGFloat = 26
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let a = account, !a.logo.isEmpty, let img = UIImage(contentsOfFile: a.logo) {
            Image(uiImage: img).resizable().scaledToFit().frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        } else {
            let brand: String = {
                guard let a = account else { return "" }
                if let b = model.brands[a.id], !b.isEmpty { return b }
                switch providerName(a.email) {
                case "GMAIL": return "google"
                case "OUTLOOK": return "microsoft"
                default: return ""
                }
            }()
            switch brand {
            case "google": GoogleG().frame(width: size, height: size)
            case "microsoft": MicrosoftSquares().frame(width: size, height: size)
            case "strato": BrandLetter(letter: "S", color: Color(hex: "#FF8800"), size: size)
            case "klug": BrandLetter(letter: "K", color: Color(hex: "#E30613"), size: size)
            default:
                if let a = account {
                    BrandLetter(letter: String(a.label.prefix(1)).uppercased(), color: Color(hex: a.color), size: size)
                } else {
                    Mail42Mark().frame(width: size, height: size)
                }
            }
        }
    }
}

private struct BrandLetter: View {
    let letter: String
    let color: Color
    let size: CGFloat
    var body: some View {
        Text(letter).font(.system(size: size * 0.92, weight: .black)).foregroundColor(color)
            .frame(width: size, height: size)
    }
}

/// Vierfarbiges „G“ aus Bögen.
struct GoogleG: View {
    var body: some View {
        Canvas { ctx, sz in
            let w = min(sz.width, sz.height)
            let stroke = w * 0.2
            let r = (w - stroke) / 2
            let c = CGPoint(x: w / 2, y: w / 2)
            func arc(_ from: Double, _ sweep: Double, _ hex: String) {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(from + sweep), clockwise: false)
                ctx.stroke(p, with: .color(Color(hex: hex)), lineWidth: stroke)
            }
            arc(0, 45, "#4285F4")
            arc(45, 90, "#34A853")
            arc(135, 70, "#FBBC05")
            arc(205, 115, "#EA4335")
            ctx.fill(Path(CGRect(x: w / 2, y: w / 2 - stroke / 2, width: w / 2, height: stroke)), with: .color(Color(hex: "#4285F4")))
        }
    }
}

struct MicrosoftSquares: View {
    var body: some View {
        Canvas { ctx, sz in
            let w = min(sz.width, sz.height)
            let g = w * 0.08
            let q = (w - g) / 2
            ctx.fill(Path(CGRect(x: 0, y: 0, width: q, height: q)), with: .color(Color(hex: "#F25022")))
            ctx.fill(Path(CGRect(x: q + g, y: 0, width: q, height: q)), with: .color(Color(hex: "#7FBA00")))
            ctx.fill(Path(CGRect(x: 0, y: q + g, width: q, height: q)), with: .color(Color(hex: "#00A4EF")))
            ctx.fill(Path(CGRect(x: q + g, y: q + g, width: q, height: q)), with: .color(Color(hex: "#FFB900")))
        }
    }
}

/// Das Brief-Zeichen aus dem App-Icon, klein: feiner oranger Ring mit Punkt, darin ein Briefumschlag.
struct Mail42Mark: View {
    var body: some View {
        Canvas { ctx, sz in
            let w = min(sz.width, sz.height)
            let c = CGPoint(x: w / 2, y: w / 2)
            let r = w * 0.44
            let orange = Color(hex: "#FFB05A")
            let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.stroke(ring, with: .color(Color(hex: "#40FF8A1F")), lineWidth: w * 0.11)
            ctx.stroke(ring, with: .color(orange), lineWidth: w * 0.045)
            let env = Color(hex: "#58B4FF")
            let bw = w * 0.46, bh = w * 0.32, sw = w * 0.06
            let tl = CGPoint(x: c.x - bw / 2, y: c.y - bh / 2)
            ctx.stroke(Path(roundedRect: CGRect(x: tl.x, y: tl.y, width: bw, height: bh), cornerRadius: sw), with: .color(env), lineWidth: sw)
            var flap = Path()
            flap.move(to: CGPoint(x: tl.x + sw, y: tl.y + sw))
            flap.addLine(to: CGPoint(x: c.x, y: c.y + bh * 0.12))
            flap.addLine(to: CGPoint(x: tl.x + bw - sw, y: tl.y + sw))
            ctx.stroke(flap, with: .color(env), style: StrokeStyle(lineWidth: sw, lineCap: .round, lineJoin: .round))
            let a = -Double.pi / 4
            let d = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
            let dr = w * 0.075
            ctx.fill(Path(ellipseIn: CGRect(x: d.x - dr, y: d.y - dr, width: 2 * dr, height: 2 * dr)), with: .color(orange))
        }
    }
}

/// Die „42“ mit Umlaufbahn. Während Deep Thought arbeitet, kreist ein Lichtpunkt und es glüht leicht.
struct OrbitLogo: View {
    let active: Bool
    var size: CGFloat = 30
    var color: Color?
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        let tint = color ?? p.text
        TimelineView(.animation(paused: !active || !animationsEnabled)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let turn = active ? (t / 1.6).truncatingRemainder(dividingBy: 1) : 0.12
            let breathe = 0.775 + 0.225 * sin(t / 0.9 * .pi)
            ZStack {
                if active {
                    Circle().fill(RadialGradient(colors: [p.brand.opacity(0.42 * breathe), p.brand.opacity(0.12 * breathe), .clear],
                                                 center: .center, startRadius: 0, endRadius: size * 0.95))
                        .frame(width: size * 1.9, height: size * 1.9)
                }
                Canvas { ctx, sz in
                    let r = min(sz.width, sz.height) / 2 - 2
                    let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                               with: .color(tint.opacity(active ? 0.12 : 0.28)), lineWidth: 1)
                    let a = turn * 2 * .pi - .pi / 2
                    let d = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    ctx.fill(Path(ellipseIn: CGRect(x: d.x - 2.6, y: d.y - 2.6, width: 5.2, height: 5.2)), with: .color(p.brand))
                }
                .frame(width: size, height: size)
                Text("42").font(Fonts.grotesk(size * 0.36, .bold)).foregroundColor(tint)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onTapGesture(perform: action)
    }
}

/// Kleiner Markier-Kreis: leer ein feiner Ring, markiert ein roter Punkt mit sanft pulsierendem Hof.
struct SelectDot: View {
    let checked: Bool
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful

    var body: some View {
        TimelineView(.animation(paused: !checked || !playful || !animationsEnabled)) { tl in
            let pulse = checked && playful ? (tl.date.timeIntervalSinceReferenceDate / 1.3).truncatingRemainder(dividingBy: 1) : 0
            ZStack {
                if pulse > 0 {
                    Circle().fill(p.danger.opacity(0.35 * (1 - pulse))).frame(width: 9 * (1 + 0.9 * pulse), height: 9 * (1 + 0.9 * pulse))
                }
                Circle().stroke(p.text3.opacity(checked ? 0 : 0.55), lineWidth: 1.2).frame(width: 9, height: 9)
                Circle().fill(p.danger).frame(width: 9, height: 9).scaleEffect(checked ? 1 : 0.01)
            }
            .frame(width: 14, height: 14)
            .animation(Motion.spec, value: checked)
        }
    }
}

/// „3 markiert“, bei 42 mit der Antwort auf alles.
func markedText(_ n: Int, playful: Bool) -> String { n == 42 && playful ? "42 markiert · die Antwort" : "\(n) markiert" }

/// Graue Platzhalter in Form der Mailzeilen, über die ein sanfter Lichtschimmer läuft.
struct PlaceholderRows: View {
    var count = 7
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful

    var body: some View {
        TimelineView(.animation(paused: !playful || !animationsEnabled)) { tl in
            let shift = playful ? (tl.date.timeIntervalSinceReferenceDate / 1.3).truncatingRemainder(dividingBy: 1) * 3 - 1 : -1
            VStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    if i > 0 { Rectangle().fill(p.separator).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<3, id: \.self) { j in
                            GeometryReader { geo in
                                let w = geo.size.width
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(LinearGradient(colors: [p.text.opacity(0.07), p.text.opacity(0.13), p.text.opacity(0.07)],
                                                         startPoint: UnitPoint(x: shift - 0.5, y: 0), endPoint: UnitPoint(x: shift + 0.5, y: 0)))
                                    .frame(width: w * ([0.42, 0.7, 0.9][j] - Double(i % 3) * 0.06))
                            }
                            .frame(height: j == 0 ? 13 : 10)
                        }
                    }
                    .padding(.leading, 32).padding(.trailing, 20).padding(.vertical, 15)
                }
            }
        }
    }
}

/// Weicher oranger Schein in der oberen rechten Ecke (Vorlage: das Glühen im Leitstand); atmet im Panik-Modus.
struct OrangeHalo: View {
    var phase: Double = 0
    @Environment(\.playful) private var playful

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playful || !animationsEnabled)) { tl in
            let a: Double = {
                guard playful && animationsEnabled else { return 0.35 }
                let x = (tl.date.timeIntervalSinceReferenceDate / 9 + phase).truncatingRemainder(dividingBy: 1) * 9
                switch x {
                case ..<1.2: return 0
                case ..<4.2: return (x - 1.2) / 3
                case ..<5.2: return 1 - 0.2 * (x - 4.2)
                case ..<8.4: return 0.8 * (1 - (x - 5.2) / 3.2)
                default: return 0
                }
            }()
            GeometryReader { geo in
                let r = min(geo.size.height * 0.95, geo.size.width * 0.55)
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: "#FF8A1F").opacity(0.24 * a), Color(hex: "#FF8A1F").opacity(0.08 * a), .clear],
                                         center: .center, startRadius: 0, endRadius: r))
                    .frame(width: 2 * r, height: 2 * r)
                    .position(x: geo.size.width * 0.86, y: geo.size.height * 0.08)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Zerfällt in kleine Pixel, die nach oben rechts wehen (Löschen im Panik-Modus).
struct Dissolve: ViewModifier {
    let active: Bool
    @State private var started: Date?
    @Environment(\.palette) private var p

    func body(content: Content) -> some View {
        content
            .opacity(started == nil ? 1 : 0)
            .overlay {
                if let started {
                    GeometryReader { geo in
                        TimelineView(.animation) { tl in
                            Canvas { ctx, _ in
                                let t = min(max(tl.date.timeIntervalSince(started) / 0.6, 0), 1)
                                var seed: UInt64 = 7
                                func next() -> Double {
                                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                                    return Double((seed >> 33) % 10_000) / 10_000
                                }
                                let w = Double(geo.size.width), h = Double(geo.size.height)
                                for _ in 0..<220 {
                                    let x0 = next() * w, y0 = next() * h
                                    let dx = 30 + next() * 90, dy = -(10 + next() * 50)
                                    let delay = (x0 / w) * 0.35
                                    let local = min(max((t - delay) / (1 - delay), 0), 1)
                                    let side = 1.5 + next() * 2
                                    ctx.fill(Path(CGRect(x: x0 + dx * local, y: y0 + dy * local * local, width: side, height: side)),
                                             with: .color(p.text2.opacity((1 - local) * 0.9)))
                                }
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .onChange(of: active) { on in if on { started = Date() } }
            .onAppear { if active { started = Date() } }
    }
}

extension View {
    func dissolve(_ active: Bool) -> some View { modifier(Dissolve(active: active)) }
}

/// Meldung unten am Rand, wahlweise mit Knopf („Rückgängig“).
struct ToastView: View {
    let toast: Toast
    let close: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text).font(Fonts.ui(14)).foregroundColor(.white).lineLimit(3)
            Spacer(minLength: 0)
            if let action = toast.action {
                Button {
                    toast.onAction?()
                    close()
                } label: {
                    Text(action).font(Fonts.ui(14, .semibold)).foregroundColor(Color(hex: "#9DBBFF"))
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: "#1C1C1E")))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .padding(.horizontal, 14)
    }
}

/// Kopfzeile einfacher Seiten: Zurück, Titel, rechts etwas Eigenes.
struct ScreenBar<Trailing: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium)).foregroundColor(p.text)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            Text(title).font(Fonts.ui(18, .semibold)).foregroundColor(p.text).lineLimit(1)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 4)
        .frame(height: 52)
    }
}

extension ScreenBar where Trailing == EmptyView {
    init(title: String, onBack: @escaping () -> Void) {
        self.title = title
        self.onBack = onBack
        self.trailing = { EmptyView() }
    }
}

/// Schlichter Knopf ohne Systemrahmen, aber mit voller Tippfläche: bei `.plain` zählen nur die gemalten
/// Pixel (beim Zurück-Pfeil also fast nichts), deshalb musste man oft mehrmals tippen (Kai 09.12.2026).
struct FullTap: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}
