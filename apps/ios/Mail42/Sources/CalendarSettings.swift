import SafariServices
import SwiftUI

/// Einstellungen › Kalender (wie Android): alle eingebundenen Kalender mit Schaltern, und neue einbinden
/// (Google je angemeldetem Konto, iCloud, eigener CalDAV-Server, Kalender-Abo per Link).
struct CalendarSettings: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var reload = 0
    @State private var connections: [DavConnection] = []
    @State private var calendars: [CalendarInfo] = []
    @State private var google: [Account] = []
    @State private var syncing = false
    @State private var kind = ""
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var name = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(spacing: 0) {
            SettingsGroup(title: "Auf diesem Gerät") {
                ForEach(calendars.filter { $0.sourceId == 0 }, id: \.id) { c in toggle(c) }
                if calendars.allSatisfy({ $0.sourceId != 0 }) { T("Noch keine eigenen Kalender.", size: 14, color: p.text3).padding(16) }
            }
            ForEach(connections, id: \.id) { c in
                SettingsGroup(title: c.name + (c.url.hasPrefix("ics:") ? " · Abo" : "")) {
                    HStack(spacing: 4) {
                        T(c.error.isEmpty ? "\(c.calendars) Kalender · \(c.lastSyncLabel)" : c.error, size: 12.5,
                          color: c.error.isEmpty ? p.text3 : p.danger, lines: 3)
                        Spacer(minLength: 4)
                        Button(syncing ? "…" : "Abgleichen") { sync() }.font(Fonts.ui(14)).foregroundColor(p.link)
                            .padding(.horizontal, 6).frame(height: 40)
                        Button("Trennen") {
                            Task {
                                do {
                                    try await AppCore.run { try $0.removeDavConnection(connectionId: c.id) }
                                    app.show("\(c.name) getrennt")
                                } catch { app.show(error.text) }
                                app.calendarChanged(); reload += 1
                            }
                        }
                        .font(Fonts.ui(14)).foregroundColor(p.danger).padding(.horizontal, 6).frame(height: 40)
                    }
                    .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4)
                    ForEach(calendars.filter { $0.sourceId == c.id }, id: \.id) { cal in toggle(cal) }
                }
            }
            if !google.isEmpty {
                SettingsGroup(title: "Google") {
                    ForEach(google, id: \.id) { a in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                T(a.label.isEmpty ? a.email : a.label, size: 15, weight: .medium, lines: 1)
                                T("Noch nicht verbunden", size: 12.5, color: p.text3)
                            }
                            Spacer()
                            Button(busy ? "Warte …" : "Verbinden") { connectGoogle(a.id) }
                                .font(Fonts.ui(14, .semibold)).foregroundColor(p.link)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
            SettingsGroup(title: "Kalender hinzufügen") {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Pill(text: "Google", filled: kind == "google") { pick("google") }
                            Pill(text: "Link (Abo)", filled: kind == "abo") { pick("abo") }
                            Pill(text: "iCloud", filled: kind == "icloud") { pick("icloud") }
                            Pill(text: "CalDAV", filled: kind == "caldav") { pick("caldav") }
                        }
                    }
                    if !kind.isEmpty { form }
                }
                .padding(16)
            }
        }
        .task(id: "\(app.calendarVersion)-\(reload)") { await load() }
    }

    @ViewBuilder
    private var form: some View {
        if kind == "google" {
            // Kai 13.12.2026: Google-Kalender auch ohne Google-Mailkonto in Mail42.
            T("Nur Kalender und Kontakte, ohne Mails. Google-Adresse eingeben, dann im Browser anmelden.", size: 12.5, color: p.text3)
            input("Google-Adresse", $user, keyboard: .emailAddress)
            if !error.isEmpty { T(error, size: 13, color: p.danger) }
            Pill(text: busy ? "Warte auf die Anmeldung …" : "Mit Google anmelden", filled: true) { Task { await googleOnly() } }
        } else {
            plainForm
        }
    }

    /// Anmeldung im Browser in der App, der Kern bekommt die Rückmeldung und legt die Verbindung an.
    private func googleOnly() async {
        let mail = user.trimmingCharacters(in: .whitespaces)
        guard mail.contains("@") else { error = "Bitte die Google-Adresse eingeben."; return }
        error = ""
        busy = true
        defer { busy = false }
        var safari: SFSafariViewController?
        do {
            let link = try await AppCore.run { try $0.googleCalendarBegin(email: mail) }
            guard let url = URL(string: link), let host = RootHost.current else {
                AppCore.engine.oauthCancel()
                error = "Die Anmeldeseite ließ sich nicht öffnen."
                return
            }
            let vc = SFSafariViewController(url: url)
            safari = vc
            host.present(vc, animated: true)
            _ = try await AppCore.run { try $0.googleCalendarFinish(email: mail) }
            vc.dismiss(animated: true)
            kind = ""
            app.calendarChanged()
            app.show("Google-Kalender verbunden")
            reload += 1
        } catch {
            safari?.dismiss(animated: true)
            self.error = error.text
        }
    }

    @ViewBuilder
    private var plainForm: some View {
        T(kind == "abo" ? "Link zu einem Kalender (.ics oder webcal://), z. B. Feiertage, Schulferien oder ein geteilter Kalender. Nur zum Ansehen."
          : (kind == "icloud" ? "Apple-ID und ein App-spezifisches Passwort (appleid.apple.com › Anmeldung und Sicherheit › App-spezifische Passwörter)."
             : "Adresse des Servers (z. B. Nextcloud, Synology, mailbox.org), Benutzername und Passwort."),
          size: 12.5, color: p.text3)
        if kind != "icloud" { input(kind == "abo" ? "Link" : "Adresse", $url, keyboard: .URL) }
        if kind == "abo" {
            input("Name (freiwillig)", $name)
        } else {
            input(kind == "icloud" ? "Apple-ID" : "Benutzername", $user, keyboard: .emailAddress)
            input(kind == "icloud" ? "App-Passwort" : "Passwort", $pass, secret: true)
        }
        if !error.isEmpty { T(error, size: 13, color: p.danger) }
        Pill(text: busy ? "Verbinde …" : "Hinzufügen", filled: true) { add() }
    }

    private func input(_ label: String, _ text: Binding<String>, keyboard: UIKeyboardType = .default, secret: Bool = false) -> some View {
        Group {
            if secret { SecureField(label, text: text) } else { TextField(label, text: text).keyboardType(keyboard) }
        }
        .font(Fonts.ui(15)).foregroundColor(p.text)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .padding(.horizontal, 12).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
    }

    private func toggle(_ c: CalendarInfo) -> some View {
        Toggle(isOn: Binding(get: { c.visible }, set: { on in
            Task {
                await AppCore.quiet("Kalender") { try $0.setCalendarVisible(calendarId: c.id, visible: on) }
                app.calendarChanged()
            }
        })) {
            HStack(spacing: 10) {
                Circle().fill(Color(hex: c.color)).frame(width: 10, height: 10)
                T(c.name, size: 14.5, lines: 1)
            }
        }
        .toggleStyle(SlimToggleStyle())
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func pick(_ k: String) {
        kind = kind == k ? "" : k
        url = kind == "icloud" ? "https://caldav.icloud.com" : ""
        user = ""; pass = ""; name = ""; error = ""
    }

    private func load() async {
        let r = await AppCore.quiet("Kalender") { e -> ([DavConnection], [CalendarInfo], [Account]) in
            let dav = try e.davConnections()
            // Über Google angemeldete Konten ohne Kalenderverbindung: nur noch verbinden.
            let open = try e.calendarAccounts().filter { a in !dav.contains { $0.accountId == a.id } }
            return (dav, try e.calendars(), open)
        }
        if case let (d, c, g)? = r { connections = d; calendars = c; google = g }
    }

    private func sync() {
        if syncing { return }
        syncing = true
        Task {
            if let msg = await AppCore.quiet("Abgleich", { try $0.syncCalendars() }), !msg.isEmpty { app.show(msg) }
            syncing = false
            app.calendarChanged(); reload += 1
        }
    }

    private func connectGoogle(_ id: Int64) {
        if busy { return }
        busy = true
        Task {
            do {
                let c = try await AppCore.run { try $0.connectAccountCalendar(accountId: id) }
                app.show("\(c.name): \(c.calendars) Kalender")
            } catch { app.show(error.text) }
            busy = false
            app.calendarChanged(); reload += 1
        }
    }

    private func add() {
        if busy { return }
        busy = true; error = ""
        let k = kind, u = url.trimmingCharacters(in: .whitespaces), us = user.trimmingCharacters(in: .whitespaces), pw = pass, n = name
        Task {
            do {
                let c = try await AppCore.run { e in
                    try (k == "abo" ? e.addCalendarSubscription(url: u, name: n) : e.addDavConnection(url: u, username: us, password: pw))
                }
                app.show("\(c.name): \(c.calendars) Kalender")
                kind = ""
                app.calendarChanged(); reload += 1
            } catch { self.error = error.text.isEmpty ? "Hinzufügen ging nicht" : error.text }
            busy = false
        }
    }
}
