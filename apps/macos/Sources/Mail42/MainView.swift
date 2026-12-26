import AppKit
import SwiftUI

/// Das Hauptfenster: oben die Titelleiste (wie unter Windows: Deep Thought, Wortmarke, Suche, KI, Hell/Dunkel),
/// darunter Seitenleiste und Inhalt. Die Startseite deckt Seitenleiste und Mails ganz ab.
struct MainView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = app.palette
        ZStack {
            VStack(spacing: 0) {
                TitleBar()
                // Der Inhalt sitzt mit runder Oberkante unter dem schwarzen Kopf.
                ZStack {
                    HStack(spacing: 0) {
                        // Eingeklappt verschwindet die Ordnerleiste ganz (Kai, 06.12.2026: „vollen Platz nutzen“).
                        if app.page != .home && !app.sidebarCollapsed {
                            SidebarView()
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        // Neben der Ordnerleiste bekommt der Inhalt oben links dieselbe runde Ecke wie rechts
                        // (Kai, 12.12.2026: keine spitze Ecke am Posteingang).
                        content
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(p.background)
                            .clipShape(TopRounded(radius: app.page != .home && !app.sidebarCollapsed ? 14 : 0))
                    }
                    .background(Color.black)
                    if app.page == .home {
                        HomeView(model: app.home)
                            // Fest obenauf, damit das Ausblenden sauber durchläuft und nicht als weiße Fläche hängen bleibt.
                            .zIndex(1)
                            .transition(.opacity)
                    }
                    if app.accountPanel {
                        Color.black.opacity(0.38)
                            .contentShape(Rectangle())
                            .onTapGesture { app.toggleAccountPanel() }
                            .transition(.opacity)
                        AccountPanel()
                            .frame(maxHeight: .infinity, alignment: .top)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .background(p.background)
                .clipShape(TopRounded(radius: 14))
            }
            .background(Color.black)

            // Kurze Meldung unten rechts, z. B. „Keine Panik. 3 neue Mails.“ oder „2 Mails gelöscht · Rückgängig“
            if let toast = app.toast {
                ToastView(toast: toast, palette: p)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 24).padding(.bottom, 24)
                    .transition(.opacity)
            }

            // Keine schwebende Termin-Erinnerungskarte mehr (Kai, 14.12.2026: Termine reichen in den Kacheln).

            if let viewer = app.imageViewer {
                ImageViewer(state: viewer)
                    .transition(.opacity)
                    .ignoresSafeArea()
            }

            if let thought = app.bigThought {
                BigThoughtView(model: thought)
                    .transition(.opacity)
                    .ignoresSafeArea()
            }
            if let dissolve = app.dissolve {
                PixelDissolveView(state: dissolve)
                    .ignoresSafeArea()
            }

            if app.introShown {
                IntroView(spec: AppCore.engine.intro()) { app.endIntro() }
                    .transition(.opacity)
                    .ignoresSafeArea()
            }
        }
        .environment(\.colorScheme, app.windowDark ? .dark : .light)
        .preferredColorScheme(app.windowDark ? .dark : .light)
        .sheet(item: $app.sheet) { sheet in
            SheetHost(sheet: sheet)
                .environmentObject(app)
                .environment(\.colorScheme, app.isDark ? .dark : .light)
        }
        .frame(minWidth: 940, minHeight: 600)
        .ignoresSafeArea(.container, edges: .top)
        // Animationen aus: jede Bewegung sofort (Kai, 13.12.2026).
        .transaction { t in if app.animationsOff { t.animation = nil; t.disablesAnimations = true } }
    }

    @ViewBuilder
    private var content: some View {
        switch app.page {
        case .home:
            // Unter der Startseite liegt nichts: die Mailansicht (AppKit-Teiler) blitzte sonst beim Überblenden
            // kurz durch (Kai, 06.12.2026: „da blitzt kurz ein anderer Screen auf“).
            Color.clear
        case .mail:
            // Kai, 13.12.2026: Seitenwechsel immer weich, nie hart.
            MailView(model: app.mail)
                .transition(.opacity)
        case .settings:
            SettingsView()
                .transition(.opacity)
        case .welcome:
            WelcomeView()
                .transition(.opacity)
        case .attachments:
            AttachmentsView()
                .transition(.opacity)
        case .outbox:
            OutboxView()
                .transition(.opacity)
        case .calendar:
            CalendarView()
                .transition(.opacity)
        case .contacts:
            ContactsView()
                .transition(.opacity)
        }
    }
}

