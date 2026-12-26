import AppKit
import SwiftUI

private let glut = Color(hex: "#FF7A1A")
private let glutHell = Color(hex: "#FFB37A")

/// „Mails mit KI aufräumen“ (Kai, 06.12.2026): Feld in der schwarzen Leiste unter den Terminen, mit
/// orangem Schein wie bei Deep Thought. Gibt es gerade einen Vorschlag, steht er als zweite Zeile dabei.
/// Darunter leise „Letztes Aufräumen rückgängig“, solange es etwas zurückzunehmen gibt.
struct CleanupButton: View {
    @EnvironmentObject var app: AppModel
    @State private var hover = false

    var body: some View {
        let moving = app.playful && animationsEnabled
        VStack(alignment: .leading, spacing: 6) {
            Button { app.openCleanup(hint: app.cleanupHint) } label: {
                HStack(alignment: .center, spacing: 9) {
                    BigThoughtMark(size: 22, spin: moving)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mails mit KI aufräumen").font(Fonts.ui(12.5, .semibold)).foregroundColor(.white.opacity(0.94))
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Text(app.cleanupHint?.text ?? "Vorschläge für einen Zeitraum")
                            .font(Fonts.ui(11)).foregroundColor(app.cleanupHint == nil ? Color(hex: "#8A8A90") : glutHell)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { time in
                        // Der Schein atmet langsam; seriös steht er still.
                        let t: Double = time.date.timeIntervalSinceReferenceDate
                        let breathe: Double = moving ? 0.5 + 0.5 * Foundation.sin(t * 2 * Double.pi / 5.2) : 0.5
                        let strength: Double = (hover ? 0.75 : 0.45) + 0.25 * breathe
                        RoundedRectangle(cornerRadius: 11)
                            .fill(LinearGradient(colors: [Color(hex: "#1B120B"), Color(hex: "#0C0C0E")], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(glut.opacity(0.30 + 0.25 * strength), lineWidth: 1))
                            .shadow(color: glut.opacity(0.42 * strength), radius: 9 + 5 * breathe, x: 0, y: 0)
                    }
                )
                .contentShape(RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Die KI schlägt vor, was aus dem Eingang gelöscht oder einsortiert werden kann. Es passiert nichts ohne deine Bestätigung.")
            .accessibilityLabel("Mails mit KI aufräumen")

            if app.cleanupLast.count > 0 {
                Button { Task { await app.undoCleanup() } } label: {
                    Text("Letztes Aufräumen rückgängig").font(Fonts.ui(11.5)).foregroundColor(Color(hex: "#8A8A90"))
                        .padding(.horizontal, 11).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(app.cleanupLast.label)
            }
        }
    }
}

/// Der gelegentliche Vorschlag über der Mailliste, wenn es keine Leiste gibt.
struct CleanupHintStrip: View {
    let hint: CleanupHint
    let palette: Palette
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = palette
        HStack(spacing: 8) {
            Circle().fill(p.unreadDot).frame(width: 6, height: 6)
            Text(hint.text).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Aufräumen") { app.openCleanup(hint: hint) }
                .buttonStyle(.plain).font(Fonts.ui(12, .semibold)).foregroundColor(p.brand)
            Button { app.dismissCleanupHint() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundColor(p.textTertiary)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Später wieder vorschlagen")
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(p.surface)
    }
}

/// Der Ablauf: Zeitraum wählen, die KI sieht sich den Eingang an, Vorschläge bestätigen.
struct CleanupSheet: View {
    let from: Int64
    let to: Int64
    @EnvironmentObject var app: AppModel

    @State private var start = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var end = Date()
    @State private var preset = "30"
    /// Eigener Wunsch an Deep Thought (freiwillig), z. B. „Rechnungen in den Ordner Buchhaltung“.
    @State private var wish = ""
    @State private var loading = false
    @State private var plan: CleanupPlan?
    @State private var error: String?
    /// Entscheidung je Vorschlag (Schlüssel der Gruppe).
    @State private var action: [String: CleanupAction] = [:]
    @State private var folderKey: [String: String] = [:]
    @State private var folderName: [String: String] = [:]
    /// Einzelne Mails, die doch liegen bleiben sollen.
    @State private var skipped: Set<Int64> = []
    @State private var open: Set<String> = []
    /// Ordner je Konto zum Auswählen.
    @State private var targets: [Int64: [SidebarItem]] = [:]

    private static let presets: [(id: String, title: String)] = [
        ("7", "Letzte 7 Tage"), ("30", "Letzte 30 Tage"), ("90", "Letzte 3 Monate"), ("alt", "Älter als 3 Monate"), ("alles", "Alles"),
    ]

    var body: some View {
        let p = app.modePalette
        let counts = totals()
        DialogFrame(title: "Mails mit KI aufräumen", width: 640,
                    primary: plan == nil ? (loading ? nil : "Vorschläge holen") : (counts.all == 0 ? nil : "Aufräumen"),
                    primaryEnabled: !loading,
                    cancel: plan != nil && counts.all == 0 ? "Schließen" : "Abbrechen",
                    extra: plan != nil && !loading ? "Anderer Zeitraum" : nil,
                    onExtra: { plan = nil; error = nil },
                    onPrimary: { if plan == nil { ask() } else { apply() } },
                    onCancel: { app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                if loading {
                    thinking(p)
                } else if let plan {
                    result(plan, counts, p)
                } else {
                    question(p)
                }
            }
        }
        .onAppear {
            if from != 0 || to != 0 {
                start = Date(timeIntervalSince1970: TimeInterval(min(from, to)))
                end = Date(timeIntervalSince1970: TimeInterval(min(max(from, to), Int64(Date().timeIntervalSince1970))))
                preset = ""
                ask()
            }
        }
    }

    // ---------- Schritt 1: Zeitraum ----------

    @ViewBuilder
    private func question(_ p: Palette) -> some View {
        Text("Für welchen Zeitraum soll die KI den Eingang ansehen? Sie schlägt vor, was gelöscht, einsortiert oder liegen gelassen wird. Es passiert nichts, bevor du bestätigst. Markierte Mails sortiert es mit ein, kennzeichnet sie aber deutlich mit ⚑ Achtung.")
            .font(Fonts.ui(13)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            ForEach(Self.presets, id: \.id) { item in
                Button { choose(item.id) } label: {
                    Text(item.title).font(Fonts.ui(12.5, preset == item.id ? .semibold : .regular))
                        .foregroundColor(preset == item.id ? p.onAccent : p.textPrimary)
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(Capsule().fill(preset == item.id ? p.accent : p.surface))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        HStack(spacing: 14) {
            labeled("Von") {
                DatePicker("", selection: Binding(get: { start }, set: { start = $0; preset = "" }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.field)
            }
            labeled("Bis") {
                DatePicker("", selection: Binding(get: { end }, set: { end = $0; preset = "" }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.field)
            }
            Spacer(minLength: 0)
        }
        OnlyToSection()
        // Kai, 12.12.2026 (alle Plattformen): eigene Anweisungen in freiem Text.
        VStack(alignment: .leading, spacing: 6) {
            Text("Eigener Wunsch (freiwillig)").font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary)
            ZStack(alignment: .topLeading) {
                if wish.isEmpty {
                    Text("z. B. Rechnungen in den Ordner Buchhaltung, Newsletter von Zalando löschen …")
                        .font(Fonts.ui(13)).foregroundColor(p.textTertiary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $wish)
                    .font(Fonts.ui(13))
                    .scrollContentBackground(.hidden)
                    .frame(height: 64)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            Text("Deep Thought richtet sich danach und zeigt dir vorher alles zum Prüfen. Ordner legt es nicht neu an, es nimmt nur vorhandene.")
                .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).fixedSize(horizontal: false, vertical: true)
        }
        if let error {
            Text(error).font(Fonts.ui(13)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
        }
        if app.cleanupLast.count > 0 {
            HStack(spacing: 10) {
                Text("Zuletzt: \(app.cleanupLast.label)").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                Button("Rückgängig") {
                    app.sheet = nil
                    Task { await app.undoCleanup() }
                }
                .buttonStyle(.plain).font(Fonts.ui(12, .semibold)).foregroundColor(p.brand)
            }
            .padding(.top, 2)
        }
    }

    private func choose(_ id: String) {
        preset = id
        let now = Date(), cal = Calendar.current
        switch id {
        case "7": start = cal.date(byAdding: .day, value: -7, to: now) ?? now; end = now
        case "30": start = cal.date(byAdding: .day, value: -30, to: now) ?? now; end = now
        case "90": start = cal.date(byAdding: .day, value: -90, to: now) ?? now; end = now
        case "alt": start = Date(timeIntervalSince1970: 0); end = cal.date(byAdding: .day, value: -90, to: now) ?? now
        default: start = Date(timeIntervalSince1970: 0); end = now
        }
    }

    // ---------- Schritt 2: die KI denkt ----------

    private func thinking(_ p: Palette) -> some View {
        VStack(spacing: 14) {
            SparkMark(moving: true, working: true).frame(width: 54, height: 54)
            Text("Deep Thought sieht sich den Eingang an …").font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary)
            Text("Das dauert je nach Menge einen Moment. Noch wird nichts verändert.")
                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 46)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black))
        .environment(\.colorScheme, .dark)
    }

    // ---------- Schritt 3: Vorschläge ----------

    @ViewBuilder
    private func result(_ plan: CleanupPlan, _ counts: (delete: Int, file: Int, all: Int), _ p: Palette) -> some View {
        if plan.groups.isEmpty {
            Text(plan.note.isEmpty
                 ? "Die KI hat \(plan.checked) Mails angesehen und nichts gefunden, das weg kann. Der Eingang ist in diesem Zeitraum aufgeräumt."
                 : plan.note)
                .font(Fonts.ui(13.5)).foregroundColor(p.textPrimary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("\(plan.checked) Mails angesehen, \(plan.kept) bleiben nach Ansicht der KI liegen. Ändere, was nicht passt. Von: \(plan.source).")
                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            if !plan.note.isEmpty {
                Text(plan.note).font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(plan.groups, id: \.key) { group in
                        card(group, p)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            .frame(maxHeight: 420)
            Text(summary(counts)).font(Fonts.ui(12.5, .semibold)).foregroundColor(p.textPrimary)
        }
    }

    private func card(_ g: CleanupGroup, _ p: Palette) -> some View {
        let now = action[g.key] ?? g.action
        let shown = open.contains(g.key)
        let left = g.messageIds.filter { !skipped.contains($0) }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(g.title).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                Text(left == 1 ? "1 Mail" : "\(left) Mails").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                Spacer(minLength: 4)
                Text(g.accountName).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
            }
            if !g.reason.isEmpty {
                Text(g.reason).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                choice("Löschen", .delete, now, g, p, danger: true)
                choice("Einsortieren", .move, now, g, p)
                choice("Archiv", .archive, now, g, p)
                choice("Nichts tun", .keep, now, g, p)
                Spacer(minLength: 4)
                Button { if shown { open.remove(g.key) } else { open.insert(g.key) } } label: {
                    Text(shown ? "Mails verbergen" : "Mails zeigen").font(Fonts.ui(12)).foregroundColor(p.link).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if now == .move {
                HStack(spacing: 8) {
                    Text("nach").font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                    Menu {
                        // Vorschlag „neuer Ordner“ (Schlüssel „neu:…“): wird erst beim Aufräumen angelegt.
                        if g.folderKey.hasPrefix("neu:") {
                            Button(g.folderName) { folderKey[g.key] = g.folderKey; folderName[g.key] = g.folderName }
                            Divider()
                        }
                        ForEach(targets[g.accountId] ?? [], id: \.key) { f in
                            Button(String(repeating: "   ", count: Int(f.depth)) + f.title) {
                                folderKey[g.key] = f.key
                                folderName[g.key] = f.title
                            }
                        }
                    } label: {
                        Text(currentFolder(g).name.isEmpty ? "Ordner wählen" : currentFolder(g).name)
                    }
                    .frame(maxWidth: 260)
                }
            }
            if shown {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(zip(g.messageIds, g.lines)), id: \.0) { id, text in
                        Toggle(isOn: Binding(
                            get: { !skipped.contains(id) },
                            set: { on in if on { skipped.remove(id) } else { skipped.insert(id) } }
                        )) {
                            Text(text).font(Fonts.ui(12.5)).foregroundColor(p.textPrimary).lineLimit(1)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
        .opacity(now == .keep ? 0.62 : 1)
    }

    private func choice(_ title: String, _ value: CleanupAction, _ now: CleanupAction, _ g: CleanupGroup, _ p: Palette, danger: Bool = false) -> some View {
        let on = now == value
        return Button {
            action[g.key] = value
            if value == .move { Task { await loadTargets(g) } }
        } label: {
            Text(title).font(Fonts.ui(12.5, on ? .semibold : .regular))
                .foregroundColor(on ? (danger ? Color.white : p.onAccent) : p.textPrimary)
                .padding(.horizontal, 10).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? (danger ? p.danger : p.accent) : p.surfaceStrong))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func currentFolder(_ g: CleanupGroup) -> (key: String, name: String) {
        (folderKey[g.key] ?? g.folderKey, folderName[g.key] ?? g.folderName)
    }

    private func loadTargets(_ g: CleanupGroup) async {
        guard targets[g.accountId] == nil, let first = g.messageIds.first else { return }
        targets[g.accountId] = (try? await AppCore.run { try $0.moveTargets(messageId: first) }) ?? []
    }

    /// Was beim Bestätigen wirklich geschieht (Einsortieren ohne gewählten Ordner zählt nicht).
    private func choices() -> [CleanupChoice] {
        guard let plan else { return [] }
        return plan.groups.compactMap { g in
            let a = action[g.key] ?? g.action
            let ids = g.messageIds.filter { !skipped.contains($0) }
            let folder = currentFolder(g).key
            if a == .keep || ids.isEmpty || (a == .move && folder.isEmpty) { return nil }
            return CleanupChoice(messageIds: ids, action: a, folderKey: a == .move ? folder : "")
        }
    }

    private func totals() -> (delete: Int, file: Int, all: Int) {
        var d = 0, f = 0
        for c in choices() {
            if c.action == .delete { d += c.messageIds.count } else { f += c.messageIds.count }
        }
        return (d, f, d + f)
    }

    private func summary(_ c: (delete: Int, file: Int, all: Int)) -> String {
        if c.all == 0 { return "So bleibt alles, wie es ist." }
        var parts: [String] = []
        if c.delete > 0 { parts.append(c.delete == 1 ? "1 Mail in den Papierkorb" : "\(c.delete) Mails in den Papierkorb") }
        if c.file > 0 { parts.append(c.file == 1 ? "1 Mail einsortieren" : "\(c.file) Mails einsortieren") }
        return parts.joined(separator: ", ") + ". Lässt sich danach jederzeit zurücknehmen."
    }

    // ---------- Arbeit ----------

    private func ask() {
        let cal = Calendar.current
        let a = Int64(cal.startOfDay(for: min(start, end)).timeIntervalSince1970)
        let b = Int64((cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(start, end))) ?? end).timeIntervalSince1970) - 1
        loading = true; app.aiWorking = true
        error = nil
        Task {
            do {
                let w = wish.trimmingCharacters(in: .whitespacesAndNewlines)
                let found = try await AppCore.run { try $0.cleanupPlanWith(from: a, to: b, wish: w) }
                action = [:]; folderKey = [:]; folderName = [:]; skipped = []; open = []
                plan = found
                for g in found.groups where g.action == .move { await loadTargets(g) }
            } catch {
                Log.write("Aufräumen: \(error.text)")
                self.error = error.text
            }
            loading = false; app.aiWorking = false
        }
    }

    private func apply() {
        let list = choices()
        app.sheet = nil
        Task { await app.applyCleanup(list) }
    }
}


/// Das Logo von Deep Thought, „Funke“ (Kai, 11.12.2026): vierzackiger Stern mit orangem Verlauf
/// (#FFB25C innen, #E86F00 außen), kleiner Punkt oben rechts, pulsiert weich. Seriös: steht still.
struct SparkMark: View {
    let moving: Bool
    /// Während Deep Thought arbeitet, kreist der kleine Punkt um den Stern (Umlauf 1,4 s, kurzer Schweif).
    var working = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !working || !animationsEnabled)) { time in
            Canvas { ctx, size in
                let t = time.date.timeIntervalSinceReferenceDate
                // 0,55 bis 1 und zurück in 4,4 s (wie Android: 2,2 s hin, 2,2 s zurück).
                // Mac 19.12.2026: kein Dauer-Atmen mehr. Jeder Animationsschritt zeichnete das ganze Fenster neu
                // und nahm dem Scrollen die Bilder weg (gemessen auf Kais Mac). Bewegung nur, solange Deep Thought arbeitet.
                let breathe: Double = moving ? 1.0 : 0.85
                let r0 = Double(min(size.width, size.height)) / 2
                guard r0 > 0 else { return }
                let pulse = 0.9 + 0.12 * breathe
                let c = CGPoint(x: Double(size.width) * 0.46, y: Double(size.height) * 0.54)
                let r = r0 * 0.78 * pulse
                let glowR = r * 1.5
                ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - glowR, y: Double(c.y) - glowR, width: glowR * 2, height: glowR * 2)),
                         with: .radialGradient(Gradient(colors: [Color(hex: "#FF9A3C").opacity(0.30 * breathe), .clear]),
                                               center: c, startRadius: 0, endRadius: CGFloat(glowR)))
                let w = r * 0.24 * 0.35
                var star = Path()
                let cx = Double(c.x), cy = Double(c.y)
                star.move(to: CGPoint(x: cx, y: cy - r))
                star.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + w, y: cy - w))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + w, y: cy + w))
                star.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - w, y: cy + w))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - w, y: cy - w))
                star.closeSubpath()
                ctx.fill(star, with: .radialGradient(Gradient(colors: [Color(hex: "#FFB25C"), Color(hex: "#E86F00")]),
                                                     center: c, startRadius: 0, endRadius: CGFloat(r)))
                let dr = r0 * 0.13
                if working {
                    // Kai, 13.12.2026: Der Punkt zieht einen Kometenschweif mit Nebel hinter sich her (wie Android).
                    let head = -Double.pi / 4 + t.truncatingRemainder(dividingBy: 1.4) / 1.4 * 2 * Double.pi
                    SparkMark.comet(ctx, cx: cx, cy: cy, r0: r0, head: head)
                } else {
                    let dot = CGPoint(x: cx + r0 * 0.78, y: cy - r0 * 0.78)
                    ctx.fill(Path(ellipseIn: CGRect(x: Double(dot.x) - dr, y: Double(dot.y) - dr, width: dr * 2, height: dr * 2)),
                             with: .color(Color(hex: "#FF9A3C").opacity(0.55 + 0.45 * breathe)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

extension SparkMark {
    /// Schweif: 18 weiche Nebelwolken über 150° hinter dem Kopf (größer, dunkler, blasser, leicht nach außen),
    /// heller Kern aus 24 Punkten über 85°, Glühen um den Kopf, dann der Punkt selbst.
    static func comet(_ ctx: GraphicsContext, cx: Double, cy: Double, r0: Double, head: Double) {
        let reach = r0 * 0.78 * 1.4142 * 0.72
        let wob = head * 3
        let n = 18
        for k in stride(from: n, through: 1, by: -1) {
            let f = Double(k) / Double(n)
            let b = head - f * 150 * Double.pi / 180
            let d = reach * (1 + 0.12 * f) + r0 * 0.05 * f * Foundation.sin(wob + Double(k))
            let px = cx + d * Foundation.cos(b), py = cy + d * Foundation.sin(b)
            let rad = r0 * (0.12 + 0.36 * f)
            let col = Color(red: (255 + (194 - 255) * f) / 255, green: (194 + (65 - 194) * f) / 255, blue: (122 + (12 - 122) * f) / 255)
            let alpha = 0.06 + 0.46 * Foundation.pow(1 - f, 1.2)
            ctx.fill(Path(ellipseIn: CGRect(x: px - rad, y: py - rad, width: rad * 2, height: rad * 2)),
                     with: .radialGradient(Gradient(colors: [col.opacity(alpha), .clear]),
                                           center: CGPoint(x: px, y: py), startRadius: 0, endRadius: CGFloat(rad)))
        }
        for k in stride(from: 24, through: 1, by: -1) {
            let f = Double(k) / 24
            let b = head - f * 85 * Double.pi / 180
            let px = cx + reach * Foundation.cos(b), py = cy + reach * Foundation.sin(b)
            let rr = r0 * 0.12 * (1 - 0.7 * f)
            ctx.fill(Path(ellipseIn: CGRect(x: px - rr, y: py - rr, width: rr * 2, height: rr * 2)),
                     with: .color(Color(hex: "#FFC27A").opacity(0.8 * (1 - f))))
        }
        let hx = cx + reach * Foundation.cos(head), hy = cy + reach * Foundation.sin(head)
        let g = r0 * 0.34
        ctx.fill(Path(ellipseIn: CGRect(x: hx - g, y: hy - g, width: g * 2, height: g * 2)),
                 with: .radialGradient(Gradient(colors: [Color(hex: "#FFE7C2").opacity(0.75), Color(hex: "#FF9A3C").opacity(0.25), .clear]),
                                       center: CGPoint(x: hx, y: hy), startRadius: 0, endRadius: CGFloat(g)))
        let dr = r0 * 0.13
        ctx.fill(Path(ellipseIn: CGRect(x: hx - dr, y: hy - dr, width: dr * 2, height: dr * 2)), with: .color(Color(hex: "#FF9A3C")))
    }
}

/// Der Funke oben in der schwarzen Leiste: ein Klick klappt die KI-Funktionen auf (Aufräumen, Rückgängig,
/// Deep Thought). Ersetzt die große Karte „Mails mit KI aufräumen“ in der Seitenleiste. Nur mit bereiter KI.
struct AiSparkButton: View {
    /// Größe des Sterns (Titelleiste 22, Kopf der Mailliste 18).
    var size: CGFloat = 22
    /// Im Kopf der Mailliste: schlichter Knopf wie die Nachbarn.
    var inList = false
    @EnvironmentObject var app: AppModel
    @State private var open = false
    @State private var hover = false

    var body: some View {
        let on = app.settings.aiEnabled
        Button { open.toggle() } label: {
            if inList {
                // In der Mailliste genau wie „Mails holen“ und Sortieren: gleiche Größe, gleiche Höhe; grau,
                // solange die KI aus ist, orange, wenn sie an ist (Kai, 12.12.2026).
                Image(systemName: "sparkle").font(.system(size: 13))
                    .foregroundColor(on && app.aiReady ? Color(hex: "#E86F00") : app.modePalette.textSecondary)
                    .frame(width: 32, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(hover ? app.modePalette.hover : Color.clear))
                    .contentShape(Rectangle())
            } else {
                SparkMark(moving: app.playful && app.aiReady, working: app.aiWorking).frame(width: size, height: size)
                    .opacity(on ? 1 : 0.4)
                    .frame(width: size + 8, height: 28).contentShape(Rectangle())
            }
        }
        .onHover { hover = $0 }
        .buttonStyle(.plain)
        .help("Deep Thought: KI-Funktionen")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            let p = Palette(app.darkTheme)
            VStack(alignment: .leading, spacing: 2) {
                if app.aiReady {
                    row("Mail zusammenfassen", "text.alignleft", p) { app.askAi(reply: false) }
                    row("Antwort vorschlagen", "arrowshape.turn.up.left", p) { app.askAi(reply: true) }
                    row("Mails in Ordner sortieren …", "folder", p) { Task { await app.showFolderSort() } }
                    row("Mails mit KI aufräumen", "sparkles", p) { app.openCleanup(hint: app.cleanupHint) }
                    if let hint = app.cleanupHint, !hint.key.isEmpty {
                        Text(hint.text).font(Fonts.ui(12)).foregroundColor(Color(hex: "#E86F00"))
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 260, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 4)
                    }
                    if app.cleanupLast.count > 0 {
                        row("Letztes Aufräumen rückgängig", "arrow.uturn.backward", p) { Task { await app.undoCleanup() } }
                    }
                    row("Deep Thought fragen", "bubble.left", p) { app.openBigThought() }
                    Divider().padding(.vertical, 4)
                }
                Toggle(isOn: Binding(get: { app.settings.aiEnabled }, set: { _ in app.toggleAi() })) {
                    Text("KI eingeschaltet").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, 10).frame(height: 30)
            }
            .padding(8)
            .frame(minWidth: 240, alignment: .leading)
            .darkMenu()
        }
    }

    private func row(_ title: String, _ icon: String, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button { open = false; action() } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                Text(title).font(Fonts.ui(13))
                Spacer(minLength: 0)
            }
            .foregroundColor(p.textPrimary)
            .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


/// „Nur Mails an“ (Kai, 12.12.2026, Familienpostfach): je Konto mit mehreren Empfänger-Adressen die eigenen
/// anhaken. Die Wahl gilt sofort und bleibt gemerkt, auch für Deep Thought und den Reiter „An mich“.
struct OnlyToSection: View {
    @EnvironmentObject var app: AppModel
    @State private var lists: [(id: Int64, title: String, found: [AddressCount])] = []
    @State private var version = 0

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 6) {
            if !lists.isEmpty {
                Text("Nur Mails an").font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary)
                Text("Hak deine Adressen an. Mails an andere (z. B. die Familie) bleiben unberührt. Nichts angehakt = alle.")
                    .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).fixedSize(horizontal: false, vertical: true)
                ForEach(lists, id: \.id) { entry in
                    if lists.count > 1 {
                        Text(entry.title).font(Fonts.ui(12)).foregroundColor(p.textSecondary).padding(.top, 4)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(entry.found.prefix(12)), id: \.address) { a in
                                Button { toggle(entry.id, entry.found, a) } label: {
                                    Text("\(a.address) (\(a.count))").font(Fonts.ui(12.5, a.mine ? .semibold : .regular))
                                        .foregroundColor(a.mine ? p.onAccent : p.textPrimary)
                                        .padding(.horizontal, 11).frame(height: 28)
                                        .background(Capsule().fill(a.mine ? p.accent : p.surface))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(app.accountsVersion)-\(version)") { await load() }
    }

    private func load() async {
        var out: [(id: Int64, title: String, found: [AddressCount])] = []
        for sec in app.sections where sec.accountId != 0 {
            let id = sec.accountId
            let found = (try? await AppCore.run { try $0.recipientAddresses(accountId: id) }) ?? []
            if found.count >= 2 { out.append((id, sec.title, found)) }
        }
        lists = out
    }

    private func toggle(_ account: Int64, _ found: [AddressCount], _ a: AddressCount) {
        var now = found.filter(\.mine).map(\.address)
        if a.mine { now.removeAll { $0 == a.address } } else { now.append(a.address) }
        let list = now
        Task {
            _ = await AppCore.quiet("Eigene Adressen") { try $0.setMyAddresses(accountId: account, addresses: list) }
            version += 1
            app.mail.showItems()
        }
    }
}
