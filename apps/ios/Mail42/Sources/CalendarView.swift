import SwiftUI
import UIKit

/// Termin, der gerade bearbeitet wird (als Klasse, damit die Ansicht ihn behält; wie `DraftBox`).
final class EventBox {
    var draft: EventDraft
    /// Termin kam aus der Terminfrage einer Mail: nach dem Sichern die Frage dort schließen.
    var hintMessage: Int64
    init(_ d: EventDraft, hintMessage: Int64 = 0) { draft = d; self.hintMessage = hintMessage }
}

/// Kalender wie auf Android: schwarzer Kopf mit Monat, Monatsraster, Termine des gewählten Tags,
/// darunter „Als Nächstes“ (zwei Wochen), Suche und „Neuer Termin“.
struct CalendarView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var target: (Int32, UInt32) = (0, 0) // 0/0 = heutiger Monat
    @State private var month: CalendarMonth?
    @State private var agenda: [AgendaDay] = []
    @State private var selected = ""
    @State private var searching = false
    @State private var query = ""
    @State private var found: [CalendarEvent] = []
    @FocusState private var searchFocus: Bool

    var body: some View {
        let day = month?.days.first { $0.dateKey == selected }
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                head
                VStack(spacing: 0) {
                    toolbar
                    if searching {
                        results
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if let m = month { MonthGrid(month: m, selected: selected) { selected = $0 }.padding(.horizontal, 10).padding(.vertical, 8) }
                                Rectangle().fill(p.separator).frame(height: 0.6).padding(.horizontal, 16)
                                if let day {
                                    Caps(day.label, color: day.today ? p.brand : p.text3).padding(.leading, 18).padding(.top, 16).padding(.bottom, 6)
                                    if day.events.isEmpty {
                                        T("Keine Termine. Tippe auf „Neuer Termin“, um einen anzulegen.", size: 14, color: p.text3)
                                            .padding(.horizontal, 18).padding(.vertical, 6)
                                    }
                                    ForEach(Array(day.events.enumerated()), id: \.offset) { _, ev in
                                        EventRow(ev: ev) { app.openEvent(ev) }
                                    }
                                }
                                upcoming(day)
                            }
                            .padding(.bottom, 110)
                        }
                    }
                }
                .background(p.list)
                .clipShape(RoundedCorner(radius: 22, corners: [.topLeft, .topRight]))
                .background(Color.black.ignoresSafeArea(edges: .bottom))
            }
            if !searching {
                Button {
                    app.newEvent(start: day?.start ?? 0)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                        Text("Neuer Termin").font(Fonts.ui(15, .semibold))
                    }
                    .foregroundColor(p.onAccent)
                    .padding(.horizontal, 18).frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(p.accent))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                }
                .padding(16)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: "\(target.0)-\(target.1)-\(app.calendarVersion)") { await load() }
        .task(id: "\(query)-\(app.calendarVersion)") { await search() }
        .swipeBack { if searching { closeSearch() } else { app.back() } }
    }

    private var head: some View {
        HStack(spacing: 2) {
            Button { app.back() } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
            }
            Text((month?.title ?? "Kalender").uppercased())
                .font(Fonts.ui(15, .semibold)).tracking(2.5).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 4)
            Button { page(false) } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .medium)).foregroundColor(.white.opacity(0.85))
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("Zurückblättern")
            Button { page(true) } label: {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .medium)).foregroundColor(.white.opacity(0.85))
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("Weiterblättern")
            Button { target = (0, 0); selected = "" } label: {
                Text("Heute").font(Fonts.ui(14)).foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 10).frame(height: 44)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 56)
        .background(Color.black)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(p.text3)
                    TextField("Termine suchen", text: $query)
                        .font(Fonts.ui(15)).foregroundColor(p.text)
                        .focused($searchFocus)
                        .submitLabel(.search)
                }
                .padding(.horizontal, 12).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
                Button("Fertig") { closeSearch() }.font(Fonts.ui(14.5)).foregroundColor(p.text)
            } else {
                Spacer()
                Button { searching = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { searchFocus = true } } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundColor(Color(hex: "#58B4FF"))
                        .frame(width: 44, height: 40)
                }
                .accessibilityLabel("Termine suchen")
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.top, 10)
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if query.trimmingCharacters(in: .whitespaces).count < 2 {
                    T("Mindestens zwei Buchstaben eingeben.", size: 14, color: p.text3).padding(18)
                } else if found.isEmpty {
                    T("Nichts gefunden.", size: 14, color: p.text3).padding(18)
                }
                ForEach(Array(found.enumerated()), id: \.offset) { _, ev in
                    EventRow(ev: ev, withDate: true) { app.openEvent(ev) }
                }
            }
            .padding(.bottom, 40)
        }
    }

    @ViewBuilder
    private func upcoming(_ day: CalendarDay?) -> some View {
        // Kai 08.12.2026: Vorbei ist vorbei, und was oben beim gewählten Tag schon steht, nicht noch einmal.
        let now = Int64(Date().timeIntervalSince1970)
        let above = Set((day?.events ?? []).map { "\($0.id)-\($0.start)" })
        let next: [(String, [CalendarEvent])] = agenda.compactMap { a in
            let evs = a.events.filter { ($0.allDay || $0.end > now) && !above.contains("\($0.id)-\($0.start)") }
            return evs.isEmpty ? nil : (a.title, evs)
        }
        Caps("Als Nächstes").padding(.leading, 18).padding(.top, 24).padding(.bottom, 2)
        if next.isEmpty {
            T("In den nächsten zwei Wochen steht nichts an.", size: 14, color: p.text3).padding(.horizontal, 18).padding(.vertical, 6)
        }
        ForEach(Array(next.enumerated()), id: \.offset) { _, a in
            T(a.0, size: 13, color: a.0 == "Heute" ? p.brand : p.text2, weight: .medium)
                .padding(.leading, 18).padding(.top, 12).padding(.bottom, 2)
            ForEach(Array(a.1.enumerated()), id: \.offset) { _, ev in
                EventRow(ev: ev) { app.openEvent(ev) }
            }
        }
    }

    private func page(_ forward: Bool) {
        guard let m = month else { return }
        Haptics.tap()
        target = forward ? (m.nextYear, m.nextMonth) : (m.prevYear, m.prevMonth)
    }

    private func closeSearch() {
        searchFocus = false
        searching = false
        query = ""
    }

    private func load() async {
        let (y, m) = target
        do {
            let (data, days) = try await AppCore.run { e in
                (try (y == 0 ? e.calendarToday() : e.calendarMonth(year: y, month: m)), try e.calendarAgenda(days: 14))
            }
            month = data
            agenda = days
            if selected.isEmpty || !data.days.contains(where: { $0.dateKey == selected && $0.inMonth }) {
                selected = (data.days.first { $0.today } ?? data.days.first { $0.inMonth } ?? data.days.first)?.dateKey ?? ""
            }
        } catch {
            app.show(error.text.isEmpty ? "Der Kalender ließ sich nicht laden" : error.text)
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.count < 2 { found = []; return }
        try? await Task.sleep(nanoseconds: 150_000_000)
        if Task.isCancelled { return }
        found = (await AppCore.quiet("Terminsuche") { try $0.searchEvents(query: q, limit: 50) }) ?? []
    }
}