/// Eigene Titelleiste. Die Ampelknöpfe des Mac sitzen links davor (Abstand), der Rest verschiebt das Fenster.
struct TitleBar: View {
    @EnvironmentObject var app: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        // Der Kopf ist immer tiefschwarz, in Hell und Dunkel: ruhiger und edler, auf OLED wirklich aus.
        let p = Palette(app.darkTheme)
        ZStack {
            WindowDragArea()
            HStack(spacing: 0) {
                if app.page == .home {
                    // Startseite: Deep Thought sitzt jetzt auf der Seite neben dem Datum, nicht mehr an den
                    // Fensterknöpfen (Kai, 06.12.2026: „gequetscht“). Der Kopf bleibt links frei.
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                } else {
                // Mit Ordnerleiste beginnt „Alles aktuell“ bündig mit dem Titel der weißen Mailliste
                // (Kai, 12.12.2026). Leistenbreite + 16 (Innenabstand der Liste) − 76 (Ampelknöpfe).
                let alignStatus = !app.sidebarCollapsed
                HStack(spacing: 0) {
                HStack(spacing: 12) {
                    // Die 42 sitzt jetzt unten rechts in der Ordnerleiste (Kai, 12.12.2026: „zu überladen“).
                    // Ansicht wechseln (Kai, 06.12.2026): ohne Leiste mit Ortsmenü im Kopf, oder mit ruhiger Ordnerleiste.
                    Button { app.toggleSidebar() } label: {
                        Image(systemName: "sidebar.left").font(.system(size: 14))
                            .foregroundColor(p.textSecondary)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(app.sidebarCollapsed ? "Ansicht wechseln: mit Ordnerleiste (⇧⌘S)" : "Ansicht wechseln: ohne Ordnerleiste (⇧⌘S)")
                    .accessibilityLabel("Ansicht wechseln")
                    if app.page == .home || app.sections.allSatisfy({ $0.accountId == 0 }) {
                        let company = app.settings.companyName.trimmingCharacters(in: .whitespaces)
                        // Der Schriftzug ist das Logo: ein Klick blendet den Firmennamen ein oder aus.
                        Button { if !company.isEmpty { app.toggleHeaderName() } } label: { Wordmark(palette: p) }
                            .buttonStyle(.plain)
                            .help(company.isEmpty ? "" : (app.headerName ? "Firmennamen ausblenden" : "Firmennamen einblenden"))
                        if !company.isEmpty && app.headerName {
                            Rectangle().fill(p.separator).frame(width: 1, height: 16)
                            Text(company.uppercased()).font(Fonts.ui(11, .medium)).tracking(0.9)
                                .foregroundColor(p.textSecondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                        }
                    } else if app.sidebarCollapsed {
                        PlaceButton(palette: p)
                    } else {
                        AccountSwitcher(palette: p)
                    }
                }
                .frame(width: alignStatus ? max(0, CGFloat(app.lightTheme.metrics.sidebarWidth) + 16 - 76) : nil, alignment: .leading)
                .padding(.trailing, alignStatus ? 0 : 12)
                    // Kai, 16.12.2026 (Vorschlag B): Die große Überschrift über der Liste ist weg. Hier steht ruhig,
                    // wo man ist („EINGANG 81“). Während Mails abgeholt werden, steht hier kurz die Statusmeldung.
                    // Kai, 16.12.2026: auch nach „Alles aktuell“ den Ort zeigen; der Stand steht dann im Tooltip.
                    if app.page == .mail && (app.statusText.isEmpty || app.orbit == .idle) {
                        PlaceLabel(model: app.mail, palette: p).help(app.statusText)
                    } else {
                        Text(app.statusText).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                            .frame(maxWidth: 200, alignment: .leading)
                            .help(app.statusDetail ?? "")
                    }
                }
                .padding(.leading, 76) // Platz für die Ampelknöpfe
                .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Suche in allen Konten
                // Kai, 15.12.2026: auf dem Schwarz leicht zu übersehen, jetzt heller mit Lupe und feinem Rand.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.white.opacity(searchFocused ? 0.9 : 0.7))
                    ZStack(alignment: .leading) {
                        if app.searchText.isEmpty {
                            Text(app.page == .mail && !app.mail.searchEverywhere ? "In diesem Ordner suchen   (⌘K)" : "Suchen in allen Konten   (⌘K)")
                                .font(Fonts.ui(13)).foregroundColor(Color.white.opacity(0.62))
                                .allowsHitTesting(false)
                        }
                        TextField("", text: $app.searchText)
                            .textFieldStyle(.plain)
                            .font(Fonts.ui(13))
                            .foregroundColor(.white)
                            .focused($searchFocused)
                            .onExitCommand { app.searchText = "" }
                    }
                    if !app.searchText.isEmpty {
                        Button { app.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundColor(Color.white.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                        .help("Suche leeren")
                    }
                }
                .padding(.horizontal, 12)
                .frame(width: 380, height: 30)
                .background(Capsule().fill(Color.white.opacity(searchFocused ? 0.22 : 0.16)))
                .overlay(Capsule().stroke(searchFocused ? Color(hex: "#58B4FF").opacity(0.8) : Color.white.opacity(0.22), lineWidth: 1))
                .contentShape(Capsule())
                .onTapGesture { searchFocused = true }
                .onChange(of: app.focusSearch) { _ in searchFocused = true }
                .onChange(of: searchFocused) { on in
                    if on { app.searchArmed = true; return }
                    // Kurz warten, damit ein Klick auf „Hier/Überall“ noch ankommt.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if !searchFocused && app.searchText.isEmpty { app.searchArmed = false }
                    }
                }

                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    // Nächster Termin mittig zwischen Suche und KI (Kai, 06.12.2026); auf der Startseite reicht die Kalenderkachel.
                    if app.page != .home {
                        HeaderAgenda(palette: p)
                        Spacer(minLength: 0)
                    }
                    // Funke von Deep Thought direkt links neben dem Kalender (wie Android). Der alte „☆ KI“-Knopf ist
                    // weg (Kai, 11.12.2026), seine Punkte stehen jetzt im Menü des Funkens.
                    AiSparkButton()
                    // Kalender direkt links neben dem Home-Knopf, gleiche Größe (Kai, 08.12.2026).
                    if app.currentKey != "calendar" {
                        Button { app.navigate("calendar") } label: {
                            Image(systemName: "calendar").font(.system(size: 13))
                                .foregroundColor(p.textSecondary)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Kalender")
                    }
                    if app.page != .home {
                        Button { app.navigate("home") } label: {
                            Image(systemName: "house").font(.system(size: 13))
                                .foregroundColor(p.textSecondary)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Zur Startseite")
                    }
                    IconButton(icon: app.isDark ? "sun.max" : "moon", tip: "Hell oder dunkel", palette: p, size: 14) {
                        app.toggleTheme()
                    }
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(height: 42)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }
}

/// Oben im Kopf: Logo und Name des Kontos, das gerade zu sehen ist, in gesperrten Großbuchstaben.
/// Ein Klick klappt die Konten auf und wechselt den Posteingang.
struct AccountSwitcher: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel

    private var accounts: [SidebarSection] { app.sections.filter { $0.accountId != 0 } }
    private var current: SidebarSection? {
        accounts.first { section in section.items.contains { $0.key == app.currentKey } }
    }

    var body: some View {
        let p = palette
        let now = current
        // Nur das Logo (Kai, 03.12.2026): Ein Klick lässt „Konto wählen“ von oben herunterfahren.
        Button { app.toggleAccountPanel() } label: {
            Group {
                if let now {
                    AccountMark(title: now.title, color: now.color, logo: now.logo,
                                email: app.accountEmails[now.accountId] ?? "", brand: app.accountBrands[now.accountId] ?? "", size: 20)
                        .overlay(SyncArc(on: app.orbit == .busy).frame(width: 28, height: 28))
                } else {
                    // Beim Abholen dreht sich der orange Kreis um den Brief (Kai, 12.12.2026), statt der 42.
                    Mail42Mark(size: 20, spinning: app.orbit == .busy)
                }
            }
            .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Konto wählen")
        .contextMenu {
            Button("Alle Konten") { app.navigate("all-inboxes") }
            Divider()
            ForEach(accounts, id: \.accountId) { section in
                Button((current?.accountId == section.accountId ? "✓ " : "") + section.title) {
                    app.openAccount(section)
                }
            }
            Divider()
            Button("Konto hinzufügen …") { app.sheet = .addAccount }
        }
        .accessibilityLabel("Konto wählen")
    }

    /// Das Konto, in dem gerade ein Ordner offen ist (nil: alle Konten).
    static func current(_ app: AppModel) -> SidebarSection? {
        app.sections.filter { $0.accountId != 0 }.first { section in section.items.contains { $0.key == app.currentKey } }
    }

}

/// Menüeintrag, der beim Wählen einfach einen Block ausführt.
final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("nicht benutzt") }

    @objc private func fire() { run() }
}

/// Das Brief-Zeichen aus dem App-Icon, klein (wie Android, für „Alle Konten“): feiner oranger Ring mit
/// Punkt, darin ein Briefumschlag in hellem Blau.
struct Mail42Mark: View {
    var size: CGFloat = 20
    /// Beim Abholen kreist der orange Punkt um den Brief.
    var spinning = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !spinning)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            mark(angle: spinning ? -Double.pi / 4 + (t.truncatingRemainder(dividingBy: 1.1)) / 1.1 * 2 * Double.pi : -Double.pi / 4)
        }
        .frame(width: size, height: size)
    }

    private func mark(angle a: Double) -> some View {
        Canvas { ctx, area in
            let w: Double = Double(min(area.width, area.height))
            let c = CGPoint(x: w / 2, y: w / 2)
            let r: Double = w * 0.44
            let orange = Color(hex: "#FFB05A")
            let ring = Path(ellipseIn: CGRect(x: w / 2 - r, y: w / 2 - r, width: r * 2, height: r * 2))
            ctx.stroke(ring, with: .color(Color(hex: "#FF8A1F").opacity(0.25)), lineWidth: w * 0.11)
            ctx.stroke(ring, with: .color(orange), lineWidth: w * 0.045)
            let env = Color(hex: "#58B4FF")
            let bw: Double = w * 0.46, bh: Double = w * 0.32, sw: Double = w * 0.06
            let tl = CGPoint(x: w / 2 - bw / 2, y: w / 2 - bh / 2)
            ctx.stroke(Path(roundedRect: CGRect(x: tl.x, y: tl.y, width: bw, height: bh), cornerRadius: sw), with: .color(env), lineWidth: sw)
            var flap = Path()
            flap.move(to: CGPoint(x: Double(tl.x) + sw, y: Double(tl.y) + sw))
            flap.addLine(to: CGPoint(x: Double(c.x), y: Double(c.y) + bh * 0.12))
            flap.addLine(to: CGPoint(x: Double(tl.x) + bw - sw, y: Double(tl.y) + sw))
            ctx.stroke(flap, with: .color(env), style: StrokeStyle(lineWidth: sw, lineCap: .round, lineJoin: .round))
            let dr: Double = w * 0.075
            let dx: Double = w / 2 + r * Foundation.cos(a), dy: Double = w / 2 + r * Foundation.sin(a)
            ctx.fill(Path(ellipseIn: CGRect(x: dx - dr, y: dy - dr, width: dr * 2, height: dr * 2)), with: .color(orange))
        }
    }
}

/// Dünner oranger Bogen, der sich beim Abholen um das Kontozeichen dreht.
struct SyncArc: View {
    let on: Bool

