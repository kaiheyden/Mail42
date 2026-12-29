import AppKit
import PDFKit
import Quartz
import SwiftUI
import UserNotifications
import WebKit

// ---------- Mail im eigenen Fenster ----------

/// Doppelklick auf eine Mail: Sie öffnet sich in einem eigenen Fenster mit denselben Knöpfen wie im Lesebereich.
final class MessageWindow: NSObject, NSWindowDelegate {
    private static var open: [MessageWindow] = []
    private let window: NSWindow
    private let model: ReaderModel
    let messageId: Int64

    @MainActor
    static func show(_ row: MessageRow) {
        if let existing = open.first(where: { $0.messageId == row.id }) {
            existing.window.makeKeyAndOrderFront(nil)
            return
        }
        let w = MessageWindow(row)
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
    }

    /// Gelöschte oder verschobene Mails haben kein offenes Fenster mehr.
    @MainActor
    static func closeWindows(for ids: Set<Int64>) {
        for w in open where ids.contains(w.messageId) { w.window.close() }
    }

    @MainActor
    private init(_ row: MessageRow) {
        messageId = row.id
        model = ReaderModel()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let size = NSSize(width: min(900, screen.width * 0.9), height: min(820, screen.height * 0.9))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = row.subject.isEmpty ? "(kein Betreff)" : row.subject
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 420)
        window.contentView = NSHostingView(rootView: MessageWindowView(model: model, messageId: row.id))
        window.delegate = self
        window.center()
        if let last = Self.open.last?.window {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 28, y: last.frame.maxY - 28))
        }
        model.onAction = { [weak self] action in
            Task { @MainActor in await self?.run(action) }
        }
        Task { @MainActor in
            await model.show(row, unread: false, flagged: row.flagged)
            if row.unread {
                _ = await AppCore.quiet("Gelesen") { try $0.setRead(messageId: row.id, read: true) }
                AppModel.shared.pushChangesSoon()
                await AppModel.shared.refreshSidebar()
                await AppModel.shared.mail.refresh()
            }
        }
    }

    @MainActor
    private func run(_ action: String) async {
        let app = AppModel.shared
        let id = messageId
        do {
            switch action {
            case "reply", "reply-all", "forward":
                await app.compose(action, messageId: id)
            case "delete", "archive":
                let outcome = try await AppCore.run { e in
                    try (action == "delete" ? e.deleteMessages(messageIds: [id]) : e.archiveMessages(messageIds: [id]))
                }
                finish(outcome)
            case "toggle-read":
                let read = model.unread
                try await AppCore.run { try $0.setRead(messageId: id, read: read) }
                model.updateState(unread: !read, flagged: model.flagged)
                app.pushChangesSoon()
                await app.refreshSidebar()
                await app.mail.refresh()
            case "toggle-flag":
                let flag = !model.flagged
                try await AppCore.run { try $0.setFlagged(messageId: id, flagged: flag) }
                model.updateState(unread: model.unread, flagged: flag)
                app.pushChangesSoon()
                await app.refreshSidebar()
                await app.mail.refresh()
            default:
                if action.hasPrefix("move:") {
                    let key = String(action.dropFirst(5))
                    let outcome = try await AppCore.run { try $0.moveMessages(messageIds: [id], folderKey: key) }
                    finish(outcome)
                }
            }
        } catch {
            Log.write("Fenster \(action): \(error.text)")
            app.showMessage(error.text)
        }
    }

    @MainActor
    private func finish(_ outcome: MoveOutcome) {
        let app = AppModel.shared
        if outcome.ids.isEmpty {
            app.showMessage(outcome.message)
            return
        }
        window.close()
        app.showMoved(outcome)
        Task { await app.mail.refresh() }
    }

    func windowWillClose(_ notification: Notification) {
        MessageWindow.open.removeAll { $0 === self }
    }
}

private struct MessageWindowView: View {
    @ObservedObject var model: ReaderModel
    let messageId: Int64
    @ObservedObject var app = AppModel.shared
    @State private var targets: [SidebarItem] = []

    var body: some View {
        let p = app.modePalette
        ReaderView(model: model, palette: p, inWindow: true, moveTargets: targets)
            .environmentObject(app)
            .padding(.top, 28)
            .background(p.background)
            .environment(\.colorScheme, app.isDark ? .dark : .light)
            .task {
                let id = messageId
                targets = (try? await AppCore.run { try $0.moveTargets(messageId: id) }) ?? []
            }
            .onChange(of: app.isDark) { _ in Task { await model.reload() } }
    }
}

// ---------- PDF-Anhänge ----------

/// PDF-Anhänge öffnen sich in einem eigenen, schlichten Fenster mit Vergrößern, Drucken und Sichern.
final class PdfWindow: NSObject, NSWindowDelegate {
    private static var open: [PdfWindow] = []
    private let window: NSWindow
    private let path: String

