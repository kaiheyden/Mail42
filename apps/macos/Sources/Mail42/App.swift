import AppKit
import PDFKit
import SwiftUI
import WebKit

@main
struct Mail42App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        do {
            try AppCore.initialize()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Mail42 kann nicht starten"
            alert.informativeText = "Der Datenordner ließ sich nicht öffnen: \(error.text)"
            alert.runModal()
            exit(1)
        }
        Fonts.register()
        Log.write("Mail42 startet (Kern \(coreVersion()))")
    }

    var body: some Scene {
        Window("Mail42", id: "main") {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands { Mail42Commands() }
    }
}

/// Das Hauptfenster. Beim ersten Erscheinen wird das Fenster eingerichtet und die App gestartet.
private struct RootView: View {
    @ObservedObject private var app = AppModel.shared
    /// Weicher Start (Kai, 11.12.2026): vom dunklen Grund in die erste Seite blenden, 550 ms.
    @State private var shown = false

    var body: some View {
        MainView()
            .environmentObject(app)
            .opacity(shown ? 1 : 0)
            .background(Color.black)
            .background(WindowAccessor())
            .onAppear {
                app.start()
                Snapshot.scheduleIfRequested()
                withAnimation(.easeOut(duration: 0.55)) { shown = true }
            }
    }
}

/// Fenster markieren („main“, für die Tastenkürzel) und die Titelleiste durchsichtig machen.
private struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.identifier = NSUserInterfaceItemIdentifier("main")
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            window.tabbingMode = .disallowed
            if LaunchOptions.current.shot != nil {
                window.setContentSize(NSSize(width: 1440, height: 900))
                window.center()
            } else {
                window.setFrameAutosaveName("Mail42Main")
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Knöpfe „Löschen“/„Antworten“ in Mitteilungen gleich beim Start anmelden (auch wenn ein Klick darauf
    /// Mail42 erst startet).
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier != nil, LaunchOptions.current.shot == nil else { return }
        MailActions.install()
    }

    /// Vor dem Beenden: Gelesen-Markierungen und Verschobenes noch zum Server bringen.
    func applicationWillTerminate(_ notification: Notification) {
        guard LaunchOptions.current.shot == nil, let engine = AppCore.engine else { return }
        // Mails in der kurzen Bedenkzeit gehen vor dem Beenden noch raus. Geplante bleiben liegen.
        var hurried = false
        for entry in engine.outbox() where entry.undo {
            try? engine.sendOutboxNow(id: entry.id)
            hurried = true
        }
        if hurried {
            let sent = engine.sendDue()
            for e in sent.failed { Log.write("Beenden: \(e)") }
        }
        let report = engine.flushChanges()
        for e in report.errors { Log.write("Beenden: \(e)") }
    }
}

/// Menüs und Tastenkürzel wie in Mac Mail.
private struct Mail42Commands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") { run { $0.openSettings() } }.keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button("Neue Mail") { run { app in Task { await app.compose("new") } } }.keyboardShortcut("n", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Drucken …") { run { app in Task { await app.mail.reader.print() } } }.keyboardShortcut("p", modifiers: .command)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("In allen Konten suchen") { run { $0.focusSearch += 1 } }.keyboardShortcut("k", modifiers: .command)
        }
        CommandMenu("Postfach") {
            Button("Neue Mails abrufen") { run { app in Task { await app.sync(manual: true) } } }.keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Startseite") { run { $0.navigate("home") } }.keyboardShortcut("1", modifiers: .command)
            Button("Alle Eingänge") { run { $0.navigate("all-inboxes") } }.keyboardShortcut("2", modifiers: .command)
            Divider()
            Button("Ansicht wechseln (mit oder ohne Ordnerleiste)") { run { $0.toggleSidebar() } }.keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Konto oder Ordner wechseln …") { run { if $0.sidebarCollapsed { $0.openPlaces += 1 } } }.keyboardShortcut("o", modifiers: [.command])
            Button("Mails in Ordner sortieren …") { run { app in Task { await app.showFolderSort() } } }
            Button("Mails mit KI aufräumen …") { run { $0.openCleanup() } }
            Button("Letztes Aufräumen rückgängig") { run { app in Task { await app.undoCleanup() } } }
        }
        CommandMenu("E-Mail") {
            Button("Antworten") { act("reply") }.keyboardShortcut("r", modifiers: .command)
            Button("Allen antworten") { act("reply-all") }.keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Weiterleiten") { act("forward") }.keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Button("Archivieren") { act("archive") }.keyboardShortcut("a", modifiers: [.command, .control])
            Button("Als gelesen/ungelesen markieren") { act("toggle-read") }.keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Markieren") { act("toggle-flag") }.keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button("Letztes Löschen oder Verschieben zurücknehmen") { run { app in Task { await app.undoLastMove() } } }
        }
    }

    private func run(_ work: @escaping @MainActor (AppModel) -> Void) {
        Task { @MainActor in work(AppModel.shared) }
    }

    /// Befehle für die ausgewählten Mails der Liste.
    private func act(_ action: String) {
        Task { @MainActor in
            let app = AppModel.shared
            guard app.page == .mail else { return }
            await app.mail.run(action)
        }
    }
}

