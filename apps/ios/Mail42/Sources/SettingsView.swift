import SwiftUI

/// Einstellungen: oben kompakte Zeilen wie die Übersicht, ein Tipp öffnet den Bereich (Kai, 5.12.).
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var section: Section? = nil

    enum Section: String, CaseIterable, Identifiable {
        case look = "Aussehen"
        case list = "Liste und Wischen"
        case accounts = "Konten"
        case calendar = "Kalender"
        case signature = "Signatur"
        case ai = "KI und Deep Thought"
        case about = "Über Mail42"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .look: return "paintbrush"
            case .list: return "list.bullet"
            case .accounts: return "person.crop.circle"
            case .calendar: return "calendar"
            case .signature: return "signature"
            case .ai: return "sparkles"
            case .about: return "info.circle"
            }
        }
        var hint: String {
            switch self {
            case .look: return "Hell, dunkel, Schrift, Panik-Modus"
            case .list: return "Abstand, Vorschau, Wischgesten"
            case .accounts: return "Postfächer hinzufügen und entfernen"
            case .calendar: return "Kalender wählen, Google, iCloud, Abo"
            case .signature: return "Text unter jeder neuen Mail"
            case .ai: return "Claude oder eigene KI, Vorschläge"
            case .about: return "Version, Fehler melden"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: section?.rawValue ?? "Einstellungen") {
                if section != nil { withAnimation(Motion.spec) { section = nil } } else { app.back() }
            }
            ScrollView {
                VStack(spacing: 0) {
                    if let section {
                        detail(section).transition(.opacity.combined(with: .move(edge: .trailing)))
                    } else {
                        ForEach(Section.allCases) { s in row(s) }
                            .transition(.opacity)
                        // Kai 13.12.2026: Regeln und Kontakte als eigene Seiten (wie Android).
                        link("Regeln", "Neue Mails automatisch einsortieren", "line.3.horizontal.decrease.circle") { app.go(.rules(0)) }
                        link("Kontakte", "Adressbuch ansehen und bearbeiten", "person.2") { app.go(.contacts) }
                        link("Anhänge ablegen", "Automatisch in Google Drive, einen Ordner oder die eigene Cloud", "checkmark.icloud") { app.go(.filing) }
                    }
                }
                .padding(.bottom, 40)
            }
        }
        .background(p.page.ignoresSafeArea())
        .onAppear { if app.options.view == "settings-look" && section == nil { section = .look } }
        .swipeBack { if section != nil { withAnimation(Motion.spec) { section = nil } } else { app.back() } }
    }

    private func link(_ title: String, _ hint: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17)).foregroundColor(p.link).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    T(title, size: 15.5, weight: .medium)
                    T(hint, size: 13, color: p.text3, lines: 1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(p.text3)
            }
            .padding(.horizontal, 18).frame(minHeight: 62)
            .contentShape(Rectangle())
            .overlay(Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 58), alignment: .bottom)
        }
        .buttonStyle(FullTap())
    }

    private func row(_ s: Section) -> some View {
        Button { withAnimation(Motion.spec) { section = s } } label: {
            HStack(spacing: 14) {
                Image(systemName: s.icon).font(.system(size: 17)).foregroundColor(p.link).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    T(s.rawValue, size: 15.5, weight: .medium)
                    T(s.hint, size: 13, color: p.text3, lines: 1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(p.text3)
            }
            .padding(.horizontal, 18).frame(minHeight: 62)
            .contentShape(Rectangle())
            .overlay(Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 58), alignment: .bottom)
        }
        .buttonStyle(FullTap())
    }

    @ViewBuilder
    private func detail(_ s: Section) -> some View {
        switch s {
        case .look: LookSettings()
        case .list: ListSettings()
        case .accounts: VStack(spacing: 0) { AccountSettings(); TeamNameSettings() }
        case .calendar: CalendarSettings()
        case .signature: SignatureSettings()
        case .ai: VStack(spacing: 0) { AiSettings(); AiExtraSettings() }
        case .about: AboutSettings()
        }
    }
}

// ---------------------------------------------------------------- Bausteine

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caps(title).padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 8)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 14).fill(p.card))
                .padding(.horizontal, 12)
        }
    }
}