    var body: some View {
        if on {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { time in
                let t = time.date.timeIntervalSinceReferenceDate
                Circle().trim(from: 0, to: 0.3)
                    .stroke(Color(hex: "#FFB05A"), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.radians(t.truncatingRemainder(dividingBy: 1.1) / 1.1 * 2 * Double.pi))
            }
            .allowsHitTesting(false)
        }
    }
}

/// Zeichen eines Kontos: das selbst gewählte Logo (Einstellungen, „Name und Logo“) hat Vorrang. Sonst
/// das dezente, farbige Zeichen des Anbieters wie in der Android-App (Google: vierfarbiges „G“ aus
/// Bögen, Microsoft: vier Quadrate), sonst der Anfangsbuchstabe auf der Kontofarbe.
struct AccountMark: View {
    let title: String
    let color: String
    let logo: String
    var email: String = ""
    /// Vom Kern: "google", "microsoft", "strato", "klug" oder leer.
    var brand: String = ""
    var size: CGFloat = 20

    private var provider: String {
        if !brand.isEmpty { return brand }
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        if !email.contains("@") { return "" }
        if domain == "gmail.com" || domain == "googlemail.com" { return "google" }
        if ["outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de"].contains(domain) { return "microsoft" }
        return ""
    }

    /// Ein einzelner Buchstabe als Zeichen, kräftig und in Farbe, ohne Kreis (Kai: Kreise sehen billig aus).
    private func letter(_ text: String, _ hex: String) -> some View {
        Text(text)
            .font(.system(size: size * 0.82, weight: .black, design: .rounded))
            .foregroundColor(Color(hex: hex))
            .frame(width: size, height: size)
    }

