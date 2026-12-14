import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Die Dialoge des Hauptfensters: Konto hinzufügen, Mails in Ordner sortieren, Name und Icon, Signatur.
struct SheetHost: View {
    let sheet: Sheet
    @EnvironmentObject var app: AppModel

    var body: some View {
        Group {
            switch sheet {
            case .addAccount:
                AddAccountSheet()
            case let .folderSort(suggestions):
                FolderSortSheet(suggestions: suggestions)
            case let .accountLook(id, title, logo):
                AccountLookSheet(accountId: id, label: title, currentLogo: logo)
            case let .signature(account):
                SignatureSheet(account: account)
            case let .event(draft):
                EventSheet(draft: draft)
            case let .contact(contact):
                ContactSheet(contact: contact)
            case .servers:
                ServerSheet()
            case let .accountServers(account):
                AccountServerSheet(account: account)
            case let .order(draft):
                OrderSheet(draft: draft)
            case let .outOfOffice(account):
                OutOfOfficeSheet(account: account)
            case let .ai(id, reply):
                AiSheet(messageId: id, reply: reply)
            case let .cleanup(from, to):
                CleanupSheet(from: from, to: to)
            case let .rule(r):
                RuleSheet(rule: r)
            }
        }
        .font(Fonts.ui(13))
    }
}

/// Gemeinsamer Rahmen: Titel oben, Inhalt, Knöpfe unten rechts.
struct DialogFrame<Content: View>: View {
    let title: String
    let width: CGFloat
    let primary: String?
    var primaryEnabled = true
    var cancel = "Abbrechen"
    /// Knopf links unten, etwa „Löschen“.
    var extra: String? = nil
    var onExtra: () -> Void = {}
    let onPrimary: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Fonts.ui(20, .semibold)).foregroundColor(p.textPrimary)
                .padding(.bottom, 14)
            content()
            HStack(spacing: 8) {
                if let extra {
                    Button(extra, action: onExtra).buttonStyle(SoftButtonStyle(palette: p))
                }
                Spacer()
                Button(cancel, action: onCancel)
                    .buttonStyle(SoftButtonStyle(palette: p))
                    .keyboardShortcut(.cancelAction)
                if let primary {
                    Button(primary, action: onPrimary)
                        .buttonStyle(AccentButtonStyle(palette: p))
                        .keyboardShortcut(.defaultAction)
                        .disabled(!primaryEnabled)
                        .opacity(primaryEnabled ? 1 : 0.5)
                }
            }
            .padding(.top, 20)
        }
        .padding(24)
        .frame(width: width)
        .background(p.background)
    }
}

func labeled<Content: View>(_ header: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
        Text(header).font(Fonts.ui(12.5)).opacity(0.85)
        content()
    }
}

// ---------- Konto hinzufügen ----------