/// Monatsraster: Wochentage, bis zu sechs Wochen, heute orange, bis zu drei Punkte je Tag.
private struct MonthGrid: View {
    let month: CalendarMonth
    let selected: String
    let pick: (String) -> Void
    @Environment(\.palette) private var p

    var body: some View {
        let days = Array(month.days.prefix(42))
        let rows = (0..<6).filter { r in r * 7 + 7 <= days.count && days[r * 7..<r * 7 + 7].contains { $0.inMonth } }
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(month.weekdays.prefix(7).enumerated()), id: \.offset) { i, name in
                    Text(name).font(Fonts.ui(11.5, .medium)).foregroundColor(i >= 5 ? p.text3 : p.text2)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(rows, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { c in
                        cell(days[r * 7 + c])
                    }
                }
            }
        }
    }

    private func cell(_ d: CalendarDay) -> some View {
        let isSel = d.dateKey == selected
        return Button { Haptics.tap(); pick(d.dateKey) } label: {
            VStack(spacing: 3) {
                Text("\(d.day)")
                    .font(Fonts.ui(14.5, d.today || isSel ? .semibold : .regular, exact: true))
                    .foregroundColor(d.today ? .white : (!d.inMonth ? p.text3.opacity(0.6) : (d.weekend ? p.text2 : p.text)))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(d.today ? p.brand : (isSel ? p.selection : Color.clear)))
                    .overlay(Circle().stroke(isSel && d.today ? p.text : Color.clear, lineWidth: 2))
                HStack(spacing: 3) {
                    ForEach(Array(d.events.prefix(3).enumerated()), id: \.offset) { _, ev in
                        Circle().fill(Color(hex: ev.color).opacity(d.inMonth ? 1 : 0.4)).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity).frame(height: 46)
        }
    }
}