    var body: some View {
        if !logo.isEmpty, let image = NSImage(contentsOfFile: logo) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else if provider == "google" {
            Canvas { context, area in
                let w = min(area.width, area.height)
                let stroke = w * 0.2
                let center = CGPoint(x: w / 2, y: w / 2)
                let radius = (w - stroke) / 2
                // Bögen im Uhrzeigersinn ab 3 Uhr: Blau, Grün, Gelb, Rot.
                let arcs: [(String, Double, Double)] = [("#4285F4", 0, 45), ("#34A853", 45, 90), ("#FBBC05", 135, 70), ("#EA4335", 205, 115)]
                for (hex, start, sweep) in arcs {
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
                    context.stroke(path, with: .color(Color(hex: hex)), lineWidth: stroke)
                }
                // Querbalken des G
                context.fill(Path(CGRect(x: w / 2, y: w / 2 - stroke / 2, width: w / 2, height: stroke)), with: .color(Color(hex: "#4285F4")))
            }
            .frame(width: size * 0.9, height: size * 0.9)
            .frame(width: size, height: size)
        } else if provider == "microsoft" {
            Canvas { context, area in
                let w = min(area.width, area.height)
                let gap = w * 0.08
                let q = (w - gap) / 2
                let squares: [(String, CGFloat, CGFloat)] = [("#F25022", 0, 0), ("#7FBA00", q + gap, 0), ("#00A4EF", 0, q + gap), ("#FFB900", q + gap, q + gap)]
                for (hex, x, y) in squares {
                    context.fill(Path(CGRect(x: x, y: y, width: q, height: q)), with: .color(Color(hex: hex)))
                }
            }
            .frame(width: size * 0.8, height: size * 0.8)
            .frame(width: size, height: size)
        } else if provider == "strato" {
            letter("S", "#FF8800")
        } else if provider == "klug" {
            letter("K", "#E30613")
        } else {
            letter(String(title.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased(), color.isEmpty ? "#8E8E93" : color)
        }
    }
}

/// Erinnerung an einen Termin, wie unter Windows: Abstand in Großbuchstaben, Titel, Zeit und Ort, zwei Knöpfe.
struct ReminderCard: View {
    let reminder: Reminder
    let palette: Palette
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = palette
        HStack(spacing: 0) {
            Rectangle().fill(Color(hex: reminder.color.isEmpty ? "#8E8E93" : reminder.color)).frame(width: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(reminder.distance.uppercased()).font(Fonts.ui(10.5, .semibold)).tracking(0.6).foregroundColor(p.textSecondary)
                Text(reminder.title).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(2)
                Text(reminder.location.isEmpty ? reminder.whenLabel : "\(reminder.whenLabel) · \(reminder.location)")
                    .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(2)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button { Task { await app.answerReminder(reminder, again: 5) } } label: {
                        Text("In 5 Minuten").font(Fonts.ui(12.5)).foregroundColor(p.textPrimary)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    }
                    .buttonStyle(.plain)
                    Button { Task { await app.answerReminder(reminder, again: 0) } } label: {
                        Text("OK").font(Fonts.ui(12.5, .semibold)).foregroundColor(p.list)
                            .padding(.horizontal, 16).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(p.textPrimary))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
            }
            .padding(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14))
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(p.list)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.separator))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Erinnerung: \(reminder.title), \(reminder.distance)")
    }
}

