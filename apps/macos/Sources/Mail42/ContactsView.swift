import AppKit
import SwiftUI

/// Das Adressbuch wie unter Windows: links alle Kontakte mit Suche und Buchstaben, rechts der gewählte Kontakt
/// mit „Mail schreiben“, Bearbeiten und Löschen.
struct ContactsView: View {
    @EnvironmentObject var app: AppModel
    @State private var all: [Contact] = []
    @State private var search = ""
    @State private var selected: Int64 = 0
    @State private var failure: String?
    @State private var loaded = false

    private var current: Contact? { all.first { $0.id == selected } ?? all.first }

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text("Kontakte").font(Fonts.ui(22, .semibold)).foregroundColor(p.textPrimary)
                Text(all.count == 1 ? "1 Kontakt" : "\(all.count) Kontakte").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                Spacer()
                Button { app.sheet = .servers } label: {
                    Text("Server …").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                        .padding(.horizontal, 14).frame(height: 32)
                        .overlay(Capsule().stroke(p.separator))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Adressbücher von einem Server einbinden und abgleichen")
                .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + 5 }
                PillButton(icon: "plus", label: "Neuer Kontakt", strong: true, palette: p) { app.sheet = .contact(nil) }
                    .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 14) {
                    TextField("Suchen: Name, Firma, Adresse, Telefon", text: $search)
                        .textFieldStyle(.plain).font(Fonts.ui(13))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(p.surface))
                    list(p)
                }
                .frame(width: 340)
                card(p)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.list)
        .task(id: "\(search)|\(app.contactsVersion)") {
            if !search.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            if Task.isCancelled { return }
            await load()
        }
    }

    private func load() async {
        let text = search.trimmingCharacters(in: .whitespaces)
        do {
            let contacts = try await AppCore.run { try $0.contacts(search: text.isEmpty ? nil : text) }
            if Task.isCancelled { return }
            all = contacts
            failure = nil
            // Nach dem Speichern den gespeicherten Kontakt zeigen, sonst den bisherigen oder den ersten.
            if app.contactToSelect != 0 {
                selected = app.contactToSelect
                app.contactToSelect = 0
            }
            if !all.contains(where: { $0.id == selected }) { selected = all.first?.id ?? 0 }
        } catch {
            Log.write("Kontakte: \(error.text)")
            failure = error.text
        }
        loaded = true
    }

    // ---------- Liste ----------

    private func list(_ p: Palette) -> some View {
        ZStack(alignment: .top) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, contact in
                        if i == 0 || all[i - 1].section != contact.section {
                            Text(contact.section).font(Fonts.ui(11, .semibold)).foregroundColor(p.textTertiary)
                                .padding(EdgeInsets(top: i == 0 ? 2 : 10, leading: 12, bottom: 4, trailing: 0))
                        }
                        ContactRow(contact: contact, selected: contact.id == current?.id, palette: p) { selected = contact.id }
                    }
                }
            }
            if let failure {
                Text("Die Kontakte ließen sich nicht laden: \(failure)").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 24)
            } else if loaded && all.isEmpty {
                Text(search.trimmingCharacters(in: .whitespaces).isEmpty ? "Noch keine Kontakte. Mit „Neuer Kontakt“ legst du den ersten an." : "Keine Treffer")
                    .font(Fonts.ui(13)).foregroundColor(p.textSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 24).padding(.horizontal, 4)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // ---------- Karte ----------

    @ViewBuilder
    private func card(_ p: Palette) -> some View {
        Group {
            if let contact = current {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 18) {
                            Avatar(contact: contact, size: 64, font: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(contact.name).font(Fonts.ui(22, .semibold)).foregroundColor(p.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                if !contact.company.isEmpty && contact.company != contact.name {
                                    Text(contact.company).font(Fonts.ui(14)).foregroundColor(p.textSecondary)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            PillButton(icon: "envelope", label: "Mail schreiben", strong: true, palette: p) {
                                let to = contact.emails.first.map { "\(contact.name) <\($0)>" } ?? ""
                                Task { await app.writeTo(to) }
                            }
                            .disabled(contact.emails.isEmpty)
                            PillButton(icon: "pencil", label: "Bearbeiten", strong: false, palette: p) { app.sheet = .contact(contact) }
                            PillButton(icon: "trash", label: "Löschen", strong: false, palette: p) { delete(contact) }
                        }
                        VStack(alignment: .leading, spacing: 14) {
                            field(contact.emails.count > 1 ? "E-Mails" : "E-Mail", contact.emails.joined(separator: "\n"), link: true, p)
                            field("Telefon", contact.phones.joined(separator: "\n"), p)
                            field("Anschrift", contact.address, p)
                            field("Notizen", contact.notes, p)
                            field("Adressbuch", contact.bookName, p)
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(EdgeInsets(top: 28, leading: 32, bottom: 28, trailing: 32))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Kein Kontakt ausgewählt").font(Fonts.ui(13)).foregroundColor(p.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String, link: Bool = false, _ p: Palette) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(label).font(Fonts.ui(13)).foregroundColor(p.textSecondary).frame(width: 96, alignment: .leading)
                Text(value).font(Fonts.ui(14)).foregroundColor(link ? p.accent : p.textPrimary)
                    .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func delete(_ contact: Contact) {
        let alert = NSAlert()
        alert.messageText = "Kontakt löschen?"
        alert.informativeText = "\(contact.name) wird aus dem Adressbuch entfernt."
        alert.addButton(withTitle: "Abbrechen")
        alert.addButton(withTitle: "Löschen")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let id = contact.id
        Task {
            do {
                try await AppCore.run { try $0.deleteContact(contactId: id) }
                selected = 0
                app.contactsVersion += 1
            } catch {
                Log.write("Kontakt löschen: \(error.text)")
                app.showMessage(error.text)
            }
        }
    }
}

private struct Avatar: View {
    let contact: Contact
    let size: CGFloat
    let font: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: contact.avatarColor))
            Text(contact.initials).font(Fonts.ui(font, .semibold)).foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct ContactRow: View {
    let contact: Contact
    let selected: Bool
    let palette: Palette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let p = palette
        Button(action: action) {
            HStack(spacing: 12) {
                Avatar(contact: contact, size: 34, font: 12.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(contact.name).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                    if !contact.subtitle.isEmpty {
                        Text(contact.subtitle).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? p.rowSelected : hover ? p.rowHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(contact.subtitle.isEmpty ? contact.name : "\(contact.name), \(contact.subtitle)")
    }
}

// ---------- Kontakt anlegen oder bearbeiten ----------

struct ContactSheet: View {
    let contact: Contact?
    @EnvironmentObject var app: AppModel
    @State private var first = ""
    @State private var last = ""
    @State private var company = ""
    @State private var emails = ""
    @State private var phones = ""
    @State private var address = ""
    @State private var notes = ""
    @State private var error: String?
    @FocusState private var firstFocused: Bool

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: (contact?.id ?? 0) == 0 ? "Neuer Kontakt" : "Kontakt bearbeiten", width: 520, primary: "Speichern",
                    onPrimary: { Task { await save() } }, onCancel: { app.sheet = nil }) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        labeled("Vorname") { TextField("", text: $first).textFieldStyle(.roundedBorder).focused($firstFocused) }
                        labeled("Nachname") { TextField("", text: $last).textFieldStyle(.roundedBorder) }
                    }
                    labeled("Firma") { TextField("", text: $company).textFieldStyle(.roundedBorder) }
                    labeled("E-Mail (mehrere: eine je Zeile)") { box($emails, height: 44, p) }
                    labeled("Telefon (mehrere: eine je Zeile)") { box($phones, height: 44, p) }
                    labeled("Anschrift") { box($address, height: 64, p) }
                    labeled("Notizen") { box($notes, height: 64, p) }
                    if let error {
                        Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundColor(p.textPrimary)
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 520)
        }
        .onAppear {
            first = contact?.firstName ?? ""
            last = contact?.lastName ?? ""
            company = contact?.company ?? ""
            emails = (contact?.emails ?? []).joined(separator: "\n")
            phones = (contact?.phones ?? []).joined(separator: "\n")
            address = contact?.address ?? ""
            notes = contact?.notes ?? ""
            firstFocused = true
        }
    }

    private func box(_ text: Binding<String>, height: CGFloat, _ p: Palette) -> some View {
        TextEditor(text: text)
            .font(Fonts.ui(13))
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
    }

    private static func lines(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "\n;"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func save() async {
        let filled = Contact(id: contact?.id ?? 0, bookId: contact?.bookId ?? 0, name: "", firstName: first, lastName: last,
                             company: company, emails: Self.lines(emails), phones: Self.lines(phones), address: address,
                             notes: notes, initials: "", avatarColor: "", subtitle: "", section: "", bookName: "")
        do {
            let saved = try await AppCore.run { try $0.saveContact(contact: filled) }
            app.contactToSelect = saved.id
            app.sheet = nil
            app.contactsVersion += 1
        } catch {
            self.error = error.text
        }
    }
}
