import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fenster zum Schreiben: neue Mail, Antwort oder Weiterleitung. Dateien lassen sich hineinziehen.
@MainActor
final class ComposeModel: ObservableObject {
    @Published var draft: Draft
    let accounts: [Account]
    @Published var accountId: Int64
    @Published var to: String
    @Published var cc: String
    @Published var bcc: String
    @Published var subject: String
    @Published var body: String
    /// Formatierter Text (HTML) aus der Formatierungsleiste, leer ohne Formatierung.
    @Published var bodyHtml: String
    /// Diktat läuft: unten steht „Deep Thought hört zu …“.
    @Published var listening = false
    let rich = RichTextController()
    @Published var attachments: [DraftAttachment] { didSet { if let i = lookIndex, i >= attachments.count { lookIndex = nil } } }
    /// Der zuletzt angesehene Anhang; die Leertaste zeigt ihn wieder (Quick Look).
    @Published var lookIndex: Int?
    @Published var showCopies: Bool
    @Published var busy = false
    @Published var error: String?
    @Published var saveLabel = "Entwurf sichern"
    @Published var suggestions: [String] = []
    @Published var suggestFor: String?
    /// Rechtschreibprüfung (Kai, 14.12.2026): läuft gerade, und das Ergebnis für das Blatt.
    @Published var checking = false
    @Published var checkResult: TextCheck?
    @Published var checkShown = false
    /// Empfängerfeld mit der Schreibmarke ("to", "cc", "bcc") und der Chip, den ⌫ schon markiert hat (Kai, 14.12.2026).
    var recipientFocus: String?
    @Published var armedChip: String?
    var keyMonitor: Any?

    /// ⌫ im leeren Empfängerfeld: erst den letzten Chip markieren, beim zweiten Mal entfernen (wie Apple Mail).
    func backspaceInRecipients() -> Bool {
        guard let key = recipientFocus else { return false }
        let value = key == "to" ? to : key == "cc" ? cc : bcc
        let parts = ComposeView.splitRecipients(value)
        guard parts.tail.isEmpty, !parts.done.isEmpty else { armedChip = nil; return false }
        if armedChip == key {
            let rest = Array(parts.done.dropLast())
            let joined = rest.isEmpty ? "" : rest.joined(separator: ", ") + ", "
            withAnimation(Motion.soft) {
                switch key {
                case "to": to = joined
                case "cc": cc = joined
                default: bcc = joined
                }
            }
            armedChip = nil
        } else {
            armedChip = key
        }
        return true
    }
    private var initial = ""
    var done = false
    weak var window: NSWindow?

    /// Eigenen Text prüfen lassen; das Zitat darunter lässt der Kern weg.
    func checkText() {
        guard !checking else { return }
        checking = true
        let text = body
        Task { @MainActor in
            defer { checking = false }
            do {
                let result = try await AppCore.run { try $0.checkText(text: text) }
                checkResult = result
                checkShown = true
            } catch {
                self.error = "Prüfen ging nicht: \(error.localizedDescription)"
            }
        }
    }

    /// Eine Korrektur übernehmen und aus der Liste nehmen.
    func applyFix(_ fix: TextFix) {
        rich.replaceFirst(fix.from, with: fix.to)
        checkResult?.fixes.removeAll { $0 == fix }
    }

    nonisolated static func finished(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.hasSuffix(",") || t.hasSuffix(";") ? v : t + ", "
    }

    init(draft: Draft, accounts: [Account]) {
        self.draft = draft
        self.accounts = accounts
        accountId = accounts.contains(where: { $0.id == draft.accountId }) ? draft.accountId : (accounts.first?.id ?? draft.accountId)
        // Vorbelegte Empfänger (Antworten, Weiterleiten, Entwurf) sind fertig: mit Komma am Ende stehen sie
        // gleich als Namens-Chips da statt als lange Adresse im Tippfeld (Kai, 15.12.2026).
        to = Self.finished(draft.to)
        cc = Self.finished(draft.cc)
        bcc = Self.finished(draft.bcc)
        subject = draft.subject
        body = draft.body
        bodyHtml = draft.bodyHtml
        attachments = draft.attachments
        showCopies = !(draft.cc.isEmpty && draft.bcc.isEmpty)
        initial = fingerprint
    }