/// Eine Terminzeile: Farbstreifen, Titel, Zeit und Ort.
struct EventRow: View {
    let ev: CalendarEvent
    var withDate = false
    let tap: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: ev.color)).frame(width: 4, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    T(ev.title.isEmpty ? "(Ohne Titel)" : ev.title, size: 15, weight: .medium, lines: 1)
                    let extra = [withDate ? ev.whenLabel : ev.timeLabel, ev.location].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !extra.isEmpty { T(extra, size: 13, color: p.text2, lines: 1) }
                }
                Spacer(minLength: 0)
                if !ev.repeatLabel.isEmpty {
                    Image(systemName: "repeat").font(.system(size: 13)).foregroundColor(p.text3)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 9)
        }
    }
}

/// Nur zwei Ecken rund (oben), wie auf Android.
struct RoundedCorner: Shape {
    var radius: CGFloat
    var corners: UIRectCorner
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

// ---------------------------------------------------------------- Termin bearbeiten

private let repeatChoices: [(RepeatRule, String)] = [
    (.none, "Nie"), (.daily, "Jeden Tag"), (.weekly, "Jede Woche"), (.everyTwoWeeks, "Alle zwei Wochen"),
    (.monthly, "Jeden Monat"), (.yearly, "Jedes Jahr"),
]

/// Termin anlegen oder ändern, mit Erinnerung und Teilnehmern. Ein einzelner Termin einer Serie
/// (seriesId ≠ 0) ändert nur sich selbst; Wiederholung und Kalender gehören dann zur Serie.
struct EventEditor: View {
    let box: EventBox
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var d: EventDraft
    @State private var calendars: [CalendarInfo] = []
    @State private var reminders: [ReminderChoice] = []
    @State private var person = ""
    @State private var suggestions: [String] = []
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var deleteDays: [CalendarEvent] = []
    @State private var picked: Set<String> = []
    private let single: Bool
    private let occurrenceStart: Int64

    init(box: EventBox) {
        self.box = box
        _d = State(initialValue: box.draft)
        single = box.draft.seriesId != 0
        occurrenceStart = box.draft.start
    }