/// Nur für die automatischen Bildschirmfotos im Bau (`--shot=pfad.png`): Nach kurzer Wartezeit werden
/// alle Fenster als PNG abgelegt (Hauptfenster unter `pfad.png`, weitere als `pfad-2.png` …), dann endet die App.
enum Snapshot {
    private static var scheduled = false

    @MainActor
    static func scheduleIfRequested() {
        guard let path = LaunchOptions.current.shot, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchOptions.current.shotDelay) {
            Task { @MainActor in
                await capture(to: path)
                NSApp.terminate(nil)
            }
        }
    }

    @MainActor
    private static func capture(to path: String) async {
        var windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.width > 200 }
        // Hauptfenster zuerst, danach die übrigen von hinten nach vorn.
        windows.sort { a, b in
            if a.identifier?.rawValue == "main" { return true }
            if b.identifier?.rawValue == "main" { return false }
            return a.orderedIndex > b.orderedIndex
        }
        let base = (path as NSString).deletingPathExtension
        var n = 1
        for window in windows {
            guard let image = await render(window) else { continue }
            let target = n == 1 ? path : "\(base)-\(n).png"
            if let png = image.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: target))
                n += 1
            }
        }
    }

    /// Fensterinhalt zeichnen. Web- und PDF-Ansichten zeichnen sich so nicht mit; ihr Bild wird darübergelegt.
    @MainActor
    private static func render(_ window: NSWindow) async -> NSBitmapImageRep? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        let all = allSubviews(of: view)
        let webs = all.compactMap { $0 as? WKWebView }.filter { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 10 }
        let pdfs = all.compactMap { $0 as? PDFView }.filter { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 10 }
        guard !webs.isEmpty || !pdfs.isEmpty else { return rep }
        // (Bereich, Bild, sichtbarer Ausschnitt)
        var shots: [(NSRect, NSImage, NSRect)] = []
        for pdf in pdfs {
            let visible = pdf.convert(pdf.bounds, to: view)
            for page in pdf.visiblePages {
                let box = pdf.displayBox
                let rect = pdf.convert(pdf.convert(page.bounds(for: box), from: page), to: view)
                guard rect.width > 1, rect.height > 1 else { continue }
                let image = page.thumbnail(of: NSSize(width: rect.width * 2, height: rect.height * 2), for: box)
                shots.append((rect, image, visible))
            }
        }
        for web in webs {
            let image: NSImage? = await withCheckedContinuation { done in
                web.takeSnapshot(with: nil) { image, _ in done.resume(returning: image) }
            }
            if let image {
                let rect = web.convert(web.bounds, to: view)
                shots.append((rect, image, rect))
            }
        }
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            let flip = { (r: NSRect) in view.isFlipped ? NSRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height) : r }
            for (rect, image, visible) in shots {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: flip(visible)).addClip()
                image.draw(in: flip(rect))
                NSGraphicsContext.restoreGraphicsState()
            }
            context.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }
}