struct SettingsToggle: View {
    let title: String
    var note: String = ""
    let isOn: Bool
    let set: (Bool) -> Void
    @Environment(\.palette) private var p
    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            VStack(alignment: .leading, spacing: 2) {
                T(title, size: 15)
                if !note.isEmpty { T(note, size: 12.5, color: p.text3) }
            }
        }
        .toggleStyle(SlimToggleStyle())
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// Auswahl aus wenigen Möglichkeiten als ruhige Segmente.
struct SettingsChoice<V: Hashable>: View {
    let title: String
    let options: [(String, V)]
    let value: V
    let set: (V) -> Void
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            T(title, size: 15)
            HStack(spacing: 6) {
                ForEach(options.indices, id: \.self) { i in
                    let (label, v) = options[i]
                    Button { Haptics.tap(); set(v) } label: {
                        Text(label).font(Fonts.ui(13.5, v == value ? .semibold : .regular))
                            .foregroundColor(v == value ? p.onAccent : p.text2)
                            .frame(maxWidth: .infinity).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 9).fill(v == value ? p.accent : p.surface))
                    }
                    .buttonStyle(FullTap())
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

private struct Divide: View {
    @Environment(\.palette) private var p
    var body: some View { Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 16) }
}

// ---------------------------------------------------------------- Bereiche

private struct LookSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        if let s = app.settings {
            SettingsGroup(title: "Darstellung") {
                SettingsChoice(title: "Farbschema", options: [("System", ThemeMode.system), ("Hell", .light), ("Dunkel", .dark)],
                               value: s.themeMode) { v in var n = s; n.themeMode = v; app.saveSettings(n) }
                Divide()
                SettingsToggle(title: "Startseite immer dunkel", note: "Wie im Leitstand",
                               isOn: s.homeDark) { v in var n = s; n.homeDark = v; app.saveSettings(n) }
                Divide()
                SettingsToggle(title: "Einstellungen immer dunkel", note: "Wie die Übersicht",
                               isOn: app.settingsDark) { app.changeSettingsDark($0) }
                Divide()
                SettingsChoice(title: "Schriftgröße", options: [("Klein", FontScale.small), ("Normal", .medium), ("Groß", .large)],
                               value: s.fontScale) { v in var n = s; n.fontScale = v; app.saveSettings(n) }
                Divide()
                SettingsChoice(title: "Trennstriche zwischen den Mails", options: [("Fein", 0), ("Mittel", 1), ("Kräftig", 2)],
                               value: app.rowLines) { app.changeRowLines($0) }
            }
            SettingsGroup(title: "Stimmung") {
                SettingsToggle(title: "Panik-Modus", note: "Startbild, Effekte, Spiel und Witze. Aus heißt seriös.",
                               isOn: app.playful) { on in if on != app.playful { app.togglePlayful() } }
                Divide()
                SettingsToggle(title: "Startbild zeigen", note: "Die 42 beim Öffnen der App",
                               isOn: s.showIntro) { on in var n = s; n.showIntro = on; app.saveSettings(n) }
                Divide()
                SettingsToggle(title: "Animationen aus (für ältere Geräte)", note: "Alles erscheint sofort, ohne Bewegung",
                               isOn: app.animationsOff) { app.changeAnimationsOff($0) }
            }
        }
    }
}

private struct ListSettings: View {
    @EnvironmentObject private var app: AppModel
    private let swipes: [(String, String)] = [("Archiv", "archive"), ("Löschen", "delete"), ("Später", "later"), ("Gelesen", "read"), ("Anheften", "pin")]
    var body: some View {
        if let s = app.settings {
            SettingsGroup(title: "Liste") {
                SettingsChoice(title: "Abstand", options: [("Luftig", Density.comfortable), ("Mittel", .medium), ("Kompakt", .compact)],
                               value: s.density) { v in var n = s; n.density = v; app.saveSettings(n); app.refreshAll() }
                Divide()
                SettingsChoice(title: "Vorschau", options: [("1 Zeile", 1), ("2 Zeilen", 2)],
                               value: app.previewLines) { app.changePreviewLines($0) }
                Divide()
                SettingsToggle(title: "Nach Wochen gruppieren", note: "Ältere Wochen lassen sich einklappen",
                               isOn: app.weekGroups) { app.changeWeekGroups($0) }
                Divide()
                SettingsToggle(title: "Adressen im Mailkopf", note: "Sonst nur Namen; ein Tipp auf den Absender zeigt sie",
                               isOn: app.showAddresses) { app.changeShowAddresses($0) }
            }
            SettingsGroup(title: "Wischen") {
                SettingsChoice(title: "Nach rechts", options: swipes, value: app.swipeRight) { app.changeSwipe(left: false, $0) }
                Divide()
                SettingsChoice(title: "Nach links", options: swipes, value: app.swipeLeft) { app.changeSwipe(left: true, $0) }
            }
        }
    }
}