    private var existing: Bool { d.id != 0 || single }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: !existing ? "Neuer Termin" : (single ? "Einzeltermin" : "Termin"), onBack: { app.back() }) {
                if existing {
                    Button { askDelete() } label: {
                        Image(systemName: "trash").font(.system(size: 16)).foregroundColor(p.text2).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Löschen")
                }
                Button { save() } label: {
                    Text(d.canInvite && !d.attendees.isEmpty ? "Senden" : "Sichern")
                        .font(Fonts.ui(15, .semibold)).foregroundColor(p.brand).padding(.horizontal, 12).frame(height: 44)
                }
                .disabled(saving)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    field("Titel", text: Binding(get: { d.title }, set: { d.title = $0 }), size: 18, weight: .medium)
                        .padding(.top, 8)
                    card {
                        Toggle(isOn: Binding(get: { d.allDay }, set: { d.allDay = $0 })) { T("Ganztägig", size: 15.5) }
                            .toggleStyle(SlimToggleStyle())
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        line
                        whenRow("Beginn", value: d.start) { setStart($0) }
                        line
                        whenRow("Ende", value: d.end) { d.end = max($0, d.start) }
                    }
                    card {
                        if single {
                            T("Gilt nur für diesen einen Termin der Serie.", size: 13.5, color: p.text2)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                        } else {
                            menuRow("Wiederholen", value: repeatChoices.first { $0.0 == d.repeat }?.1 ?? "Eigene Regel") {
                                ForEach(repeatChoices.indices, id: \.self) { i in
                                    Button(repeatChoices[i].1) { d.repeat = repeatChoices[i].0 }
                                }
                            }
                        }
                        if calendars.count > 1 && !single {
                            line
                            let current = calendars.first { $0.id == d.calendarId }
                            menuRow("Kalender", value: current?.name ?? "", dot: current?.color) {
                                ForEach(calendars, id: \.id) { c in
                                    Button(c.name) { d.calendarId = c.id }
                                }
                            }
                        }
                        if !reminders.isEmpty {
                            line
                            menuRow("Erinnerung", value: reminders.first { $0.minutes == d.reminderMinutes }?.label ?? "") {
                                ForEach(reminders, id: \.minutes) { r in
                                    Button(r.label) { d.reminderMinutes = r.minutes }
                                }
                            }
                        }
                    }
                    if d.canInvite || !d.attendees.isEmpty { people }
                    field("Ort", text: Binding(get: { d.location }, set: { d.location = $0 }), icon: "mappin.and.ellipse")
                        .padding(.top, 14)
                    notes.padding(.top, 10).padding(.bottom, 30)
                }
                .padding(.horizontal, 16)
            }
        }
        .background(p.background.ignoresSafeArea())
        .swipeBack { app.back() }
        .task {
            let start = box.draft.reminderMinutes
            if case let (c, r)? = await AppCore.quiet("Kalender", { e in (try e.calendars(), e.reminderChoices(current: start)) }) {
                calendars = c
                reminders = r
            }
        }
        .task(id: person) {
            let q = (person.split(separator: ",").last.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
            if q.count < 2 { suggestions = []; return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            if Task.isCancelled { return }
            let list = (await AppCore.quiet("Kontakte") { $0.suggestContacts(query: q) }) ?? []
            suggestions = Array(list.filter { s in !d.attendees.contains { s.localizedCaseInsensitiveContains($0.email) } }.prefix(5))
        }
        .alert("Termin löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { deleteOne() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(deleteText)
        }
        .sheet(isPresented: Binding(get: { !deleteDays.isEmpty }, set: { if !$0 { deleteDays = [] } })) {
            DeleteDaysSheet(title: d.title, days: deleteDays, picked: $picked) { chosen in
                deleteDays = []
                deleteSeries(chosen)
            } cancel: { deleteDays = [] }
            .environment(\.palette, p)
        }
    }

    private var deleteText: String {
        let what: String
        if single { what = "Nur dieser eine Termin der Serie wird gelöscht." }
        else if d.repeat != .none { what = "Das löscht die ganze Serie." }
        else { what = "„\(d.title)“ verschwindet aus dem Kalender." }
        return what + (d.canInvite && !d.attendees.isEmpty ? " Die Teilnehmer bekommen eine Absage." : "")
    }

    // ---------------------------------------------------------------- Bausteine

    private var line: some View { Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 16) }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 14).fill(p.card))
            .padding(.top, 14)
    }

    private func field(_ placeholder: String, text: Binding<String>, size: CGFloat = 15, weight: Font.Weight = .regular, icon: String? = nil) -> some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).foregroundColor(p.text3) }
            TextField(placeholder, text: text).font(Fonts.ui(size, weight)).foregroundColor(p.text)
        }
        .padding(.horizontal, 14).frame(minHeight: 50)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.card))
    }

    private var notes: some View {
        ZStack(alignment: .topLeading) {
            if d.notes.isEmpty { T("Notizen", size: 15, color: p.text3).padding(.horizontal, 14).padding(.vertical, 14) }
            TextEditor(text: Binding(get: { d.notes }, set: { d.notes = $0 }))
                .font(Fonts.ui(15)).foregroundColor(p.text)
                .scrollContentBackgroundHidden()
                .padding(.horizontal, 9).padding(.vertical, 6)
        }
        .frame(minHeight: 120)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.card))
    }

    private func whenRow(_ label: String, value: Int64, set: @escaping (Int64) -> Void) -> some View {
        let comps: DatePickerComponents = d.allDay ? [.date] : [.date, .hourAndMinute]
        return HStack {
            T(label, size: 15.5)
            Spacer()
            DatePicker("", selection: Binding(
                get: { Date(timeIntervalSince1970: TimeInterval(value)) },
                set: { set(Int64($0.timeIntervalSince1970)) }
            ), displayedComponents: comps)
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "de_DE"))
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func menuRow<M: View>(_ label: String, value: String, dot: String? = nil, @ViewBuilder items: () -> M) -> some View {
        let content = items()
        return Menu { content } label: {
            HStack(spacing: 8) {
                T(label, size: 15.5)
                Spacer()
                if let dot { Circle().fill(Color(hex: dot)).frame(width: 10, height: 10) }
                T(value, size: 15, color: p.text2, lines: 1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11)).foregroundColor(p.text3)
            }
            .padding(.horizontal, 16).frame(minHeight: 50)
            .contentShape(Rectangle())
        }
    }

    private var people: some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                let head = d.canInvite ? "Teilnehmer" : (d.organizer.isEmpty ? "Teilnehmer der Serie" : "Teilnehmer · eingeladen von \(d.organizer)")
                T(head, size: 15.5).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
                ForEach(Array(d.attendees.enumerated()), id: \.offset) { i, a in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            T(a.name.isEmpty ? a.email : a.name, size: 14.5, lines: 1)
                            if !a.name.isEmpty { T(a.email, size: 12, color: p.text3, lines: 1) }
                        }
                        Spacer(minLength: 4)
                        T(a.statusLabel.isEmpty ? "Wird eingeladen" : a.statusLabel, size: 12,
                          color: a.status == "accepted" ? p.success : (a.status == "declined" ? p.danger : p.text2), lines: 1)
                        if d.canInvite {
                            Button { d.attendees.remove(at: i) } label: {
                                Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(p.text3).frame(width: 36, height: 36)
                            }
                            .accessibilityLabel("\(a.email) entfernen")
                        }
                    }
                    .padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 40)
                }
                if d.canInvite {
                    HStack(spacing: 8) {
                        Image(systemName: "person.badge.plus").foregroundColor(p.text3)
                        TextField("Name oder Mailadresse", text: $person)
                            .font(Fonts.ui(15)).foregroundColor(p.text)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { addPeople(person) }
                            .onChange(of: person) { v in if v.hasSuffix(",") || v.hasSuffix(";") { addPeople(v) } }
                    }
                    .padding(.horizontal, 12).frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    ForEach(suggestions, id: \.self) { s in
                        Button { addPeople(s) } label: {
                            T(s, size: 14, lines: 1).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                        }
                    }
                    if !d.attendees.isEmpty {
                        T("Beim Senden bekommen sie eine Einladung per Mail.", size: 12, color: p.text3)
                            .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                } else {
                    Spacer().frame(height: 8)
                }
            }
        }
    }

    // ---------------------------------------------------------------- Aktionen

    private func setStart(_ s: Int64) {
        // Die Dauer bleibt beim Verschieben des Beginns erhalten.
        let length = max(d.end - d.start, 0)
        d.start = s
        d.end = s + length
    }

    /// Nimmt Adressen auf: „Name <mail>“ oder nur die Adresse, mehrere mit Komma oder Semikolon.
    private func addPeople(_ text: String) {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }
        for part in parts where part.contains("@") {
            var email = part
            var name = ""
            if let lt = part.lastIndex(of: "<") {
                email = String(part[part.index(after: lt)...]).replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespaces)
                name = String(part[..<lt]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            if d.attendees.contains(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) { continue }
            d.attendees.append(Attendee(name: name, email: email, status: "", statusLabel: ""))
        }
        person = ""
    }

    private func tell(_ o: SendOutcome) {
        app.show([o.message, o.warning].filter { !$0.isEmpty }.joined(separator: ". "))
    }

    private func save() {
        if saving { return }
        saving = true
        if d.canInvite && !person.trimmingCharacters(in: .whitespaces).isEmpty { addPeople(person) }
        var draft = d
        draft.title = draft.title.trimmingCharacters(in: .whitespaces)
        let hint = box.hintMessage
        Task {
            do {
                let o = try await AppCore.run { try $0.saveEventAndInvite(draft: draft) }
                if hint != 0 { await AppCore.quiet("Terminfrage") { try $0.dismissEventHint(messageId: hint) } }
                app.calendarChanged()
                app.back()
                tell(o)
            } catch { app.show(error.text.isEmpty ? "Speichern ging nicht" : error.text) }
            saving = false
        }
    }

    /// Serie oder mehrere Tage: erst die Tage holen und fragen, welche wegfallen (Kai, 11.12.2026).
    private func askDelete() {
        let key = d.id != 0 ? d.id : d.seriesId
        let pre = single ? occurrenceStart : app.tappedStart
        Task {
            let list = key > 0 ? ((await AppCore.quiet("Serie") { try $0.seriesDays(eventId: key) }) ?? []) : []
            if list.count > 1 {
                picked = Set(list.filter { $0.start == pre }.map { "\($0.id)-\($0.start)" })
                deleteDays = list
            } else {
                confirmDelete = true
            }
        }
    }

    private func deleteOne() {
        let draft = d
        let single = single
        let occ = occurrenceStart
        Task {
            do {
                let o = try await AppCore.run { e in
                    try (single && draft.id == 0 ? e.deleteOccurrenceAndCancel(eventId: draft.seriesId, start: occ)
                        : e.deleteEventAndCancel(eventId: draft.id))
                }
                app.calendarChanged()
                app.back()
                tell(o)
            } catch { app.show(error.text.isEmpty ? "Löschen ging nicht" : error.text) }
        }
    }

    private func deleteSeries(_ chosen: [CalendarEvent]) {
        let key = d.id != 0 ? d.id : d.seriesId
        Task {
            do {
                let o = try await AppCore.run { try $0.deleteSeriesDays(eventId: key, picked: chosen) }
                app.calendarChanged()
                app.back()
                tell(o)
            } catch { app.show(error.text.isEmpty ? "Löschen ging nicht" : error.text) }
        }
    }
}