    /// Liefert `false`, wenn die Datei kein lesbares PDF ist (dann öffnet sie das Programm des Mac).
    @MainActor
    @discardableResult
    static func show(path: String, title: String) -> Bool {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)), document.pageCount > 0 else { return false }
        let w = PdfWindow(document: document, path: path, title: title)
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
        return true
    }

    @MainActor
    private init(document: PDFDocument, path: String, title: String) {
        self.path = path
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let size = NSSize(width: min(860, screen.width * 0.9), height: min(screen.height * 0.92, 1000))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 360)
        let pdfView = PDFView()
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.backgroundColor = NSColor(hex: "#3A3A3C")
        window.contentView = NSHostingView(rootView: PdfWindowView(pdfView: pdfView, path: path, title: title))
        window.delegate = self
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        PdfWindow.open.removeAll { $0 === self }
    }
}

private struct PdfWindowView: View {
    let pdfView: PDFView
    let path: String
    let title: String
    @ObservedObject var app = AppModel.shared

    var body: some View {
        let p = app.modePalette
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                Spacer()
                ToolButton(icon: "minus.magnifyingglass", label: "Kleiner", showLabel: false, tip: "Verkleinern", palette: p) { pdfView.zoomOut(nil) }
                ToolButton(icon: "plus.magnifyingglass", label: "Größer", showLabel: false, tip: "Vergrößern", palette: p) { pdfView.zoomIn(nil) }
                ToolButton(icon: "arrow.up.left.and.arrow.down.right", label: "Ganze Seite", showLabel: false, tip: "An Fenster anpassen", palette: p) { pdfView.autoScales = true }
                ToolButton(icon: "printer", label: "Drucken", showLabel: true, tip: "Drucken (⌘P)", palette: p) {
                    pdfView.document?.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true)?
                        .runModal(for: pdfView.window ?? NSApp.keyWindow ?? NSWindow(), delegate: nil, didRun: nil, contextInfo: nil)
                }
                ToolButton(icon: "square.and.arrow.down", label: "Sichern", showLabel: true, tip: "Sichern unter …", palette: p) { save() }
                ToolButton(icon: "arrow.up.forward.app", label: "Öffnen in Vorschau", showLabel: false, tip: "Mit dem Programm des Mac öffnen", palette: p) { Shell.open(path) }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(p.background)
            Rectangle().fill(p.separator).frame(height: 1)
            PdfViewHost(view: pdfView)
        }
        .environmentObject(app)
        .environment(\.colorScheme, app.isDark ? .dark : .light)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(atPath: path, toPath: url.path)
        } catch {
            Log.write("PDF sichern: \(error.text)")
        }
    }
}

private struct PdfViewHost: NSViewRepresentable {
    let view: PDFView
    func makeNSView(context: Context) -> PDFView { view }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}

// ---------- Word, Excel & Co. ----------

/// Office-Anhänge lesen wie PDFs (Kai, 15.12.2026): der Kern macht daraus eine schlichte Seite ohne Skripte,
/// hier in einer Webansicht ohne JavaScript und ohne Netz, mit Vergrößern, Sichern und „Öffnen mit …“.
final class OfficeWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static var open: [OfficeWindow] = []
    private let window: NSWindow
    private let web: WKWebView

    @MainActor
    static func show(html: String, path: String, title: String) {
        let w = OfficeWindow(html: html, path: path, title: title)
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private init(html: String, path: String, title: String) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let size = NSSize(width: min(980, screen.width * 0.9), height: min(screen.height * 0.92, 1000))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        web.allowsMagnification = true
        super.init()
        web.navigationDelegate = self
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 360)
        web.loadHTMLString(html, baseURL: nil)
        window.contentView = NSHostingView(rootView: OfficeWindowView(web: web, path: path, title: title))
        window.delegate = self
        window.center()
    }

    // Kein Netz: nur die geladene Seite selbst, Links gehen (wenn überhaupt) in den Browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        if navigationAction.navigationType == .other && (url?.scheme == "about" || url?.scheme == "data" || url == nil) {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated, let url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func windowWillClose(_ notification: Notification) {
        OfficeWindow.open.removeAll { $0 === self }
    }
}

private struct OfficeWindowView: View {
    let web: WKWebView
    let path: String
    let title: String
    @ObservedObject var app = AppModel.shared

