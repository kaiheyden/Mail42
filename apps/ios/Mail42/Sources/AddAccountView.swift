import SafariServices
import SwiftUI

/// Konto hinzufügen: Adresse und Passwort, Server werden aus der Adresse erraten (Vorbild: Mac Sheets, Android).
struct AddAccountView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p

    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var imapSecurity: Security = .tls
    @State private var username = ""
    @State private var smtpHost = ""
    @State private var smtpPort = "587"
    @State private var smtpSecurity: Security = .startTls
    @State private var suggestedFor = ""
    @State private var showServer = false
    @State private var busy: String?
    @State private var error: String?
    @State private var providers: [OAuthProvider] = []
    @State private var waitingForBrowser = false
    @FocusState private var focused: Int?

    private var address: String { email.trimmingCharacters(in: .whitespaces) }
    private var isGoogle: Bool { ["gmail.com", "googlemail.com"].contains(address.split(separator: "@").last.map { $0.lowercased() } ?? "") }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: "Konto hinzufügen", onBack: close)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    T("Gib deine E-Mail-Adresse und dein Passwort ein. Die Server sucht Mail42 selbst heraus.",
                      size: 14, color: p.text2)
                        .padding(.bottom, 4)
                    input("E-Mail-Adresse", $email, tag: 0, keyboard: .emailAddress)
                        .onChange(of: focused) { f in if f != 0 { suggest() } }
                    input("Passwort", $password, tag: 1, secure: true)
                    input("Dein Name (für Empfänger)", $name, tag: 2, keyboard: .default, capitalize: true)
                    if isGoogle {
                        T("Bei Google brauchst du ein App-Passwort: myaccount.google.com › Sicherheit › App-Passwörter.",
                          size: 12.5, color: p.text3)
                    }

                    Button { withAnimation(Motion.spec) { suggest(); showServer.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showServer ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold))
                            Text("Server selbst eintragen").font(Fonts.ui(13.5))
                        }
                        .foregroundColor(p.link)
                    }
                    if showServer { serverFields }

                    if let error {
                        T(error, size: 13.5, color: p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if let busy {
                            ProgressView().tint(p.text2)
                            T(busy, size: 13.5, color: p.text2)
                        }
                        Spacer()
                        Pill(text: "Hinzufügen", filled: true) { Task { await add() } }
                            .disabled(busy != nil)
                    }
                    .padding(.top, 6)

                    if !providers.isEmpty {
                        Rectangle().fill(p.separator).frame(height: 0.5).padding(.vertical, 8)
                        T("Oder im Browser anmelden", size: 13, color: p.text3)
                        ForEach(providers, id: \.self) { pr in
                            Pill(text: pr == .google ? "Mit Google anmelden" : "Mit Microsoft anmelden",
                                 icon: "person.badge.key") { Task { await signIn(pr) } }
                                .disabled(busy != nil)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(p.page.ignoresSafeArea())
        .swipeBack(close)
        .onAppear {
            providers = AppCore.engine.oauthSetups()
                .filter { $0.builtIn || !$0.clientId.trimmingCharacters(in: .whitespaces).isEmpty }
                .map(\.provider)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = 0 }
        }
    }

    private var serverFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caps("Eingang (IMAP)")
            HStack(spacing: 8) {
                input("Server", $imapHost, tag: 10, keyboard: .URL)
                input("Port", $imapPort, tag: 11, keyboard: .numberPad).frame(width: 76)
            }
            security($imapSecurity)
            input("Benutzername", $username, tag: 12, keyboard: .emailAddress)
            Caps("Ausgang (SMTP)").padding(.top, 6)
            HStack(spacing: 8) {
                input("Server", $smtpHost, tag: 13, keyboard: .URL)
                input("Port", $smtpPort, tag: 14, keyboard: .numberPad).frame(width: 76)
            }
            security($smtpSecurity)
        }
        .transition(.opacity)
    }

    private func security(_ value: Binding<Security>) -> some View {
        Picker("Verschlüsselung", selection: value) {
            Text("SSL/TLS").tag(Security.tls)
            Text("STARTTLS").tag(Security.startTls)
            Text("Keine").tag(Security.none)
        }
        .pickerStyle(.segmented)
    }

    private func input(_ label: String, _ value: Binding<String>, tag: Int, keyboard: UIKeyboardType = .default,
                       secure: Bool = false, capitalize: Bool = false) -> some View {
        Group {
            if secure { SecureField(label, text: value) } else { TextField(label, text: value) }
        }
        .font(Fonts.ui(15.5))
        .foregroundColor(p.text)
        .keyboardType(keyboard)
        .textInputAutocapitalization(capitalize ? .words : .never)
        .autocorrectionDisabled()
        .focused($focused, equals: tag)
        .padding(.horizontal, 14).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
    }

    // ---------------------------------------------------------------- Ablauf

    private func suggest() {
        guard address.contains("@"), address != suggestedFor else { return }
        suggestedFor = address
        let s = AppCore.engine.suggestSettings(email: address)
        imapHost = s.imapHost; imapPort = String(s.imapPort); imapSecurity = s.imapSecurity
        username = s.username
        smtpHost = s.smtpHost; smtpPort = String(s.smtpPort); smtpSecurity = s.smtpSecurity
    }

    private func close() {
        if waitingForBrowser { AppCore.engine.oauthCancel() }
        focused = nil
        if app.accounts.isEmpty { app.stack = [.welcome] } else { app.back() }
    }

    private func add() async {
        suggest()
        error = nil
        guard address.contains("@"), !password.isEmpty else {
            error = "Bitte E-Mail-Adresse und Passwort eingeben."
            return
        }
        focused = nil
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
            app.accountAdded()
        } catch {
            Log.write("Konto: \(error.text)")
            self.error = error.text
            withAnimation(Motion.spec) { showServer = true }
        }
    }

    /// Anmeldung im Browser innerhalb der App, damit der Kern die Rückmeldung empfängt, solange Mail42 vorn ist.
    private func signIn(_ provider: OAuthProvider) async {
        error = nil
        guard address.contains("@") else { error = "Bitte zuerst die E-Mail-Adresse eingeben."; return }
        let who = name.trimmingCharacters(in: .whitespaces)
        let mail = address
        waitingForBrowser = true
        busy = "Warte auf die Anmeldung …"
        defer { waitingForBrowser = false; busy = nil }
        var safari: SFSafariViewController?
        do {
            let link = try await AppCore.run { try $0.oauthBegin(provider: provider, email: mail) }
            guard let url = URL(string: link), let host = RootHost.current else {
                AppCore.engine.oauthCancel()
                error = "Die Anmeldeseite ließ sich nicht öffnen."
                return
            }
            let vc = SFSafariViewController(url: url)
            safari = vc
            host.present(vc, animated: true)
            _ = try await AppCore.run { try $0.oauthFinish(name: who, email: mail) }
            vc.dismiss(animated: true)
            app.accountAdded()
        } catch {
            safari?.dismiss(animated: true)
            Log.write("Anmeldung im Browser: \(error.text)")
            self.error = error.text
        }
    }
}
