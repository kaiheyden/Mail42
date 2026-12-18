import SwiftUI

/// Regeln für neue Mails (Kai 13.12.2026, wie Android aeea237): „Wenn der Absender amazon.de enthält,
/// verschiebe nach Bestellungen.“ Sie laufen nach jedem Abholen für neue Mails im Eingang.
/// `fromMessage` ≠ 0: gleich eine neue Regel mit dem Absender dieser Mail öffnen.
struct RulesView: View {
    let fromMessage: Int64
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var rules: [MailRule]?
    @State private var editing: MailRule?
    @State private var version = 0

    static func empty() -> MailRule {
        MailRule(id: 0, name: "", enabled: true, accountId: 0, fromContains: "", toContains: "", subjectContains: "",
                 action: .move, folderKey: "", category: "", markRead: false, since: 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: editing == nil ? "Regeln" : (editing!.id == 0 ? "Neue Regel" : "Regel bearbeiten"), onBack: goBack) {
                if editing == nil {
                    Button { withAnimation(Motion.spec) { editing = Self.empty() } } label: {
                        Image(systemName: "plus").font(.system(size: 19, weight: .medium)).foregroundColor(p.link)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .accessibilityLabel("Neue Regel")
                }
            }
            if let e = editing {
                RuleEditor(start: e) { withAnimation(Motion.spec) { editing = nil }; version += 1 }
                    .id(e.id == 0 ? "neu-\(e.fromContains)" : "r\(e.id)")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        T("Regeln sortieren neue Mails gleich nach dem Abholen, zum Beispiel alles von amazon.de in „Bestellungen“. Sie gelten für Mails, die nach dem Anlegen ankommen.",
                          size: 14, color: p.text2)
                        if let list = rules {
                            if list.isEmpty {
                                T("Noch keine Regel. Tipp: In einer Mail über „…“ › „Regel erstellen …“ ist der Absender schon eingetragen.",
                                  size: 14, color: p.text3).padding(.top, 8)
                            }
                            ForEach(list, id: \.id) { r in ruleRow(r) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 30)
                }
            }
        }
        .background(p.background.ignoresSafeArea())
        .swipeBack(goBack)
        .task(id: version) { rules = await AppCore.quiet("Regeln") { $0.mailRules() } ?? [] }
        .task {
            if fromMessage != 0 {
                let id = fromMessage
                editing = (await AppCore.quiet("Regel") { try $0.mailRuleFromMessage(messageId: id) }) ?? Self.empty()
            }
        }
    }

    private func goBack() {
        if editing != nil { withAnimation(Motion.spec) { editing = nil } } else { app.back() }
    }

    private func ruleRow(_ r: MailRule) -> some View {
        HStack(spacing: 8) {
            Button { withAnimation(Motion.spec) { editing = r } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    T(r.name, size: 15.5, color: r.enabled ? p.text : p.text3, weight: .semibold, lines: 1)
                    T(Self.describe(app, r), size: 13, color: p.text2, lines: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
            Toggle("", isOn: Binding(get: { r.enabled }, set: { on in
                var n = r
                n.enabled = on
                Task {
                    let saved = n
                    _ = await AppCore.quiet("Regel") { try $0.saveMailRule(rule: saved) }
                    version += 1
                }
            }))
            .labelsHidden().tint(p.link)
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.surface))
    }

    /// „Absender enthält amazon.de → nach Bestellungen“ in einer Zeile.
    static func describe(_ app: AppModel, _ r: MailRule) -> String {
        var ifs: [String] = []
        if !r.fromContains.trimmingCharacters(in: .whitespaces).isEmpty { ifs.append("Absender enthält \(r.fromContains)") }
        if !r.toContains.trimmingCharacters(in: .whitespaces).isEmpty { ifs.append("an \(r.toContains)") }
        if !r.subjectContains.trimmingCharacters(in: .whitespaces).isEmpty { ifs.append("Betreff enthält \(r.subjectContains)") }
        var what: String
        switch r.action {
        case .move: what = "nach „" + (folderName(app, r.folderKey) ?? "?") + "“"
        case .archive: what = "archivieren"
        case .delete: what = "löschen"
        case .flag: what = "markieren"
        case .markRead: what = "als gelesen"
        case .category: what = "Kategorie „\(r.category)“"
        }
        if r.markRead && r.action != .markRead { what += ", gelesen" }
        let account = app.accounts.first { $0.id == r.accountId }?.label ?? "Alle Konten"
        return ifs.joined(separator: ", ") + " → " + what + " · " + account
    }

    static func folderName(_ app: AppModel, _ key: String) -> String? {
        app.sidebar.flatMap(\.items).first { $0.key == key }?.title
    }
}

private struct RuleEditor: View {
    let onDone: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var r: MailRule
    @State private var hits: UInt32?
    @State private var error: String?

    private let actions: [(RuleAction, String)] = [(.move, "Verschieben"), (.archive, "Archivieren"), (.delete, "Löschen"),
                                                    (.flag, "Markieren"), (.markRead, "Als gelesen"), (.category, "Kategorie")]