/// Server-Einstellungen eines bestehenden Kontos ändern: Posteingang, Postausgang, Benutzer, Passwort.
private struct AccountServerSheet: View {
    let account: Account
    @EnvironmentObject var app: AppModel
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var imapHost = ""
    @State private var imapPort = ""
    @State private var imapSecurity: Security = .tls
    @State private var username = ""
    @State private var smtpHost = ""
    @State private var smtpPort = ""
    @State private var smtpSecurity: Security = .startTls
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Server-Einstellungen", width: 468, primary: "Speichern", primaryEnabled: busy == nil,
                    onPrimary: { Task { await save() } }, onCancel: { app.sheet = nil }) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    labeled("Name") { TextField("", text: $name).textFieldStyle(.roundedBorder) }
                    labeled("E-Mail-Adresse") { TextField("", text: $email).textFieldStyle(.roundedBorder) }
                    Text("Posteingang (IMAP)").font(Fonts.ui(13, .semibold)).padding(.top, 4)
                    HStack(spacing: 8) {
                        labeled("Server") { TextField("", text: $imapHost).textFieldStyle(.roundedBorder) }
                        labeled("Port") { TextField("", text: $imapPort).textFieldStyle(.roundedBorder).frame(width: 80) }
                    }
                    securityPicker($imapSecurity)
                    labeled("Benutzername") { TextField("", text: $username).textFieldStyle(.roundedBorder) }
                    labeled("Neues Passwort (leer lassen = unverändert)") { SecureField("", text: $password).textFieldStyle(.roundedBorder) }
                    Text("Postausgang (SMTP)").font(Fonts.ui(13, .semibold)).padding(.top, 4)
                    HStack(spacing: 8) {
                        labeled("Server") { TextField("", text: $smtpHost).textFieldStyle(.roundedBorder) }
                        labeled("Port") { TextField("", text: $smtpPort).textFieldStyle(.roundedBorder).frame(width: 80) }
                    }
                    securityPicker($smtpSecurity)
                    Text("Üblich für den Postausgang: Port 465 mit SSL/TLS oder Port 587 mit STARTTLS.")
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    if let busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(busy)
                        }
                    }
                    if let error {
                        Text(error).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.trailing, 12)
            }
            .frame(maxHeight: 560)
        }
        .onAppear(perform: load)
    }

    private func securityPicker(_ value: Binding<Security>) -> some View {
        labeled("Verschlüsselung") {
            Picker("", selection: value) {
                Text("SSL/TLS").tag(Security.tls)
                Text("STARTTLS").tag(Security.startTls)
                Text("Keine (nicht empfohlen)").tag(Security.none)
            }
            .labelsHidden()
        }
    }

    private func load() {
        guard let s = try? AppCore.engine.accountSettings(accountId: account.id) else {
            error = "Die Einstellungen ließen sich nicht laden."
            return
        }
        name = s.name; email = s.email
        imapHost = s.imapHost; imapPort = String(s.imapPort); imapSecurity = s.imapSecurity
        username = s.username
        smtpHost = s.smtpHost; smtpPort = String(s.smtpPort); smtpSecurity = s.smtpSecurity
    }

    private func save() async {
        error = nil
        let settings = ImapAccountSettings(
            name: name.trimmingCharacters(in: .whitespaces), email: email.trimmingCharacters(in: .whitespaces),
            imapHost: imapHost.trimmingCharacters(in: .whitespaces), imapPort: UInt16(imapPort.trimmingCharacters(in: .whitespaces)) ?? 0,
            imapSecurity: imapSecurity,
            username: username.trimmingCharacters(in: .whitespaces), password: password,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespaces), smtpPort: UInt16(smtpPort.trimmingCharacters(in: .whitespaces)) ?? 0,
            smtpSecurity: smtpSecurity
        )
        let id = account.id
        busy = password.isEmpty ? "Wird gespeichert …" : "Anmeldung wird geprüft …"
        defer { busy = nil }
        do {
            try await AppCore.run { try $0.updateImapAccount(accountId: id, settings: settings) }
            app.sheet = nil
            app.accountsVersion += 1
            await app.refreshSidebar()
            app.showToast("Server-Einstellungen gespeichert", seconds: 2.5)
        } catch {
            Log.write("Server-Einstellungen: \(error.text)")
            self.error = error.text
        }
    }
}