/// Nur oben abgerundet: die Kante, mit der der Inhalt unter dem schwarzen Kopf sitzt.
struct TopRounded: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Wortmarke MAIL42 mit dem roten Glühen wie im Leitstand.
struct Wordmark: View {
    let palette: Palette

    var body: some View {
        Text("MAIL42")
            .font(Fonts.wordmark(14))
            .tracking(1.1)
            .foregroundColor(palette.textPrimary)
            .shadow(color: palette.brand.opacity(palette.dark ? 0.59 : 0.35), radius: 9)
    }
}

/// Der leere Teil der Titelleiste verschiebt das Fenster (Doppelklick: zoomen, wie überall am Mac).
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

struct ToastView: View {
    let toast: Toast
    let palette: Palette
    @EnvironmentObject var app: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Text(toast.text).font(Fonts.ui(13)).foregroundColor(palette.background).padding(.trailing, 8)
            if toast.undo {
                Button { Task { await app.undoFromToast() } } label: {
                    Text("Rückgängig").font(Fonts.ui(12.5, .semibold)).foregroundColor(palette.textPrimary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(palette.background))
                }
                .buttonStyle(.plain)
                .help("Rückgängig (⌘Z)")
            }
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: toast.undo ? 8 : 16))
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.textPrimary))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }
}