private struct AccountSettings: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var removing: Account?
    @State private var editing: Account?
    var body: some View {
        SettingsGroup(title: "Postfächer") {
            ForEach(app.accounts, id: \.id) { a in
                HStack(spacing: 12) {
                    // Kai 14.12.2026: Antippen öffnet „Konto bearbeiten“ (Name, Absender, Server, Passwort).
                    Button { editing = a } label: {
                        HStack(spacing: 12) {
                            ProviderMark(account: a, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                T(a.label.isEmpty ? a.name : a.label, size: 15, weight: .medium)
                                T(a.email, size: 12.5, color: p.text3, lines: 1)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    Menu {
                        Button { editing = a } label: { Label("Bearbeiten …", systemImage: "pencil") }
                        Button(role: .destructive) { removing = a } label: { Label("Entfernen …", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15)).foregroundColor(p.text3)
                            .frame(width: 36, height: 40).contentShape(Rectangle())
                    }
                    .environment(\.colorScheme, .dark)
                    .accessibilityLabel("Mehr zum Konto")
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                Divide()
            }
            Button { app.go(.addAccount) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle").font(.system(size: 17))
                    T("Konto hinzufügen", size: 15, color: p.link)
                    Spacer()
                }
                .foregroundColor(p.link)
                .padding(.horizontal, 16).frame(height: 50)
            }
            .buttonStyle(FullTap())
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let a = editing {
                AccountEditor(account: a) { editing = nil }.environment(\.palette, p).environmentObject(app)
            }
        }
        .confirmationDialog("Konto entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { a in
            Button("\(a.email) entfernen", role: .destructive) { app.removeAccount(a.id) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Die Mails bleiben auf dem Server. Auf diesem iPhone werden Konto, Passwort und Zwischenspeicher gelöscht.")
        }
    }
}

/// „Konto bearbeiten“ (Kai 14.12.2026, wie Android 64579c7): Name in Mail42, Absender, Server, Passwort.
private struct AccountEditor: View {
    let account: Account
    let close: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var label = ""
    @State private var settings: ImapAccountSettings?
    @State private var name = ""
    @State private var email = ""
    @State private var user = ""
    @State private var imapHost = ""
    @State private var imapPort = ""
    @State private var smtpHost = ""
    @State private var smtpPort = ""
    @State private var password = ""
    @State private var error = ""
    @State private var busy = false

    private var demo: Bool { account.kind == .demo }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    box("Name in Mail42 (z. B. „Klug Kai“)", $label)
                    T("So heißt das Konto in der Seitenleiste und oben im Kopf. Leer = Name des Anbieters.", size: 12.5, color: p.text3, lines: 3)
                    if !demo {
                        if settings == nil {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                        } else {
                            box("Absendername", $name)
                            box("E-Mail-Adresse", $email, keyboard: .emailAddress)
                            Caps("Server").padding(.top, 8)
                            box("Benutzername", $user, keyboard: .emailAddress)
                            HStack(spacing: 10) {
                                box("IMAP-Server", $imapHost, keyboard: .URL)
                                box("Port", $imapPort, keyboard: .numberPad).frame(width: 90)
                            }
                            HStack(spacing: 10) {
                                box("SMTP-Server", $smtpHost, keyboard: .URL)
                                box("Port", $smtpPort, keyboard: .numberPad).frame(width: 90)
                            }
                            T("Port 993/465: TLS. Port 143/587: STARTTLS.", size: 12.5, color: p.text3)
                            box("Neues Passwort (leer lassen = bleibt)", $password, secret: true)
                        }
                    }
                    if !error.isEmpty { T(error, size: 13.5, color: p.danger, lines: 6) }
                }
                .padding(18)
            }
            .background(p.background.ignoresSafeArea())
            .navigationTitle("Konto bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }.disabled(busy || (!demo && settings == nil))
                }
            }
        }
        .task { await load() }
    }

    private func box(_ title: String, _ text: Binding<String>, keyboard: UIKeyboardType = .default, secret: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            T(title, size: 12.5, color: p.text2)
            Group {
                if secret { SecureField("", text: text) } else { TextField("", text: text).keyboardType(keyboard) }
            }
            .textInputAutocapitalization(keyboard == .default ? .sentences : .never)
            .autocorrectionDisabled(keyboard != .default)
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .padding(.horizontal, 12).frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 10).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
        }
    }

    private func load() async {
        label = account.label
        guard !demo else { return }
        let id = account.id
        if let s = await AppCore.quiet("Konto", { try $0.accountSettings(accountId: id) }) {
            settings = s
            name = s.name; email = s.email; user = s.username
            imapHost = s.imapHost; imapPort = "\(s.imapPort)"
            smtpHost = s.smtpHost; smtpPort = "\(s.smtpPort)"
        }
    }

    private func security(_ port: UInt16, _ old: Security) -> Security {
        switch port {
        case 993, 465: return .tls
        case 143, 587: return .startTls
        default: return old
        }
    }

    private func save() {
        busy = true
        error = ""
        let id = account.id
        let newLabel = label.trimmingCharacters(in: .whitespaces)
        let logo = account.logo
        var updated: ImapAccountSettings?
        if var s = settings {
            guard let ip = UInt16(imapPort.trimmingCharacters(in: .whitespaces)),
                  let sp = UInt16(smtpPort.trimmingCharacters(in: .whitespaces)) else {
                error = "Bitte gültige Ports eintragen."
                busy = false
                return
            }
            s.name = name.trimmingCharacters(in: .whitespaces)
            s.email = email.trimmingCharacters(in: .whitespaces)
            s.username = user.trimmingCharacters(in: .whitespaces)
            s.imapHost = imapHost.trimmingCharacters(in: .whitespaces)
            s.imapPort = ip
            s.imapSecurity = security(ip, s.imapSecurity)
            s.smtpHost = smtpHost.trimmingCharacters(in: .whitespaces)
            s.smtpPort = sp
            s.smtpSecurity = security(sp, s.smtpSecurity)
            s.password = password
            updated = s
        }
        Task {
            do {
                try await AppCore.run { e in
                    try e.setAccountLook(accountId: id, label: newLabel, logo: logo)
                    if let u = updated { try e.updateImapAccount(accountId: id, settings: u) }
                }
                await app.refreshNow()
                app.show("Gespeichert")
                close()
            } catch {
                self.error = error.text
            }
            busy = false
        }
    }
}

