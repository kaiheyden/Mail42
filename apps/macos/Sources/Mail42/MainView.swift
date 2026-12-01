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
                Rectangle().fill(p.separator).frame(height: 1)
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
            }
            .background(p.background)

            // Kurze Meldung unten rechts, z. B. „Keine Panik. 3 neue Mails.“ oder „2 Mails gelöscht · Rückgängig“
            if let toast = app.toast {
                ToastView(toast: toast, palette: p)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 24).padding(.bottom, 24)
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
        let p = app.palette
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
                    OrbitLogo(state: app.orbit, palette: p)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                        .onTapGesture { app.openGame() }
                        .padding(.horizontal, -4)
                    Wordmark(palette: p)
                    let company = app.settings.companyName.trimmingCharacters(in: .whitespaces)
                    if !company.isEmpty {
                        Rectangle().fill(p.separator).frame(width: 1, height: 16)
                        Text(company.uppercased()).font(Fonts.ui(11, .medium)).tracking(0.9)
                            .foregroundColor(p.textSecondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                    }
                    Text(app.statusText).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                        .frame(maxWidth: 220, alignment: .leading)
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
                .frame(width: 420, height: 30)
                .background(Capsule().fill(p.surface))
                .onChange(of: app.focusSearch) { _ in searchFocused = true }

                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    AiButton(palette: p)
                    IconButton(icon: app.windowDark ? "sun.max" : "moon", tip: "Hell oder dunkel", palette: p, size: 14) {
                        app.toggleTheme()
                    }
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(height: 48)
        .background(p.page)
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

/// „Deep Thought“: Ring mit 42 in der Mitte; ein Punkt kreist, solange gearbeitet wird.
struct OrbitLogo: View {
    let state: OrbitState
    let palette: Palette

    var body: some View {
        ZStack {
            Circle().stroke(state == .error ? palette.flag : palette.surfaceStrong, lineWidth: 1.5)
            Text("42").font(.system(size: 8.5, weight: .bold)).foregroundColor(palette.textPrimary)
            if state == .busy && animationsEnabled {
                TimelineView(.animation) { context in
                    let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360
                    dot.rotationEffect(.degrees(angle))
                }
            } else {
                dot
            }
        }
        .frame(width: 20, height: 20)
    }

    private var dot: some View {
        Circle()
            .fill(state == .busy ? palette.brand : state == .error ? palette.flag : palette.textTertiary)
            .frame(width: 5, height: 5)
            .offset(y: -10 + 0.75)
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
