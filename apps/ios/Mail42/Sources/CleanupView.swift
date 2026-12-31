import SwiftUI

/// „Mails mit KI aufräumen“ wie auf Android: Zeitraum wählen, Deep Thought sieht sich den Eingang an,
/// Vorschläge je Gruppe bestätigen (Einsortieren mit Ordnerwahl, Löschen, Archiv, Nichts tun),
/// einzelne Mails abwählbar. Es passiert nichts ohne Bestätigung; danach lässt sich alles zurücknehmen.
struct CleanupView: View {
    let from: Int64
    let to: Int64
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var start = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var end = Date()
    @State private var preset = "30"
    // Kai 12.12.2026: eigener Wunsch in Worten, zusätzlich zu Deep Thoughts eigenen Vorschlägen.
    @State private var wish = ""
    @State private var loading = false
    @State private var plan: CleanupPlan?
    @State private var error: String?
    @State private var action: [String: CleanupAction] = [:]
    @State private var folderKey: [String: String] = [:]
    @State private var folderName: [String: String] = [:]
    @State private var skipped: Set<Int64> = []
    @State private var open: Set<String> = []
    @State private var targets: [Int64: [SidebarItem]] = [:]

    private let glut = Color(hex: "#FF7A1A")
    private let presets: [(String, String)] = [("7", "7 Tage"), ("30", "30 Tage"), ("90", "3 Monate"), ("alt", "Älter als 3 Monate"), ("alles", "Alles")]

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: "Mails mit KI aufräumen", onBack: goBack)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if loading { thinking } else if let shown = plan { proposals(shown) } else { range }
                }
                .padding(.horizontal, 16).padding(.bottom, 20)
            }
            if !loading { bottom }
        }
        .background(p.background.ignoresSafeArea())
        .swipeBack(goBack)
        .task {
            if from != 0 || to != 0 {
                start = Date(timeIntervalSince1970: TimeInterval(min(from, to)))
                end = min(Date(timeIntervalSince1970: TimeInterval(max(from, to))), Date())
                preset = ""
                await ask(min(from, to), max(from, to))
            }
        }
    }

    private func goBack() {
        if plan != nil && !loading { plan = nil; error = nil } else { app.back() }
    }

    // ---------------------------------------------------------------- Zeitraum

    @ViewBuilder
    private var range: some View {
        T("Für welchen Zeitraum soll Deep Thought den Eingang ansehen? Es schlägt vor, was gelöscht, einsortiert oder liegen gelassen wird. Es passiert nichts, bevor du bestätigst. Markierte Mails sortiert es mit ein, kennzeichnet sie aber deutlich mit ⚑ Achtung.",
          size: 14, color: p.text2)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(presets, id: \.0) { item in Pill(text: item.1, filled: preset == item.0) { choose(item.0) } }
            }
        }
        .padding(.top, 16)
        HStack(spacing: 12) {
            dateBox("Von", $start)
            dateBox("Bis", $end)
        }
        .padding(.top, 16)
        OnlyToSection()
        T("Eigener Wunsch (freiwillig)", size: 13, color: p.text2, weight: .medium)
            .padding(.top, 20).padding(.bottom, 6)
        ZStack(alignment: .topLeading) {
            if wish.isEmpty {
                T("z. B. „Rechnungen in den Ordner Buchhaltung, Newsletter von Zalando löschen, alles von der Telekom archivieren“",
                  size: 14, color: p.text3)
            }
            TextField("", text: Binding(get: { wish }, set: { wish = String($0.prefix(1500)) }), axis: .vertical)
                .font(Fonts.ui(15))
                .foregroundColor(p.text)
                .tint(p.brand)
                .lineLimit(3...8)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.separator, lineWidth: 1))
        T("Deep Thought richtet sich danach und zeigt dir vorher alles zum Prüfen. Neue Ordner legt es erst an, wenn du zustimmst.",
          size: 12.5, color: p.text3)
            .padding(.top, 6)
        if let error { T(error, size: 14, color: p.danger).padding(.top, 14) }
        if app.cleanupLast.count > 0 {
            HStack {
                T("Zuletzt: \(app.cleanupLast.label)", size: 13, color: p.text2)
                Spacer()
                Button("Rückgängig") { app.back(); app.undoCleanup() }
                    .font(Fonts.ui(14, .semibold)).foregroundColor(p.brand)
            }
            .padding(.top, 18)
        }
    }

    private func dateBox(_ label: String, _ value: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            T(label, size: 12, color: p.text3)
            DatePicker("", selection: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; preset = "" }),
                       in: ...Date(), displayedComponents: [.date])
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "de_DE"))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
    }

    private func choose(_ id: String) {
        preset = id
        let now = Date()
        let cal = Calendar.current
        let old = Date(timeIntervalSince1970: 0)
        switch id {
        case "7": start = cal.date(byAdding: .day, value: -7, to: now)!; end = now
        case "30": start = cal.date(byAdding: .day, value: -30, to: now)!; end = now
        case "90": start = cal.date(byAdding: .day, value: -90, to: now)!; end = now
        case "alt": start = old; end = cal.date(byAdding: .day, value: -90, to: now)!
        default: start = old; end = now
        }
    }

    private var thinking: some View {
        VStack(spacing: 0) {
            BigThoughtMark(size: 64, working: true)
            T("Deep Thought sieht sich den Eingang an …", size: 15, weight: .semibold).padding(.top, 16)
            T("Das dauert je nach Menge einen Moment. Noch wird nichts verändert.", size: 13, color: p.text2)
                .multilineTextAlignment(.center).padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.black))
        .padding(.top, 20)
    }

    // ---------------------------------------------------------------- Vorschläge

    @ViewBuilder
    private func proposals(_ shown: CleanupPlan) -> some View {
        if shown.groups.isEmpty {
            T(shown.note.isEmpty ? "Deep Thought hat \(shown.checked) Mails angesehen und nichts gefunden, das weg kann. Der Eingang ist in diesem Zeitraum aufgeräumt." : shown.note,
              size: 15).padding(.top, 8)
        } else {
            T("\(shown.checked) Mails angesehen, \(shown.kept) bleiben liegen. Jede Karte ist eine Gruppe: Die Zahl sagt, wie viele Mails dazugehören, „Mails zeigen“ listet sie. Ändere, was nicht passt. Von: \(shown.source).", size: 13, color: p.text2)
            if !shown.note.isEmpty { T(shown.note, size: 12.5, color: p.text3).padding(.top, 4) }
            VStack(spacing: 10) {
                ForEach(shown.groups, id: \.key) { g in groupCard(g) }
            }
            .padding(.vertical, 12)
        }
    }

    private func current(_ g: CleanupGroup) -> CleanupAction { action[g.key] ?? g.action }
    private func folderOf(_ g: CleanupGroup) -> (String, String) { (folderKey[g.key] ?? g.folderKey, folderName[g.key] ?? g.folderName) }

    private func groupCard(_ g: CleanupGroup) -> some View {
        let now = current(g)
        let left = g.messageIds.filter { !skipped.contains($0) }.count
        let shownMails = open.contains(g.key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                T(g.title, size: 15.5, color: now == .keep ? p.text3 : p.text, weight: .semibold, lines: 1)
                T(left == 1 ? "1 Mail" : "\(left) Mails", size: 13, color: now == .delete ? p.danger : p.text2, weight: .semibold)
            }
            T(g.accountName, size: 12, color: p.text3, lines: 1)
            if !g.reason.isEmpty { T(g.reason, size: 13.5, color: p.text2).padding(.top, 4) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("Einsortieren", now == .move, p.brand) { set(g, .move) }
                    chip("Löschen", now == .delete, p.danger) { set(g, .delete) }
                    chip("Archiv", now == .archive, p.brand) { set(g, .archive) }
                    chip("Nichts tun", now == .keep, Color(hex: "#6E6E74")) { set(g, .keep) }
                }
            }
            .padding(.top, 10)
            if now == .move {
                let folder = folderOf(g).1
                Menu {
                    let list = targets[g.accountId] ?? []
                    if list.isEmpty { Text("Ordner werden geladen …") }
                    ForEach(list, id: \.key) { f in
                        Button(String(repeating: "    ", count: Int(f.depth)) + f.title) {
                            folderKey[g.key] = f.key
                            folderName[g.key] = f.title
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        T("nach", size: 14, color: p.text2)
                        T(folder.isEmpty ? "Ordner wählen" : folder, size: 14.5, color: folder.isEmpty ? p.brand : p.text, weight: .medium, lines: 1)
                        Image(systemName: "chevron.down").font(.system(size: 11)).foregroundColor(p.text3)
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
                }
                .padding(.top, 10)
            }
            Button(shownMails ? "Mails verbergen" : "Mails zeigen") {
                if shownMails { open.remove(g.key) } else { open.insert(g.key) }
            }
            .font(Fonts.ui(13.5)).foregroundColor(p.link).padding(.vertical, 8).padding(.top, 2)
            if shownMails {
                ForEach(Array(zip(g.messageIds, g.lines).enumerated()), id: \.offset) { _, pair in
                    let id = pair.0
                    let line = pair.1
                    let on = !skipped.contains(id)
                    Button {
                        if on { skipped.insert(id) } else { skipped.remove(id) }
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 5).fill(on ? p.brand : Color.clear)
                                RoundedRectangle(cornerRadius: 5).stroke(on ? p.brand : p.text3, lineWidth: 1.5)
                                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white) }
                            }
                            .frame(width: 20, height: 20)
                            T(line, size: 13.5, color: on ? p.text : p.text3, lines: 2)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.surface))
    }

    private func chip(_ text: String, _ on: Bool, _ color: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(text).font(Fonts.ui(14, on ? .semibold : .regular)).foregroundColor(on ? .white : p.text).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? color : p.background))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? color : p.separator, lineWidth: 1))
        }
    }

    private func set(_ g: CleanupGroup, _ a: CleanupAction) {
        Haptics.tap()
        action[g.key] = a
        if a == .move { Task { await loadTargets(g) } }
    }

    private func choices() -> [CleanupChoice] {
        (plan?.groups ?? []).compactMap { g in
            let a = current(g)
            let ids = g.messageIds.filter { !skipped.contains($0) }
            let folder = folderOf(g).0
            if a == .keep || ids.isEmpty || (a == .move && folder.isEmpty) { return nil }
            return CleanupChoice(messageIds: ids, action: a, folderKey: a == .move ? folder : "")
        }
    }

    // ---------------------------------------------------------------- Unten

    private var bottom: some View {
        let list = plan != nil ? choices() : []
        let deleteCount = list.filter { $0.action == .delete }.reduce(0) { $0 + $1.messageIds.count }
        let fileCount = list.filter { $0.action != .delete }.reduce(0) { $0 + $1.messageIds.count }
        let active = plan == nil || !list.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            if let shown = plan, !shown.groups.isEmpty {
                let parts = [deleteCount > 0 ? (deleteCount == 1 ? "1 Mail in den Papierkorb" : "\(deleteCount) Mails in den Papierkorb") : "",
                             fileCount > 0 ? (fileCount == 1 ? "1 Mail einsortieren" : "\(fileCount) Mails einsortieren") : ""].filter { !$0.isEmpty }
                T(parts.isEmpty ? "So bleibt alles, wie es ist." : parts.joined(separator: ", ") + ". Lässt sich danach zurücknehmen.", size: 13, color: p.text2)
            }
            Button {
                if plan == nil { Task { await askRange() } }
                else if list.isEmpty { app.back() }
                else { app.applyCleanup(list) }
            } label: {
                Text(plan == nil ? "Vorschläge holen" : (list.isEmpty ? "Schließen" : applyLabel(deleteCount, fileCount)))
                    .font(Fonts.ui(15.5, .semibold)).foregroundColor(active ? .white : p.text)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 14).fill(active ? glut : p.surface))
            }
        }
        .padding(16)
        .background(p.background)
    }

    /// Kai 12.12.2026 (wie Android 22e0595): auf dem Knopf steht genau, was passiert.
    private func applyLabel(_ deleteCount: Int, _ fileCount: Int) -> String {
        let parts = [deleteCount > 0 ? "\(deleteCount) löschen" : "", fileCount > 0 ? "\(fileCount) einsortieren" : ""].filter { !$0.isEmpty }
        return parts.isEmpty ? "Aufräumen" : parts.joined(separator: " · ")
    }

    // ---------------------------------------------------------------- Kern

    private func loadTargets(_ g: CleanupGroup) async {
        if targets[g.accountId] != nil { return }
        guard let first = g.messageIds.first else { return }
        targets[g.accountId] = (await AppCore.quiet("Ordner") { try $0.moveTargets(messageId: first) }) ?? []
    }

    private func askRange() async {
        let cal = Calendar.current
        let lo = cal.startOfDay(for: min(start, end))
        let hi = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(start, end)))!
        await ask(Int64(lo.timeIntervalSince1970), Int64(hi.timeIntervalSince1970) - 1)
    }

    private func ask(_ a: Int64, _ b: Int64) async {
        loading = true
        error = nil
        let w = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let found = try await AppCore.run { try $0.cleanupPlanWith(from: a, to: b, wish: w) }
            action = [:]; folderKey = [:]; folderName = [:]; skipped = []; open = []
            plan = found
            for g in found.groups where g.action == .move { await loadTargets(g) }
        } catch {
            self.error = error.text.isEmpty ? "Die KI hat nicht geantwortet." : error.text
        }
        loading = false
    }
}


