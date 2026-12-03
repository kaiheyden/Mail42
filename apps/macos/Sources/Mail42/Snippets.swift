import AppKit
import SwiftUI

/// Textbausteine wie unter Windows: häufige Antworten einmal schreiben und beim Verfassen einfügen.
/// {vorname}, {name} und {datum} füllt der Kern beim Einfügen.

/// Knopf „Textbaustein“ im Schreibfenster: Menü aller Bausteine, darunter „Textbausteine bearbeiten …“.
struct SnippetMenu: View {
    @ObservedObject var model: ComposeModel
    @ObservedObject var app = AppModel.shared
    @State private var snippets: [TextSnippet] = []

    var body: some View {
        let p = app.modePalette
        Menu {
            ForEach(snippets, id: \.id) { s in
                Button(s.title) { Task { await insert(s.id) } }
            }
            if !snippets.isEmpty { Divider() }
            Button("Textbausteine bearbeiten …") { SnippetsWindow.show() }
        } label: {
            Label("Textbaustein", systemImage: "text.badge.plus").font(Fonts.ui(13))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 12).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.separator))
        .help("Textbaustein einfügen: häufige Antworten mit zwei Klicks")
        .task(id: app.snippetsVersion) { snippets = AppCore.engine.snippets() }
    }

    private func insert(_ id: String) async {
        let to = model.to
        do {
            let text = try await AppCore.run { try $0.snippetText(id: id, to: to) }
            model.insertSnippet(text)
        } catch {
            Log.write("Textbaustein: \(error.text)")
            model.error = error.text
        }
    }
}

extension ComposeModel {
    /// Fügt den Baustein an der Schreibmarke ein, wie getippt (⌘Z nimmt ihn wieder heraus).
    /// Steht die Schreibmarke nicht im Text, kommt der Baustein an den Anfang, vor Signatur und Verlauf.
    func insertSnippet(_ snippet: String) {
        if let editor = window?.firstResponder as? NSTextView, editor.string == body {
            let range = editor.selectedRange()
            let all = editor.string as NSString
            let end = range.location + range.length
            let rest = end < all.length ? all.substring(from: end) : ""
            var text = snippet
            // Steht direkt dahinter schon Text (etwa die Signatur), kommt eine Leerzeile dazwischen.
            if !rest.isEmpty && !rest.hasPrefix("\n") { text += "\n\n" } else if !rest.isEmpty && !rest.hasPrefix("\n\n") { text += "\n" }
            editor.insertText(text, replacementRange: range)
            return
        }
        if body.isEmpty { body = snippet } else { body = snippet + (body.hasPrefix("\n") ? "\n" : "\n\n") + body }
    }
}

/// Fenster zum Verwalten: links die Liste, rechts Name und Text. Speichern und Löschen wirken sofort.
final class SnippetsWindow: NSObject, NSWindowDelegate {
    private static var current: SnippetsWindow?
    private let window: NSWindow

    @MainActor
    static func show() {
        if let current { current.window.makeKeyAndOrderFront(nil); return }
        let w = SnippetsWindow(size: NSSize(width: 720, height: 480))
        current = w
        w.window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private init(size: NSSize) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Textbausteine · Mail42"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SnippetsView { [weak self] in self?.window.close() }.padding(.top, 20))
        window.delegate = self
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        SnippetsWindow.current = nil
    }
}

struct SnippetsView: View {
    let done: () -> Void
    @ObservedObject var app = AppModel.shared
    @State private var snippets: [TextSnippet] = []
    @State private var selected: String?
    @State private var title = ""
    @State private var text = ""
    @State private var status = ""

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 14) {
            Text("Textbausteine").font(Fonts.ui(20, .semibold)).foregroundColor(p.textPrimary)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 8) {
                    List(selection: Binding(get: { selected }, set: { id in select(id) })) {
                        ForEach(snippets, id: \.id) { s in Text(s.title).tag(Optional(s.id)) }
                    }
                    .frame(width: 210, height: 290)
                    Button("Neuer Baustein") { select(nil) }
                        .buttonStyle(SoftButtonStyle(palette: p))
                        .frame(width: 210)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Name").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                    TextField("Zum Beispiel: Termin bestätigen", text: $title).textFieldStyle(.roundedBorder)
                    Text("Text").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                    TextEditor(text: $text)
                        .font(Fonts.ui(13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 170)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
                    Text("{vorname} und {name} füllt Mail42 mit dem ersten Empfänger, {datum} mit dem heutigen Tag.")
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Speichern") { save() }.buttonStyle(AccentButtonStyle(palette: p))
                        Button("Löschen") { delete() }.buttonStyle(SoftButtonStyle(palette: p)).disabled(selected == nil)
                        Text(status).font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Fertig", action: done).buttonStyle(SoftButtonStyle(palette: p)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 720)
        .background(p.background)
        .onAppear {
            snippets = AppCore.engine.snippets()
            select(snippets.first?.id)
        }
    }

    private func select(_ id: String?) {
        selected = id
        let s = snippets.first { $0.id == id }
        title = s?.title ?? ""
        text = s?.text ?? ""
        status = ""
    }

    private func save() {
        do {
            let saved = try AppCore.engine.saveSnippet(snippet: TextSnippet(id: selected ?? "", title: title, text: text))
            snippets = AppCore.engine.snippets()
            selected = saved.id
            status = "Gespeichert"
            app.snippetsVersion += 1
        } catch {
            status = error.text
        }
    }

    private func delete() {
        guard let id = selected else { return }
        do {
            try AppCore.engine.deleteSnippet(id: id)
            snippets = AppCore.engine.snippets()
            select(nil)
            status = "Gelöscht"
            app.snippetsVersion += 1
        } catch {
            status = error.text
        }
    }
}