    var title: String {
        let s = subject.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty { return s }
        switch draft.kind {
        case .forward: return "Weiterleiten"
        case .reply, .replyAll: return "Antwort"
        default: return "Neue Mail"
        }
    }

    /// Zum Erkennen, ob etwas geschrieben wurde.
    var fingerprint: String {
        [to, cc, bcc, subject, body, bodyHtml, attachments.map { $0.name + $0.path }.joined(separator: "|")].joined(separator: "\u{1}")
    }

    var dirty: Bool { !done && fingerprint != initial }

    func collect() -> Draft {
        var d = draft
        d.accountId = accountId
        d.to = to
        d.cc = cc
        d.bcc = bcc
        d.subject = subject
        d.body = body
        d.bodyHtml = bodyHtml
        d.attachments = attachments
        return d
    }

    // ---------- Empfänger vorschlagen ----------

    /// Adressen aus Adressbuch und bisherigem Mailverkehr, passend zum zuletzt getippten Empfänger.
    /// Gesucht wird neben der Oberfläche, damit das Tippen nie hakt. Kommt eine ältere Antwort nach
    /// einer neueren an, wird sie verworfen.
    private var suggestRound = 0
    func suggest(_ field: String, text: String) {
        let last = text.components(separatedBy: CharacterSet(charactersIn: ",;")).last?.trimmingCharacters(in: .whitespaces) ?? ""
        suggestRound += 1
        let round = suggestRound
        guard !last.isEmpty else {
            suggestions = []
            return
        }
        Task {
            let found = (try? await AppCore.run { $0.suggestContacts(query: last) }) ?? []
            guard round == self.suggestRound else { return }
            self.suggestions = found
            self.suggestFor = field
        }
    }

    func choose(_ address: String) {
        func replaceLast(_ text: String) -> String {
            var parts = text.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.isEmpty { parts = [""] }
            parts[parts.count - 1] = address
            return parts.filter { !$0.isEmpty }.joined(separator: ", ") + ", "
        }
        switch suggestFor {
        case "cc": cc = replaceLast(cc)
        case "bcc": bcc = replaceLast(bcc)
        default: to = replaceLast(to)
        }
        suggestions = []
    }

    // ---------- Anhänge ----------

