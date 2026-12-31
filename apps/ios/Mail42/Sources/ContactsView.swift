import SwiftUI

/// Kontakte (Kai 13.12.2026, wie Android aeea237): eigene Seite mit Suche, A–Z, ansehen, anlegen, ändern
/// und löschen. Das Adressbuch liegt im Kern (auch die von Google und CardDAV-Servern).
struct ContactsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var list: [Contact]?
    @State private var open: Contact?
    @State private var edit: Contact?
    @State private var version = 0

    static func empty() -> Contact {
        Contact(id: 0, bookId: 0, name: "", firstName: "", lastName: "", company: "", emails: [], phones: [],
                address: "", notes: "", initials: "", avatarColor: "#58B4FF", subtitle: "", section: "", bookName: "")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: edit != nil ? (edit!.id == 0 ? "Neuer Kontakt" : "Kontakt bearbeiten") : (open != nil ? "" : "Kontakte"), onBack: goBack) {
                if edit == nil && open == nil {
                    Button { withAnimation(Motion.spec) { edit = Self.empty() } } label: {
                        Image(systemName: "plus").font(.system(size: 19, weight: .medium)).foregroundColor(p.link)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .accessibilityLabel("Neuer Kontakt")
                } else if edit == nil, let o = open {
                    Button { withAnimation(Motion.spec) { edit = o } } label: {
                        T("Bearbeiten", size: 15, color: p.link, weight: .semibold).padding(.horizontal, 12).frame(height: 44)
                    }
                    .buttonStyle(FullTap())
                }
            }
            if let e = edit {
                ContactEditor(start: e, onSaved: { saved in edit = nil; open = saved; version += 1 },
                              onDeleted: { edit = nil; open = nil; version += 1 })
                    .id("e\(e.id)")
            } else if let o = open {
                ContactCard(c: o)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(p.text3)
                    TextField("", text: $query, prompt: Text("Name, Firma, Adresse oder Telefon").foregroundColor(p.text3))
                        .font(Fonts.ui(15)).foregroundColor(p.text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
                .padding(.horizontal, 16).padding(.vertical, 4)
                if let items = list {
                    if items.isEmpty {
                        T(query.trimmingCharacters(in: .whitespaces).isEmpty
                          ? "Noch keine Kontakte. Tipp: Mails mit Kontaktdaten in der Signatur fragen, ob sie hier gespeichert werden sollen."
                          : "Niemand gefunden.", size: 14, color: p.text3)
                            .padding(16)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(items.indices, id: \.self) { i in
                                    let c = items[i]
                                    if i == 0 || items[i - 1].section != c.section {
                                        T(c.section, size: 12, color: p.text3, weight: .semibold).padding(.leading, 20).padding(.top, 14).padding(.bottom, 4)
                                    }
                                    Button { withAnimation(Motion.spec) { open = c } } label: {
                                        HStack(spacing: 12) {
                                            ContactAvatar(initials: c.initials, color: c.avatarColor, size: 40)
                                            VStack(alignment: .leading, spacing: 1) {
                                                T(c.name, size: 15.5, weight: .medium, lines: 1)
                                                if !c.subtitle.isEmpty { T(c.subtitle, size: 13, color: p.text2, lines: 1) }
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 16).padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(FullTap())
                                }
                            }
                            .padding(.bottom, 30)
                        }
                    }
                } else {
                    Spacer()
                }
            }
        }
        .background(p.background.ignoresSafeArea())
        .swipeBack(goBack)
        .task(id: "\(query)|\(version)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 150_000_000) }
            if Task.isCancelled { return }
            let q = query.trimmingCharacters(in: .whitespaces)
            list = (await AppCore.quiet("Kontakte") { try $0.contacts(search: q.isEmpty ? nil : q) }) ?? []
            if app.options.view == "kontakt" && open == nil && edit == nil { open = list?.first }
        }
    }

    private func goBack() {
        if edit != nil { withAnimation(Motion.spec) { edit = nil } }
        else if open != nil { withAnimation(Motion.spec) { open = nil } }
        else { app.back() }
    }
}

struct ContactAvatar: View {
    let initials: String
    let color: String
    let size: CGFloat

    var body: some View {
        Circle().fill(Color(hex: color.isEmpty ? "#58B4FF" : color))
            .frame(width: size, height: size)
            .overlay(Text(initials).font(Fonts.ui(size * 0.38, .semibold)).foregroundColor(.white))
    }
}

