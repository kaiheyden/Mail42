import AppKit
import SwiftUI

/// Der Kalender wie unter Windows: links der Monat mit sechs Wochen, rechts „Als Nächstes“ und die Liste der Kalender.
/// Ein Klick auf einen Tag legt einen Termin an, ein Klick auf einen Termin öffnet ihn.
/// Was wo steht, rechnet der Kern aus; hier wird nur gezeichnet.
struct CalendarView: View {
    @EnvironmentObject var app: AppModel
    @State private var month: CalendarMonth?
    @State private var agenda: [AgendaDay] = []
    @State private var calendars: [CalendarInfo] = []
    /// 0/0 = der heutige Monat.
    @State private var target = (year: Int32(0), month: UInt32(0))
    @State private var version = 0
    /// Ansicht: month, week oder day. Wird gemerkt.
    @State private var mode = AppCore.engine.uiState(key: "calendar_mode")
    /// Anfang der gezeigten Woche oder des Tages, 0 = heute.
    @State private var weekStart: Int64 = 0
    @State private var week: CalendarWeek?
    /// Nur für Testbilder: Suchwort, das beim Öffnen schon im Feld steht.
    static var testQuery = ""
    @State private var query = CalendarView.testQuery
    @State private var hits: [CalendarEvent] = []
    @State private var searchRound = 0

