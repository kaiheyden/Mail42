import SwiftUI

/// Regeln für neue Mails (Kai, 13.12.2026, wie Android): Wenn Absender/Empfänger/Betreff passt, dann
/// verschieben, archivieren, löschen, gelesen setzen, markieren oder eine Kategorie setzen. Der Kern wendet
/// sie beim Abgleich selbst auf neue Mails im Eingang an.
struct RulesSection: View {
    @EnvironmentObject var app: AppModel
    @State private var rules: [MailRule] = []

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 8) {
            Text("Gilt für neue Mails im Eingang, sobald die Regel angelegt ist. Mehrere Wörter mit Komma: eins davon reicht.")
                .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            if rules.isEmpty {
                Text("Noch keine Regeln.").font(Fonts.ui(13)).foregroundColor(p.textTertiary)
            }
            ForEach(rules, id: \.id) { r in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(get: { r.enabled }, set: { on in
                        var changed = r
                        changed.enabled = on
                        Task { _ = await AppCore.quiet("Regel") { try $0.saveMailRule(rule: changed) }; load() }
                    }))
                    .toggleStyle(SlimSwitchStyle(palette: p)).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name.isEmpty ? "Regel" : r.name).font(Fonts.ui(13.5, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                        Text(RuleSheet.summary(r, app)).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button("Bearbeiten") { app.sheet = .rule(r) }.buttonStyle(SoftButtonStyle(palette: p))
                }
                .padding(.vertical, 4)
            }
            Button("Neue Regel …") {
                app.sheet = .rule(MailRule(id: 0, name: "", enabled: true, accountId: 0, fromContains: "", toContains: "",
                                           subjectContains: "", action: .markRead, folderKey: "", category: "", markRead: false, since: 0))
            }
            .buttonStyle(SoftButtonStyle(palette: p))
            .padding(.top, 2)
        }
        .onAppear { load() }
        .onChange(of: app.rulesVersion) { _ in load() }
    }

    private func load() { rules = AppCore.engine.mailRules() }
}

struct RuleSheet: View {
    @State var rule: MailRule
    @EnvironmentObject var app: AppModel
    @State private var matches: UInt32 = 0
    @State private var error = ""

    private static let actions: [(RuleAction, String)] = [
        (.move, "In Ordner verschieben"), (.archive, "Archivieren"), (.delete, "In den Papierkorb"),
        (.markRead, "Als gelesen markieren"), (.flag, "Markieren"), (.category, "Kategorie setzen"),
    ]