private struct AddAccountSheet: View {
    @EnvironmentObject var app: AppModel
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showServer = false
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var imapSecurity: Security = .tls
    @State private var username = ""
    @State private var smtpHost = ""
    @State private var smtpPort = "587"
    @State private var smtpSecurity: Security = .startTls
    @State private var busy: String?
    @State private var error: String?
    @State private var suggestedFor = ""
    @State private var waitingForBrowser = false
    @State private var providers: [OAuthProvider] = []
    @FocusState private var emailFocused: Bool
    private var isGoogle: Bool {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        return email.contains("@") && (domain == "gmail.com" || domain == "googlemail.com")
    }

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Konto hinzufügen", width: 468, primary: "Hinzufügen", primaryEnabled: busy == nil,
                    onPrimary: { Task { await add() } }, onCancel: close) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Für den eigenen Mailserver und alle Anbieter mit IMAP: Adresse und Passwort eingeben, den Rest schlägt Mail42 vor.")
                        .foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    labeled("Name") { TextField("z. B. Kai Muster", text: $name).textFieldStyle(.roundedBorder) }
                    labeled("E-Mail-Adresse") {
                        TextField("name@firma.de", text: $email).textFieldStyle(.roundedBorder)
                            .focused($emailFocused)
                            .onChange(of: emailFocused) { focused in if !focused { suggest() } }
                            .onSubmit { suggest() }
                    }
                    if !providers.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(providers, id: \.self) { provider in
                                Button { Task { await signIn(provider) } } label: {
                                    Text(provider == .google ? "Mit Google anmelden" : "Mit Microsoft anmelden").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(SoftButtonStyle(palette: p))
                                .disabled(busy != nil)
                            }
                            Text("Du meldest dich im Browser an, mit zweitem Faktor, falls dein Konto das verlangt. Mail42 erfährt dein Passwort nicht.")
                                .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                            Text("Oder mit Passwort:").font(Fonts.ui(12)).foregroundColor(p.textSecondary).padding(.top, 6)
                        }
                    }
                    labeled("Passwort") { SecureField("", text: $password).textFieldStyle(.roundedBorder) }
                    if isGoogle && !providers.contains(.google) {
                        // Google nimmt das normale Passwort nicht an, nur ein App-Passwort.
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle").foregroundColor(p.textSecondary)
                            (Text("Bei Google braucht Mail42 ein App-Passwort, nicht dein normales Passwort. Anlegen unter ")
                             + Text("myaccount.google.com/apppasswords").foregroundColor(p.link)
                             + Text(" (geht nur mit Bestätigung in zwei Schritten)."))
                                .fixedSize(horizontal: false, vertical: true)
                                .onTapGesture { NSWorkspace.shared.open(URL(string: "https://myaccount.google.com/apppasswords")!) }
                        }
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                    DisclosureGroup("Server-Einstellungen", isExpanded: $showServer) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Posteingang (IMAP)").font(Fonts.ui(13, .semibold)).padding(.top, 8)
                            HStack(spacing: 8) {
                                labeled("Server") { TextField("", text: $imapHost).textFieldStyle(.roundedBorder) }
                                labeled("Port") { TextField("", text: $imapPort).textFieldStyle(.roundedBorder).frame(width: 80) }
                            }
                            securityPicker($imapSecurity)
                            labeled("Benutzername") { TextField("", text: $username).textFieldStyle(.roundedBorder) }
                            Text("Postausgang (SMTP)").font(Fonts.ui(13, .semibold)).padding(.top, 8)
                            HStack(spacing: 8) {
                                labeled("Server") { TextField("", text: $smtpHost).textFieldStyle(.roundedBorder) }
                                labeled("Port") { TextField("", text: $smtpPort).textFieldStyle(.roundedBorder).frame(width: 80) }
                            }
                            securityPicker($smtpSecurity)
                        }
                        .padding(.leading, 4)
                    }
                    if let busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(busy).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let error {
                        Text(error).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.trailing, 12)
            }
            .frame(maxHeight: 520)
        }
        .onAppear {
            providers = AppCore.engine.oauthSetups()
                .filter { $0.builtIn }
                .map(\.provider)
            if !app.testAccountEmail.isEmpty { email = app.testAccountEmail }
        }
    }

    private func securityPicker(_ value: Binding<Security>) -> some View {
        labeled("Verschlüsselung") {
            Picker("", selection: value) {
                Text("SSL/TLS").tag(Security.tls)
                Text("STARTTLS").tag(Security.startTls)
                Text("Keine (nicht empfohlen)").tag(Security.none)
            }
            .labelsHidden()
        }
    }

    private func suggest() {
        let address = email.trimmingCharacters(in: .whitespaces)
        guard address.contains("@"), address != suggestedFor else { return }
        suggestedFor = address
        let s = AppCore.engine.suggestSettings(email: address)
        imapHost = s.imapHost
        imapPort = String(s.imapPort)
        imapSecurity = s.imapSecurity
        username = s.username
        smtpHost = s.smtpHost
        smtpPort = String(s.smtpPort)
        smtpSecurity = s.smtpSecurity
    }

    private func close() {
        if waitingForBrowser { AppCore.engine.oauthCancel() }
        app.sheet = nil
    }

    private func add() async {
        suggest()
        error = nil
        let address = email.trimmingCharacters(in: .whitespaces)
        guard address.contains("@"), !password.isEmpty else {
            error = "Bitte E-Mail-Adresse und Passwort eingeben."
            return
        }
        let settings = ImapAccountSettings(
            name: name.trimmingCharacters(in: .whitespaces), email: address,
            imapHost: imapHost.trimmingCharacters(in: .whitespaces), imapPort: UInt16(imapPort) ?? 993, imapSecurity: imapSecurity,
            username: username.trimmingCharacters(in: .whitespaces), password: password,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespaces), smtpPort: UInt16(smtpPort) ?? 587, smtpSecurity: smtpSecurity
        )
        busy = "Verbindung wird geprüft …"
        defer { busy = nil }
        do {
            _ = try await AppCore.run { try $0.addImapAccount(settings: settings) }
            await app.accountAdded()
        } catch {
            Log.write("Konto: \(error.text)")
            self.error = error.text
            showServer = true
        }
    }

    /// Anmeldung im Browser (Microsoft 365, Google): Mail42 wartet, bis sie dort abgeschlossen ist.
    private func signIn(_ provider: OAuthProvider) async {
        let address = email.trimmingCharacters(in: .whitespaces)
        let who = name.trimmingCharacters(in: .whitespaces)
        error = nil
        guard address.contains("@") else {
            error = "Bitte zuerst die E-Mail-Adresse eingeben."
            return
        }
        waitingForBrowser = true
        busy = "Warte auf die Anmeldung im Browser …"
        defer {
            waitingForBrowser = false
            busy = nil
        }
        do {
            let url = try await AppCore.run { try $0.oauthBegin(provider: provider, email: address) }
            guard Shell.open(url) else {
                AppCore.engine.oauthCancel()
                error = "Der Browser ließ sich nicht öffnen."
                return
            }
            _ = try await AppCore.run { try $0.oauthFinish(name: who, email: address) }
            NSApp.activate(ignoringOtherApps: true)
            await app.accountAdded()
        } catch {
            Log.write("Anmeldung im Browser: \(error.text)")
            self.error = error.text
        }
    }
}