/// „Deep Thought“: Ring mit 42 in der Mitte. Beim Mailabruf dreht sich der Ring samt Punkt und glüht leicht rot.
struct OrbitLogo: View {
    let state: OrbitState
    let palette: Palette

    private static let glow = Color(red: 1.0, green: 0.27, blue: 0.23)

    var body: some View {
        let busy = state == .busy
        ZStack {
            if busy && animationsEnabled {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let angle = t.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360
                    let pulse = 0.55 + 0.25 * sin(t * 2 * .pi / 1.6)
                    ring.rotationEffect(.degrees(angle))
                        .shadow(color: Self.glow.opacity(pulse), radius: 5)
                }
            } else {
                ring.shadow(color: busy ? Self.glow.opacity(0.6) : .clear, radius: 5)
            }
            Text("42").font(.system(size: 8.5, weight: .bold)).foregroundColor(palette.textPrimary)
        }
        .frame(width: 20, height: 20)
    }

    /// Ring mit kleinem Punkt; dreht sich als Ganzes.
    private var ring: some View {
        let busy = state == .busy
        let color: Color = busy ? Self.glow : state == .error ? palette.flag : palette.surfaceStrong
        return ZStack {
            Circle().trim(from: busy ? 0.08 : 0, to: 1)
                .stroke(color.opacity(busy ? 0.9 : 1), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(busy ? Self.glow : state == .error ? palette.flag : palette.textTertiary)
                .frame(width: 5, height: 5)
                .offset(y: -10 + 0.75)
        }
        .frame(width: 20, height: 20)
    }
}