/// Ein Kontakt zum Ansehen: groß der Name, darunter tippbare Adressen und Nummern.
private struct ContactCard: View {
    let c: Contact
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ContactAvatar(initials: c.initials, color: c.avatarColor, size: 72)
                T(c.name, size: 22, weight: .semibold).padding(.top, 12)
                if !c.company.isEmpty && c.company != c.name { T(c.company, size: 14.5, color: p.text2) }
                VStack(spacing: 10) {
                    ForEach(c.emails, id: \.self) { mail in
                        info("E-Mail", mail, [("Schreiben", { app.newMail(to: mail) }),
                                              ("Mails", { app.openMailbox("all-inboxes"); app.updateSearch(mail) })])
                    }
                    ForEach(c.phones, id: \.self) { phone in
                        info("Telefon", phone, [("Anrufen", {
                            let digits = phone.filter { $0.isNumber || $0 == "+" }
                            if let url = URL(string: "tel:" + digits) { openURL(url) }
                        })])
                    }
                    if !c.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        info("Anschrift", c.address, [("Karte", {
                            let q = c.address.replacingOccurrences(of: "\n", with: " ")
                                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "http://maps.apple.com/?q=" + q) { openURL(url) }
                        })])
                    }
                    if !c.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { info("Notizen", c.notes, []) }
                    if !c.bookName.isEmpty {
                        T("Adressbuch: " + c.bookName, size: 12.5, color: p.text3).padding(.top, 4)
                    }
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, 16).padding(.bottom, 30)
        }
    }

    private func info(_ label: String, _ value: String, _ actions: [(String, () -> Void)]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            T(label, size: 12, color: p.text3)
            T(value, size: 15.5)
            if !actions.isEmpty {
                HStack(spacing: 4) {
                    ForEach(actions.indices, id: \.self) { i in
                        Button(action: actions[i].1) {
                            T(actions[i].0, size: 14, color: p.link, weight: .semibold).padding(.horizontal, 6).padding(.vertical, 8)
                        }
                        .buttonStyle(FullTap())
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.surface))
    }
}

private struct ContactEditor: View {
    let onSaved: (Contact) -> Void
    let onDeleted: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var c: Contact
    @State private var emails: String
    @State private var phones: String
    @State private var error: String?

    init(start: Contact, onSaved: @escaping (Contact) -> Void, onDeleted: @escaping () -> Void) {
        _c = State(initialValue: start)
        _emails = State(initialValue: start.emails.joined(separator: "\n"))
        _phones = State(initialValue: start.phones.joined(separator: "\n"))
        self.onSaved = onSaved
        self.onDeleted = onDeleted
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                input("Vorname", $c.firstName, cap: .words)
                input("Nachname", $c.lastName, cap: .words)
                input("Firma", $c.company, cap: .words)
                input("E-Mail (eine pro Zeile)", $emails, multi: true, keyboard: .emailAddress)
                input("Telefon (eine pro Zeile)", $phones, multi: true, keyboard: .phonePad)
                input("Anschrift", $c.address, multi: true, cap: .words)
                input("Notizen", $c.notes, multi: true, cap: .sentences)
                if let error { T(error, size: 14, color: p.danger).padding(.top, 6) }
                HStack(spacing: 10) {
                    Button { Task { await save() } } label: {
                        Text("Speichern").font(Fonts.ui(15, .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(p.brand))
                    }
                    .buttonStyle(FullTap())
                    if c.id != 0 {
                        Button {
                            let id = c.id
                            Task {
                                _ = await AppCore.quiet("Kontakt löschen") { try $0.deleteContact(contactId: id) }
                                app.show("Kontakt gelöscht")
                                onDeleted()
                            }
                        } label: {
                            T("Löschen", size: 14.5, color: p.danger, weight: .semibold).padding(.horizontal, 8).padding(.vertical, 10)
                        }
                        .buttonStyle(FullTap())
                    }
                }
                .padding(.top, 12).padding(.bottom, 24)
            }
            .padding(.horizontal, 16)
        }
    }

    private func lines(_ t: String) -> [String] {
        t.components(separatedBy: CharacterSet(charactersIn: "\n,;"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func save() async {
        var toSave = c
        toSave.emails = lines(emails)
        toSave.phones = lines(phones)
        let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        if blank(toSave.firstName) && blank(toSave.lastName) && blank(toSave.company) && toSave.emails.isEmpty {
            error = "Trag mindestens einen Namen, eine Firma oder eine E-Mail ein."
            return
        }
        let contact = toSave
        do {
            let saved = try await AppCore.run { try $0.saveContact(contact: contact) }
            app.show("Kontakt gespeichert")
            onSaved(saved)
        } catch { self.error = error.text }
    }

    private func input(_ title: String, _ value: Binding<String>, multi: Bool = false,
                       cap: TextInputAutocapitalization = .never, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            T(title, size: 12.5, color: p.text3)
            Group {
                if multi {
                    TextField("", text: value, axis: .vertical).lineLimit(2...6)
                } else {
                    TextField("", text: value)
                }
            }
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .textInputAutocapitalization(cap)
            .keyboardType(keyboard)
            .autocorrectionDisabled()
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        }
        .padding(.bottom, 8)
    }
}