private struct SignatureSettings: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var text = ""
    @State private var loaded = false
    var body: some View {
        SettingsGroup(title: "Signatur") {
            TextEditor(text: $text)
                .font(Fonts.ui(15)).foregroundColor(p.text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                .padding(10)
        }
        .onAppear { if !loaded { loaded = true; text = app.settings?.signature ?? "" } }
        .onDisappear {
            if var s = app.settings, s.signature != text { s.signature = text; app.saveSettings(s) }
        }
    }
}

private struct AiSettings: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var setup: AiSetup?
    @State private var claudeKey = ""
    @State private var localUrl = ""
    @State private var localModel = ""
    @State private var localKey = ""
    @State private var consent = false
    @State private var busy = false
    @State private var cloudKey = ""
    @State private var cloudModel = ""
    @State private var models: [String] = []

    private func isCloud(_ p: AiProvider) -> Bool { p == .openAi || p == .gemini }
    private func name(_ p: AiProvider) -> String {
        switch p { case .claude: return "Claude"; case .openAi: return "OpenAI"; case .gemini: return "Gemini"; default: return "Eigene KI" }
    }

    var body: some View {
        if let s = app.settings {
            SettingsGroup(title: "KI") {
                SettingsToggle(title: "KI verwenden", note: "Aus heißt: keine Mail verlässt das Gerät Richtung KI",
                               isOn: s.aiEnabled) { on in
                    if on && s.aiProvider == .claude && !(setup?.hasClaudeKey ?? false) { consent = true }
                    var n = s; n.aiEnabled = on; app.saveSettings(n)
                }
                if s.aiEnabled {
                    Divide()
                    SettingsChoice(title: "Anbieter", options: [("Claude", AiProvider.claude), ("OpenAI", .openAi), ("Gemini", .gemini), ("Eigene KI", .local)],
                                   value: s.aiProvider) { v in
                        if v == .claude { consent = true }
                        var n = s; n.aiProvider = v; app.saveSettings(n)
                        cloudKey = ""; models = []
                        cloudModel = v == .gemini ? (setup?.geminiModel ?? "") : (setup?.openaiModel ?? "")
                        if isCloud(v) { loadModels(v) }
                    }
                    Divide()
                    SettingsToggle(title: "KI liest von selbst mit", note: "„Worum geht's“ und Antwortbausteine ohne Tipp",
                                   isOn: app.aiAuto) { app.changeAiAuto($0) }
                    Divide()
                    SettingsToggle(title: "Liste mit KI vereinfachen", note: "Kurze Einordnung statt der Vorschau",
                                   isOn: app.aiList) { app.changeAiList($0) }
                    Divide()
                    SettingsToggle(title: "Mails aufbereitet anzeigen", note: "Ohne Werbung und Fußzeilen, „Original“ zeigt alles",
                                   isOn: app.aiTidy) { app.changeAiTidy($0) }
                    Divide()
                    SettingsToggle(title: "Deep Thought schlägt vor", note: "Hinweise aus Mails und Kalender auf der Übersicht",
                                   isOn: app.suggestionsOn) { app.changeSuggestionsOn($0) }
                }
            }
            if s.aiEnabled {
                SettingsGroup(title: name(s.aiProvider)) {
                    VStack(alignment: .leading, spacing: 10) {
                        if s.aiProvider == .claude {
                            T(setup?.hasClaudeKey == true ? "Schlüssel ist hinterlegt." : "Noch kein Schlüssel hinterlegt.",
                              size: 13, color: p.text3)
                            SecureField("Claude-API-Schlüssel", text: $claudeKey).textFieldStyle(.roundedBorder)
                        } else if isCloud(s.aiProvider) {
                            let has = s.aiProvider == .openAi ? setup?.hasOpenaiKey == true : setup?.hasGeminiKey == true
                            T(has ? "Schlüssel ist hinterlegt (neu eintragen zum Ändern)." : "Noch kein Schlüssel hinterlegt.", size: 13, color: p.text3)
                            SecureField("\(name(s.aiProvider))-Schlüssel", text: $cloudKey).textFieldStyle(.roundedBorder)
                            T(s.aiProvider == .openAi ? "Den Schlüssel gibt es auf platform.openai.com unter „API keys“."
                                                      : "Den Schlüssel gibt es auf aistudio.google.com unter „Get API key“.", size: 12.5, color: p.text3)
                            if models.isEmpty {
                                T("Modell: " + (cloudModel.isEmpty ? "nach dem Speichern wählbar" : cloudModel), size: 14)
                            } else {
                                Menu {
                                    ForEach(models, id: \.self) { m in Button(m) { pickModel(s.aiProvider, m) } }
                                } label: {
                                    HStack {
                                        T("Modell", size: 14, color: p.text2)
                                        Spacer()
                                        T(cloudModel.isEmpty ? "wählen" : cloudModel, size: 14, color: p.link, lines: 1)
                                    }
                                }
                            }
                        } else {
                            TextField("Adresse, z. B. http://ki.firma.local:11434/v1", text: $localUrl)
                                .textFieldStyle(.roundedBorder).keyboardType(.URL).textInputAutocapitalization(.never)
                            TextField("Modell", text: $localModel)
                                .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never)
                            SecureField("Schlüssel (falls nötig)", text: $localKey).textFieldStyle(.roundedBorder)
                        }
                        if let hint = setup?.hint, !hint.isEmpty { T(hint, size: 12.5, color: p.text3) }
                        HStack {
                            Spacer()
                            Pill(text: busy ? "Speichert …" : "Speichern", filled: true) { save() }
                        }
                    }
                    .padding(16)
                }
            }
            Color.clear.frame(height: 1)
                .onAppear(perform: load)
                .alert("Mails an Claude senden?", isPresented: $consent) {
                    Button("Einverstanden") {}
                    Button("Lieber eigene KI") {
                        if var n = app.settings { n.aiProvider = .local; app.saveSettings(n) }
                    }
                } message: {
                    Text("Wenn du die KI nutzt, schickt Mail42 den Text der betroffenen Mail an Claude (Anthropic) und zeigt die Antwort hier an. Das passiert nur, wenn du einen KI-Knopf tippst oder „KI liest von selbst mit“ einschaltest.")
                }
        }
    }

    private func load() {
        Task {
            setup = await AppCore.quiet("KI") { $0.aiSetup() }
            localUrl = setup?.localUrl ?? ""
            localModel = setup?.localModel ?? ""
            if let pr = app.settings?.aiProvider, isCloud(pr) {
                cloudModel = pr == .gemini ? (setup?.geminiModel ?? "") : (setup?.openaiModel ?? "")
                if pr == .openAi ? setup?.hasOpenaiKey == true : setup?.hasGeminiKey == true { loadModels(pr) }
            }
        }
    }

    private func loadModels(_ provider: AiProvider) {
        Task { models = (await AppCore.quiet("Modelle") { try $0.aiModels(provider: provider) }) ?? [] }
    }

    private func pickModel(_ provider: AiProvider, _ m: String) {
        cloudModel = m
        Task {
            do {
                setup = try await AppCore.run { try $0.setAiCloud(provider: provider, model: m, key: "") }
                app.show(setup?.ready == true ? "KI ist bereit" : (setup?.hint ?? "Gespeichert"))
            } catch { app.show(error.text) }
        }
    }

    private func save() {
        if let provider = app.settings?.aiProvider, isCloud(provider) {
            busy = true
            let (m, k) = (cloudModel, cloudKey)
            Task {
                do {
                    setup = try await AppCore.run { try $0.setAiCloud(provider: provider, model: m, key: k) }
                    cloudKey = ""
                    app.show(setup?.ready == true ? "KI ist bereit" : (m.isEmpty ? "Schlüssel gespeichert. Jetzt ein Modell wählen." : "Gespeichert"))
                    loadModels(provider)
                } catch { app.show(error.text) }
                busy = false
            }
            return
        }
        busy = true
        let (u, m, lk, ck) = (localUrl, localModel, localKey, claudeKey)
        Task {
            do {
                setup = try await AppCore.run { try $0.setAiSetup(localUrl: u, localModel: m, localKey: lk, claudeKey: ck) }
                claudeKey = ""; localKey = ""
                app.show(setup?.ready == true ? "KI ist bereit" : "Gespeichert")
            } catch { app.show(error.text) }
            busy = false
        }
    }
}