    private var monthMode: Bool { mode != "week" && mode != "day" }

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 4) {
                Text((monthMode ? month?.title : week?.title) ?? " ").font(Fonts.ui(22, .semibold)).foregroundColor(p.textPrimary)
                    .lineLimit(1)
                    .frame(minWidth: 210, alignment: .leading)
                RoundIcon(icon: "chevron.left", tip: monthMode ? "Vorheriger Monat" : mode == "day" ? "Vorheriger Tag" : "Vorherige Woche", palette: p) {
                    if monthMode {
                        if let m = month { go(m.prevYear, m.prevMonth) }
                    } else if let w = week { weekStart = w.prevStart }
                }
                RoundIcon(icon: "chevron.right", tip: monthMode ? "Nächster Monat" : mode == "day" ? "Nächster Tag" : "Nächste Woche", palette: p) {
                    if monthMode {
                        if let m = month { go(m.nextYear, m.nextMonth) }
                    } else if let w = week { weekStart = w.nextStart }
                }
                Button { go(0, 0); weekStart = 0 } label: {
                    Text("Heute").font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Capsule().fill(p.list))
                        .overlay(Capsule().stroke(p.separator))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
                Spacer()
                // Tag, Woche, Monat: das Gewählte ist zart hinterlegt.
                HStack(spacing: 2) {
                    modeButton("Tag", "day", p)
                    modeButton("Woche", "week", p)
                    modeButton("Monat", "month", p)
                }
                .padding(.trailing, 10)
                PillButton(icon: "plus", label: "Neuer Termin", strong: true, palette: p) {
                    Task { await app.editEvent(0) }
                }
            }
            HStack(alignment: .top, spacing: 20) {
                if monthMode {
                    monthGrid(p)
                } else if let week {
                    WeekView(week: week, palette: p) { start in
                        weekStart = start
                        setMode("day")
                    }
                } else {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                side(p).frame(width: 300)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.list)
        .onAppear { if !query.isEmpty { search(query) } }
        .task(id: "\(target.year)-\(target.month)-\(app.calendarVersion)-\(version)-\(mode)-\(weekStart)") { await load() }
    }

    private func modeButton(_ title: String, _ key: String, _ p: Palette) -> some View {
        let on = key == "month" ? monthMode : mode == key
        return Button { setMode(key) } label: {
            Text(title).font(Fonts.ui(13, on ? .semibold : .regular))
                .foregroundColor(on ? p.textPrimary : p.textSecondary)
                .padding(.horizontal, 12).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? p.surface : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func setMode(_ key: String) {
        mode = key
        Task { await AppCore.quiet("Kalenderansicht merken") { try $0.setUiState(key: "calendar_mode", value: key) } }
    }

    private func go(_ year: Int32, _ month: UInt32) {
        target = (year, month)
    }

    private func load() async {
        let (year, m) = target
        let start = weekStart
        let span: UInt32? = mode == "day" ? 1 : mode == "week" ? 7 : nil
        do {
            let (data, days, list, grid) = try await AppCore.run { e in
                (year == 0 ? try e.calendarToday() : try e.calendarMonth(year: year, month: m),
                 try e.calendarAgenda(days: 30),
                 try e.calendars(),
                 try span.map { try e.calendarWeek(start: start, days: $0) })
            }
            if Task.isCancelled { return }
            week = grid
            month = data
            agenda = days
            calendars = list
        } catch {
            Log.write("Kalender: \(error.text)")
            app.showMessage("Der Kalender ließ sich nicht laden: \(error.text)")
        }
    }

    // ---------- Monat ----------

    private func monthGrid(_ p: Palette) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array((month?.weekdays ?? []).prefix(7).enumerated()), id: \.offset) { i, name in
                    Text(name).font(Fonts.ui(12, .semibold)).foregroundColor(i >= 5 ? p.textTertiary : p.textSecondary)
                        .padding(.leading, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 34)
            GeometryReader { geo in
                // So viele Termine, wie in ein Kästchen passen; der Rest steht als „+2 weitere“ darunter.
                let chips = min(5, max(1, Int((geo.size.height / 6 - 52) / 23)))
                let days = Array((month?.days ?? []).prefix(42))
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { col in
                                let i = row * 7 + col
                                if i < days.count {
                                    DayCell(day: days[i], chips: chips, palette: p)
                                } else {
                                    Color.clear
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(p.list)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.separator))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // ---------- Rechts: Als Nächstes und Kalender ----------

    private func side(_ p: Palette) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(p.textSecondary)
                    TextField("Termine suchen", text: $query)
                        .textFieldStyle(.plain).font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                        .onExitCommand { query = "" }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundColor(p.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Suche leeren")
                    }
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.list))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.separator))
                .onChange(of: query) { search($0) }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    // Solange gesucht wird, stehen die Treffer anstelle von „Als Nächstes“.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hits.isEmpty ? "Keine Treffer" : hits.count == 1 ? "1 Treffer" : "\(hits.count) Treffer")
                            .font(Fonts.ui(15, .semibold)).foregroundColor(p.textPrimary).padding(.bottom, 4)
                        let now = Int64(Date().timeIntervalSince1970)
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, ev in
                            AgendaRow(event: ev, palette: p, detail: Self.hitDetail(ev)) { Task { await app.openEvent(ev) } }
                                .opacity(ev.end < now ? 0.6 : 1)
                        }
                    }
                } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Als Nächstes").font(Fonts.ui(15, .semibold)).foregroundColor(p.textPrimary).padding(.bottom, 4)
                    if agenda.isEmpty {
                        Text("In den nächsten 30 Tagen steht nichts an.").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(agendaRows().enumerated()), id: \.offset) { _, item in
                        switch item {
                        case let .day(title):
                            Text(title.uppercased()).font(Fonts.ui(11, .semibold)).tracking(0.5)
                                .foregroundColor(title == "Heute" ? p.accent : p.textTertiary)
                                .padding(.top, 10).padding(.bottom, 2)
                        case let .event(ev):
                            AgendaRow(event: ev, palette: p) { Task { await app.openEvent(ev) } }
                        }
                    }
                }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kalender").font(Fonts.ui(15, .semibold)).foregroundColor(p.textPrimary).padding(.bottom, 6)
                    ForEach(calendars, id: \.id) { calendar in
                        CalendarToggleRow(calendar: calendar, palette: p) { toggle(calendar) }
                    }
                    LinkButton(title: "Server verbinden …", palette: p) { app.sheet = .servers }
                        .help("Kalender von einem Server einbinden und abgleichen")
                        .padding(.top, 8).padding(.leading, -6)
                }
            }
            .padding(EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        .frame(maxHeight: .infinity)
    }

    /// Zeile unter dem Titel eines Treffers: wann, wie oft, wo.
    private static func hitDetail(_ ev: CalendarEvent) -> String {
        [ev.whenLabel, ev.repeatLabel, ev.location].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func search(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespaces)
        searchRound += 1
        let round = searchRound
        guard !q.isEmpty else { hits = []; return }
        Task {
            let found = (try? await AppCore.run { try $0.searchEvents(query: q, limit: 40) }) ?? []
            if round == searchRound { hits = found }
        }
    }

    private enum AgendaItem {
        case day(String)
        case event(CalendarEvent)
    }

    /// Höchstens zwölf Termine, mit Tagesüberschriften.
    private func agendaRows() -> [AgendaItem] {
        var items: [AgendaItem] = []
        var count = 0
        for day in agenda {
            if count >= 12 { break }
            items.append(.day(day.title))
            for ev in day.events {
                items.append(.event(ev))
                count += 1
            }
        }
        return items
    }

    private func toggle(_ calendar: CalendarInfo) {
        let id = calendar.id, visible = calendar.visible
        Task {
            do {
                try await AppCore.run { try $0.setCalendarVisible(calendarId: id, visible: !visible) }
                version += 1
            } catch {
                Log.write("Kalender ein-/ausblenden: \(error.text)")
            }
        }
    }
}

