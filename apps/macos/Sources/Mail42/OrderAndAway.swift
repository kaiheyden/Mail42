import AppKit
import SwiftUI

// ---------- Auftrag aus Mail ----------

/// Wie unter Windows: Aus einer Mail einen Auftrag machen, mit Kunde, Kontakt, Anschrift und Anliegen.
/// „An Leitstand senden“ übergibt ihn an den eigenen Server, „Für ES Office kopieren“ legt ihn in die Zwischenablage.
struct OrderSheet: View {
    let draft: OrderDraft
    @EnvironmentObject var app: AppModel
    @State private var customer = ""
    @State private var company = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var address = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var setup: OrderSetup?
    @State private var url = ""
    @State private var token = ""
    @State private var showSetup = false
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: "Auftrag aus Mail", width: 640, primary: "An Leitstand senden", primaryEnabled: !busy,
                    extra: "Für ES Office kopieren", onExtra: copy,
                    onPrimary: { Task { await send() } }, onCancel: { app.sheet = nil }) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        labeled("Kunde") { TextField("", text: $customer).textFieldStyle(.roundedBorder) }
                        labeled("Firma") { TextField("", text: $company).textFieldStyle(.roundedBorder) }
                    }
                    HStack(spacing: 14) {
                        labeled("E-Mail") { TextField("", text: $email).textFieldStyle(.roundedBorder) }
                        labeled("Telefon") { TextField("", text: $phone).textFieldStyle(.roundedBorder) }
                    }
                    labeled("Anschrift") { TextField("", text: $address).textFieldStyle(.roundedBorder) }
                    labeled("Betreff") { TextField("", text: $subject).textFieldStyle(.roundedBorder) }
                    labeled("Anliegen") {
                        TextEditor(text: $text)
                            .font(Fonts.ui(13))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 140)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
                    }
                    Text("Eingang: " + draft.received + (draft.attachments.isEmpty ? "" : " · Anhänge: " + draft.attachments.joined(separator: ", ")))
                        .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    DisclosureGroup(isExpanded: $showSetup) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Der Leitstand nimmt Aufträge über eine Adresse auf deinem Server an. Adresse und Zugangsschlüssel stehen dort, sobald die Annahme eingerichtet ist. Bis dahin geht der Auftrag über „Für ES Office kopieren“ in die Zwischenablage.")
                                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 14) {
                                labeled("Adresse im Leitstand") { TextField("https://…/api/auftraege", text: $url).textFieldStyle(.roundedBorder) }
                                labeled("Zugangsschlüssel") {
                                    SecureField((setup?.hasToken ?? false) ? "Hinterlegt (leer lassen = unverändert)" : "Vom Leitstand", text: $token)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Text((setup?.url.isEmpty ?? true) ? "Übergabe an den Leitstand einrichten" : "Übergabe an den Leitstand: eingerichtet")
                            .font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                    }
                    if let error {
                        Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundColor(p.textPrimary)
                .padding(.trailing, 10)
            }
            .frame(maxHeight: 560)
        }
        .onAppear {
            customer = draft.customer; company = draft.company; email = draft.email; phone = draft.phone
            address = draft.address; subject = draft.subject; text = draft.text
            let s = AppCore.engine.orderSetup()
            setup = s
            url = s.url
        }
    }

    private func filled() -> OrderDraft {
        var d = draft
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        d.customer = trim(customer); d.company = trim(company); d.email = trim(email); d.phone = trim(phone)
        d.address = trim(address); d.subject = trim(subject); d.text = trim(text)
        return d
    }

    private func send() async {
        let address = url.trimmingCharacters(in: .whitespaces), key = token
        if address.isEmpty {
            showSetup = true
            error = "Die Übergabe an den Leitstand ist noch nicht eingerichtet. Trag unten die Adresse ein oder nimm „Für ES Office kopieren“."
            return
        }
        busy = true
        defer { busy = false }
        do {
            if address != setup?.url || !key.isEmpty {
                setup = try await AppCore.run { try $0.setOrderSetup(url: address, token: key) }
            }
            let order = filled()
            let said = try await AppCore.run { try $0.sendOrder(draft: order) }
            app.sheet = nil
            app.showMessage(said)
        } catch {
            self.error = error.text
        }
    }

    private func copy() {
        let plain = AppCore.engine.orderText(draft: filled())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plain, forType: .string)
        app.sheet = nil
        app.showMessage("Auftrag kopiert. In ES Office mit Einfügen übernehmen.")
    }
}