    init(start: MailRule, onDone: @escaping () -> Void) {
        _r = State(initialValue: start)
        self.onDone = onDone
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                field("Name (leer = automatisch)", $r.name)
                label("Wenn")
                field("Absender enthält, z. B. amazon.de, ebay.de", $r.fromContains)
                field("Empfänger enthält", $r.toContains)
                field("Betreff enthält", $r.subjectContains)
                T("Mehrere Möglichkeiten mit Komma trennen. Alle ausgefüllten Felder müssen passen.", size: 12.5, color: p.text3)
                if let hits {
                    T(hits == 0 ? "Im Eingang passt gerade keine Mail." : "Im Eingang passen gerade \(hits) Mails.", size: 13, color: p.link)
                        .padding(.top, 6)
                }

                label("Konto")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if r.action != .move { Pill(text: "Alle Konten", filled: r.accountId == 0) { r.accountId = 0 } }
                        ForEach(app.accounts, id: \.id) { a in
                            Pill(text: a.label, filled: r.accountId == a.id) { r.accountId = a.id; r.folderKey = "" }
                        }
                    }
                }

                label("Dann")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(actions.indices, id: \.self) { i in
                            let item = actions[i]
                            Pill(text: item.1, filled: r.action == item.0) {
                                // Verschieben geht nur innerhalb eines Kontos: dann das erste Konto vorwählen.
                                r.action = item.0
                                if item.0 == .move && r.accountId == 0 { r.accountId = app.accounts.first?.id ?? 0 }
                            }
                        }
                    }
                }
                if r.action == .move { folders }
                if r.action == .category { field("Name der Kategorie", $r.category).padding(.top, 8) }
                if r.action != .markRead {
                    Toggle(isOn: $r.markRead) { T("Außerdem als gelesen markieren", size: 14.5) }
                        .tint(p.link).padding(.top, 12)
                }

                if let error { T(error, size: 14, color: p.danger).padding(.top, 8) }
                HStack(spacing: 10) {
                    Button { Task { await save() } } label: {
                        Text("Speichern").font(Fonts.ui(15, .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(p.brand))
                    }
                    .buttonStyle(FullTap())
                    if r.id != 0 {
                        Button { Task { await applyNow() } } label: {
                            T("Jetzt anwenden", size: 14.5, color: p.link, weight: .semibold).padding(.horizontal, 8).padding(.vertical, 10)
                        }
                        .buttonStyle(FullTap())
                        Button {
                            let id = r.id
                            Task {
                                _ = await AppCore.quiet("Regel löschen") { try $0.deleteMailRule(id: id) }
                                onDone()
                            }
                        } label: {
                            T("Löschen", size: 14.5, color: p.danger, weight: .semibold).padding(.horizontal, 8).padding(.vertical, 10)
                        }
                        .buttonStyle(FullTap())
                    }
                }
                .padding(.top, 14).padding(.bottom, 24)
            }
            .padding(.horizontal, 16)
        }
        .task(id: "\(r.fromContains)|\(r.toContains)|\(r.subjectContains)|\(r.accountId)") {
            // Vorschau: wie viele Mails im Eingang würden jetzt passen (kurz nach dem Tippen).
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            let rule = r
            hits = await AppCore.quiet("Regel prüfen") { $0.mailRuleMatches(rule: rule) }
        }
    }

    @ViewBuilder
    private var folders: some View {
        let list = app.sidebar.filter { $0.accountId == r.accountId }.flatMap(\.items).filter {
            // Eingang, Entwürfe und Gesendet sind als Ziel sinnlos.
            $0.key.hasPrefix("folder:") && $0.icon != .inbox && $0.icon != .drafts && $0.icon != .sent
        }
        label("In den Ordner")
        if list.isEmpty { T("Für dieses Konto sind noch keine Ordner da.", size: 13, color: p.text3) }
        VStack(spacing: 0) {
            ForEach(list, id: \.key) { f in
                let on = r.folderKey == f.key
                Button { r.folderKey = f.key } label: {
                    HStack {
                        T(f.title, size: 14.5, color: on ? p.link : p.text, weight: on ? .semibold : .regular, lines: 1)
                        Spacer()
                        if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundColor(p.link) }
                    }
                    .padding(.leading, 14 + 14 * CGFloat(f.depth)).padding(.trailing, 14).padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
    }

    private func label(_ text: String) -> some View {
        T(text.uppercased(), size: 11.5, color: p.text3, weight: .semibold, tracking: 1.2).padding(.top, 16).padding(.bottom, 6)
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        TextField("", text: value, prompt: Text(title).foregroundColor(p.text3))
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
            .padding(.bottom, 6)
    }

    private func save() async {
        let rule = r
        do {
            _ = try await AppCore.run { try $0.saveMailRule(rule: rule) }
            app.show("Regel gespeichert. Sie gilt für neue Mails.")
            onDone()
        } catch { self.error = error.text }
    }

    private func applyNow() async {
        let rule = r
        do {
            _ = try await AppCore.run { try $0.saveMailRule(rule: rule) }
            let n = try await AppCore.run { try $0.applyMailRuleNow(id: rule.id) }
            app.show(n == 0 ? "Keine Mail im Eingang passt." : "\(n) Mails bearbeitet.")
            await app.refreshNow()
            onDone()
        } catch { self.error = error.text }
    }
}