/// „Welche Tage löschen?“: alle Tage der Serie zum Antippen (Kai, 11.12.2026).
private struct DeleteDaysSheet: View {
    let title: String
    let days: [CalendarEvent]
    @Binding var picked: Set<String>
    let delete: ([CalendarEvent]) -> Void
    let cancel: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        let all = picked.count == days.count
        let n = picked.count
        VStack(alignment: .leading, spacing: 0) {
            T("Welche Tage löschen?", size: 19, weight: .semibold).padding(.top, 22)
            T("„\(title)“ steht an mehreren Tagen. Tippe an, was ausfällt.", size: 14, color: p.text2).padding(.top, 6)
            Button(all ? "Keine auswählen" : "Alle auswählen") {
                picked = all ? [] : Set(days.map { "\($0.id)-\($0.start)" })
            }
            .font(Fonts.ui(13.5, .semibold)).foregroundColor(p.link).padding(.vertical, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                        let key = "\(day.id)-\(day.start)"
                        let on = picked.contains(key)
                        Button {
                            if on { picked.remove(key) } else { picked.insert(key) }
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(on ? p.danger : Color.clear)
                                    Circle().stroke(on ? p.danger : p.text3, lineWidth: 1.5)
                                    if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white) }
                                }
                                .frame(width: 20, height: 20)
                                T(day.whenLabel, size: 14.5, color: on ? p.text : p.text2)
                                Spacer()
                            }
                            .padding(.vertical, 10)
                        }
                    }
                }
            }
            HStack {
                Button("Abbrechen", action: cancel).font(Fonts.ui(15)).foregroundColor(p.text)
                Spacer()
                Button(n == 0 ? "Löschen" : (all ? "Alle löschen" : (n == 1 ? "1 Tag löschen" : "\(n) Tage löschen"))) {
                    delete(days.filter { picked.contains("\($0.id)-\($0.start)") })
                }
                .font(Fonts.ui(15, .semibold)).foregroundColor(n > 0 ? p.danger : p.text3)
                .disabled(n == 0)
            }
            .padding(.vertical, 16)
        }
        .padding(.horizontal, 22)
        .background(p.card.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

extension View {
    /// TextEditor ohne grauen Systemhintergrund (ab iOS 16).
    @ViewBuilder
    func scrollContentBackgroundHidden() -> some View {
        if #available(iOS 16.0, *) { self.scrollContentBackground(.hidden) } else { self }
    }
}