extension AppModel {
    /// Neues Konto: Dialog zu, alles neu aufbauen, gleich die ersten Mails holen.
    func accountAdded() async {
        sheet = nil
        await reloadAll("all-inboxes")
        await sync()
    }
}

// ---------- Mails in Ordner sortieren ----------

private struct FolderSortSheet: View {
    let suggestions: [FolderSuggestion]
    @EnvironmentObject var app: AppModel
    @State private var checked: Set<Int> = []

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Mails in Ordner sortieren", width: 568, primary: suggestions.isEmpty ? nil : "Verschieben",
                    primaryEnabled: !checked.isEmpty, cancel: suggestions.isEmpty ? "Schließen" : "Abbrechen",
                    onPrimary: apply, onCancel: { app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(suggestions.isEmpty
                     ? "Im Posteingang liegt gerade nichts, das zu einem deiner Ordner passt. Mail42 lernt aus dem, was du selbst schon abgelegt hast."
                     : "Mail42 schlägt diese Ordner vor. Nimm den Haken weg, wo es nicht passt. Verschoben wird erst, wenn du bestätigst.")
                    .foregroundColor(p.textPrimary).opacity(0.8).fixedSize(horizontal: false, vertical: true)
                if !suggestions.isEmpty {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(suggestions.indices, id: \.self) { i in
                                let s = suggestions[i]
                                Toggle(isOn: Binding(
                                    get: { checked.contains(i) },
                                    set: { on in if on { checked.insert(i) } else { checked.remove(i) } }
                                )) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(s.sender): \(s.subject)").font(Fonts.ui(13.5)).foregroundColor(p.textPrimary).lineLimit(1)
                                        Text("nach „\(s.folderName)“ · \(s.reason)").font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 380)
                }
            }
        }
        .onAppear { checked = Set(suggestions.indices) }
    }

    private func apply() {
        let moves = checked.sorted().map { FolderMove(messageId: suggestions[$0].messageId, folderKey: suggestions[$0].folderKey) }
        app.sheet = nil
        Task { await app.applyFolderMoves(moves) }
    }
}

