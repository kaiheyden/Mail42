import SwiftUI

/// Einstellungen › Kalender (wie Android): alle eingebundenen Kalender mit Schalter je Kalender,
/// Verbindungen abgleichen oder trennen, Google je Konto verbinden und neue Kalender hinzufügen
/// (Abo per Link, iCloud, eigener CalDAV-Server).
struct CalendarSourcesSection: View {
    @EnvironmentObject var app: AppModel
    @State private var connections: [DavConnection] = []
    @State private var calendars: [CalendarInfo] = []
    /// Google-Konten ohne Kalenderverbindung; true = schon über Google angemeldet, nur verbinden.
    @State private var google: [(Account, Bool)] = []
    @State private var busy: Int64 = 0
    @State private var syncing = false
    @State private var message = ""
    @State private var messageIsError = false
    @State private var kind = ""
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var name = ""
    @State private var adding = false
    @State private var addError = ""

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 6) {
            heading("Auf diesem Gerät", p)
            ForEach(calendars.filter { $0.sourceId == 0 }, id: \.id) { calendarSwitch($0, p) }

            ForEach(connections, id: \.id) { c in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name + (c.url.hasPrefix("ics:") ? " · Abo" : ""))
                            .font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                        Text(c.error.isEmpty ? "\(c.calendars) Kalender · \(c.lastSyncLabel)" : c.error)
                            .font(Fonts.ui(12)).foregroundColor(c.error.isEmpty ? p.textSecondary : p.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button(syncing ? "Gleiche ab …" : "Abgleichen") { Task { await sync() } }
                        .buttonStyle(SoftButtonStyle(palette: p)).disabled(syncing)
                    Button("Trennen") { Task { await remove(c) } }
                        .buttonStyle(SoftButtonStyle(palette: p))
                        .help("Entfernt diese Kalender von diesem Gerät. Auf dem Server bleibt alles erhalten.")
                }
                .padding(.top, 12)
                ForEach(calendars.filter { $0.sourceId == c.id }, id: \.id) { calendarSwitch($0, p) }
            }

            ForEach(google, id: \.0.id) { pair in
                let (a, signedIn) = pair
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google · \(a.label.isEmpty ? a.email : a.label)")
                            .font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                        Text(signedIn ? "Noch nicht verbunden" : "Erst einmal mit Google anmelden")
                            .font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if busy == a.id { ProgressView().controlSize(.small) }
                    Button(busy == a.id ? "Warte …" : (signedIn ? "Verbinden" : "Anmelden")) {
                        Task { await connectGoogle(a, signedIn: signedIn) }
                    }
                    .buttonStyle(AccentButtonStyle(palette: p)).disabled(busy != 0)
                }
                .padding(.top, 12)
            }

            if !message.isEmpty {
                Text(message).font(Fonts.ui(12.5)).foregroundColor(messageIsError ? p.danger : p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }

            heading("Kalender hinzufügen", p).padding(.top, 14)
            HStack(spacing: 8) {
                pill("Google", "google", p)
                pill("Link (Abo)", "abo", p)
                pill("iCloud", "icloud", p)
                pill("CalDAV-Server", "caldav", p)
            }
            if !kind.isEmpty { addForm(p) }
        }
        .task(id: app.calendarVersion) { await load() }
    }

    private func heading(_ text: String, _ p: Palette) -> some View {
        Text(text).font(Fonts.ui(14.5, .semibold)).foregroundColor(p.textPrimary).padding(.top, 2)
    }

    private func calendarSwitch(_ c: CalendarInfo, _ p: Palette) -> some View {
        HStack(spacing: 10) {
            Circle().fill(Color(hex: c.color)).frame(width: 10, height: 10)
            Text(c.name).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary).lineLimit(1)
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { c.visible }, set: { on in Task { await setVisible(c.id, on) } }))
                .toggleStyle(SlimSwitchStyle()).labelsHidden()
        }
        .padding(.leading, 4).padding(.vertical, 2)
    }

    private func pill(_ title: String, _ key: String, _ p: Palette) -> some View {
        Button(title) {
            kind = kind == key ? "" : key
            url = kind == "icloud" ? "https://caldav.icloud.com" : ""
            user = ""; pass = ""; name = ""; addError = ""
        }
        .buttonStyle(kind == key ? AnyButtonStyleBox(AccentButtonStyle(palette: p)) : AnyButtonStyleBox(SoftButtonStyle(palette: p)))
    }

    @ViewBuilder
    private func addForm(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind == "google"
                 ? "Nur den Google-Kalender nutzen, ohne das Postfach in Mail42. Google-Adresse eingeben, dann im Browser anmelden."
                 : kind == "abo"
                 ? "Link zu einem Kalender (.ics oder webcal://), z. B. Feiertage, Schulferien oder ein geteilter Kalender. Nur zum Ansehen."
                 : kind == "icloud"
                 ? "Apple-ID und ein App-spezifisches Passwort (appleid.apple.com › Anmeldung und Sicherheit › App-spezifische Passwörter)."
                 : "Adresse des Servers (z. B. Nextcloud, Synology, mailbox.org), Benutzername und Passwort.")
                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            if kind == "google" {
                TextField("Google-Adresse", text: $user).textFieldStyle(.roundedBorder).frame(maxWidth: 460)
                    .onSubmit { Task { await add() } }
            } else if kind != "icloud" {
                TextField(kind == "abo" ? "Link" : "Adresse", text: $url).textFieldStyle(.roundedBorder).frame(maxWidth: 460)
            }
            if kind == "google" {
            } else if kind == "abo" {
                TextField("Name (freiwillig)", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 460)
            } else {
                TextField(kind == "icloud" ? "Apple-ID" : "Benutzername", text: $user).textFieldStyle(.roundedBorder).frame(maxWidth: 460)
                SecureField(kind == "icloud" ? "App-Passwort" : "Passwort", text: $pass).textFieldStyle(.roundedBorder).frame(maxWidth: 460)
                    .onSubmit { Task { await add() } }
            }
            if !addError.isEmpty {
                Text(addError).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(adding ? (kind == "google" ? "Warte auf Browser …" : "Verbinde …") : (kind == "google" ? "Mit Google anmelden" : "Hinzufügen")) { Task { await add() } }
                    .buttonStyle(AccentButtonStyle(palette: p)).disabled(adding)
                if adding { ProgressView().controlSize(.small) }
            }
        }
        .padding(.top, 8)
    }

    private func load() async {
        let result = try? await AppCore.run { e -> ([DavConnection], [CalendarInfo], [(Account, Bool)]) in
            let dav = try e.davConnections()
            let open = Set(((try? e.calendarAccounts()) ?? []).map { $0.id })
            let g = try e.accounts()
                .filter { a in !dav.contains(where: { $0.accountId == a.id }) && (open.contains(a.id) || e.oauthProviderFor(email: a.email) == .google) }
                .map { ($0, open.contains($0.id)) }
            return (dav, try e.calendars(), g)
        }
        if let r = result { connections = r.0; calendars = r.1; google = r.2 }
    }

    private func setVisible(_ id: Int64, _ on: Bool) async {
        await AppCore.quiet("Kalender ein/aus") { try $0.setCalendarVisible(calendarId: id, visible: on) }
        app.calendarVersion += 1
    }

    private func sync() async {
        syncing = true
        do {
            message = try await AppCore.run { try $0.syncCalendars() }
            messageIsError = false
        } catch {
            message = error.text; messageIsError = true
        }
        syncing = false
        app.calendarVersion += 1
    }

    private func remove(_ c: DavConnection) async {
        let id = c.id
        do {
            try await AppCore.run { try $0.removeDavConnection(connectionId: id) }
            message = "\(c.name) getrennt."; messageIsError = false
        } catch {
            message = error.text; messageIsError = true
        }
        app.calendarVersion += 1
    }

    private func connectGoogle(_ a: Account, signedIn: Bool) async {
        busy = a.id
        defer { busy = 0 }
        message = ""
        do {
            var id = a.id
            if !signedIn {
                // Wie beim Konto hinzufügen: im Browser anmelden, das vorhandene Konto wechselt dann auf Google.
                let email = a.email, label = a.label
                let link = try await AppCore.run { try $0.oauthBegin(provider: .google, email: email) }
                guard Shell.open(link) else {
                    AppCore.engine.oauthCancel()
                    message = "Der Browser ließ sich nicht öffnen."; messageIsError = true
                    return
                }
                id = try await AppCore.run { try $0.oauthFinish(name: label, email: email) }
                NSApp.activate(ignoringOtherApps: true)
            }
            let c = try await AppCore.run { try $0.connectAccountCalendar(accountId: id) }
            message = "\(c.name): \(c.calendars) Kalender verbunden."; messageIsError = false
        } catch {
            message = error.text; messageIsError = true
        }
        app.calendarVersion += 1
    }

    private func add() async {
        guard !adding else { return }
        adding = true
        addError = ""
        let k = kind, u = url.trimmingCharacters(in: .whitespaces), n = name, us = user.trimmingCharacters(in: .whitespaces), pw = pass
        do {
            if k == "google" {
                let link = try await AppCore.run { try $0.googleCalendarBegin(email: us) }
                guard Shell.open(link) else {
                    AppCore.engine.oauthCancel()
                    throw NSError(domain: "Mail42", code: 1, userInfo: [NSLocalizedDescriptionKey: "Der Browser ließ sich nicht öffnen."])
                }
                let c = try await AppCore.run { try $0.googleCalendarFinish(email: us) }
                NSApp.activate(ignoringOtherApps: true)
                message = "\(c.name): \(c.calendars) Kalender verbunden."; messageIsError = false
                kind = ""; adding = false
                app.calendarVersion += 1
                return
            }
            let c = try await AppCore.run { e in
                k == "abo" ? try e.addCalendarSubscription(url: u, name: n) : try e.addDavConnection(url: u, username: us, password: pw)
            }
            message = "\(c.name): \(c.calendars) Kalender."; messageIsError = false
            kind = ""
            app.calendarVersion += 1
        } catch {
            addError = error.text
        }
        adding = false
    }
}

/// Erlaubt, je nach Zustand einen von zwei Knopfstilen zu wählen.
struct AnyButtonStyleBox: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
