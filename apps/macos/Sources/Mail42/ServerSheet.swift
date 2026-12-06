import SwiftUI

/// Kalender und Adressbücher von einem Server (CalDAV und CardDAV), wie unter Windows: verbundene Server ansehen,
/// abgleichen, trennen und einen neuen verbinden. Erreichbar aus dem Kalender und den Kontakten.
struct ServerSheet: View {
    @EnvironmentObject var app: AppModel
    @State private var connections: [DavConnection] = []
    @State private var syncStatus = ""
    @State private var syncing = false
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var status = ""
    @State private var statusIsError = false
    @State private var connecting = false
    @State private var changed = false
    /// Google-Konten, deren Kalender und Kontakte noch nicht verbunden sind.
    @State private var offers: [Account] = []
    @State private var offerBusy: Int64 = 0
    @State private var offerStatus = ""

    private static func plural(_ n: UInt32, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Kalender und Kontakte vom Server", width: 580, primary: nil, cancel: "Fertig",
                    onPrimary: {}, onCancel: close) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    // Bei Google reicht die Anmeldung des Mailkontos: ein Klick, kein Passwort.
                    ForEach(offers, id: \.id) { account in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Kalender und Kontakte von \(account.label)").font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary)
                                Text(account.email).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if offerBusy == account.id { ProgressView().controlSize(.small) }
                            Button("Verbinden") { Task { await connectAccount(account) } }
                                .buttonStyle(AccentButtonStyle(palette: p)).disabled(offerBusy != 0)
                        }
                        .padding(EdgeInsets(top: 10, leading: 14, bottom: 11, trailing: 12))
                        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
                    }
                    if !offerStatus.isEmpty {
                        Text(offerStatus).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                    if connections.isEmpty {
                        Text("Noch kein Server verbunden. Termine und Kontakte liegen im Moment nur auf diesem Gerät.")
                            .font(Fonts.ui(13)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(connections, id: \.id) { c in row(c, p) }
                    if !connections.isEmpty {
                        HStack(spacing: 12) {
                            Button("Jetzt abgleichen") { Task { await sync() } }
                                .buttonStyle(SoftButtonStyle(palette: p)).disabled(syncing)
                            Text(syncStatus).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Rectangle().fill(p.separator).frame(height: 1).padding(.vertical, 4)
                    Text("Server verbinden").font(Fonts.ui(15, .semibold)).foregroundColor(p.textPrimary)
                    Text("Für Nextcloud, mailbox.org, Posteo, Synology und andere Server mit CalDAV und CardDAV. Mail42 findet die Kalender und Adressbücher selbst und hält sie in beide Richtungen aktuell.")
                        .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    labeled("Adresse des Servers") {
                        TextField("cloud.beispiel.de/remote.php/dav", text: $address).textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 14) {
                        labeled("Benutzername") { TextField("", text: $user).textFieldStyle(.roundedBorder) }
                        labeled("Passwort") { SecureField("", text: $password).textFieldStyle(.roundedBorder).onSubmit { Task { await connect() } } }
                    }
                    HStack(spacing: 12) {
                        Button("Verbinden") { Task { await connect() } }
                            .buttonStyle(AccentButtonStyle(palette: p)).disabled(connecting)
                        if connecting { ProgressView().controlSize(.small) }
                        Text(status).font(Fonts.ui(12.5)).foregroundColor(statusIsError ? p.danger : p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundColor(p.textPrimary)
                .padding(.trailing, 8)
            }
            .frame(maxHeight: 560)
        }
        .task { await load() }
    }

    private func row(_ c: DavConnection, _ p: Palette) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary)
                Text("\(c.username) · \(Self.plural(c.calendars, "Kalender", "Kalender")), \(Self.plural(c.addressBooks, "Adressbuch", "Adressbücher"))")
                    .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
                Text(c.error.isEmpty ? c.lastSyncLabel : c.error).font(Fonts.ui(12))
                    .foregroundColor(c.error.isEmpty ? p.textTertiary : p.danger).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Trennen") { Task { await remove(c.id) } }
                .buttonStyle(SoftButtonStyle(palette: p))
                .help("Entfernt die Kalender und Adressbücher dieses Servers von diesem Gerät. Auf dem Server bleibt alles erhalten.")
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 11, trailing: 12))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.separator))
    }

    private func load() async {
        do {
            connections = try await AppCore.run { try $0.davConnections() }
            offers = (try? await AppCore.run { try $0.calendarAccounts() }) ?? []
        } catch {
            syncStatus = error.text
        }
    }

    private func connectAccount(_ account: Account) async {
        let id = account.id
        offerBusy = id
        offerStatus = ""
        do {
            _ = try await AppCore.run { try $0.connectAccountCalendar(accountId: id) }
            changed = true
        } catch {
            offerStatus = error.text
        }
        offerBusy = 0
        await load()
    }

    private func sync() async {
        syncing = true
        syncStatus = "Gleiche ab …"
        do {
            syncStatus = try await AppCore.run { try $0.syncCalendars() }
            changed = true
        } catch {
            syncStatus = error.text
        }
        syncing = false
        await load()
    }

    private func remove(_ id: Int64) async {
        do {
            try await AppCore.run { try $0.removeDavConnection(connectionId: id) }
            changed = true
            await load()
        } catch {
            syncStatus = error.text
        }
    }

    private func connect() async {
        guard !connecting else { return }
        let url = address.trimmingCharacters(in: .whitespaces), name = user.trimmingCharacters(in: .whitespaces), secret = password
        if url.isEmpty {
            statusIsError = true
            status = "Bitte die Adresse des Servers eintragen."
            return
        }
        connecting = true
        statusIsError = false
        status = "Suche Kalender und Adressbücher …"
        do {
            let added = try await AppCore.run { try $0.addDavConnection(url: url, username: name, password: secret) }
            changed = true
            address = ""; user = ""; password = ""
            status = "\(added.name) ist verbunden: \(Self.plural(added.calendars, "Kalender", "Kalender")), \(Self.plural(added.addressBooks, "Adressbuch", "Adressbücher"))."
            await load()
        } catch {
            statusIsError = true
            status = error.text
        }
        connecting = false
    }

    private func close() {
        app.sheet = nil
        if changed {
            app.calendarVersion += 1
            app.contactsVersion += 1
        }
    }
}