    var body: some View {
        let p = app.modePalette
        let accounts = app.sections.filter { $0.accountId != 0 }
        DialogFrame(title: rule.id == 0 ? "Neue Regel" : "Regel bearbeiten", width: 560, primary: "Speichern",
                    extra: rule.id == 0 ? nil : "Löschen",
                    onExtra: { remove() },
                    onPrimary: { save() },
                    onCancel: { app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                labeled("Name", p) {
                    TextField("z. B. Rechnungen", text: $rule.name).textFieldStyle(.roundedBorder)
                }
                labeled("Konto", p) {
                    Picker("", selection: Binding(get: { rule.accountId }, set: { rule.accountId = $0; if $0 == 0 && rule.action == .move { rule.folderKey = "" } })) {
                        Text("Alle Konten").tag(Int64(0))
                        ForEach(accounts, id: \.accountId) { Text($0.title).tag($0.accountId) }
                    }
                    .labelsHidden().frame(width: 260)
                }
                Text("Wenn").font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary).padding(.top, 2)
                labeled("Absender enthält", p) { TextField("z. B. amazon.de, paypal", text: $rule.fromContains).textFieldStyle(.roundedBorder) }
                labeled("Empfänger enthält", p) { TextField("", text: $rule.toContains).textFieldStyle(.roundedBorder) }
                labeled("Betreff enthält", p) { TextField("z. B. Rechnung", text: $rule.subjectContains).textFieldStyle(.roundedBorder) }
                Text("Dann").font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary).padding(.top, 2)
                labeled("Aktion", p) {
                    Picker("", selection: $rule.action) {
                        ForEach(Self.actions, id: \.1) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden().frame(width: 260)
                }
                if rule.action == .move {
                    if rule.accountId == 0 {
                        Text("Zum Verschieben bitte oben ein Konto wählen.").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    } else {
                        let folders = (accounts.first { $0.accountId == rule.accountId }?.items ?? []).filter { $0.key.hasPrefix("folder:") }
                        labeled("Ordner", p) {
                            Picker("", selection: $rule.folderKey) {
                                Text("Ordner wählen").tag("")
                                ForEach(folders, id: \.key) { f in
                                    Text(String(repeating: "   ", count: Int(f.depth)) + f.title).tag(f.key)
                                }
                            }
                            .labelsHidden().frame(width: 260)
                        }
                    }
                }
                if rule.action == .category {
                    labeled("Kategorie", p) { TextField("z. B. Buchhaltung", text: $rule.category).textFieldStyle(.roundedBorder) }
                }
                if rule.action != .markRead && rule.action != .delete {
                    Toggle("Zusätzlich als gelesen markieren", isOn: $rule.markRead).toggleStyle(.checkbox)
                }
                if matches > 0 {
                    Text(matches == 1 ? "Passt auf 1 Mail, die schon da ist." : "Passt auf \(matches) Mails, die schon da sind.")
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                }
                if !error.isEmpty {
                    Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: "\(rule.accountId)|\(rule.fromContains)|\(rule.toContains)|\(rule.subjectContains)") {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let r = rule
            matches = (try? await AppCore.run { $0.mailRuleMatches(rule: r) }) ?? 0
        }
    }

    private func labeled<C: View>(_ title: String, _ p: Palette, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(title).font(Fonts.ui(13)).foregroundColor(p.textSecondary).frame(width: 130, alignment: .leading)
            content()
        }
    }

    private func save() {
        let r = rule
        let existing = matches
        Task {
            do {
                let saved = try await AppCore.run { try $0.saveMailRule(rule: r) }
                app.sheet = nil
                app.rulesVersion += 1
                // Auf vorhandene Mails nur auf Wunsch anwenden.
                if r.id == 0 && existing > 0 {
                    let alert = NSAlert()
                    alert.messageText = "Auch auf die \(existing) Mails anwenden, die schon da sind?"
                    alert.informativeText = "Sonst gilt die Regel nur für neue Mails."
                    alert.addButton(withTitle: "Jetzt anwenden")
                    alert.addButton(withTitle: "Nur neue Mails")
                    if alert.runModal() == .alertFirstButtonReturn {
                        let id = saved.id
                        let n = (try? await AppCore.run { try $0.applyMailRuleNow(id: id) }) ?? 0
                        await app.mail.refresh()
                        await app.refreshSidebar()
                        app.pushChangesSoon()
                        app.showToast(n == 1 ? "Regel auf 1 Mail angewendet" : "Regel auf \(n) Mails angewendet")
                    }
                }
            } catch {
                self.error = error.text
            }
        }
    }

    private func remove() {
        let id = rule.id
        Task {
            _ = await AppCore.quiet("Regel löschen") { try $0.deleteMailRule(id: id) }
            app.sheet = nil
            app.rulesVersion += 1
        }
    }

    /// Kurz in Worten: „Absender: amazon.de → In Ordner Rechnungen“.
    static func summary(_ r: MailRule, _ app: AppModel) -> String {
        var when: [String] = []
        if !r.fromContains.isEmpty { when.append("Absender: " + r.fromContains) }
        if !r.toContains.isEmpty { when.append("An: " + r.toContains) }
        if !r.subjectContains.isEmpty { when.append("Betreff: " + r.subjectContains) }
        var then = actions.first { $0.0 == r.action }?.1 ?? ""
        if r.action == .move {
            let name = app.sections.first { $0.accountId == r.accountId }?.items.first { $0.key == r.folderKey }?.title ?? ""
            if !name.isEmpty { then = "Nach „\(name)“" }
        }
        if r.action == .category && !r.category.isEmpty { then = "Kategorie „\(r.category)“" }
        if r.markRead && r.action != .markRead { then += ", gelesen" }
        return when.joined(separator: " · ") + "  →  " + then
    }
}