/// Ein Tag im Monat: Zahl oben links (heute im farbigen Kreis), darunter die Termine.
private struct DayCell: View {
    let day: CalendarDay
    let chips: Int
    let palette: Palette
    @State private var hover = false

    var body: some View {
        let p = palette
        let shown = day.events.count > chips ? chips - 1 : day.events.count
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(hover ? p.surfaceHover.opacity(0.6) : (day.weekend && day.inMonth ? p.surface.opacity(0.43) : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture { Task { await AppModel.shared.editEvent(0, start: day.start) } }
                .onHover { hover = $0 }
            Text("\(day.day)")
                .font(Fonts.ui(12.5, day.today ? .semibold : .regular))
                .foregroundColor(day.today ? p.list : day.inMonth ? p.textPrimary : p.textTertiary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(day.today ? p.accent : Color.clear))
                .padding(EdgeInsets(top: 5, leading: 6, bottom: 0, trailing: 0))
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(day.events.prefix(shown).enumerated()), id: \.offset) { _, ev in
                    EventChip(event: ev, palette: p)
                }
                if day.events.count > shown {
                    Text("+\(day.events.count - shown) weitere").font(Fonts.ui(11)).foregroundColor(p.textSecondary)
                        .padding(.leading, 6).padding(.top, 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(EdgeInsets(top: 32, leading: 5, bottom: 0, trailing: 6))
            .opacity(day.inMonth ? 1 : 0.55)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(p.separator).frame(height: 1) }
        .overlay(alignment: .trailing) { Rectangle().fill(p.separator).frame(width: 1) }
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day.events.isEmpty ? day.label : "\(day.label), \(day.events.count) \(day.events.count == 1 ? "Termin" : "Termine")")
    }
}

/// Ein Termin im Kästchen: ganztägig als volle Fläche, sonst mit Farbstrich und Uhrzeit.
struct EventChip: View {
    let event: CalendarEvent
    let palette: Palette
    @State private var hover = false

    var body: some View {
        let p = palette
        let solid = event.allDay
        Button { Task { await AppModel.shared.openEvent(event) } } label: {
            HStack(spacing: 5) {
                if !solid {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: event.color)).frame(width: 3).padding(.vertical, 2)
                }
                (solid ? Text("") : Text(event.startLabel + "  ").foregroundColor(p.textSecondary))
                    + Text(event.title).fontWeight(.semibold).foregroundColor(solid ? .white : p.textPrimary)
            }
            .font(Fonts.ui(11.5))
            .lineLimit(1)
            .padding(.leading, solid ? 6 : 4).padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 21, maxHeight: 21, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(solid ? Color(hex: event.color) : Color(hex: event.color, alpha: hover ? 0.24 : 0.13)))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .opacity(event.myStatus == "tentative" ? 0.65 : 1)
        .onHover { hover = $0 }
        .help(event.location.isEmpty ? "\(event.title)\n\(event.timeLabel)" : "\(event.title)\n\(event.timeLabel) · \(event.location)")
        .accessibilityLabel("\(event.title), \(event.timeLabel)")
    }
}