struct WelcomeView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 14) {
            if let icon = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 72, height: 72)
            }
            Text("Willkommen bei Mail42").font(Fonts.ui(CGFloat(app.lightTheme.typography.display), .semibold)).foregroundColor(p.textPrimary)
            Text("Füge dein E-Mail-Konto hinzu. Deine Mails werden direkt vom Server auf diesen Mac geladen, ohne Umweg über fremde Dienste.")
                .font(Fonts.ui(CGFloat(app.lightTheme.typography.headline))).foregroundColor(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Konto hinzufügen") { app.sheet = .addAccount }.buttonStyle(AccentButtonStyle(palette: p))
                Button("Erst mal mit Beispielmails ansehen") { Task { await app.addDemo() } }.buttonStyle(SoftButtonStyle(palette: p))
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.background)
    }
}

/// Gefüllter Knopf in Textfarbe, wie im Leitstand.
struct AccentButtonStyle: ButtonStyle {
    let palette: Palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Fonts.ui(13, .semibold))
            .foregroundColor(palette.onAccent)
            .padding(.horizontal, 14).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? palette.textSecondary : palette.accent))
            .contentShape(Rectangle())
    }
}

/// Ruhiger Knopf mit zarter Fläche.
struct SoftButtonStyle: ButtonStyle {
    let palette: Palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Fonts.ui(13))
            .foregroundColor(palette.textPrimary)
            .padding(.horizontal, 14).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? palette.surfaceStrong : palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.separator))
            .contentShape(Rectangle())
    }
}

/// Ganz rechts oben: Panik-Modus (verspielt) oder seriöser Modus (ohne Effekte). Ein Klick wechselt.
struct ModeSwitch: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var hover = false

    var body: some View {
        let p = palette
        let fun = app.playful
        Button { app.togglePlayful() } label: {
            HStack(spacing: 5) {
                Image(systemName: fun ? "sparkles" : "briefcase").font(.system(size: 11, weight: .medium))
                Text(fun ? "Panik" : "Seriös").font(Fonts.ui(11.5, .medium))
            }
            .foregroundColor(fun ? Color(hex: "#9DBBFF") : p.textSecondary)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(hover ? 0.12 : 0.06)))
            .overlay(Capsule().stroke(fun ? Color(hex: "#5B8CFF").opacity(0.45) : Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .padding(.leading, 4)
        .help(fun ? "Panik-Modus: Intro, Pixelstaub und kleine Spiele sind an. Klick: seriöser Modus ohne Effekte."
                  : "Seriöser Modus: schlichtes Startbild, keine Effekte. Klick: Panik-Modus mit allem Verspielten.")
        .accessibilityLabel(fun ? "Panik-Modus, umschalten auf seriös" : "Seriöser Modus, umschalten auf Panik")
    }
}


/// „Konto wählen“ (Kai, 03.12.2026, nach Vorlage): schwarze Leiste, die unter dem Kopf herunterfährt.
/// Konten als dunkle Karten, das gewählte mit Rand und weichem Leuchten in seiner Farbe, am Ende
/// „Konto hinzufügen“. Darunter die wichtigsten Ordner als Kapseln und „Alle Ordner“.
struct AccountPanel: View {
    @EnvironmentObject var app: AppModel

    static func brandColor(_ brand: String, _ fallback: String) -> Color {
        switch brand {
        case "google": return Color(hex: "#4285F4")
        case "microsoft": return Color(hex: "#00A4EF")
        case "strato": return Color(hex: "#FF8800")
        case "klug": return Color(hex: "#E30613")
        default: return Color(hex: fallback.isEmpty ? "#8E9BC4" : fallback)
        }
    }

    private static func providerName(_ email: String) -> String {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        if domain.hasPrefix("gmail.") || domain.hasPrefix("googlemail.") { return "Gmail" }
        if ["outlook.", "hotmail.", "live."].contains(where: domain.hasPrefix) { return "Outlook" }
        return ""
    }