    func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { add(url) }
    }

    /// Anhang mit Quick Look zeigen. Weitergeleitete Anhänge liegen noch nicht als Datei vor:
    /// Die kommen erst aus der Originalmail in einen Ordner von Mail42.
    func quickLook(_ index: Int) async {
        guard index >= 0, index < attachments.count else { return }
        var urls: [URL] = []
        for (i, a) in attachments.enumerated() {
            if !a.path.isEmpty {
                urls.append(URL(fileURLWithPath: a.path))
            } else if a.originalIndex >= 0 {
                let id = draft.originalId
                let n = UInt32(a.originalIndex)
                guard let data = await AppCore.quiet("Anhang laden", { try $0.attachment(messageId: id, index: n) }) else {
                    if i == index { return } else { continue }
                }
                let dir = (AppCore.dataDir as NSString).appendingPathComponent("Anhaenge/\(id)")
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let path = (dir as NSString).appendingPathComponent(ReaderModel.safeName(a.name))
                try? data.data.write(to: URL(fileURLWithPath: path))
                urls.append(URL(fileURLWithPath: path))
            }
        }
        guard !urls.isEmpty else { return }
        let shown = min(attachments.prefix(index).filter { !$0.path.isEmpty || $0.originalIndex >= 0 }.count, urls.count - 1)
        let url = urls[shown]
        await Preview.toggle(path: url.path, name: attachments[index].name)
    }

    func add(_ url: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        attachments.append(DraftAttachment(name: url.lastPathComponent, path: url.path, originalIndex: -1, sizeLabel: Self.sizeLabel(size)))
    }

    static func sizeLabel(_ bytes: Int64) -> String {
        switch bytes {
        case ..<1024: return "\(bytes) B"
        case ..<(1024 * 1024): return "\(bytes / 1024) KB"
        default: return String(format: "%.1f MB", Double(bytes) / 1_048_576).replacingOccurrences(of: ".", with: ",")
        }
    }

    // ---------- Sichern und Senden ----------

    /// Sichert den Stand im Ordner „Entwürfe“ des Kontos. Das Fenster bleibt offen.
    @discardableResult
    func saveDraft() async -> Bool {
        if busy { return false }
        busy = true
        error = nil
        defer { busy = false }
        let d = collect()
        do {
            draft = try await AppCore.run { try $0.saveDraft(draft: d) }
            initial = fingerprint
            saveLabel = "Gesichert"
            Task { await AppModel.shared.afterDraftSaved() }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if self?.done == false { self?.saveLabel = "Entwurf sichern" }
            }
            return true
        } catch {
            Log.write("Entwurf sichern: \(error.text)")
            self.error = "Der Entwurf ließ sich nicht sichern: \(error.text)"
            return false
        }
    }

    /// Diktat: Deep Thought macht aus dem Gesprochenen eine saubere Mail. Sie kommt über die Signatur.
    func polishDictation(_ spoken: String) async -> Bool {
        let original = draft.originalId
        busy = true
        defer { busy = false }
        do {
            let a = try await AppCore.run { try $0.aiDictation(originalId: original, spoken: spoken) }
            let rest = body.drop(while: { $0 == "\n" || $0 == "\r" })
            let mine = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
            body = rest.isEmpty ? mine + "\n" : mine + "\n\n" + rest
            if !a.note.isEmpty { AppModel.shared.showToast(a.note, seconds: 4) }
            return true
        } catch {
            Log.write("Diktat: \(error.text)")
            self.error = error.text
            return false
        }
    }

    /// Senden. Mit Bedenkzeit oder Zeitpunkt wartet die Mail im Postausgang, sonst geht sie sofort raus.
    func send(laterAt: Int64 = 0) async {
        if busy { return }
        let d = collect()
        if d.subject.trimmingCharacters(in: .whitespaces).isEmpty {
            let alert = NSAlert()
            alert.messageText = "Ohne Betreff senden?"
            alert.addButton(withTitle: "Abbrechen")
            alert.addButton(withTitle: "Senden")
            if alert.runModal() != .alertSecondButtonReturn { return }
        }
        busy = true
        error = nil
        defer { busy = false }
        do {
            var wait: UInt32 = 0
            if laterAt == 0 { wait = try await AppCore.run { $0.undoSendSeconds() } }
            if laterAt != 0 || wait > 0 {
                let entry = try await AppCore.run { e in
                    try (laterAt != 0 ? e.sendLater(draft: d, at: laterAt) : e.sendWithUndo(draft: d))
                }
                done = true
                Task { await AppModel.shared.afterQueued(entry) }
            } else {
                let outcome = try await AppCore.run { try $0.send(draft: d) }
                done = true
                Task { await AppModel.shared.afterSent(outcome) }
            }
            window?.close()
        } catch {
            Log.write("Senden: \(error.text)")
            self.error = error.text
        }
    }
}

struct ComposeView: View {
    @ObservedObject var model: ComposeModel
    @ObservedObject var app = AppModel.shared
    @State private var dropTarget = false
    /// Verlauf ganz zeigen (sonst nur die ersten Zeilen, Rest hinter „···“).
    @State private var wholeHistory = false

    /// Zitat nur für die Anzeige aufräumen: Links in Klammern weg, nackte Links auf die Domain kürzen, Leerblöcke raus.
    static func tidyQuote(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "\r", with: "")
        func sub(_ pattern: String, _ with: String) {
            t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        sub("\\s*\\(\\s*https?://[^)\\s]+\\s*\\)", "")
        sub("<https?://[^>\\s]+>", "")
        sub("https?://(www\\.)?([^/\\s)]+)[^\\s)]*", "$2")
        t = t.components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: "[ \\t\u{00A0}]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
        sub("\n{3,}", "\n\n")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    @FocusState private var focus: Field?

    enum Field { case to, cc, bcc, subject, body }

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 0) {
            // Kai, 13.12.2026: Kopf ruhig. X, leise der Titel, Büroklammer, „···“ (Später senden, Textbausteine,
            // Entwurf sichern) und ein runder schwarzer Senden-Knopf.
            HStack(spacing: 6) {
                Button { model.window?.performClose(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundColor(p.textPrimary)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Schließen")
                Text(model.title).font(Fonts.ui(14)).foregroundColor(p.textTertiary).lineLimit(1)
                    .padding(.leading, 4)
                Spacer(minLength: 8)
                if model.busy { ProgressView().controlSize(.small).padding(.trailing, 4) }
                Button { model.attach() } label: {
                    Image(systemName: "paperclip").font(.system(size: 15)).foregroundColor(p.textSecondary)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Datei anhängen. Dateien lassen sich auch ins Fenster ziehen.")
                ComposeMoreMenu(model: model, palette: p)
                Button { Task { await model.send() } } label: {
                    Image(systemName: "paperplane").font(.system(size: 15, weight: .medium))
                        .foregroundColor(p.dark ? .black : .white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(p.dark ? Color.white : Color(hex: "#1A1A1A")))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Senden (⌘↩)")
                .padding(.leading, 4)
            }
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 16))
            .frame(maxWidth: .infinity, alignment: .leading)

            if let error = model.error {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "xmark.octagon.fill").foregroundColor(p.danger)
                    Text(error).font(Fonts.ui(13)).foregroundColor(p.textPrimary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { model.error = nil } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: p.raw.danger, alpha: 0.1)))
                .padding(.horizontal, 20).padding(.bottom, 8)
            }