private struct AgendaRow: View {
    let event: CalendarEvent
    let palette: Palette
    /// Eigene zweite Zeile (für Suchtreffer), sonst Uhrzeit und Ort.
    var detail: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let p = palette
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: event.color)).frame(width: 4).padding(.vertical, 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                    Text(detail ?? (event.location.isEmpty ? event.timeLabel : "\(event.timeLabel) · \(event.location)"))
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(detail == nil ? 1 : 2)
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 6, leading: 6, bottom: 7, trailing: 6))
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? p.surfaceHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -6)
        .onHover { hover = $0 }
    }
}

private struct CalendarToggleRow: View {
    let calendar: CalendarInfo
    let palette: Palette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let p = palette
        let color = Color(hex: calendar.color)
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(calendar.visible ? color : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(color, lineWidth: 1.5))
                    .frame(width: 14, height: 14)
                Text(calendar.name).font(Fonts.ui(13)).foregroundColor(calendar.visible ? p.textPrimary : p.textSecondary)
                if calendar.remote {
                    Text(calendar.source).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 5, leading: 6, bottom: 6, trailing: 6))
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? p.surfaceHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -6)
        .onHover { hover = $0 }
        .help(calendar.visible ? "Ausblenden" : "Einblenden")
        .accessibilityLabel(calendar.visible ? "\(calendar.name), eingeblendet" : "\(calendar.name), ausgeblendet")
    }
}

/// Runder Knopf nur mit Symbol (Monat vor und zurück).
struct RoundIcon: View {
    let icon: String
    let tip: String
    let palette: Palette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundColor(palette.textSecondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(hover ? palette.surfaceHover : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(tip)
    }
}

/// Runder Knopf mit Symbol und Text, gefüllt („Neuer Termin“) oder mit Rand („Bearbeiten“).
struct PillButton: View {
    let icon: String
    let label: String
    let strong: Bool
    let palette: Palette
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let p = palette
        let front = strong ? p.list : p.textPrimary
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(label).font(Fonts.ui(13, strong ? .semibold : .regular))
            }
            .foregroundColor(front)
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 16))
            .frame(height: 32)
            .background(Capsule().fill(strong ? (hover ? p.textSecondary : p.textPrimary) : (hover ? p.surfaceHover : p.list)))
            .overlay(Capsule().stroke(strong ? Color.clear : p.separator))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
    }
}

// ---------- Termin anlegen oder bearbeiten ----------

/// Titel, Zeit, Ort, Wiederholung, Kalender, Notizen. Speichern und Löschen gehen direkt in den Kern.
struct EventSheet: View {
    let draft: EventDraft
    @EnvironmentObject var app: AppModel
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var allDay = false
    @State private var location = ""
    @State private var notes = ""
    @State private var rule: RepeatRule = .none
    @State private var calendarId: Int64 = 0
    @State private var calendars: [CalendarInfo] = []
    @State private var length: TimeInterval = 3600
    @State private var moving = false
    @State private var error: String?
    @State private var ready = false
    @State private var reminder: Int32 = -1
    @State private var reminderChoices: [ReminderChoice] = []
    @State private var attendees: [Attendee] = []
    @State private var newAttendee = ""
    @State private var suggestions: [String] = []
    @State private var suggestRound = 0
    @FocusState private var titleFocused: Bool

    private static let repeats: [(RepeatRule, String)] = [
        (.none, "Einmalig"), (.daily, "Jeden Tag"), (.weekly, "Jede Woche"),
        (.everyTwoWeeks, "Alle zwei Wochen"), (.monthly, "Jeden Monat"), (.yearly, "Jedes Jahr"),
    ]

    private var existing: Bool { draft.id != 0 || single }
    /// Ein einzelner Termin aus einer Serie: ohne Wiederholung und Kalenderwahl, Teilnehmer nur zum Lesen.
    private var single: Bool { draft.seriesId != 0 }
    private static let german = Locale(identifier: "de_DE")