    var body: some View {
        let p = Palette(app.darkTheme)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { web.window?.performClose(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundColor(p.textPrimary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Schließen")
                Text(title).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                Spacer()
                ToolButton(icon: "minus.magnifyingglass", label: "Kleiner", showLabel: false, tip: "Verkleinern", palette: p) {
                    web.pageZoom = max(0.5, web.pageZoom - 0.1)
                }
                ToolButton(icon: "plus.magnifyingglass", label: "Größer", showLabel: false, tip: "Vergrößern", palette: p) {
                    web.pageZoom = min(3, web.pageZoom + 0.1)
                }
                ToolButton(icon: "arrow.up.forward.app", label: "Öffnen mit …", showLabel: true, tip: "Mit dem Programm des Mac öffnen (Word, Excel, Numbers …)", palette: p) {
                    if !Shell.open(path) { Shell.reveal(path) }
                }
                ToolButton(icon: "square.and.arrow.down", label: "Sichern", showLabel: true, tip: "Sichern unter …", palette: p) { save() }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(p.background)
            Rectangle().fill(p.separator).frame(height: 1)
            OfficeWebHost(view: web)
        }
        .environmentObject(app)
        .environment(\.colorScheme, .dark)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(atPath: path, toPath: url.path)
        } catch {
            Log.write("Anhang sichern: \(error.text)")
        }
    }
}

private struct OfficeWebHost: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// ---------- Drucken ----------

/// Druckansicht: Die Mail mit Kopf (Von, An, Datum, Betreff) wie auf Papier, darüber „Drucken …“.
/// Der Druckdialog des Mac bietet auch „Als PDF sichern“.
final class PrintWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static var open: [PrintWindow] = []
    private let window: NSWindow
    private let web: WKWebView

    @MainActor
    static func show(html: String, title: String) {
        let w = PrintWindow(html: html, title: title)
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private init(html: String, title: String) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 1000), configuration: config)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let size = NSSize(width: min(860, screen.width * 0.9), height: min(screen.height * 0.92, 980))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: nil)
        window.title = "Drucken: " + (title.isEmpty ? "(kein Betreff)" : title)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 400)
        let web = self.web
        window.contentView = NSHostingView(rootView: PrintWindowView(web: web) { [weak self] in self?.printNow() })
        window.delegate = self
        window.center()
    }

    @MainActor
    private func printNow() {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.topMargin = 36
        info.bottomMargin = 36
        info.leftMargin = 36
        info.rightMargin = 36
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let op = web.printOperation(with: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// Links in der Druckansicht öffnen sich nicht.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)
    }

    func windowWillClose(_ notification: Notification) {
        PrintWindow.open.removeAll { $0 === self }
    }
}

private struct PrintWindowView: View {
    let web: WKWebView
    let print: () -> Void
    @ObservedObject var app = AppModel.shared

    var body: some View {
        let p = app.modePalette
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("So kommt die Mail aufs Papier.").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                Spacer()
                Button("Drucken …", action: print)
                    .buttonStyle(AccentButtonStyle(palette: p))
                    .keyboardShortcut("p", modifiers: .command)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(p.background)
            Rectangle().fill(p.separator).frame(height: 1)
            WebHost(view: web).background(Color.white)
        }
        .environment(\.colorScheme, app.isDark ? .dark : .light)
    }
}

private struct WebHost: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// ---------- Mitteilungen ----------

/// „3 neue Mails“ als Mitteilung des Mac, aber nur, wenn Mail42 gerade nicht vorn ist und es eingeschaltet ist.
enum Notifier {
    private static var asked = false

    /// Deep Thought schlägt etwas vor (Termin eintragen, offene Antwort), nur wenn Mail42 nicht vorn ist.
    @MainActor
    static func suggestion(_ s: BtSuggestion) {
        guard AppModel.shared.settings.notifications, !NSApp.isActive, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = "Deep Thought schlägt vor"
            content.body = s.detail.isEmpty ? s.title : "\(s.title) \(s.detail)"
            center.add(UNNotificationRequest(identifier: "bt-" + s.key, content: content, trigger: nil))
        }
        if asked { send(); return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted { send() }
        }
    }

    /// Neue wichtige Mails (wie Android): eine Mail mit Absender und Betreff, mehrere mit ihren Absendern.
    @MainActor
    static func mails(_ mails: [MessageRow]) {
        guard let first = mails.first, AppModel.shared.settings.notifications, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        if mails.count == 1 {
            content.title = first.sender
            content.body = [first.subject, first.preview].filter { !$0.isEmpty }.joined(separator: "\n")
            // Wie Android (Kai, 16.12.2026): „Löschen“ und „Antworten“ direkt in der Mitteilung.
            content.categoryIdentifier = MailActions.category
            content.userInfo = ["id": NSNumber(value: first.id), "sender": first.sender]
        } else {
            content.title = "\(mails.count) neue Mails"
            content.body = mails.prefix(6).map { "\($0.sender): \($0.subject)" }.joined(separator: "\n")
        }
        content.sound = .default
        post(content)
    }

    /// Das Morgenbriefing von Deep Thought.
    @MainActor
    static func briefing(_ text: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Deep Thought · Dein Morgen"
        content.body = text
        post(content)
    }

    @MainActor
    private static func post(_ content: UNMutableNotificationContent) {
        let center = UNUserNotificationCenter.current()
        MailActions.install()
        let send = { center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) }
        if asked { send(); return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted { send() }
        }
    }

    @MainActor
    static func newMails(_ count: UInt32) {
        guard count > 0, AppModel.shared.settings.notifications, !NSApp.isActive,
              Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = "Mail42"
            content.body = count == 1 ? "Keine Panik. 1 neue Mail." : "Keine Panik. \(count) neue Mails."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if asked {
            send()
            return
        }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted { send() }
        }
    }
}