            // Von, An, Betreff: flache Zeilen mit feinen Linien (wie die Vorlage).
            VStack(spacing: 0) {
                row("Von", p) {
                    if model.accounts.count > 1 {
                        Picker("", selection: $model.accountId) {
                            ForEach(model.accounts, id: \.id) { a in Text(a.label).lineLimit(1).tag(a.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                        .help("Konto, von dem gesendet wird")
                    } else {
                        Text(model.accounts.first?.label ?? "").font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                    }
                    Spacer(minLength: 0)
                }
                row("An", p) {
                    recipientField($model.to, field: .to, key: "to", placeholder: "Name oder Adresse", p)
                    if !model.showCopies {
                        Button { withAnimation(Motion.soft) { model.showCopies = true } } label: {
                            Text("Cc/Bcc").font(Fonts.ui(13)).foregroundColor(p.textTertiary)
                        }
                        .buttonStyle(.plain).help("Kopie und Blindkopie")
                    }
                }
                if model.showCopies {
                    row("Cc", p) { recipientField($model.cc, field: .cc, key: "cc", placeholder: "", p) }
                        .transition(.opacity)
                    row("Bcc", p) { recipientField($model.bcc, field: .bcc, key: "bcc", placeholder: "", p) }
                        .transition(.opacity)
                }
                row("Betreff", p) {
                    field($model.subject, placeholder: "", p).focused($focus, equals: .subject)
                }
            }

            if !model.suggestions.isEmpty {
                // Bis zu 20 Vorschläge: sieben sind sofort zu sehen, der Rest per Scrollen.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.suggestions, id: \.self) { s in
                            Button { model.choose(s) } label: {
                                Text(s).font(Fonts.ui(13)).foregroundColor(p.textPrimary).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(CGFloat(model.suggestions.count), 7) * 26)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .padding(.leading, 92).padding(.trailing, 20).padding(.vertical, 6)
            }


            // Text, Anhänge und der bisherige Verlauf
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !model.attachments.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(model.attachments.enumerated()), id: \.offset) { i, a in
                                HStack(spacing: 10) {
                                    Image(systemName: "eye").font(.system(size: 12)).foregroundColor(p.textSecondary)
                                    Text(a.name).font(Fonts.ui(13)).foregroundColor(p.textPrimary).lineLimit(1)
                                    Text(a.sizeLabel).font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                                    Button { model.attachments.remove(at: i) } label: {
                                        Image(systemName: "xmark").font(.system(size: 9)).foregroundColor(p.textSecondary).frame(width: 22, height: 22)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Anhang entfernen")
                                }
                                .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 6))
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.lookIndex == i ? p.link : Color.clear, lineWidth: 1.5))
                                .contentShape(Rectangle())
                                // Kai, 16.12.2026: Anhang ansehen wie im Finder. Klick zeigt ihn, Leertaste wieder.
                                .onTapGesture {
                                    model.lookIndex = i
                                    // Weg aus dem Textfeld, sonst schreibt die Leertaste danach ein Leerzeichen.
                                    model.window?.makeFirstResponder(nil)
                                    Task { await model.quickLook(i) }
                                }
                                .help("Ansehen (Leertaste)")
                            }
                        }
                    }
                    ZStack(alignment: .topLeading) {
                        if model.body.isEmpty {
                            Text("Schreib deine Nachricht …").font(Fonts.ui(14.5)).foregroundColor(p.textSecondary)
                                .padding(.leading, 5).allowsHitTesting(false)
                        }
                        // Kai, 13.12.2026: Schreiben mit Formatierung wie in einer Textverarbeitung.
                        RichTextEditor(text: $model.body, html: $model.bodyHtml, controller: model.rich,
                                       textColor: NSColor(p.textPrimary), linkColor: NSColor(p.link))
                            .frame(minHeight: 160)
                    }
                    if !model.draft.historyLabel.isEmpty {
                        // Der Verlauf geht beim Senden vollständig und im Original mit. Hier nur ruhig angezeigt
                        // (wie Android): ohne lange Links und Leerblöcke. Kai, 15.12.2026: immer ganz, kein „···“ mehr.
                        let shown = Self.tidyQuote(model.draft.historyText)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.draft.historyLabel).font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                            HStack(alignment: .top, spacing: 10) {
                                Rectangle().fill(p.separator).frame(width: 2)
                                Text(shown).font(Fonts.ui(13)).foregroundColor(p.textSecondary).lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                    }
                }
                .padding(EdgeInsets(top: 14, leading: 20, bottom: 24, trailing: 20))
            }
            // Diktat (Kai, 13.12.2026): statt des System-Fensters eine dezente Leiste „Deep Thought hört zu …“.
            if model.listening {
                ListeningBar(model: model, palette: p)
                    .padding(.horizontal, 14).padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Rectangle().fill(p.separator).frame(height: 1)
            FormatBar(controller: model.rich, palette: p, sparkOn: model.listening, onSpark: {
                withAnimation(Motion.soft) { model.listening.toggle() }
            }, checking: model.checking, onCheck: { model.checkText() })
        }
        .sheet(isPresented: $model.checkShown) {
            TextCheckSheet(model: model, palette: p)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.background)
        .overlay(dropTarget ? RoundedRectangle(cornerRadius: 6).stroke(p.link, lineWidth: 2) : nil)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTarget) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.add(url) }
                }
            }
            return true
        }
        .environment(\.colorScheme, app.isDark ? .dark : .light)
        .onAppear {
            // Beim Antworten gleich losschreiben, sonst zuerst den Empfänger eintragen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if model.to.trimmingCharacters(in: .whitespaces).isEmpty { focus = .to } else { model.rich.focus() }
            }
        }
        .onChange(of: model.subject) { _ in model.window?.title = model.title + " · Mail42" }
        .onChange(of: focus) { f in
            model.armedChip = nil
            switch f {
            case .to: model.recipientFocus = "to"
            case .cc: model.recipientFocus = "cc"
            case .bcc: model.recipientFocus = "bcc"
            default: model.recipientFocus = nil
            }
        }
        // ⌫ löscht Empfänger-Chips (Kai, 14.12.2026). Ein lokaler Tastenwächter, weil macOS 13 kein onKeyPress kennt.
        .onAppear {
            guard model.keyMonitor == nil else { return }
            model.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
                MainActor.assumeIsolated {
                    guard let model, event.window === model.window else { return event }
                    if event.keyCode == 51 && event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                        return model.backspaceInRecipients() ? nil : event
                    }
                    // Leertaste bei gewähltem Anhang: Quick Look wie im Finder (nicht, solange im Text geschrieben wird).
                    if event.keyCode == 49, !model.attachments.isEmpty, !(model.window?.firstResponder is NSText) {
                        let i = min(model.lookIndex ?? 0, model.attachments.count - 1)
                        model.lookIndex = i
                        Task { await model.quickLook(i) }
                        return nil
                    }
                    if model.armedChip != nil { model.armedChip = nil }
                    return event
                }
            }
        }
        .onDisappear {
            if let m = model.keyMonitor { NSEvent.removeMonitor(m); model.keyMonitor = nil }
        }
    }

    private func label(_ text: String, _ p: Palette) -> some View {
        Text(text).font(Fonts.ui(13)).foregroundColor(p.textSecondary).frame(width: 72, alignment: .leading)
    }

    private func field(_ text: Binding<String>, placeholder: String, _ p: Palette) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(Fonts.ui(13.5))
            .foregroundColor(p.textPrimary)
            .frame(height: 30)
    }

    /// Eine flache Zeile im Kopf: leises Etikett links, Inhalt rechts, feine Linie darunter.
    private func row<Content: View>(_ title: String, _ p: Palette, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(Fonts.ui(13.5)).foregroundColor(p.textTertiary).frame(width: 64, alignment: .leading)
                content()
            }
            .padding(.horizontal, 20).padding(.vertical, 6)
            Rectangle().fill(p.separator).frame(height: 1)
        }
    }

    /// Empfänger als ruhige Namens-Chips (Kai, 13.12.2026: „die komplette Adresse ausblenden, der Name reicht“).
    /// Ein Klick auf einen Chip zeigt die Adresse und „Entfernen“. Getippt wird dahinter wie bisher.
    private func recipientField(_ text: Binding<String>, field f: Field, key: String, placeholder: String, _ p: Palette) -> some View {
        let parts = Self.splitRecipients(text.wrappedValue)
        let tail = Binding<String>(
            get: { Self.splitRecipients(text.wrappedValue).tail },
            set: { new in
                let done = Self.splitRecipients(text.wrappedValue).done
                text.wrappedValue = done.isEmpty ? new : done.joined(separator: ", ") + ", " + new
            })
        return FlowLayout(spacing: 5) {
            ForEach(Array(parts.done.enumerated()), id: \.offset) { i, entry in
                RecipientChip(entry: entry, palette: p, marked: model.armedChip == key && i == parts.done.count - 1) {
                    var rest = parts.done
                    rest.remove(at: i)
                    withAnimation(Motion.soft) {
                        text.wrappedValue = rest.isEmpty ? parts.tail : rest.joined(separator: ", ") + ", " + parts.tail
                    }
                }
            }
            TextField(parts.done.isEmpty ? placeholder : "", text: tail)
                .textFieldStyle(.plain)
                .font(Fonts.ui(13.5))
                .foregroundColor(p.textPrimary)
                .frame(minWidth: 160)
                .frame(height: 24)
                .focused($focus, equals: f)
                .onSubmit {
                    if let first = model.suggestions.first { model.choose(first) }
                    else if parts.tail.contains("@") { text.wrappedValue += ", " }
                }
        }
        .padding(.vertical, 3)
        .frame(minHeight: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { focus = f }
        .onChange(of: text.wrappedValue) { value in model.suggest(key, text: value) }
    }

    /// „Anna <a@b.de>, c@d.de, Te“ → fertige Einträge und das, was gerade getippt wird.
    static func splitRecipients(_ text: String) -> (done: [String], tail: String) {
        guard let cut = text.lastIndex(where: { $0 == "," || $0 == ";" }) else { return ([], text) }
        let head = text[..<cut]
        let done = head.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let tail = String(text[text.index(after: cut)...]).drop(while: { $0 == " " })
        return (done, String(tail))
    }
}