// ---------- Name und Icon eines Kontos ----------

private struct AccountLookSheet: View {
    let accountId: Int64
    let currentLogo: String
    @EnvironmentObject var app: AppModel
    @State private var name: String
    @State private var logo: String

    init(accountId: Int64, label: String, currentLogo: String) {
        self.accountId = accountId
        self.currentLogo = currentLogo
        _name = State(initialValue: label)
        _logo = State(initialValue: currentLogo)
    }

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Konto bearbeiten", width: 440, primary: "Speichern", onPrimary: save, onCancel: { app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                labeled("Name in Mail42 (z. B. „Klug Kai“)") {
                    TextField("Leer lassen für den Namen des Anbieters", text: $name).textFieldStyle(.roundedBorder)
                }
                Text("So heißt das Konto in der Seitenleiste und oben im Kopf. Leer = Name des Anbieters.")
                    .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                Text("Das Icon steht in der Seitenleiste vor dem Konto. Am besten eignet sich ein kleines quadratisches Bild, zum Beispiel das Firmenlogo.")
                    .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Icon wählen …") { choose() }
                    Button("Icon entfernen") { logo = "" }.disabled(logo.isEmpty)
                }
                HStack(spacing: 8) {
                    if !logo.isEmpty, let image = NSImage(contentsOfFile: logo) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 22, height: 22)
                    }
                    Text(logo.isEmpty ? "Kein Icon gewählt, es wird ein Farbpunkt gezeigt." : (logo as NSString).lastPathComponent)
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .ico, .tiff, .heic, .icns]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        logo = url.path
    }

    private func save() {
        var path = logo
        // Das Bild wird in den Datenordner kopiert, damit es bleibt, auch wenn das Original verschwindet.
        if !path.isEmpty && path != currentLogo {
            do {
                let dir = (AppCore.dataDir as NSString).appendingPathComponent("Logos")
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let f = DateFormatter()
                f.dateFormat = "yyyyMMddHHmmss"
                let ext = (path as NSString).pathExtension
                let copy = (dir as NSString).appendingPathComponent("\(accountId)-\(f.string(from: Date())).\(ext)")
                try? FileManager.default.removeItem(atPath: copy)
                try FileManager.default.copyItem(atPath: path, toPath: copy)
                path = copy
            } catch {
                Log.write("Icon kopieren: \(error.text)")
            }
        }
        let label = name.trimmingCharacters(in: .whitespaces)
        let id = accountId
        app.sheet = nil
        Task {
            do {
                try await AppCore.run { try $0.setAccountLook(accountId: id, label: label, logo: path) }
                await app.refreshSidebar()
            } catch {
                Log.write("Konto anpassen: \(error.text)")
                app.showMessage(error.text)
            }
        }
    }
}

// ---------- Signatur-Assistent ----------

/// Ein paar Fragen („Wer bist du, was machst du?“), daraus baut Mail42 die Signatur.
/// Das Ergebnis steht unten und lässt sich frei nachbearbeiten.
private struct SignatureSheet: View {
    let account: Account
    @EnvironmentObject var app: AppModel
    @State private var answers = SignatureAnswers(greeting: "", name: "", role: "", company: "", address: "", phone: "", mobile: "", email: "", website: "", legal: "")
    @State private var result = ""
    @State private var generated = ""
    @State private var loaded = false