    var body: some View {
        let accounts = app.sections.filter { $0.accountId != 0 }
        let current = AccountSwitcher.current(app) ?? accounts.first
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("KONTO WÄHLEN").font(Fonts.ui(11.5, .semibold)).tracking(2.4).foregroundColor(.white.opacity(0.6))
                Spacer()
                Button { app.toggleAccountPanel() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Schließen (Esc)")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(accounts, id: \.accountId) { section in
                        card(section, selected: section.accountId == current?.accountId)
                    }
                    addCard
                }
                .padding(.vertical, 14).padding(.horizontal, 2)
            }
            .padding(.vertical, -14)
            if let current {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(current.items.filter { $0.depth == 0 }.prefix(6), id: \.key) { item in
                            chip(symbol(item.icon), item.title, count: item.icon == .inbox ? item.unread : 0,
                                 active: item.key == app.currentKey) {
                                app.navigate(item.key)
                                app.toggleAccountPanel()
                            }
                        }
                        chip("sidebar.left", "Alle Ordner", count: 0, active: false) {
                            if app.sidebarCollapsed { app.toggleSidebar() }
                            app.toggleAccountPanel()
                        }
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 22, bottom: 20, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BottomRounded(radius: 26).fill(Color.black))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .environment(\.colorScheme, .dark)
    }

    private func card(_ section: SidebarSection, selected: Bool) -> some View {
        let id = section.accountId
        let email = app.accountEmails[id] ?? ""
        let brand = app.accountBrands[id] ?? ""
        let glow = Self.brandColor(brand, section.color)
        let unread = section.items.first(where: { $0.icon == .inbox })?.unread ?? 0
        let provider = Self.providerName(email)
        let title = provider.isEmpty || provider.caseInsensitiveCompare(section.title) == .orderedSame
            ? section.title : "\(section.title) · \(provider)"
        return Button {
            app.openAccount(section)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    AccountMark(title: section.title, color: section.color, logo: section.logo, email: email, brand: brand, size: 26)
                    Spacer()
                    if unread > 0 {
                        Text("\(unread)").font(Fonts.ui(13, .semibold)).foregroundColor(glow)
                    }
                }
                Spacer(minLength: 14)
                Text(title).font(Fonts.ui(14.5, .semibold)).foregroundColor(.white).lineLimit(1)
                Text(email).font(Fonts.ui(12)).foregroundColor(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                    .padding(.top, 2)
            }
            .padding(16)
            .frame(width: 230, height: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: "#0E0E10")))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(selected ? glow.opacity(0.9) : Color.white.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? glow.opacity(0.45) : .clear, radius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .help(email)
    }

    private var addCard: some View {
        Button {
            app.toggleAccountPanel()
            app.sheet = .addAccount
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundColor(.white.opacity(0.75))
                    .frame(height: 26)
                Spacer(minLength: 14)
                Text("Konto hinzufügen").font(Fonts.ui(14.5, .semibold)).foregroundColor(.white.opacity(0.85))
                Text("Google oder andere").font(Fonts.ui(12)).foregroundColor(.white.opacity(0.5)).padding(.top, 2)
            }
            .padding(16)
            .frame(width: 200, height: 118, alignment: .topLeading)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ icon: String, _ title: String, count: UInt32, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 12))
                Text(title).font(Fonts.ui(13)).lineLimit(1)
                if count > 0 { Text("\(count)").font(Fonts.ui(12)).foregroundColor(.white.opacity(0.55)) }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14).frame(height: 32)
            .background(Capsule().fill(Color.white.opacity(active ? 0.06 : 0.08)))
            .overlay(Capsule().stroke(active ? Color(hex: "#5B8CFF") : Color.white.opacity(0.12), lineWidth: active ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Unten gerundete Fläche (die herunterfahrende Leiste).
struct BottomRounded: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius), radius: radius,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.closeSubpath()
        return path
    }
}


/// Ort in der schwarzen Leiste: Ordnername in Großbuchstaben, daneben die Zahl der Ungelesenen in Orange.
struct PlaceLabel: View {
    @ObservedObject var model: MailListModel
    let palette: Palette

    var body: some View {
        HStack(spacing: 7) {
            Text(model.title.uppercased()).font(Fonts.ui(11.5, .semibold)).tracking(1.3)
                .foregroundColor(Color.white.opacity(0.92)).lineLimit(1)
            if model.unreadCount > 0 && !model.searching {
                Text("\(model.unreadCount)").font(Fonts.ui(11.5, .semibold)).foregroundColor(Color(hex: "#FF8A1F"))
            }
        }
        .frame(maxWidth: 260, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