/// Ein Empfänger als Chip: nur der Name (ohne Namen die Adresse). Klick zeigt Adresse und „Entfernen“.
private struct RecipientChip: View {
    let entry: String
    let palette: Palette
    var marked = false
    let remove: () -> Void
    @State private var open = false

    private var parts: (name: String, address: String) {
        if let lt = entry.firstIndex(of: "<"), let gt = entry.lastIndex(of: ">"), lt < gt {
            let name = entry[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            let address = String(entry[entry.index(after: lt)..<gt]).trimmingCharacters(in: .whitespaces)
            return (name.isEmpty ? address : name, address)
        }
        return (entry, entry)
    }

    var body: some View {
        let p = palette
        let info = parts
        Button { open = true } label: {
            Text(info.name).font(Fonts.ui(13)).foregroundColor(marked ? .white : p.textPrimary).lineLimit(1)
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule().fill(marked ? Color(nsColor: .controlAccentColor) : p.textPrimary.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(info.address)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if info.name != info.address {
                    Text(info.name).font(Fonts.ui(13, .semibold))
                }
                Text(info.address).font(Fonts.ui(12.5)).foregroundColor(.secondary).textSelection(.enabled)
                Button(role: .destructive) { open = false; remove() } label: {
                    Label("Entfernen", systemImage: "xmark.circle")
                }
                .padding(.top, 2)
            }
            .padding(12)
        }
    }
}

/// Hält die Fenster zum Schreiben und fragt vor dem Schließen, ob ein Entwurf gesichert werden soll.
final class ComposeWindow: NSObject, NSWindowDelegate {
    private static var open: [ComposeWindow] = []
    private let window: NSWindow
    private let model: ComposeModel