    static let greetings = ["Mit freundlichen Grüßen", "Viele Grüße", "Freundliche Grüße", "Beste Grüße"]

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Signatur für „\(account.label)“", width: 540, primary: "Speichern", onPrimary: save, onCancel: { app.sheet = nil }) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Beantworte kurz, wer du bist. Mail42 baut daraus die Signatur für dieses Konto. Was du leer lässt, fällt weg.")
                        .foregroundColor(p.textPrimary).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 12) {
                        field("Wer bist du?", \.name, "Vorname Nachname")
                        field("Was machst du?", \.role, "z. B. Projektleitung, Technik, Büro")
                    }
                    HStack(alignment: .top, spacing: 12) {
                        field("Firma", \.company)
                        labeled("Grußformel") {
                            HStack(spacing: 4) {
                                TextField("", text: answer(\.greeting)).textFieldStyle(.roundedBorder)
                                Menu {
                                    ForEach(Self.greetings, id: \.self) { g in Button(g) { answers.greeting = g; regenerate(false) } }
                                } label: { Image(systemName: "chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            }
                        }
                    }
                    field("Adresse", \.address, "Straße Nr., PLZ Ort")
                    HStack(alignment: .top, spacing: 12) {
                        field("Telefon", \.phone)
                        field("Mobil", \.mobile)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        field("E-Mail", \.email)
                        field("Webseite", \.website)
                    }
                    labeled("Pflichtangaben für Geschäftsmails (freiwillig auszufüllen)") {
                        editor(answer(\.legal), height: 64, p)
                    }
                    labeled("Deine Signatur (frei bearbeitbar)") {
                        editor($result, height: 150, p)
                    }
                    Button("Aus den Antworten neu erzeugen") { regenerate(true) }.buttonStyle(.link)
                }
                .padding(.trailing, 14)
            }
            .frame(maxHeight: 560)
        }
        .task { await load() }
    }

    private func field(_ header: String, _ path: WritableKeyPath<SignatureAnswers, String>, _ hint: String = "") -> some View {
        labeled(header) { TextField(hint, text: answer(path)).textFieldStyle(.roundedBorder) }
    }

    private func editor(_ text: Binding<String>, height: CGFloat, _ p: Palette) -> some View {
        TextEditor(text: text)
            .font(Fonts.ui(13))
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
    }

    /// Solange niemand unten von Hand geändert hat, folgt die Signatur den Antworten.
    private func answer(_ path: WritableKeyPath<SignatureAnswers, String>) -> Binding<String> {
        Binding(get: { answers[keyPath: path] }, set: { value in
            answers[keyPath: path] = value
            regenerate(false)
        })
    }

    private func regenerate(_ force: Bool) {
        guard loaded, force || result == generated else { return }
        generated = AppCore.engine.buildSignature(answers: answers)
        result = generated
    }

    private func load() async {
        let id = account.id
        guard let current = try? await AppCore.run({ try $0.accountSignature(accountId: id) }) else {
            loaded = true
            return
        }
        answers = current.answers
        result = current.own ? current.text : ""
        generated = result
        loaded = true
        if !current.own { regenerate(true) }
    }

    private func save() {
        let id = account.id
        let label = account.label
        var a = answers
        a.greeting = a.greeting.trimmingCharacters(in: .whitespaces)
        var text = result.replacingOccurrences(of: "\r\n", with: "\n")
        while let last = text.last, last.isWhitespace { text.removeLast() }
        app.sheet = nil
        Task {
            do {
                try await AppCore.run { try $0.saveAccountSignature(accountId: id, answers: a, text: text) }
                app.showToast("Signatur für „\(label)“ gespeichert.")
            } catch {
                Log.write("Signatur: \(error.text)")
                app.showMessage("Die Signatur ließ sich nicht speichern: \(error.text)")
            }
        }
    }
}
