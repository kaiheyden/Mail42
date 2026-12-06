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
                        if app.page != .home {
                            SidebarView()
                        }
                        content
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if app.page == .home {
                        HomeView(model: app.home)
                            .transition(.opacity)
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

            // Erinnerung an einen Termin: Karte unten rechts, über der kurzen Meldung.
            if let reminder = app.reminders.first {
                ReminderCard(reminder: reminder, palette: p)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 24).padding(.bottom, app.toast == nil ? 24 : 84)
                    .transition(.opacity)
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
    }

    @ViewBuilder
    private var content: some View {
        switch app.page {
        case .mail, .home:
            MailView(model: app.mail)
        case .settings:
            SettingsView()
                .transition(.opacity)
        case .welcome:
            WelcomeView()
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
                HStack(spacing: 12) {
                    if app.page != .home {
                        IconButton(icon: "sidebar.left", tip: "Seitenleiste ein- oder ausklappen (⌘⇧S)", palette: p, size: 14) {
                            app.toggleSidebar()
                        }
                    }
                    // Wer auf die 42 klickt, findet ein kleines Spiel. Absichtlich ohne Hinweis.
                    // Als echter Knopf: Ein bloßer Tipp in der Titelleiste wird vom Mac sonst als Fenster-Ziehen gedeutet.
                    Button { app.openGame() } label: {
                        OrbitLogo(state: app.orbit, palette: p)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, -4)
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
                    } else {
                        AccountSwitcher(palette: p)
                    }
                    Text(app.statusText).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                        .frame(maxWidth: 200, alignment: .leading)
                        .help(app.statusDetail ?? "")
                }
                .padding(.leading, 80) // Platz für die Ampelknöpfe
                .frame(maxWidth: .infinity, alignment: .leading)

                // Suche in allen Konten
                ZStack(alignment: .leading) {
                    if app.searchText.isEmpty {
                        Text("Suchen in allen Konten   (⌘K)").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $app.searchText)
                        .textFieldStyle(.plain)
                        .font(Fonts.ui(13))
                        .foregroundColor(p.textPrimary)
                        .focused($searchFocused)
                        .onExitCommand { app.searchText = "" }
                }
                .padding(.horizontal, 12)
                .frame(width: 380, height: 30)
                .background(Capsule().fill(Color.white.opacity(0.10)))
                .onChange(of: app.focusSearch) { _ in searchFocused = true }

                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    AiButton(palette: p)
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
                    ModeSwitch(palette: p)
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(height: 48)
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
        // Eigener Knopf mit eigenem Menü: Das Menü des Systems zeigt als Beschriftung nur Text und
        // einfache Symbole, das farbige Zeichen des Anbieters ginge dort verloren.
        // Standard: nur das Logo. Ein Klick aufs Logo blendet den Namen ein oder aus, der Pfeil wechselt das Konto.
        HStack(spacing: 6) {
            Button { app.toggleHeaderName() } label: {
                Group {
                    if let now {
                        AccountMark(title: now.title, color: now.color, logo: now.logo,
                                    email: app.accountEmails[now.accountId] ?? "", size: 20)
                    } else {
                        Image(systemName: "envelope").font(.system(size: 13)).foregroundColor(p.textSecondary)
                    }
                }
                .frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(app.headerName ? "Namen ausblenden" : "Namen einblenden")
            Button { showMenu() } label: {
                HStack(spacing: 8) {
                    if app.headerName {
                        Text((now?.title ?? "Alle Konten").uppercased())
                            .font(Fonts.ui(12, .medium)).tracking(2.4)
                            .foregroundColor(p.textPrimary).lineLimit(1)
                            .frame(maxWidth: 220, alignment: .leading).fixedSize()
                            .transition(.opacity)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundColor(p.textSecondary)
                }
                .frame(height: 30)
                .padding(.horizontal, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Konto wechseln")
            .accessibilityLabel("Konto wechseln")
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(ActionItem("Alle Konten") { app.navigate("all-inboxes") })
        menu.addItem(.separator())
        for section in accounts {
            let item = ActionItem(section.title) {
                if let inbox = section.items.first { app.navigate(inbox.key) }
            }
            if current?.accountId == section.accountId { item.state = .on }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Konto hinzufügen …") { app.sheet = .addAccount })
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        menu.popUp(positioning: nil, at: NSPoint(x: point.x - 20, y: point.y - 12), in: view)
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

/// Zeichen eines Kontos: das selbst gewählte Logo (Einstellungen, „Name und Logo“) hat Vorrang. Sonst
/// das dezente, farbige Zeichen des Anbieters wie in der Android-App (Google: vierfarbiges „G“ aus
/// Bögen, Microsoft: vier Quadrate), sonst der Anfangsbuchstabe auf der Kontofarbe.
struct AccountMark: View {
    let title: String
    let color: String
    let logo: String
    var email: String = ""
    var size: CGFloat = 20

    private var provider: String {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        if !email.contains("@") { return "" }
        if domain == "gmail.com" || domain == "googlemail.com" { return "google" }
        if ["outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de"].contains(domain) { return "microsoft" }
        return ""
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
        } else {
            let tint = Color(hex: color.isEmpty ? "#8E8E93" : color)
            Text(String(title.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(.system(size: size * 0.58, weight: .semibold, design: .rounded))
                .foregroundColor(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(tint.opacity(0.22)))
                .overlay(Circle().stroke(tint.opacity(0.55), lineWidth: 1))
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

/// „KI“-Knopf mit Menü: Mails in Ordner sortieren, KI an/aus.
struct AiButton: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel

    var body: some View {
        let on = app.settings.aiEnabled
        let color = on ? palette.accent : palette.textSecondary
        Menu {
            Button("Mail zusammenfassen") { app.askAi(reply: false) }
            Button("Antwort vorschlagen") { app.askAi(reply: true) }
            Button("Mails in Ordner sortieren …") { Task { await app.showFolderSort() } }
            Divider()
            Toggle("KI eingeschaltet", isOn: Binding(get: { app.settings.aiEnabled }, set: { _ in app.toggleAi() }))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "star").font(.system(size: 10, weight: .semibold))
                Text(on ? "KI" : "KI aus").font(Fonts.ui(12, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundColor(color)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Capsule().fill(on ? palette.aiBackground : Color.clear))
        .overlay(Capsule().stroke(palette.separator))
        .help("KI-Funktionen")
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
                TimelineView(.animation) { context in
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