    @MainActor
    static func open(draft: Draft, accounts: [Account]) {
        let c = ComposeWindow(draft: draft, accounts: accounts)
        open.append(c)
        c.window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private init(draft: Draft, accounts: [Account]) {
        model = ComposeModel(draft: draft, accounts: accounts)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let size = NSSize(width: min(920, screen.width * 0.9), height: min(780, screen.height * 0.9))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = model.title + " · Mail42"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 420)
        window.contentView = NSHostingView(rootView: ComposeView(model: model).padding(.top, 28))
        window.delegate = self
        window.center()
        model.window = window
    }

    /// Leere oder unveränderte Mail schließt sofort. Sonst fragt Mail42: speichern, verwerfen oder weiter schreiben.
    /// Beim Speichern verschwindet das Fenster sofort; nur wenn das Sichern scheitert, kommt es mit dem Grund zurück.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated {
            guard model.dirty else { return true }
            if asking { return false }
            // Kai, 13.12.2026 (alle Plattformen, ersetzt „Schließen fragt nie“): bei einer angefangenen Mail fragen.
            asking = true
            let ask = NSAlert()
            ask.messageText = "Mail schließen?"
            ask.informativeText = "Du hast angefangen zu schreiben."
            ask.addButton(withTitle: "Als Entwurf speichern")
            ask.addButton(withTitle: "Verwerfen")
            ask.addButton(withTitle: "Weiter schreiben").keyEquivalent = "\u{1b}"
            ask.beginSheetModal(for: sender) { [weak self] answer in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.asking = false
                    switch answer {
                    case .alertFirstButtonReturn: self.saveAndClose(sender)
                    case .alertSecondButtonReturn:
                        // Verwerfen: ein schon gesicherter Entwurf bleibt, wie er war.
                        self.model.done = true
                        sender.close()
                    default: break
                    }
                }
            }
            return false
        }
    }

    private var asking = false

    @MainActor
    private func saveAndClose(_ sender: NSWindow) {
        do {
            sender.orderOut(nil)
            Task { @MainActor in
                // Läuft gerade noch etwas (Diktat, Sichern), kurz warten.
                for _ in 0..<100 where self.model.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
                if await self.model.saveDraft() {
                    self.model.done = true
                    AppModel.shared.showToast("Als Entwurf gesichert", seconds: 3)
                    sender.close()
                } else {
                    sender.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = "Der Entwurf ließ sich nicht sichern"
                    alert.informativeText = (self.model.error ?? "") + "\n\nDie Mail ist noch da. Du kannst es gleich noch einmal versuchen oder sie verwerfen."
                    alert.addButton(withTitle: "Weiter schreiben")
                    alert.addButton(withTitle: "Verwerfen und schließen")
                    alert.beginSheetModal(for: sender) { [weak self] answer in
                        guard let self, answer == .alertSecondButtonReturn else { return }
                        self.model.done = true
                        sender.close()
                    }
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        ComposeWindow.open.removeAll { $0 === self }
    }
}

/// Uhr-Knopf neben „Senden“: die Mail zu einem späteren Zeitpunkt senden.
struct LaterMenu: View {
    @ObservedObject var model: ComposeModel
    @ObservedObject var app = AppModel.shared
    @State private var options: [LaterOption] = []

    var body: some View {
        let p = app.modePalette
        Menu {
            ForEach(options, id: \.at) { o in
                Button(o.label) { Task { await model.send(laterAt: o.at) } }
            }
        } label: {
            Image(systemName: "clock").font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 38, height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.separator))
        .disabled(model.busy)
        .help("Später senden: zu einem Zeitpunkt deiner Wahl")
        .accessibilityLabel("Später senden")
        // Die Vorschläge hängen von der Uhrzeit ab: bei jedem Öffnen des Fensters und jede Minute neu.
        .task {
            while !Task.isCancelled {
                options = AppCore.engine.sendLaterOptions()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

/// Diktieren: dezente Leiste über der Formatleiste. Die Diktierfunktion des Mac schreibt hinein, „Fertig“ lässt
/// Deep Thought daraus eine saubere Mail machen (wie auf Android). Gesendet wird nur auf Knopfdruck.
private struct ListeningBar: View {
    @ObservedObject var model: ComposeModel
    let palette: Palette
    @State private var spoken = ""
    @FocusState private var focused: Bool

    var body: some View {
        let p = palette
        HStack(alignment: .center, spacing: 12) {
            OrangeOrb(moving: true).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.busy ? "Deep Thought schreibt …" : "Deep Thought hört zu …").font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                ZStack(alignment: .topLeading) {
                    if spoken.isEmpty {
                        Text("Sprich einfach. Klick auf „Fertig“, dann macht er die Mail sauber.")
                            .font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#B5652A"))
                    }
                    TextField("", text: $spoken, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                        .lineLimit(1...4)
                        .focused($focused)
                }
            }
            Spacer(minLength: 8)
            Button("Abbrechen") { withAnimation(Motion.soft) { model.listening = false } }
                .buttonStyle(.plain).font(Fonts.ui(12.5)).foregroundColor(p.textTertiary)
            Button {
                let text = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { withAnimation(Motion.soft) { model.listening = false }; return }
                Task {
                    if await model.polishDictation(text) {
                        spoken = ""
                        withAnimation(Motion.soft) { model.listening = false }
                    }
                }
            } label: {
                Text("Fertig").font(Fonts.ui(13.5, .semibold)).foregroundColor(Color(hex: "#C2410C"))
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: "#FF7A1A", alpha: p.dark ? 0.14 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(hex: "#FF7A1A", alpha: 0.28)))
        .onAppear {
            focused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
            }
        }
    }
}

/// „···“ im Kopf: Später senden, Textbausteine, Entwurf sichern.
private struct ComposeMoreMenu: View {
    @ObservedObject var model: ComposeModel
    let palette: Palette
    @ObservedObject var app = AppModel.shared
    @State private var later: [LaterOption] = []
    @State private var snippets: [TextSnippet] = []

    var body: some View {
        Menu {
            Menu("Später senden") {
                ForEach(later, id: \.at) { o in
                    Button(o.label) { Task { await model.send(laterAt: o.at) } }
                }
            }
            Menu("Textbaustein") {
                ForEach(snippets, id: \.id) { s in
                    Button(s.title) { Task { await insert(s.id) } }
                }
                if !snippets.isEmpty { Divider() }
                Button("Textbausteine bearbeiten …") { SnippetsWindow.show() }
            }
            Divider()
            Button(model.saveLabel) { Task { await model.saveDraft() } }
                .keyboardShortcut("s", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundColor(palette.textSecondary)
                .frame(width: 34, height: 34)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Später senden, Textbausteine, Entwurf sichern")
        .task(id: app.snippetsVersion) { snippets = AppCore.engine.snippets() }
        .task {
            while !Task.isCancelled {
                later = AppCore.engine.sendLaterOptions()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    private func insert(_ id: String) async {
        let to = model.to
        if let text = await AppCore.quiet("Textbaustein", { try $0.snippetText(id: id, to: to) }) {
            model.insertSnippet(text)
        }
    }
}


/// Ergebnis der Rechtschreibprüfung (Kai, 14.12.2026): alt rot durchgestrichen, neu grün, Grund klein.
private struct TextCheckSheet: View {
    @ObservedObject var model: ComposeModel
    let palette: Palette

    var body: some View {
        let p = palette
        let fixes = model.checkResult?.fixes ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text(fixes.isEmpty ? "Alles in Ordnung" : "Rechtschreibung").font(Fonts.ui(16, .semibold))
                .foregroundColor(p.textPrimary)
            if fixes.isEmpty {
                Text("Keine Fehler gefunden.").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(fixes.enumerated()), id: \.offset) { _, f in
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.from).font(Fonts.ui(13.5)).strikethrough(true, color: Color(hex: "#D93025"))
                                        .foregroundColor(Color(hex: "#D93025"))
                                    Text(f.to).font(Fonts.ui(13.5, .medium)).foregroundColor(Color(hex: "#188038"))
                                    if !f.why.isEmpty {
                                        Text(f.why).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Übernehmen") { withAnimation(Motion.soft) { model.applyFix(f) } }
                            }
                            .padding(.vertical, 9)
                            Rectangle().fill(p.separator).frame(height: 1)
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
            if let note = model.checkResult?.note, !note.isEmpty {
                Text(note).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if fixes.count > 1 {
                    Button("Alle übernehmen") {
                        for f in fixes { model.applyFix(f) }
                        model.checkShown = false
                    }
                }
                Button("Fertig") { model.checkShown = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(p.background)
    }
}