// ---------- Abwesenheitsnotiz ----------

/// Automatisch antworten, solange man nicht da ist. Die Notiz liegt auf dem Mailserver und antwortet auch,
/// wenn Mail42 aus ist. Kann ein Konto das nicht, sagt Mail42 ehrlich, warum.
struct OutOfOfficeSheet: View {
    let account: Account
    @EnvironmentObject var app: AppModel
    @State private var state: OutOfOffice?
    @State private var active = false
    @State private var subject = ""
    @State private var text = ""
    @State private var hasFrom = false
    @State private var from = Date()
    @State private var hasUntil = false
    @State private var until = Date()
    @State private var error: String?

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        let p = app.modePalette
        let supported = state?.supported ?? false
        DialogFrame(title: "Abwesenheitsnotiz · \(account.label)", width: 560, primary: supported ? "Speichern" : nil,
                    cancel: supported ? "Abbrechen" : "Schließen",
                    onPrimary: { Task { await save() } }, onCancel: { app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                if let state, !state.supported {
                    Text(state.hint).font(Fonts.ui(14)).foregroundColor(p.textPrimary).fixedSize(horizontal: false, vertical: true)
                } else if state != nil {
                    HStack(spacing: 10) {
                        Text("Automatisch antworten").font(Fonts.ui(13))
                        Toggle("", isOn: $active).toggleStyle(SlimSwitchStyle()).labelsHidden()
                        Text(active ? "Ein" : "Aus").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                    }
                    labeled("Betreff") { TextField("Abwesenheitsnotiz", text: $subject).textFieldStyle(.roundedBorder) }
                    labeled("Text") {
                        TextEditor(text: $text)
                            .font(Fonts.ui(13))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 140)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
                    }
                    HStack(alignment: .top, spacing: 24) {
                        day("Erster Tag", "ab sofort", $hasFrom, $from)
                        day("Letzter Tag", "bis zum Ausschalten", $hasUntil, $until)
                    }
                    if let hint = state?.hint, !hint.isEmpty {
                        Text(hint).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let error {
                        Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .foregroundColor(p.textPrimary)
        }
        .environment(\.locale, Locale(identifier: "de_DE"))
        .task { await load() }
    }

    private func day(_ title: String, _ empty: String, _ on: Binding<Bool>, _ date: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: on).toggleStyle(.checkbox)
            if on.wrappedValue {
                DatePicker("", selection: date, displayedComponents: .date).labelsHidden().datePickerStyle(.field)
            } else {
                Text("Leer: \(empty)").font(Fonts.ui(12)).opacity(0.6)
            }
        }
    }

    private func load() async {
        let id = account.id
        do {
            let s = try await AppCore.run { try $0.outOfOffice(accountId: id) }
            state = s
            active = s.active
            subject = s.subject
            text = s.text
            if let d = Self.dayFormat.date(from: s.fromDay) { hasFrom = true; from = d }
            if let d = Self.dayFormat.date(from: s.untilDay) { hasUntil = true; until = d }
        } catch {
            Log.write("Abwesenheitsnotiz lesen: \(error.text)")
            state = OutOfOffice(supported: false, hint: error.text, active: false, subject: "", text: "", fromDay: "", untilDay: "")
        }
    }

    private func save() async {
        guard var wanted = state else { return }
        wanted.active = active
        wanted.subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        wanted.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        wanted.fromDay = hasFrom ? Self.dayFormat.string(from: from) : ""
        wanted.untilDay = hasUntil ? Self.dayFormat.string(from: until) : ""
        let id = account.id, send = wanted
        do {
            let saved = try await AppCore.run { try $0.setOutOfOffice(accountId: id, state: send) }
            app.sheet = nil
            app.showMessage(saved.active ? "Abwesenheitsnotiz ist eingeschaltet" : "Abwesenheitsnotiz ist ausgeschaltet")
        } catch {
            self.error = error.text
        }
    }
}