    var body: some View {
        let p = app.modePalette
        // Mit Teilnehmern geht beim Speichern die Einladung (oder die Änderung) per Mail hinaus.
        let invites = draft.canInvite && !attendees.isEmpty && !single
        DialogFrame(title: single ? "Einzelner Termin einer Serie" : existing ? "Termin" : "Neuer Termin", width: 560, primary: invites ? "Speichern und senden" : "Speichern",
                    extra: existing ? (single || draft.repeat == .none ? "Löschen" : "Serie löschen") : nil,
                    onExtra: { Task { await delete() } },
                    onPrimary: { Task { await save() } }, onCancel: { app.onEventSaved = nil; app.sheet = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Titel", text: $title)
                    .textFieldStyle(.plain).font(Fonts.ui(18))
                    .padding(.horizontal, 10).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.separator))
                    .focused($titleFocused)
                timeRow("Beginn", $start, p)
                timeRow("Ende", $end, p)
                HStack(spacing: 18) {
                    Toggle("Ganztägig", isOn: $allDay).toggleStyle(SlimSwitchStyle()).controlSize(.small)
                    Spacer(minLength: 0)
                    Text("Erinnerung").foregroundColor(p.textSecondary)
                    Picker("", selection: $reminder) {
                        ForEach(reminderChoices, id: \.minutes) { c in Text(c.label).tag(c.minutes) }
                    }
                    .labelsHidden().frame(width: 190)
                }
                labeled("Ort") { TextField("Wo findet es statt?", text: $location).textFieldStyle(.roundedBorder) }
                if !single {
                HStack(alignment: .top, spacing: 16) {
                    labeled("Wiederholung") {
                        Picker("", selection: $rule) {
                            ForEach(Self.repeats, id: \.1) { item in Text(item.1).tag(item.0) }
                            if draft.repeat == .custom { Text("Eigene Regel (bleibt erhalten)").tag(RepeatRule.custom) }
                        }
                        .labelsHidden().frame(width: 230)
                    }
                    labeled("Kalender") {
                        Picker("", selection: $calendarId) {
                            ForEach(calendars, id: \.id) { k in
                                Text(k.remote ? "\(k.name) (\(k.source))" : k.name).tag(k.id)
                            }
                        }
                        .labelsHidden().frame(width: 230)
                    }
                }
                }
                attendeeSection(p)
                labeled("Notizen") {
                    TextEditor(text: $notes)
                        .font(Fonts.ui(13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 90)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.background))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
                }
                if let error {
                    Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundColor(p.textPrimary)
        }
        .environment(\.locale, Self.german)
        .onAppear(perform: fill)
        // Wer den Beginn verschiebt, verschiebt das Ende mit: Die Dauer bleibt.
        .onChange(of: start) { value in
            guard ready, !moving else { return }
            moving = true
            end = value.addingTimeInterval(length)
            DispatchQueue.main.async { moving = false }
        }
        .onChange(of: end) { value in
            guard ready, !moving else { return }
            length = max(0, value.timeIntervalSince(start))
        }
    }

    // ---------- Teilnehmer ----------

    @ViewBuilder
    private func attendeeSection(_ p: Palette) -> some View {
        let canInvite = draft.canInvite && !single
        if canInvite || !attendees.isEmpty {
            labeled("Teilnehmer") {
                VStack(alignment: .leading, spacing: 4) {
                    if !draft.organizer.isEmpty {
                        Text("Eingeladen von \(draft.organizer)").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                    ForEach(attendees, id: \.email) { person in
                        HStack(spacing: 8) {
                            (Text(person.name.isEmpty ? person.email : person.name).foregroundColor(p.textPrimary)
                             + Text(person.name.isEmpty ? "" : "  \(person.email)").foregroundColor(p.textSecondary))
                                .font(Fonts.ui(13)).lineLimit(1)
                            Spacer(minLength: 0)
                            if !person.statusLabel.isEmpty {
                                Text(person.statusLabel).font(Fonts.ui(11.5))
                                    .foregroundColor(person.status == "accepted" ? Color(hex: "#22A06B") : person.status == "declined" ? p.danger : p.textSecondary)
                            }
                            if canInvite {
                                Button { attendees.removeAll { $0.email == person.email } } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundColor(p.textSecondary)
                                        .frame(width: 20, height: 20).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Entfernen")
                                .accessibilityLabel("\(person.email) entfernen")
                            }
                        }
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                    }
                    if canInvite {
                        TextField("Name oder Mailadresse, dann Eingabetaste", text: $newAttendee)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: newAttendee) { suggest($0) }
                            .onSubmit { addAttendee(suggestions.first ?? newAttendee) }
                        if !suggestions.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(suggestions.prefix(5), id: \.self) { entry in
                                    Button { addAttendee(entry) } label: {
                                        Text(entry).font(Fonts.ui(12.5)).foregroundColor(p.textPrimary).lineLimit(1)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                        }
                    }
                }
            }
        }
    }

    private func suggest(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespaces)
        suggestRound += 1
        let round = suggestRound
        guard !query.isEmpty else { suggestions = []; return }
        Task {
            let found = (try? await AppCore.run { $0.suggestContacts(query: query) }) ?? []
            if round == suggestRound { suggestions = found }
        }
    }

    /// Nimmt „Name <adresse>“ oder nur eine Adresse an.
    private func addAttendee(_ entry: String) {
        var name = ""
        var email = entry.trimmingCharacters(in: .whitespaces)
        if let open = email.lastIndex(of: "<"), email.hasSuffix(">") {
            name = String(email[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            email = String(email[email.index(after: open)..<email.index(before: email.endIndex)])
        }
        guard email.contains("@"), !email.contains(" ") else {
            error = "Bitte eine Mailadresse eingeben."
            return
        }
        error = nil
        if !attendees.contains(where: { $0.email.lowercased() == email.lowercased() }) {
            attendees.append(Attendee(name: name, email: email, status: "", statusLabel: ""))
        }
        newAttendee = ""
        suggestions = []
    }

    private func timeRow(_ label: String, _ date: Binding<Date>, _ p: Palette) -> some View {
        HStack(spacing: 10) {
            Text(label).foregroundColor(p.textSecondary).frame(width: 56, alignment: .leading)
            DatePicker("", selection: date, displayedComponents: .date)
                .labelsHidden().datePickerStyle(.field)
            if !allDay {
                DatePicker("", selection: date, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field)
            }
            Spacer(minLength: 0)
        }
    }

    private func fill() {
        title = draft.title
        start = Date(timeIntervalSince1970: TimeInterval(draft.start))
        end = Date(timeIntervalSince1970: TimeInterval(draft.end))
        length = max(0, end.timeIntervalSince(start))
        allDay = draft.allDay
        location = draft.location
        notes = draft.notes
        rule = draft.repeat
        calendarId = draft.calendarId
        reminder = draft.reminderMinutes
        reminderChoices = AppCore.engine.reminderChoices(current: draft.reminderMinutes)
        attendees = draft.attendees
        calendars = (try? AppCore.engine.calendars()) ?? []
        if !calendars.contains(where: { $0.id == calendarId }), let first = calendars.first { calendarId = first.id }
        if !existing { titleFocused = true }
        DispatchQueue.main.async { ready = true }
    }

    /// Ganztägig zählt nur der Tag: Mitternacht in der eigenen Zeitzone.
    private func unix(_ date: Date) -> Int64 {
        let d = allDay ? Calendar.current.startOfDay(for: date) : date
        return Int64(d.timeIntervalSince1970.rounded())
    }

    private func save() async {
        var filled = draft
        filled.title = title
        filled.allDay = allDay
        filled.start = unix(start)
        filled.end = unix(end)
        filled.location = location
        filled.notes = notes
        filled.repeat = rule
        filled.calendarId = calendarId
        filled.reminderMinutes = reminder
        // Wer eine Adresse getippt, aber nicht bestätigt hat, meint sie trotzdem.
        if draft.canInvite && newAttendee.contains("@") { addAttendee(newAttendee) }
        filled.attendees = attendees
        let toSave = filled
        do {
            let outcome = try await AppCore.run { try $0.saveEventAndInvite(draft: toSave) }
            app.sheet = nil
            app.calendarVersion += 1
            app.showOutcome(outcome)
            if let after = app.onEventSaved {
                app.onEventSaved = nil
                await after()
            }
        } catch {
            self.error = error.text
        }
    }

    private func delete() async {
        let id = draft.id, series = draft.seriesId, original = draft.start
        // Serie oder mehrere Tage: erst fragen, welche Tage wegfallen, nicht einfach alle (Kai, 11.12.2026).
        let key = id != 0 ? id : series
        if key > 0, let days = try? await AppCore.run({ try $0.seriesDays(eventId: key) }), days.count > 1 {
            guard let chosen = Self.pickDays(days, preselect: original, title: draft.title) else { return }
            do {
                let outcome = try await AppCore.run { try $0.deleteSeriesDays(eventId: key, picked: chosen) }
                app.sheet = nil
                app.calendarVersion += 1
                app.showOutcome(outcome)
                if let after = app.onEventSaved {
                    app.onEventSaved = nil
                    await after()
                }
            } catch {
                self.error = error.text
            }
            return
        }
        do {
            // Ein noch nie geänderter Einzeltermin hat keine eigene Nummer: Er wird aus der Serie gestrichen.
            let outcome: SendOutcome = try await AppCore.run { e in
                if id == 0 && series != 0 {
                    // Wer selbst eingeladen hat, sagt damit nur diesen einen Termin ab.
                    return try e.deleteOccurrenceAndCancel(eventId: series, start: original)
                }
                return try e.deleteEventAndCancel(eventId: id)
            }
            app.sheet = nil
            app.calendarVersion += 1
            app.showOutcome(outcome)
            if let after = app.onEventSaved {
                app.onEventSaved = nil
                await after()
            }
        } catch {
            self.error = error.text
        }
    }
}


extension EventSheet {
    /// Fragt mit Häkchen je Tag, welche Tage gelöscht werden. Der gerade offene Tag ist vorausgewählt.
    /// nil = abgebrochen.
    @MainActor
    static func pickDays(_ days: [CalendarEvent], preselect: Int64, title: String) -> [CalendarEvent]? {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "de_DE")
        fmt.dateFormat = "EEEE, d. MMMM yyyy"
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        var boxes: [NSButton] = []
        let all = NSButton(checkboxWithTitle: "Alle auswählen", target: nil, action: nil)
        all.font = .boldSystemFont(ofSize: 12)
        stack.addArrangedSubview(all)
        for d in days {
            let day = fmt.string(from: Date(timeIntervalSince1970: TimeInterval(d.start)))
            let label = d.allDay ? day : "\(day) · \(d.timeLabel)"
            let b = NSButton(checkboxWithTitle: label, target: nil, action: nil)
            b.state = d.start == preselect ? .on : .off
            boxes.append(b)
            stack.addArrangedSubview(b)
        }
        let toggler = DayToggler(boxes)
        all.target = toggler
        all.action = #selector(DayToggler.flip(_:))
        stack.layoutSubtreeIfNeeded()
        let height = min(320, stack.fittingSize.height)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: height))
        scroll.hasVerticalScroller = stack.fittingSize.height > 320
        scroll.drawsBackground = false
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: stack.fittingSize.height)
        scroll.documentView = stack
        let alert = NSAlert()
        alert.messageText = "Welche Tage löschen?"
        alert.informativeText = "„\(title)“ gibt es an mehreren Tagen. Nur die angehakten Tage werden gelöscht."
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Löschen")
        alert.addButton(withTitle: "Abbrechen")
        let answer = withExtendedLifetime(toggler) { alert.runModal() }
        guard answer == .alertFirstButtonReturn else { return nil }
        let picked = zip(days, boxes).filter { $0.1.state == .on }.map { $0.0 }
        return picked.isEmpty ? nil : picked
    }
}

/// „Alle auswählen“ im Dialog „Welche Tage löschen?“.
final class DayToggler: NSObject {
    let boxes: [NSButton]
    init(_ b: [NSButton]) { boxes = b }
    @objc func flip(_ sender: NSButton) { for b in boxes { b.state = sender.state } }
}