/// Knöpfe in der Mitteilung einer neuen Mail (wie Android 17dcce3): Löschen, und Antworten mit Textfeld.
/// Die Antwort geht wie jede andere über den Postausgang (mit Rückgängig-Zeit, falls eingestellt).
final class MailActions: NSObject, UNUserNotificationCenterDelegate {
    static let category = "mail42-mail"
    private static let shared = MailActions()
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let center = UNUserNotificationCenter.current()
        let delete = UNNotificationAction(identifier: "delete", title: "Löschen", options: [.destructive])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Antworten", options: [],
                                                  textInputButtonTitle: "Senden", textInputPlaceholder: "Antwort")
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [reply, delete],
                                                                 intentIdentifiers: [], options: [])])
        center.delegate = shared
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let id = (info["id"] as? NSNumber)?.int64Value ?? 0
        let action = response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        Task { @MainActor in
            defer { completionHandler() }
            guard id != 0 else { return }
            let app = AppModel.shared
            switch action {
            case "delete":
                do {
                    let outcome = try await AppCore.run { try $0.deleteMessages(messageIds: [id]) }
                    app.showMoved(outcome)
                    await app.mail.refresh()
                } catch {
                    Log.write("Löschen aus Mitteilung: \(error.text)")
                }
            case "reply":
                guard !text.isEmpty else { return }
                await app.quickReply(messageId: id, text: text)
            default:
                break
            }
        }
    }
}

/// Quick Look wie im Finder (Kai, 16.12.2026: Anhänge beim Schreiben mit der Leertaste ansehen).

@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()
    private var urls: [URL] = []

    func show(_ urls: [URL], at index: Int) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible && self.urls == urls && panel.currentPreviewItemIndex == index {
            panel.orderOut(nil)
            return
        }
        self.urls = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = index
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }

    /// Leertaste im offenen Quick-Look-Fenster schließt es wieder, wie im Finder.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, event.keyCode == 49 else { return false }
        MainActor.assumeIsolated { panel.orderOut(nil) }
        return true
    }
}


/// Vorschau einer Datei wie mit der Leertaste im Finder (Kai, 17.12.2026: „mit Space hat es nicht geklappt“).
/// PDFs und Office-Dateien im eigenen Mail42-Fenster, alles andere mit Quick Look. Die Leertaste öffnet
/// die Vorschau und schließt sie wieder.
@MainActor
enum Preview {
    private static weak var window: NSWindow?
    private static var path = ""

    /// Ist gerade eine Vorschau vorne? Dann schließt die Leertaste sie.
    static func closeIfFront() -> Bool {
        if let w = window, w.isVisible, NSApp.keyWindow === w {
            w.performClose(nil)
            window = nil
            path = ""
            return true
        }
        if let panel = QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil, panel.isVisible {
            panel.orderOut(nil)
            path = ""
            return true
        }
        return false
    }

    static func toggle(path p: String, name: String, mime: String = "") async {
        if p == path, let w = window, w.isVisible {
            w.performClose(nil)
            window = nil
            path = ""
            return
        }
        path = p
        let lower = name.lowercased()
        let pdf = mime.lowercased() == "application/pdf" || lower.hasSuffix(".pdf")
        if pdf, PdfWindow.show(path: p, title: name) {
            window = NSApp.windows.last { $0.title == name && $0.isVisible }
            return
        }
        if !pdf && !AppCore.engine.officeKind(name: name, mime: mime).isEmpty,
           let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            let dark = AppModel.shared.isDark
            if let html = try? await AppCore.run({ try $0.officeHtmlBytes(name: name, data: data, dark: dark) }) {
                OfficeWindow.show(html: html, path: p, title: name)
                window = NSApp.windows.last { $0.title == name && $0.isVisible }
                return
            }
        }
        window = nil
        QuickLook.shared.show([URL(fileURLWithPath: p)], at: 0)
    }
}