private struct AboutSettings: View {
    @Environment(\.palette) private var p
    @EnvironmentObject private var app: AppModel
    @State private var asking = false
    @State private var address = ""
    @State private var bugText = ""

    /// Ein Feld für die Beschreibung; nur ohne eingebaute Adresse (eigener Build) zusätzlich „Senden an“.
    private var bugSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            T("Fehler melden", size: 18, weight: .semibold)
            T("Was ist passiert? Version und Gerät schickt Mail42 automatisch mit.", size: 13.5, color: p.text2)
            TextField("", text: $bugText, prompt: Text("Fehler beschreiben …").foregroundColor(p.text3), axis: .vertical)
                .lineLimit(4...10)
                .font(Fonts.ui(15)).foregroundColor(p.text)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
            if app.builtInBugAddress.isEmpty {
                T("Senden an", size: 12.5, color: p.text3)
                TextField("", text: $address)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(Fonts.ui(15)).foregroundColor(p.text)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
            }
            HStack {
                Button("Abbrechen") { asking = false }.foregroundColor(p.text2)
                Spacer()
                Button {
                    let text = bugText, to = address
                    asking = false
                    app.sendBugReport(text, address: to)
                } label: {
                    Text("Senden").font(Fonts.ui(15, .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(p.brand))
                }
                .disabled(bugText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
            Spacer()
        }
        .padding(20)
        .background(p.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
    var body: some View {
        SettingsGroup(title: "Mail42") {
            VStack(alignment: .leading, spacing: 8) {
                T("Version \(version)", size: 15, weight: .medium)
                T("Mail42 holt deine Mails direkt vom Mailserver auf dieses iPhone. Passwörter liegen im Schlüsselbund des iPhones. Es gibt keinen Mail42-Server, der mitliest. Die KI bekommt nur dann Mailtext, wenn du sie einschaltest und benutzt.",
                  size: 13.5, color: p.text2)
                T("Freie Software unter GPL-3.0. Schriften: Inter, Jost, Space Grotesk (SIL Open Font License).",
                  size: 12.5, color: p.text3)
            }
            .padding(16)
        }
        SettingsGroup(title: "Hilfe") {
            Button {
                address = app.bugAddress
                bugText = ""
                asking = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "ladybug").font(.system(size: 17)).foregroundColor(p.link).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        T("Fehler melden", size: 15)
                        T("Kurz beschreiben, Version und Gerät gehen automatisch mit", size: 12.5, color: p.text3)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
        }
        .sheet(isPresented: $asking) { bugSheet }
    }
}