/// Der Funke von Deep Thought (wie Android BigThoughtMark und Mac SparkMark): vierzackiger Stern mit Glut und
/// kleinem Punkt oben rechts. Während Deep Thought arbeitet, kreist der Punkt (Umlauf 1,4 s, kurzer Schweif).
struct SparkMark: View {
    var moving = true
    var working = false
    /// Grau, solange die KI aus ist (Kai 12.12.2026).
    var off = false

    var body: some View {
        TimelineView(.animation(paused: !(moving || working) || !animationsEnabled)) { time in
            Canvas { ctx, size in
                let t = time.date.timeIntervalSinceReferenceDate
                let breathe: Double = moving ? 0.775 + 0.225 * Foundation.sin(t * Double.pi / 2.2) : 0.85
                let r0 = Double(min(size.width, size.height)) / 2
                guard r0 > 0 else { return }
                let hot = off ? Color(white: 0.55) : Color(hex: "#FF9A3C")
                let inner = off ? Color(white: 0.7) : Color(hex: "#FFB25C")
                let outer = off ? Color(white: 0.45) : Color(hex: "#E86F00")
                let pulse = 0.9 + 0.12 * breathe
                let c = CGPoint(x: Double(size.width) * 0.46, y: Double(size.height) * 0.54)
                let r = r0 * 0.78 * pulse
                let glowR = r * 1.5
                if !off {
                    ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - glowR, y: Double(c.y) - glowR, width: glowR * 2, height: glowR * 2)),
                             with: .radialGradient(Gradient(colors: [hot.opacity(0.30 * breathe), .clear]),
                                                   center: c, startRadius: 0, endRadius: CGFloat(glowR)))
                }
                let w = r * 0.24 * 0.35
                let cx = Double(c.x), cy = Double(c.y)
                var star = Path()
                star.move(to: CGPoint(x: cx, y: cy - r))
                star.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + w, y: cy - w))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + w, y: cy + w))
                star.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - w, y: cy + w))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - w, y: cy - w))
                star.closeSubpath()
                ctx.fill(star, with: .radialGradient(Gradient(colors: [inner, outer]), center: c, startRadius: 0, endRadius: CGFloat(r)))
                let dr = r0 * 0.13
                if working {
                    // Kai 13.12.2026 (wie Android 8ce3cdd): der Punkt zieht einen Kometenschweif mit Nebel.
                    let orbit = r0 * 0.82
                    let head = -Double.pi / 4 + t.truncatingRemainder(dividingBy: 1.4) / 1.4 * 2 * Double.pi
                    let wob = head * 3
                    func circle(_ x: Double, _ y: Double, _ rad: Double) -> Path {
                        Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
                    }
                    // Nebel: weiche Wolken, hinter dem Punkt größer, dunkler und blasser, leicht nach außen treibend.
                    let n = 18
                    for k in stride(from: n, through: 1, by: -1) {
                        let f = Double(k) / Double(n)
                        let b = head - f * 150 * Double.pi / 180
                        let d = orbit * (1 + 0.12 * f) + r0 * 0.05 * f * Foundation.sin(wob + Double(k))
                        let px = cx + d * Foundation.cos(b), py = cy + d * Foundation.sin(b)
                        let rad = r0 * (0.12 + 0.36 * f)
                        // Von #FFC27A zu #C2410C
                        let col = Color(red: (255 + (194 - 255) * f) / 255, green: (194 + (65 - 194) * f) / 255, blue: (122 + (12 - 122) * f) / 255)
                        let alpha = 0.06 + 0.46 * Foundation.pow(1 - f, 1.2)
                        ctx.fill(circle(px, py, rad), with: .radialGradient(Gradient(colors: [col.opacity(alpha), col.opacity(0)]),
                                                                            center: CGPoint(x: px, y: py), startRadius: 0, endRadius: CGFloat(rad)))
                    }
                    // Heller Kern des Schweifs: dicht hinter dem Punkt, schmaler werdend.
                    for k in stride(from: 24, through: 1, by: -1) {
                        let f = Double(k) / 24
                        let b = head - f * 85 * Double.pi / 180
                        let px = cx + orbit * Foundation.cos(b), py = cy + orbit * Foundation.sin(b)
                        ctx.fill(circle(px, py, r0 * 0.12 * (1 - 0.7 * f)), with: .color(Color(hex: "#FFC27A").opacity(0.8 * (1 - f))))
                    }
                    let hx = cx + orbit * Foundation.cos(head), hy = cy + orbit * Foundation.sin(head)
                    // Glühen um den Kopf.
                    ctx.fill(circle(hx, hy, r0 * 0.34), with: .radialGradient(
                        Gradient(colors: [Color(hex: "#FFE7C2").opacity(0.75), Color(hex: "#FF9A3C").opacity(0.25), .clear]),
                        center: CGPoint(x: hx, y: hy), startRadius: 0, endRadius: CGFloat(r0 * 0.34)))
                    ctx.fill(circle(hx, hy, dr), with: .color(hot))
                } else {
                    let dx = cx + r0 * 0.78, dy = cy - r0 * 0.78
                    ctx.fill(Path(ellipseIn: CGRect(x: dx - dr, y: dy - dr, width: dr * 2, height: dr * 2)),
                             with: .color(hot.opacity(0.55 + 0.45 * breathe)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}


/// „Nur Mails an“ (Kai 12.12.2026, Familienpostfach, wie Android f8f3ab9): je Konto mit mehreren Empfänger-
/// Adressen die eigenen antippen. Die Wahl gilt sofort und bleibt gemerkt, auch für Deep Thought und „An mich“.
struct OnlyToSection: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var lists: [(Account, [AddressCount])] = []
    @State private var version = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !lists.isEmpty {
                T("Nur Mails an", size: 13, color: p.text2, weight: .medium).padding(.top, 20).padding(.bottom, 2)
                T("Tipp deine Adressen an. Mails an andere (z. B. die Familie) bleiben unberührt. Nichts angetippt = alle.",
                  size: 12.5, color: p.text3).padding(.bottom, 6)
                ForEach(lists.indices, id: \.self) { i in
                    let entry = lists[i]
                    if lists.count > 1 {
                        T(entry.0.label.isEmpty ? entry.0.email : entry.0.label, size: 12.5, color: p.text2).padding(.top, 6).padding(.bottom, 4)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(entry.1.prefix(12)), id: \.address) { a in
                                Pill(text: "\(a.address) (\(a.count))", filled: a.mine) { toggle(entry.0.id, entry.1, a) }
                            }
                        }
                    }
                }
            }
        }
        .task(id: version) { await load() }
    }

    private func load() async {
        var found: [(Account, [AddressCount])] = []
        for account in app.accounts {
            let id = account.id
            let list = (await AppCore.quiet("Adressen") { try $0.recipientAddresses(accountId: id) }) ?? []
            if list.count >= 2 { found.append((account, list)) }
        }
        lists = found
    }

    private func toggle(_ accountId: Int64, _ list: [AddressCount], _ a: AddressCount) {
        var now = list.filter(\.mine).map(\.address)
        if a.mine { now.removeAll { $0 == a.address } } else { now.append(a.address) }
        let chosen = now
        Task {
            await AppCore.quiet("Eigene Adressen") { try $0.setMyAddresses(accountId: accountId, addresses: chosen) }
            version += 1
            await app.refreshNow()
        }
    }
}
