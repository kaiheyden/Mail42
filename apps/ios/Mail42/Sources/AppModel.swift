import SwiftUI
import UIKit
import Network

/// Die Ansichten der App. Es gibt nur ein Fenster; „Zurück“ geht eine Ansicht zurück (wie auf Android).
enum Screen: Equatable {
    case intro
    case welcome
    case home
    case mail
    case reader(Int64)
    case compose(DraftBox)
    case settings
    case addAccount
    case bigThought
    case calendar
    case event(EventBox)
    case outbox
    /// „Geplant“: Mails mit „Später senden“, eigener Bereich (Kai 30.12.2026).
    case planned
    case attachments
    case cleanup(Int64, Int64)
    case game(GameModel)
    /// Regeln für neue Mails; ≠ 0 öffnet gleich eine neue Regel mit dem Absender dieser Mail.
    case rules(Int64)
    case contacts
    /// Anhänge automatisch ablegen (Drive, Ordner, Nextcloud · HiDrive).
    case filing

    static func == (a: Screen, b: Screen) -> Bool {
        switch (a, b) {
        case (.intro, .intro), (.welcome, .welcome), (.home, .home), (.mail, .mail), (.settings, .settings),
             (.addAccount, .addAccount), (.bigThought, .bigThought), (.calendar, .calendar), (.outbox, .outbox), (.planned, .planned),
             (.attachments, .attachments), (.contacts, .contacts), (.filing, .filing):
            return true
        case let (.reader(x), .reader(y)): return x == y
        case let (.compose(x), .compose(y)): return x === y
        case let (.event(x), .event(y)): return x === y
        case let (.cleanup(a, b), .cleanup(c, d)): return a == c && b == d
        case let (.game(x), .game(y)): return x === y
        case let (.rules(x), .rules(y)): return x == y
        default: return false
        }
    }

    /// Schlüssel für Übergänge: jede Ansicht bekommt ihren eigenen.
    var key: String {
        switch self {
        case .intro: return "intro"
        case .welcome: return "welcome"
        case .home: return "home"
        case .mail: return "mail"
        case let .reader(id): return "reader-\(id)"
        case let .compose(box): return "compose-\(ObjectIdentifier(box).hashValue)"
        case .settings: return "settings"
        case .addAccount: return "account"
        case .bigThought: return "bigthought"
        case .calendar: return "calendar"
        case let .event(box): return "event-\(ObjectIdentifier(box).hashValue)"
        case .outbox: return "outbox"
        case .planned: return "planned"
        case .attachments: return "attachments"
        case .cleanup: return "cleanup"
        case .game: return "game"
        case let .rules(id): return "rules-\(id)"
        case .contacts: return "contacts"
        case .filing: return "filing"
        }
    }
}

/// Ein Entwurf, der beim Schreiben verändert wird (als Klasse, damit die Ansicht ihn behält).
final class DraftBox {
    var draft: Draft
    init(_ d: Draft) { draft = d }
}

/// Kurze Meldung unten am Rand, wahlweise mit „Rückgängig“.
struct Toast: Identifiable {
    let id = UUID()
    let text: String
    var action: String?
    var onAction: (@MainActor () -> Void)?
}

/// Filter über der Liste (wie Android): „Alle“ zeigt wirklich alles, „Fokus“ ohne Newsletter, „Sonstige“ nur diese.
enum ListFilter {
    case everything, focus, other, toMe, unread, flagged, attachments, pinned
    /// Filter aus dem Sortierknopf (Kai 12.12.2026): erscheinen als eigener Reiter mit ×.
    var extra: Bool { [.toMe, .unread, .flagged, .attachments, .pinned].contains(self) }
    /// Name in UiState „tab_pins“ (wie Android: f:UNREAD, f:FLAGGED, …).
    var pinKey: String {
        switch self {
        case .unread: return "f:UNREAD"
        case .flagged: return "f:FLAGGED"
        case .attachments: return "f:ATTACHMENTS"
        case .toMe: return "f:TO_ME"
        case .pinned: return "f:PINNED"
        default: return ""
        }
    }
    static let pinnable: [ListFilter] = [.unread, .flagged, .attachments, .toMe, .pinned]
    var title: String {
        switch self {
        case .unread: return "Ungelesen"
        case .flagged: return "Markiert"
        case .attachments: return "Mit Anhang"
        case .toMe: return "An mich"
        case .pinned: return "Angeheftet"
        default: return "Fokus"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // ---------------------------------------------------------------- Zustand

    @Published var stack: [Screen] = []
    var screen: Screen? { stack.last }

    @Published private(set) var ready = false
    @Published private(set) var startError = ""
    @Published private(set) var settings: AppSettings?
    @Published private(set) var accounts: [Account] = []
    /// Kai 12.12.2026: ein Konto hat eigene Adressen gewählt (Familienpostfach), dann gibt es den Reiter „An mich“.
    @Published var hasMine = false
    @Published private(set) var home: HomeScreen?
    @Published private(set) var sidebar: [SidebarSection] = []
    /// Favoriten-Ordner der Seitenleiste (Kai 07.12.2026, wie Android/Mac): unter „Alle Eingänge“, per Stern gesetzt.
    @Published private(set) var favorites: [SidebarItem] = []
    @Published private(set) var favoriteKeys: [String] = []
    /// Orte über alle Konten (Gesendet, Entwürfe, Markiert, Wartet), die sich als Favorit holen lassen.
    @Published private(set) var places: [SidebarItem] = []
    @Published private(set) var palette = Palette.fallback
    @Published private(set) var paletteDark = Palette.fallback
    /// Anbieterzeichen je Konto ("google", "microsoft", "strato", "klug" oder leer), aus dem Kern.
    @Published private(set) var brands: [Int64: String] = [:]

    @Published private(set) var mailboxKey = "all-inboxes" { didSet { rowsCache = nil } }
    @Published private(set) var mailboxTitle = "Eingang"
    @Published private(set) var allRows: [MessageRow] = [] {
        didSet {
            rowsCache = nil
            // Nachladen beim Scrollen hängt nur hinten an: dann die Liste nicht als Ganzes animieren.
            let appended = !oldValue.isEmpty && allRows.count > oldValue.count
                && allRows[0].id == oldValue[0].id && allRows[oldValue.count - 1].id == oldValue[oldValue.count - 1].id
            if !appended { listStamp &+= 1 }
        }
    }
    /// Zählt hoch, wenn sich die Liste wirklich ändert (nicht beim Anhängen); steuert die Listen-Animation.
    private(set) var listStamp = 0
    /// Wie Outlook (Kai 06.12.2026): zwei Reiter Fokus und Sonstige, man landet immer auf Fokus.
    @Published var filter: ListFilter = .focus { didSet { rowsCache = nil } }
    @Published var chip: String? { didSet { rowsCache = nil } }
    /// Reiter „Fokus“ und „Sonstige“ lassen sich ausblenden (Kai 13.12.2026: außer „Alle“ alles abwählbar).
    @Published private(set) var showFocusTab = true
    @Published private(set) var showOtherTab = true
    /// Wohin die Liste beim Öffnen springt: Fokus, oder „Alle“, wenn Fokus ausgeblendet ist.
    var defaultFilter: ListFilter { showFocusTab ? .focus : .everything }

    func setFocusTabs(focus: Bool, other: Bool) {
        showFocusTab = focus
        showOtherTab = other
        if (!focus && filter == .focus) || (!other && filter == .other) { filter = defaultFilter }
        Task {
            _ = await AppCore.quiet("Filter") { e in
                try e.setUiState(key: "tab_focus", value: focus ? "1" : "0")
                try e.setUiState(key: "tab_other", value: other ? "1" : "0")
            }
        }
    }
    /// Kai 14.12.2026: Filter aus „Zeigen“ lassen sich als Reiter anheften (UiState „tab_pins“, wie Android).
    @Published private(set) var filterPins: [ListFilter] = [] { didSet { rowsCache = nil } }
    private var otherPins: [String] = []

    func setFilterPinned(_ f: ListFilter, _ on: Bool) {
        if on { if !filterPins.contains(f) { filterPins.append(f) } } else { filterPins.removeAll { $0 == f } }
        let value = (otherPins + filterPins.map(\.pinKey)).joined(separator: ",")
        Task { _ = await AppCore.quiet("Reiter") { try $0.setUiState(key: "tab_pins", value: value) } }
    }

    private func loadPins(_ raw: String) {
        let parts = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        filterPins = parts.compactMap { k in ListFilter.pinnable.first { $0.pinKey == k } }
        otherPins = parts.filter { k in !ListFilter.pinnable.contains { $0.pinKey == k } }
    }
    @Published private(set) var chips: [ListChip] = []
    @Published private(set) var search = ""
    @Published private(set) var loadingList = false
    /// Zeilen, die gerade gelöscht oder verschoben wurden und bis zur Bestätigung durch den Kern verschwinden.
    @Published private(set) var hidden: Set<Int64> = [] { didSet { rowsCache = nil } }
    @Published var selection: Set<Int64> = []
    @Published var marking = false
    var selecting: Bool { marking || !selection.isEmpty }
    /// Mails, die gerade zu Pixelstaub zerfallen.
    @Published private(set) var dusting: Set<Int64> = []

    @Published private(set) var syncing = false
    @Published var toast: Toast?

    @Published private(set) var playful = true
    @Published private(set) var showAddresses = false
    @Published private(set) var previewLines = 1
    @Published private(set) var swipeRight = "archive"
    @Published private(set) var swipeLeft = "delete"
    @Published private(set) var aiAuto = false

    @Published private(set) var suggestions: [BtSuggestion] = []
    @Published private(set) var suggestionsOn = true

    let options = LaunchOptions.current
    private var started = false
    private var loops: Task<Void, Never>?
    private var lastSync = Date.distantPast
    private var searchTask: Task<Void, Never>?
    private var pushTask: Task<Void, Never>?

    var accountsCount: Int { accounts.count }

    /// Fertig aufbereitete Mails (nach Id und hell/dunkel), damit sie sich ohne Warten öffnen.
    private var prepared: [String: MessageDetail] = [:]

    // ---------------------------------------------------------------- Ableitungen

    var otherCount: Int {
        if rowsCache == nil { otherCache = nil }
        if let o = otherCache { return o }
        // Kai 13.12.2026: angeheftete Mails stehen immer im Fokus und zählen nicht bei „Sonstige“.
        var o = allRows.filter { $0.bulk && !$0.pinned && !hidden.contains($0.id) }.count
        // Nur ein Teil geladen: die Zahl der ganzen Liste nehmen, abzüglich eben Weggeräumtem.
        if !listComplete, let c = listCounts {
            o = max(0, Int(c.bulk) - allRows.filter { $0.bulk && !$0.pinned && hidden.contains($0.id) }.count)
        }
        otherCache = o
        return o
    }

    /// „Animationen aus“ (Kai 13.12.2026): für ältere Geräte, alles sofort. Bei „Bewegung reduzieren“ von selbst.
    @Published private(set) var animationsOff = false { didSet { AnimationSwitch.off = animationsOff } }

    /// Trennstriche zwischen den Mails (Kai 16.12.2026): 0 fein, 1 mittel, 2 kräftig (UiState „row_lines“).
    @Published private(set) var rowLines = 0

    func changeRowLines(_ level: Int) {
        rowLines = level
        Task { _ = await AppCore.quiet("Trennstriche") { try $0.setUiState(key: "row_lines", value: String(level)) } }
    }

    func changeAnimationsOff(_ off: Bool) {
        animationsOff = off
        Task { _ = await AppCore.quiet("Animationen") { try $0.setUiState(key: "anim_off", value: off ? "1" : "0") } }
    }

    /// Termine von morgen (Kai 13.12.2026): beim Betreten der Mailbox pulsiert der Funke orange, daneben leise
    /// „Morgen N Termine“. Nach dem Ansehen verschwindet beides bis zum nächsten Tag (UiState „tomorrow_seen“).
    @Published private(set) var tomorrowEvents: [CalendarEvent] = []
    @Published var showTomorrow = false

    private static func dayKey(_ offset: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date())
    }

    func loadTomorrow() {
        let key = Self.dayKey(1)
        Task {
            let seen = (await AppCore.quiet("Morgen") { $0.uiState(key: "tomorrow_seen") }) ?? ""
            guard seen != key else { tomorrowEvents = []; return }
            let days = (await AppCore.quiet("Termine") { try $0.calendarAgenda(days: 2) }) ?? []
            let events = days.first { $0.dateKey == key }?.events ?? []
            withAnimation(Motion.spec) { tomorrowEvents = events }
        }
    }

    /// Angesehen: Text und Leuchten lösen sich auf.
    func tomorrowSeen() {
        let key = Self.dayKey(1)
        withAnimation(.easeOut(duration: animationsEnabled ? 0.9 : 0)) { tomorrowEvents = [] }
        Task { _ = await AppCore.quiet("Morgen") { try $0.setUiState(key: "tomorrow_seen", value: key) } }
    }

    /// Zahl im Reiter „Fokus (N)“.
    var focusCount: Int {
        let apart = pinnedApart
        guard !listComplete, let c = listCounts else {
            return allRows.filter { !($0.bulk && !$0.pinned) && !hidden.contains($0.id) && !(apart && $0.pinned) }.count
        }
        let gone = allRows.filter { hidden.contains($0.id) && !($0.bulk && !$0.pinned) && !(apart && $0.pinned) }.count
        return max(0, Int(c.total) - Int(c.bulk) - (apart ? Int(c.pinned) : 0) - gone)
    }

    // Tempo Runde 3 (Kai 17.12.2026, wie Android 867940a): lange Ordner kommen in Teilen. Erst die neuesten
    // 300 Mails, beim Scrollen ans Ende mehr (900, 2700, 5000). Auffrischen lädt nur, was schon geladen war.
    private static let firstPage = 300
    private static let maxList = 5000
    private var listLimit = AppModel.firstPage
    private var loadedLimit = AppModel.maxList
    /// Zahlen der ganzen Liste (für „Fokus (N)“ und „Sonstige (N)“), solange nur ein Teil geladen ist.
    private var listCounts: ListCounts?
    private var loadingMore = false
    /// Ob die ganze Liste geladen ist (dann zählt die App selbst).
    var listComplete: Bool { loadedLimit >= AppModel.maxList || allRows.count < loadedLimit }

    /// Die Liste ist ans Ende gescrollt (oder ein Filter zeigt fast nichts): den nächsten Teil laden.
    func loadMore() {
        if listComplete || loadingMore { return }
        loadingMore = true
        listLimit = min(loadedLimit * 3, AppModel.maxList)
        Task { await loadRows(); loadingMore = false }
    }
    /// Reiter „Angeheftet“ fest eingeblendet (Kai 14.12.2026): angeheftete Mails stehen dann nur dort.
    var pinnedApart: Bool { filterPins.contains(.pinned) }

    /// Die sichtbaren Zeilen (Filter, Chip, ausgeblendete, Angeheftete oben).
    /// Einmal berechnet und gemerkt, bis sich Ordner, Filter oder ausgeblendete Zeilen ändern. Vorher lief
    /// das Filtern und Sortieren von bis zu 5000 Mails bei jedem Zugriff, auch mitten im Scrollen (Ruckeln).
    private var rowsCache: [MessageRow]?
    private var otherCache: Int?

    var rows: [MessageRow] {
        if let c = rowsCache { return c }
        let r = computeRows()
        rowsCache = r
        return r
    }

    private func computeRows() -> [MessageRow] {
        Self.weekContext = Self.WeekContext()
        let other = otherCount
        let chosen = chip
        // Suche „Überall“ (Kai 13.12.2026): alle Treffer, Reiter gelten dann nicht.
        let everywhere = searchEverywhere && !search.trimmingCharacters(in: .whitespaces).isEmpty
        var f: ListFilter = (chosen != nil || everywhere) ? .everything : (other == 0 && filter == .other ? .focus : filter)
        if f == .toMe && !hasMine { f = .focus }
        let apart = pinnedApart && !everywhere
        let list = allRows.filter { r in
            if hidden.contains(r.id) { return false }
            if let chosen, !r.chips.contains(chosen) { return false }
            switch f {
            case .everything: return !(apart && r.pinned)
            case .focus: return (other == 0 || !r.bulk || r.pinned) && !(apart && r.pinned)
            case .pinned: return r.pinned
            case .other: return r.bulk && !r.pinned
            case .toMe: return r.toMe
            case .unread: return r.unread
            case .flagged: return r.flagged || r.pinned
            case .attachments: return r.hasAttachments
            }
        }
        let focusSections: Set<String> = ["Wichtig", "Newsletter und Werbung", "Braucht dich", "Alles andere"]
        var sorted = list
        if !(f == .focus || f == .other || !list.contains { focusSections.contains($0.section) }) {
            sorted = list.sorted { $0.timestamp > $1.timestamp }.map { r in
                var c = r
                if !r.pinned { c.section = Self.dateGroup(r.timestamp) }
                return c
            }
        }
        // Nach Wochen (Kai): leise Überschriften, ältere Wochen lassen sich einklappen.
        if weekGroups && f != .focus && f != .other && mailboxKey != "smart:snoozed" {
            sorted = sorted.sorted { $0.timestamp > $1.timestamp }.map { r in
                var c = r
                if !r.pinned { c.section = Self.weekSection(r.timestamp) }
                return c
            }
        }
        // Sortieren über den Knopf neben der Lupe (Kai 12.12.2026, wie Mac/Android, UiState „sort“).
        if sort != "newest" {
            let plain: (String) -> String = { $0.replacingOccurrences(of: "^((re|aw|wg|fw|fwd)\\s*:\\s*)+", with: "", options: [.regularExpression, .caseInsensitive]) }
            let de = Locale(identifier: "de_DE")
            func less(_ a: String, _ b: String) -> Bool? {
                let r = a.compare(b, options: [.caseInsensitive, .diacriticInsensitive], locale: de)
                return r == .orderedSame ? nil : r == .orderedAscending
            }
            switch sort {
            case "oldest":
                sorted = list.sorted { $0.timestamp < $1.timestamp }.map { r in
                    var c = r; if !r.pinned { c.section = Self.dateGroup(r.timestamp) }; return c
                }
            case "sender":
                sorted = list.sorted { less($0.sender, $1.sender) ?? ($0.timestamp > $1.timestamp) }.map { r in
                    var c = r; c.section = r.sender; return c
                }
            default:
                sorted = list.sorted { less(plain($0.subject), plain($1.subject)) ?? ($0.timestamp > $1.timestamp) }.map { r in
                    var c = r; c.section = ""; return c
                }
            }
        }
        if !sorted.contains(where: \.pinned) { return sorted }
        let pinned = sorted.filter(\.pinned).map { r -> MessageRow in var c = r; c.section = "Angeheftet"; return c }
        return pinned + sorted.filter { !$0.pinned }
    }

    /// „W:2026-48|Diese Woche“: Schlüssel der Woche (ISO) und die leise Überschrift dazu.
    /// Kalender, Formatierer und der laufende Montag nur einmal je Berechnung (nicht je Zeile).
    struct WeekContext {
        let cal: Calendar
        let thisMonday: Date
        let format: DateFormatter
        var cache: [Date: String] = [:]
        init() {
            var c = Calendar(identifier: .iso8601)
            c.timeZone = .current
            cal = c
            thisMonday = c.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
            let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "d. MMM"
            format = f
        }
    }
    static var weekContext = WeekContext()

    static func weekSection(_ ts: Int64) -> String {
        let cal = weekContext.cal
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let monday = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        if let hit = weekContext.cache[monday] { return hit }
        let thisMonday = weekContext.thisMonday
        let week = cal.component(.weekOfYear, from: date)
        let key = "\(cal.component(.yearForWeekOfYear, from: date))-\(week)"
        let ago = cal.dateComponents([.weekOfYear], from: monday, to: thisMonday).weekOfYear ?? 0
        let label: String
        if ago <= 0 { label = "Diese Woche" }
        else if ago == 1 { label = "Letzte Woche" }
        else {
            let sunday = cal.date(byAdding: .day, value: 6, to: monday) ?? monday
            let f = weekContext.format
            let sameMonth = cal.component(.month, from: monday) == cal.component(.month, from: sunday)
            let from = sameMonth ? "\(cal.component(.day, from: monday))." : f.string(from: monday)
            let year = cal.component(.year, from: monday)
            label = "KW \(week) · \(from)–\(f.string(from: sunday))" + (year != cal.component(.year, from: Date()) ? " \(year)" : "")
        }
        let result = "W:\(key)|\(label)"
        weekContext.cache[monday] = result
        return result
    }

    /// Mailliste nach Wochen gruppieren (UiState „week_groups“, Standard an).
    @Published private(set) var weekGroups = true { didSet { rowsCache = nil } }
    /// Eingeklappte Wochen (Schlüssel wie „2026-47“), gemerkt in UiState „weeks_closed“.
    @Published private(set) var closedWeeks: [String] = []

    /// Sortierung der Liste: newest, oldest, sender, subject (UiState „sort“, wie Mac/Android).
    @Published private(set) var sort = "newest" { didSet { rowsCache = nil } }

    func changeSort(_ value: String) {
        sort = value
        Task {
            await AppCore.quiet("Sortierung") { try $0.setUiState(key: "sort", value: value) }
            if value != "newest" && !listComplete { await loadRows() }
        }
    }

    func changeWeekGroups(_ on: Bool) {
        weekGroups = on
        Task { await AppCore.quiet("Wochen") { try $0.setUiState(key: "week_groups", value: on ? "1" : "0") } }
    }

    func toggleWeek(_ key: String) {
        withAnimation(Motion.spec) {
            if let i = closedWeeks.firstIndex(of: key) { closedWeeks.remove(at: i) } else { closedWeeks.append(key) }
        }
        let v = closedWeeks.suffix(60).joined(separator: ",")
        Task { await AppCore.quiet("Wochen") { try $0.setUiState(key: "weeks_closed", value: v) } }
    }

    // ---------------------------------------------------------------- KI in Liste und Lesen

    /// Mailliste mit KI vereinfacht (Kai): statt der Vorschau eine kurze Einordnung. In Pro abschaltbar.
    @Published private(set) var aiList = true
    @Published private(set) var aiLines: [Int64: String] = [:]
    /// Mails beim Öffnen von der KI aufbereitet zeigen („Original“ zeigt sie unverändert).
    @Published private(set) var aiTidy = true
    private var aiLinesTask: Task<Void, Never>?

    func listLine(_ row: MessageRow) -> String {
        (aiList && (settings?.aiEnabled ?? false) ? aiLines[row.id] : nil) ?? row.preview
    }

    func changeAiList(_ on: Bool) {
        aiList = on
        Task { await AppCore.quiet("KI") { try $0.setUiState(key: "ai_list", value: on ? "1" : "0") } }
        if on { loadAiLines() }
    }

    func changeAiTidy(_ on: Bool) {
        aiTidy = on
        Task { await AppCore.quiet("KI") { try $0.setUiState(key: "ai_tidy", value: on ? "1" : "0") } }
    }

    /// Gemerkte KI-Zeilen sofort, fehlende für die obersten Mails im Hintergrund (je 20 in einem Aufruf).
    func loadAiLines() {
        guard aiList, settings?.aiEnabled == true else { return }
        aiLinesTask?.cancel()
        let ids = allRows.prefix(300).map(\.id)
        aiLinesTask = Task {
            if let l = await AppCore.quiet("KI-Zeilen", { try $0.aiListLines(ids: Array(ids), fetchMissing: false) }) {
                for x in l { aiLines[x.id] = x.text }
            }
            let missing = ids.prefix(60).filter { aiLines[$0] == nil }
            var start = 0
            while start < missing.count, !Task.isCancelled {
                let batch = Array(missing[start..<min(start + 20, missing.count)])
                start += 20
                guard let got = await AppCore.quiet("KI-Zeilen", { try $0.aiListLines(ids: batch, fetchMissing: true) }),
                      !got.isEmpty else { break }
                for x in got { aiLines[x.id] = x.text }
            }
        }
    }

    static func dateGroup(_ ts: Int64) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(ts)))
        let days = cal.dateComponents([.day], from: day, to: cal.startOfDay(for: Date())).day ?? 0
        if days <= 0 { return "Heute" }
        if days == 1 { return "Gestern" }
        if days <= 6 { return "Diese Woche" }
        return "Früher"
    }

    /// Das Konto, zu dem die offene Liste gehört (oder das einzige Konto). nil bei „Alle Konten“.
    var currentAccount: Account? {
        let key = mailboxKey
        if key.hasPrefix("account:"), let id = Int64(key.dropFirst("account:".count)) {
            return accounts.first { $0.id == id }
        }
        if let s = sidebar.first(where: { $0.accountId != 0 && $0.items.contains { $0.key == key } }),
           let a = accounts.first(where: { $0.id == s.accountId }) {
            return a
        }
        return accounts.count == 1 ? accounts.first : nil
    }

    // ---------------------------------------------------------------- Start

    func start() {
        if started { return }
        started = true
        Fonts.register()
        do {
            try AppCore.initialize()
        } catch {
            startError = error.text
            return
        }
        Task {
            let o = options
            await AppCore.quiet("Start") { e in
                if o.demo, (try? e.accounts().isEmpty) ?? true { _ = try e.addDemoAccount() }
                if o.funMode == "serious" { try e.setUiState(key: "fun_mode", value: "0") }
                var s = e.settings()
                switch o.density {
                case "compact": s.density = .compact
                case "medium": s.density = .medium
                default: break
                }
                switch o.theme {
                case "dark": s.themeMode = .dark
                case "light": s.themeMode = .light
                default: break
                }
                try e.saveSettings(settings: s)
            }
            let e = AppCore.engine!
            playful = e.uiState(key: "fun_mode") != "0"
            showAddresses = e.uiState(key: "header_addresses") == "1"
            previewLines = e.uiState(key: "preview_lines") == "2" ? 2 : 1
            swipeRight = e.uiState(key: "swipe_right").isEmpty ? "archive" : e.uiState(key: "swipe_right")
            swipeLeft = e.uiState(key: "swipe_left").isEmpty ? "delete" : e.uiState(key: "swipe_left")
            chips = e.listChips()
            animationsOff = e.uiState(key: "anim_off") == "1"
            rowLines = min(2, max(0, Int(e.uiState(key: "row_lines")) ?? 0))
            showFocusTab = e.uiState(key: "tab_focus") != "0"
            showOtherTab = e.uiState(key: "tab_other") != "0"
            loadPins(e.uiState(key: "tab_pins"))
            if !showFocusTab && filter == .focus { filter = .everything }
            aiAuto = e.aiAuto()
            weekGroups = e.uiState(key: "week_groups") != "0"
            let savedSort = e.uiState(key: "sort")
            sort = savedSort.isEmpty ? "newest" : savedSort
            closedWeeks = e.uiState(key: "weeks_closed").split(separator: ",").map(String.init).filter { !$0.isEmpty }
            aiList = e.uiState(key: "ai_list") != "0"
            aiTidy = e.uiState(key: "ai_tidy") != "0"
            settingsDark = e.uiState(key: "settings_dark") == "1"
            await reloadSettings()
            await refreshNow()
            let first: Screen = accounts.isEmpty ? .welcome : ((settings?.startOnHome ?? true) ? .home : .mail)
            if (settings?.showIntro ?? true) && !o.noIntro && o.view.isEmpty {
                stack = [first, .intro]
            } else {
                stack = [first]
            }
            ready = true
            if !accounts.isEmpty { await applyView(o.view) }
            startLoops()
            // Neue Mails sofort, solange die App offen ist (ohne auf das nächste Aktivwerden zu warten).
            if !accounts.isEmpty && !o.demo {
                startPush()
                BackgroundMail.askPermission()
                _ = await AppCore.quiet("Mitteilungen") { $0.mailsToNotify() }
            }
            if let id = pendingOpen { pendingOpen = nil; go(.reader(id)) }
        }
    }

    /// Springt für Bildschirmfotos direkt in eine Ansicht.
    private func applyView(_ view: String) async {
        switch view {
        case "list", "selection", "message", "compose", "kopf-offen", "drawer":
            stack.append(.mail)
            if view == "selection", let first = rows.first {
                selection.insert(first.id)
                if rows.count > 2 { selection.insert(rows[2].id) }
            }
            if view == "message", let first = rows.first { stack.append(.reader(first.id)) }
            if view == "compose" { newMail() }
        case "liste-ki", "aufbereitet":
            // Bildschirmfoto: KI an (das Beispielkonto antwortet ohne echte KI).
            if var s = settings {
                s.aiEnabled = true
                await AppCore.quiet("KI") { [s] in try $0.saveSettings(settings: s) }
                await reloadSettings()
            }
            stack.append(.mail)
            loadAiLines()
            if view == "aufbereitet", rows.count > 1 { stack.append(.reader(rows[1].id)) }
        case "settings", "settings-look": stack.append(.settings)
        case "bigthought":
            BigThoughtModel.shared.showExample()
            stack.append(.bigThought)
        case "intro": stack.append(.intro)
        case "game": openGame(demo: true)
        case "account": stack.append(.addAccount)
        case "welcome": stack = [.welcome]
        default: break
        }
    }

    private func startLoops() {
        loops?.cancel()
        loops = Task { [weak self] in
            guard let self else { return }
            if !self.accounts.isEmpty && !self.options.demo { self.sync(manual: false) }
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                tick += 1
                if !self.accounts.isEmpty { await self.sendDue() }
                if tick % 30 == 0, !self.accounts.isEmpty, !self.options.demo,
                   Date().timeIntervalSince(self.lastSync) > 180 {
                    self.sync(manual: false)
                }
            }
        }
    }

    private var pendingOpen: Int64?

    /// Tippen auf eine Mitteilung: die Mail öffnen (oder nach dem Start).
    func openFromNotification(_ id: Int64) {
        guard ready else { pendingOpen = id; return }
        go(.reader(id))
    }

    /// App kommt nach vorn: gleich abgleichen und auf neue Mails warten (IMAP IDLE).
    func becameActive() {
        guard ready, !accounts.isEmpty, !options.demo else { return }
        if Date().timeIntervalSince(lastSync) > 60 { sync(manual: false) }
        startPush()
    }

    /// App geht in den Hintergrund: Änderungen sofort zum Server, das Warten beenden.
    func wentBackground() {
        pushTask?.cancel()
        pushTask = nil
        if !accounts.isEmpty && !options.demo { BackgroundMail.schedule() }
        guard AppCore.engine != nil else { return }
        let engine = AppCore.engine!
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Mail42 Änderungen", expirationHandler: nil)
        DispatchQueue.global(qos: .utility).async {
            engine.stopWaiting()
            _ = engine.flushChanges()
            DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(bg) }
        }
    }

    /// Push statt Abholen, solange die App vorn ist: der Kern wartet per IMAP IDLE auf neue Mails.
    private func startPush() {
        if pushTask != nil { return }
        pushTask = Task { [weak self] in
            var quiet = 0
            while !Task.isCancelled {
                guard let self else { return }
                let changed = (await AppCore.quiet("Warten") { $0.waitForMail(maxSeconds: 25 * 60) }) ?? false
                if Task.isCancelled { break }
                if changed {
                    quiet = 0
                    await self.pushSync()
                } else {
                    quiet += 1
                    if quiet > 3 { try? await Task.sleep(nanoseconds: 30_000_000_000) }
                }
            }
        }
    }

    private func pushSync() async {
        if syncing { return }
        guard let report = await AppCore.quiet("Abgleich", { $0.syncInbox() }) else { return }
        lastSync = Date()
        // Was vorn schon als „neue Mail“ angezeigt wurde, soll im Hintergrund nicht noch einmal melden.
        _ = await AppCore.quiet("Mitteilungen") { $0.mailsToNotify() }
        let n = Int(report.newMessages)
        if n > 0 {
            show(n == 1 ? "Keine Panik. 1 neue Mail." : "Keine Panik. \(n) neue Mails.")
            await refreshNow()
        }
    }

    // ---------------------------------------------------------------- Navigation

    func go(_ s: Screen) {
        if s == .mail, screen == .mail { return }
        if s == .mail { filter = defaultFilter; chip = nil }
        popping = false
        withAnimation(Motion.spec) { stack.append(s) }
    }

    /// Beim Zurückgehen fährt nur die obere Ansicht hinaus; die darunter steht sofort da, ohne eigenes
    /// Einblenden (Kai 14.12.2026: Zurück zum Kalender/Startseite zuckte).
    @Published private(set) var popping = false
    private func endPopSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.popping = false }
    }

    /// Im Lesefenster zur nächsten oder vorigen Mail blättern.
    func showMessage(_ id: Int64) {
        if let i = stack.lastIndex(where: { if case .reader = $0 { return true }; return false }) {
            stack[i] = .reader(id)
        } else {
            stack.append(.reader(id))
        }
    }

    func back() {
        Haptics.tap()
        if selecting && screen == .mail { endSelection(); return }
        // Ganz unten im Stapel (z. B. direkt in eine Mail gesprungen): zurück heißt dann Startseite.
        guard stack.count > 1 else {
            if screen != .home && !accounts.isEmpty { popping = true; endPopSoon(); withAnimation(Motion.spec) { stack = [.home] }; refreshAll() }
            return
        }
        popping = true
        endPopSoon()
        withAnimation(Motion.spec) { _ = stack.popLast() }
        if screen == .home || screen == .mail { refreshAll() }
    }

    func goHome() {
        popping = true
        endPopSoon()
        withAnimation(Motion.spec) {
            while stack.count > 1 { stack.removeLast() }
            if screen != .home { stack.append(.home) }
        }
        refreshAll()
    }

    /// Nach dem Start-Knopf: immer erst die Startseite mit den Kacheln (ohne Konto: Willkommen).
    func finishIntro() {
        withAnimation(.easeInOut(duration: 0.4)) {
            if screen == .intro { stack.removeLast() }
            if screen != .home && !accounts.isEmpty { stack = [.home] }
        }
    }

    /// Für das Intro (gleiche Schnittstelle wie auf dem Mac).
    func navigate(_ where: String) { if `where` == "home" { finishIntro() } }

    func openMailbox(_ key: String) {
        loadTomorrow()
        endSelection()
        filter = defaultFilter
        chip = nil
        search = ""
        mailboxKey = key
        Task {
            mailboxTitle = (await AppCore.quiet("Titel") { $0.mailboxTitle(mailboxKey: key) }) ?? mailboxTitle
            await loadRows()
        }
        if screen != .mail {
            popping = false
            withAnimation(Motion.spec) {
                while stack.count > 1, stack.last != .home { stack.removeLast() }
                stack.append(.mail)
            }
        }
    }

    func show(_ text: String, action: String? = nil, onAction: (@MainActor () -> Void)? = nil) {
        withAnimation(Motion.spec) { toast = Toast(text: text, action: action, onAction: onAction) }
        let id = toast?.id
        Task {
            try? await Task.sleep(nanoseconds: action == nil ? 3_000_000_000 : 6_000_000_000)
            if toast?.id == id { withAnimation(Motion.spec) { toast = nil } }
        }
    }

    // ---------------------------------------------------------------- Laden

    func reloadSettings() async {
        guard let e = AppCore.engine else { return }
        let s = e.settings()
        settings = s
        Fonts.scale = Palette(e.theme(dark: false), fontScale: s.fontScale).scale
        palette = Palette(e.theme(dark: false), fontScale: s.fontScale)
        paletteDark = Palette(e.theme(dark: true), fontScale: s.fontScale)
    }

    func saveSettings(_ s: AppSettings) {
        settings = s
        Task {
            await AppCore.quiet("Einstellungen") { try $0.saveSettings(settings: s) }
            await reloadSettings()
        }
    }

    func refreshAll() { Task { await refreshNow() } }

    func refreshNow() async {
        if let list = await AppCore.quiet("Konten", { try $0.accounts() }) {
            accounts = list
            var b: [Int64: String] = [:]
            for a in list { b[a.id] = (try? AppCore.engine.accountBrand(accountId: a.id)) ?? "" }
            brands = b
        }
        if let s = await AppCore.quiet("Ordner", { try $0.sidebar() }) { sidebar = s }
        await loadFavorites()
        // Startseite nur neu aufbauen, wenn sie zu sehen ist (Tempo Runde 3); sonst beim nächsten Zeigen.
        if screen == .home || home == nil {
            if let h = await AppCore.quiet("Startseite", { try $0.home(dark: true) }) { home = h }
            await loadSuggestions()
            homeStale = false
        } else { homeStale = true }
        hasMine = (await AppCore.quiet("Eigene Adressen") { $0.hasMyAddresses() }) ?? hasMine
        await loadRows()
        await refreshCleanup()
    }

    private var homeStale = false

    /// Die Startseite wird gezeigt: neu aufbauen, falls inzwischen etwas passiert ist.
    func homeShown() {
        if !homeStale { return }
        homeStale = false
        Task {
            if let h = await AppCore.quiet("Startseite", { try $0.home(dark: true) }) { home = h }
            await loadSuggestions()
        }
    }

    func loadFavorites() async {
        if let f = await AppCore.quiet("Favoriten", { try $0.sidebarFavorites() }) { favorites = f }
        if let pl = await AppCore.quiet("Orte", { try $0.sidebarPlaces() }) { places = pl }
        favoriteKeys = AppCore.engine.sidebarFavoriteKeys()
    }

    func isFavorite(_ key: String) -> Bool { favoriteKeys.contains(key) }

    /// Stern antippen: Ordner nach vorne holen oder wieder lösen.
    func toggleFavorite(_ key: String) {
        let on = !isFavorite(key)
        if on { favoriteKeys.append(key) } else { favoriteKeys.removeAll { $0 == key } }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            await AppCore.quiet("Favorit") { try $0.setSidebarFavorite(key: key, favorite: on) }
            await loadFavorites()
        }
    }

    private func loadSuggestions() async {
        let on = AppCore.engine.uiState(key: "bt_suggestions") != "0"
        suggestionsOn = on
        // Kai 14.12.2026: Termine nur in den Kacheln, keine Termin-Karte über dem Startbildschirm.
        if let s = await AppCore.quiet("Vorschläge", { try $0.bigThoughtSuggestions(limit: 3) }) {
            suggestions = s.filter { $0.kind != "termin" }
        }
    }

    func dismissSuggestion(_ key: String) {
        suggestions.removeAll { $0.key == key }
        Task {
            await AppCore.quiet("Vorschlag") { try $0.dismissSuggestion(key: key) }
            await loadSuggestions()
        }
    }

    func actOnSuggestion(_ sg: BtSuggestion) {
        switch sg.kind {
        case "termin":
            Task {
                do {
                    _ = try await AppCore.run { try $0.enterEventHint(messageId: sg.messageId) }
                    show("Im Kalender eingetragen")
                } catch { show(error.text) }
                await loadSuggestions()
            }
        case "antwort": reply(sg.messageId, all: false)
        default: if sg.messageId != 0 { go(.reader(sg.messageId)) }
        }
    }

    func loadRows() async {
        loadingList = true
        let box = mailboxKey
        let query = search.trimmingCharacters(in: .whitespaces).isEmpty ? nil : search.trimmingCharacters(in: .whitespaces)
        // Suche „Überall“: alle Ordner aller Konten, Papierkorb und Spam nur zugeschaltet.
        let key = (query != nil && searchEverywhere) ? (searchTrash ? "everything-trash" : "everything") : box
        // Tempo-Basis (14.12.2026): neues Postfach oder neue Suche zeigt erst die neuesten 200 sofort,
        // die ganze Liste kommt gleich danach. Beim Auffrischen derselben Liste nicht.
        let listId = "\(key)|\(query ?? "")"
        if listId != lastListId {
            lastListId = listId
            listLimit = AppModel.firstPage
        }
        // Andere Sortierung als „neueste zuerst“ braucht die ganze Liste.
        let limit = sort != "newest" ? AppModel.maxList : listLimit
        do {
            let counts: ListCounts? = limit < AppModel.maxList
                ? (try? await AppCore.run { try $0.listCounts(mailboxKey: key, search: query) }) : nil
            let list = try await AppCore.run { try $0.messagesFirst(mailboxKey: key, search: query, limit: UInt32(limit)) }
            if box == mailboxKey {
                listCounts = counts
                loadedLimit = limit
                allRows = list
                let ids = Set(list.map(\.id))
                hidden = hidden.intersection(ids)
                selection = selection.intersection(ids)
                preload()
                loadAiLines()
            }
        } catch {
            show(error.text)
        }
        loadingList = false
    }

    func preparedDetail(_ id: Int64, dark: Bool) -> MessageDetail? { prepared["\(id):\(dark)"] }

    func forgetPrepared(_ id: Int64) {
        prepared["\(id):true"] = nil
        prepared["\(id):false"] = nil
    }

    private var preloadTask: Task<Void, Never>?
    /// Ob das Lesefenster gerade dunkel ist (setzt die Oberfläche).
    var readerDark = false

    /// Die obersten 20 Mails leise vorbereiten, damit sie sich ohne Warten öffnen.
    private func preload() {
        if options.demo && !options.view.isEmpty { return }
        preloadTask?.cancel()
        let dark = readerDark
        let wanted = rows.prefix(20).map(\.id)
        preloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            for id in wanted {
                guard let self, !Task.isCancelled else { return }
                let key = "\(id):\(dark)"
                if self.prepared[key] != nil { continue }
                if let d = await AppCore.quiet("Vorladen", { try $0.messageDetail(messageId: id, dark: dark, images: false) }) {
                    self.prepared[key] = d
                }
            }
            if let self, self.prepared.count > 80 {
                for k in self.prepared.keys where !wanted.contains(where: { k.hasPrefix("\($0):") }) { self.prepared[k] = nil }
            }
        }
    }

    /// Suche „Hier“ oder „Überall“ (voreingestellt), Papierkorb und Spam nur auf Wunsch (Kai 13.12.2026).
    @Published private(set) var searchEverywhere = true
    @Published private(set) var searchTrash = false

    func setSearchScope(everywhere: Bool, trash: Bool) {
        searchEverywhere = everywhere
        searchTrash = trash
        aiResult = nil
        rowsCache = nil
        Task { await loadRows() }
    }

    /// „Mit KI suchen“: Ergebnis zur Frage, solange der Suchtext gleich bleibt.
    @Published private(set) var aiResult: AiSearchResult?
    @Published private(set) var aiSearching = false
    private var aiQuery = ""

    /// Die Zeile „Mit KI suchen“ nur mit eingeschalteter KI (im Beispielkonto sucht sie ohne).
    var canAiSearch: Bool { aiReady || options.demo }

    func aiSearch() {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.count < 3 || aiSearching { return }
        aiQuery = q
        aiSearching = true
        aiResult = nil
        let trash = searchTrash
        Task {
            do {
                let r = try await AppCore.run { try $0.aiSearch(question: q, withTrash: trash) }
                if search.trimmingCharacters(in: .whitespaces) == q { aiResult = r }
            } catch {
                show(error.text)
            }
            aiSearching = false
        }
    }

    /// Filter über „+“ an- und abwählen (sichtbar in der Reiterzeile).
    func setChipVisible(_ id: String, _ visible: Bool) {
        var list = chips
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].visible = visible
        chips = list
        if !visible && chip == id { chip = nil }
        Task { _ = await AppCore.quiet("Filter") { try $0.saveChips(chips: list) } }
    }

    func updateSearch(_ text: String) {
        if text.trimmingCharacters(in: .whitespaces) != aiQuery { aiResult = nil }
        search = text
        rowsCache = nil
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            await loadRows()
            // Danach auch auf den Servern nach älteren Mails suchen, deren Text nicht auf dem Gerät liegt.
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 3 else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            serverSearching = true
            let n = (await AppCore.quiet("Serversuche") { try $0.searchServer(text: trimmed) }) ?? 0
            serverSearching = false
            if n > 0 && search == text { await loadRows() }
        }
    }

    /// Läuft gerade die Suche auf dem Server (kleiner Hinweis unter der Suchzeile)?
    @Published private(set) var serverSearching = false

    /// Volltextsuche (Kai 12.12.2026): der Suchindex baut sich nach dem Abgleich in kleinen Schritten auf.
    /// Solange viel fehlt, steht dezent „Mail-Index wird erstellt … N %“ über der Liste.
    @Published private(set) var indexInfo: String?
    private var indexing = false

    private var lastListId = ""
    private var prefetching = false

    /// Tempo-Basis: nach dem vollen Abgleich die Inhalte der letzten 12 Monate nachladen (nur im WLAN),
    /// danach den Suchindex weiterbauen.
    func prefetchThenIndex() {
        if prefetching { return }
        prefetching = true
        Task {
            while NetWatch.shared.unmetered {
                guard let n = await AppCore.quiet("Vorladen", { $0.prefetchBodies(max: 100) }), n > 0 else { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            prefetching = false
            buildIndex()
        }
    }

    func buildIndex() {
        if indexing { return }
        indexing = true
        Task {
            var shown = false
            while true {
                guard let st = await AppCore.quiet("Suchindex", { try $0.searchIndexStep(limit: 150) }) else { break }
                let missing = Int64(st.total) - Int64(st.indexed)
                if !shown && missing > 300 { shown = true }
                if shown && st.total > 0 {
                    let pct = min(99, max(0, Int(Double(st.indexed) * 100 / Double(st.total))))
                    // Nur bei neuer Zahl melden: jede Zuweisung zeichnet sonst die ganze Liste neu (Ruckeln).
                    let info = "Mail-Index wird erstellt … \(pct) %"
                    if indexInfo != info { indexInfo = info }
                }
                if st.done { break }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            if indexInfo != nil { indexInfo = nil }
            indexing = false
        }
    }

    // ---------------------------------------------------------------- Abgleich

    /// Kai 15.12.2026: keine Meldung mehr; jedes Konto einzeln, erst nach 15 Minuten am Stück (mit Netz)
    /// eine leise graue Zeile über der Liste.
    private var offlineSince: [String: Date] = [:]
    @Published private(set) var offlineLine: String?

    private func offlineNames(_ entries: [String]) -> Set<String> {
        Set(entries.map { e -> String in
            if let r = e.range(of: ": ") { return String(e[..<r.lowerBound]) }
            return e
        })
    }

    private func trackOffline(_ entries: [String]) {
        guard NetWatch.shared.online else { offlineSince = [:]; offlineLine = nil; return }
        let names = offlineNames(entries)
        let now = Date()
        offlineSince = offlineSince.filter { names.contains($0.key) }
        for n in names where offlineSince[n] == nil { offlineSince[n] = now }
        showOfflineLine()
    }

    /// Der volle Abgleich legt keine neuen Einträge an, löscht aber Konten, die dort geantwortet haben
    /// (wie Mac 0fa83b5: Hinweis stand da, obwohl Mails kamen).
    private func clearOffline(answeredExcept entries: [String]) {
        let names = offlineNames(entries)
        let before = offlineSince.count
        offlineSince = offlineSince.filter { names.contains($0.key) }
        if offlineSince.count != before { showOfflineLine() }
    }

    private func showOfflineLine() {
        let now = Date()
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        let long = offlineSince.filter { now.timeIntervalSince($0.value) >= 15 * 60 }.sorted { $0.key < $1.key }
        let line = long.map { "\($0.key): Server nicht erreichbar seit \(fmt.string(from: $0.value))" }.joined(separator: " · ")
        withAnimation(Motion.spec) { offlineLine = line.isEmpty ? nil : line }
    }
    private var restSyncing = false

    /// Abgleich: erst die Posteingänge (schnell), die übrigen Ordner danach leise im Hintergrund.
    /// Ist der Server nur kurz weg, bleibt es still; erst nach 15 Minuten kommt ein Hinweis.
    func sync(manual: Bool = true) {
        _ = NetWatch.shared
        if syncing { return }
        Task {
            syncing = true
            let result: Result<SyncReport, Error>
            do {
                let r = try await AppCore.run { $0.syncInbox() }
                result = .success(r)
            } catch { result = .failure(error) }
            lastSync = Date()
            syncing = false
            if !restSyncing {
                restSyncing = true
                let told = ((try? result.get())?.errors.isEmpty == false)
                Task {
                    if let r = await AppCore.quiet("Abgleich", { $0.syncAll() }) {
                        if !told, let first = r.errors.first { show(first) }
                        clearOffline(answeredExcept: r.offline)
                    }
                    restSyncing = false
                    await refreshNow()
                    prefetchThenIndex()
                    runFiling()
                }
            }
            switch result {
            case let .success(r):
                let n = Int(r.newMessages)
                if n > 0 { show(n == 1 ? "Keine Panik. 1 neue Mail." : "Keine Panik. \(n) neue Mails.") }
                if let first = r.errors.first { show(first) }
                trackOffline(r.offline)
            case let .failure(err):
                if manual { show(err.text) }
            }
            await refreshNow()
        }
    }

    /// Für „nach unten ziehen“: wartet, bis der Posteingang abgeglichen ist.
    func syncAndWait() async {
        sync(manual: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        while syncing { try? await Task.sleep(nanoseconds: 150_000_000) }
    }

    func sendDue() async {
        guard let r = await AppCore.quiet("Postausgang", { $0.sendDue() }) else { return }
        for s in r.sent { show(s) }
        for f in r.failed { show(f) }
        if !r.sent.isEmpty { await refreshNow() }
    }

    // ---------------------------------------------------------------- Aktionen auf Mails

    func endSelection() {
        selection.removeAll()
        marking = false
    }

    func toggleSelect(_ id: Int64) {
        if selection.contains(id) {
            selection.remove(id)
            if selection.isEmpty { marking = false }
        } else {
            selection.insert(id)
        }
        Haptics.tap()
    }

    func selectAll() {
        // „Alle“ meint die ganze Liste: erst den Rest laden.
        if !listComplete {
            Task { listLimit = AppModel.maxList; await loadRows(); selectAllLoaded() }
            return
        }
        selectAllLoaded()
    }

    private func selectAllLoaded() {
        let ids = Set(rows.map(\.id))
        selection = selection.count == ids.count ? [] : ids
    }

    func delete(_ ids: [Int64]) { remove(ids) { try $0.deleteMessages(messageIds: ids) } }
    func archive(_ ids: [Int64]) { remove(ids) { try $0.archiveMessages(messageIds: ids) } }
    func move(_ ids: [Int64], to key: String) { remove(ids) { try $0.moveMessages(messageIds: ids, folderKey: key) } }

    /// Für die Knüll-/Brief-Animation (Kai 14.12.2026): die Zeilen verschwinden sofort, wenn die Mails
    /// losfliegen, statt erst nach der Animation zu zucken. Schlägt die Aktion fehl, kommen sie zurück.
    func hideNow(_ ids: [Int64]) {
        withAnimation(.easeInOut(duration: animationsEnabled ? 0.3 : 0)) { hidden.formUnion(ids) }
    }

    /// Löschen mit Pixelstaub (Panik-Modus): die Zeile zerfällt erst, dann ist die Mail weg.
    func deleteWithDust(_ ids: [Int64]) {
        guard playful, !ids.isEmpty, animationsEnabled else { delete(ids); return }
        endSelection()
        dusting.formUnion(ids)
        Task {
            try? await Task.sleep(nanoseconds: 640_000_000)
            dusting.subtract(ids)
            delete(ids)
        }
    }

    /// Gemeinsamer Ablauf: sofort ausblenden, im Kern erledigen, „Rückgängig“ anbieten, später zum Server.
    private func remove(_ ids: [Int64], _ work: @escaping (MailEngine) throws -> MoveOutcome) {
        if ids.isEmpty { return }
        withAnimation(Motion.spec) { hidden.formUnion(ids) }
        endSelection()
        Task {
            do {
                let outcome = try await AppCore.run(work)
                show(outcome.message, action: "Rückgängig") { [weak self] in self?.undo(outcome.ids) }
                schedulePush(Double(outcome.undoSeconds))
                await refreshNow()
            } catch {
                hidden.subtract(ids)
                show(error.text)
            }
        }
    }

    private func undo(_ ids: [Int64]) {
        Task {
            await AppCore.quiet("Rückgängig") { try $0.undoMove(messageIds: ids) }
            hidden.subtract(ids)
            await refreshNow()
        }
    }

    private var serverPush: Task<Void, Never>?

    /// Nach einer bestätigten Deep-Thought-Aktion (wie Android 0ede679): Mails wurden vielleicht verschoben
    /// oder markiert, also Liste neu und Änderungen zum Server; bei Terminen den Kalender neu zeichnen.
    /// KI an/aus aus dem Funken-Menü (wie Mac „KI eingeschaltet“).
    func setAiEnabled(_ on: Bool) {
        guard var s = settings else { return }
        s.aiEnabled = on
        saveSettings(s)
        Task { await refreshCleanup() }
    }

    func afterBigThought(_ action: String) {
        if action.contains("\"mail42_") { schedulePush(8); Task { await refreshNow() } }
        if action.contains("\"kalender_") { calendarChanged() }
    }

    private func schedulePush(_ seconds: Double) {
        serverPush?.cancel()
        serverPush = Task {
            try? await Task.sleep(nanoseconds: UInt64((seconds + 1) * 1_000_000_000))
            if Task.isCancelled { return }
            await AppCore.quiet("Zum Server") { $0.pushChanges() }
        }
    }

    func setRead(_ ids: [Int64], _ read: Bool) {
        Task {
            await AppCore.quiet("Gelesen") { try $0.setReadMany(messageIds: ids, read: read) }
            endSelection()
            await refreshNow()
            schedulePush(0)
        }
    }

    func setFlagged(_ ids: [Int64], _ flagged: Bool) {
        Task {
            await AppCore.quiet("Markiert") { try $0.setFlaggedMany(messageIds: ids, flagged: flagged) }
            endSelection()
            await refreshNow()
            schedulePush(0)
        }
    }

    func setPinned(_ ids: [Int64], _ pinned: Bool) {
        Task {
            await AppCore.quiet("Angeheftet") { try $0.setPinned(messageIds: ids, pinned: pinned) }
            endSelection()
            await refreshNow()
            schedulePush(0)
        }
    }

    /// Später: Die Mail verschwindet bis morgen früh um 8 und kommt dann wieder nach oben.
    func snoozeTomorrow(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let at = Int64(cal.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)!.timeIntervalSince1970)
        withAnimation(Motion.spec) { hidden.formUnion(ids) }
        endSelection()
        Task {
            do {
                let msg = try await AppCore.run { try $0.snoozeMessages(messageIds: ids, until: at) }
                show(msg.isEmpty ? "Bis morgen früh weggelegt." : msg)
                await refreshNow()
            } catch {
                hidden.subtract(ids)
                show(error.text)
            }
        }
    }

    /// Wisch-Aktion ausführen.
    func swipe(_ action: String, _ row: MessageRow) {
        switch action {
        case "delete": deleteWithDust([row.id])
        case "later": snoozeTomorrow([row.id])
        case "pin": setPinned([row.id], !row.pinned)
        case "read": setRead([row.id], row.unread)
        default: archive([row.id])
        }
    }

    // ---------------------------------------------------------------- Einstellungen der Oberfläche

    /// Moduswahl auf dem Startbild (Kai 14.12.2026): still setzen, ohne Meldung.
    func setPlayfulQuiet(_ on: Bool) {
        playful = on
        let v = on ? "1" : "0"
        Task { await AppCore.quiet("Modus") { try $0.setUiState(key: "fun_mode", value: v) } }
    }

    /// Bild des Startbildschirms, das nach „Performance-Modus“ über der Startseite in feinen Staub zerfällt.
    @Published var introDust: UIImage?

    func togglePlayful() {
        playful.toggle()
        let v = playful ? "1" : "0"
        Task { await AppCore.quiet("Modus") { try $0.setUiState(key: "fun_mode", value: v) } }
        show(playful ? "Panik-Modus: alles Verspielte ist an" : "Performance-Modus: ohne Effekte")
    }

    func changeShowAddresses(_ on: Bool) {
        showAddresses = on
        Task { await AppCore.quiet("Ansicht") { try $0.setUiState(key: "header_addresses", value: on ? "1" : "0") } }
    }

    func changePreviewLines(_ n: Int) {
        previewLines = n
        Task { await AppCore.quiet("Vorschau") { try $0.setUiState(key: "preview_lines", value: String(n)) } }
    }

    func changeSwipe(left: Bool, _ action: String) {
        if left { swipeLeft = action } else { swipeRight = action }
        Task { await AppCore.quiet("Wischen") { try $0.setUiState(key: left ? "swipe_left" : "swipe_right", value: action) } }
    }

    /// Einstellungen immer dunkel, wie die Startseite (Kai, 06.12.2026); UiState „settings_dark“.
    @Published private(set) var settingsDark = false

    func changeSettingsDark(_ on: Bool) {
        settingsDark = on
        Task { await AppCore.quiet("Aussehen") { try $0.setUiState(key: "settings_dark", value: on ? "1" : "0") } }
    }

    func changeAiAuto(_ on: Bool) {
        aiAuto = on
        Task { await AppCore.quiet("KI") { try $0.setUiState(key: "ai_auto", value: on ? "1" : "0") } }
    }

    func changeSuggestionsOn(_ on: Bool) {
        suggestionsOn = on
        Task {
            await AppCore.quiet("Vorschläge") { try $0.setUiState(key: "bt_suggestions", value: on ? "1" : "0") }
            await loadSuggestions()
        }
    }

    func saveHomeLayout(_ items: [HomeLayoutItem]) {
        Task {
            await AppCore.quiet("Kacheln") { try $0.setHomeLayout(items: items) }
            if let h = await AppCore.quiet("Startseite", { try $0.home(dark: true) }) { home = h }
        }
    }

    // ---------------------------------------------------------------- Schreiben

    func newMail(to: String = "") {
        Task {
            guard let accountId = accounts.first?.id else { show("Bitte zuerst ein Konto hinzufügen"); return }
            do {
                var d = try await AppCore.run { try $0.newDraft(accountId: accountId) }
                if !to.isEmpty { d.to = to }
                go(.compose(DraftBox(d)))
            } catch { show(error.text) }
        }
    }

    /// Wohin „Fehler melden“ schreibt (auf dem Gerät gemerkt, nicht im Code: das Repo ist öffentlich).
    var bugAddress: String { AppCore.engine?.uiState(key: "bug_address") ?? "" }

    func changeBugAddress(_ a: String) {
        let v = a.trimmingCharacters(in: .whitespaces)
        Task { await AppCore.quiet("Fehler melden") { try $0.setUiState(key: "bug_address", value: v) } }
    }

    /// Fest eingebaute Adresse für Fehlerberichte (Repo-Geheimnis beim Kernbau), sonst leer.
    let builtInBugAddress: String = bugReportAddress()

    /// „Fehler melden“ (Kai 13.12.2026, wie Android 6e44282): ein Feld für die Beschreibung, dann geht die
    /// Mail mit Version, Gerät und Protokoll direkt raus.
    func sendBugReport(_ description: String, address: String) {
        let to = builtInBugAddress.isEmpty ? address.trimmingCharacters(in: .whitespaces) : builtInBugAddress
        guard to.contains("@") else { show("Bitte eine Adresse eintragen"); return }
        if builtInBugAddress.isEmpty { changeBugAddress(to) }
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var sys = utsname(); uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = "Mail42 \(v) (\(b)) · iOS \(UIDevice.current.systemVersion) · \(model)"
        let log = Log.tail(lines: 40)
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = String((text.split(separator: "\n").first.map(String.init) ?? "").prefix(60))
        guard let accountId = accounts.first?.id else { show("Bitte zuerst ein Konto hinzufügen"); return }
        Task {
            do {
                _ = try await AppCore.run { e -> SendOutcome in
                    var d = try e.newDraft(accountId: accountId)
                    d.to = to
                    d.subject = "Mail42 Fehler (iPhone): " + first
                    d.body = text + "\n\n---\n" + info + "\n\nProtokoll:\n" + log + "\n"
                    return try e.send(draft: d)
                }
                show("Danke, der Fehlerbericht ist raus")
            } catch { show(error.text) }
        }
    }

    /// Mail an den Entwickler mit Version, Gerät und den letzten Zeilen des Protokolls.
    func reportBug(to address: String) {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var sys = utsname(); uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = "Mail42 \(v) (\(b)) · iOS \(UIDevice.current.systemVersion) · \(model) · Schrift \(UIApplication.shared.preferredContentSizeCategory.rawValue)"
        let log = Log.tail(lines: 40)
        Task {
            guard let accountId = accounts.first?.id else { show("Bitte zuerst ein Konto hinzufügen"); return }
            do {
                var d = try await AppCore.run { try $0.newDraft(accountId: accountId) }
                d.to = address
                d.subject = "Mail42 Fehler (iPhone): "
                d.body = "Was ist passiert?\n\n\nWas hast du davor gemacht?\n\n\n---\n\(info)\n\nProtokoll:\n\(log)\n" + d.body
                go(.compose(DraftBox(d)))
            } catch { show(error.text) }
        }
    }

    func reply(_ id: Int64, all: Bool) {
        Task {
            do {
                let (warning, d) = try await AppCore.run { e -> (String, Draft) in
                    let w = (try? e.replyWarning(messageId: id)) ?? ""
                    return (w, try e.replyDraft(messageId: id, all: all))
                }
                if !warning.isEmpty { show(warning) }
                go(.compose(DraftBox(d)))
            } catch { show(error.text) }
        }
    }

    func replyWith(_ id: Int64, _ text: String) {
        Task {
            do { go(.compose(DraftBox(try await AppCore.run { try $0.replyDraftWith(messageId: id, text: text) }))) }
            catch { show(error.text) }
        }
    }

    /// Mehrere markierte Mails weiterleiten: jede hängt als .eml an einer neuen Mail („WG: … (+N)“).
    func forwardMany(_ ids: [Int64]) {
        if ids.isEmpty { return }
        Task {
            do {
                let d = try await AppCore.run { try $0.forwardMany(messageIds: ids) }
                endSelection()
                go(.compose(DraftBox(d)))
            } catch { show(error.text) }
        }
    }

    func forward(_ id: Int64) {
        Task {
            do { go(.compose(DraftBox(try await AppCore.run { try $0.forwardDraft(messageId: id) }))) }
            catch { show(error.text) }
        }
    }

    func editDraft(_ id: Int64) {
        Task {
            do {
                let d = try await AppCore.run { try $0.editDraft(messageId: id) }
                if case .reader = screen { stack.removeLast() }
                go(.compose(DraftBox(d)))
            } catch { show(error.text) }
        }
    }

    /// Senden mit Bedenkzeit: Die Mail wartet kurz im Postausgang und lässt sich zurückholen.
    func send(_ draft: Draft) {
        Task {
            do {
                let entry = try await AppCore.run { try $0.sendWithUndo(draft: draft) }
                closeCompose()
                if entry.undo {
                    show("Wird gesendet …", action: "Rückgängig") { [weak self] in
                        Task {
                            do {
                                let d = try await AppCore.run { try $0.cancelOutbox(id: entry.id) }
                                self?.go(.compose(DraftBox(d)))
                            } catch { self?.show(error.text) }
                        }
                    }
                } else {
                    show(entry.error.isEmpty ? "Gesendet" : entry.error)
                }
            } catch { show(error.text) }
        }
    }

    /// Später senden (aus „···“ beim Schreiben): liegt bis dahin im Postausgang.
    func sendLater(_ draft: Draft, at: Int64) {
        Task {
            do {
                _ = try await AppCore.run { try $0.sendLater(draft: draft, at: at) }
                closeCompose()
                show("Wird später gesendet")
                await loadOutbox()
                // Der Kern nimmt den gespeicherten Entwurf sofort aus „Entwürfe“: Liste neu laden.
                await refreshNow()
            } catch { show(error.text) }
        }
    }

    func saveDraft(_ draft: Draft) {
        Task {
            do {
                _ = try await AppCore.run { try $0.saveDraft(draft: draft) }
                show("Als Entwurf gespeichert")
            } catch { show(error.text) }
            await refreshNow()
        }
    }

    func closeCompose() {
        guard case .compose = screen else { return }
        withAnimation(Motion.spec) {
            _ = stack.popLast()
            if stack.isEmpty { stack = [.home] }
        }
    }

    // ---------------------------------------------------------------- Konten

    func addDemo() {
        Task {
            await AppCore.quiet("Beispiel") { try $0.addDemoAccount() }
            await refreshNow()
            stack = [.home]
            startLoops()
        }
    }

    func accountAdded() {
        Task {
            await refreshNow()
            withAnimation(Motion.spec) { stack = [.home] }
            startLoops()
            sync()
        }
    }

    func removeAccount(_ id: Int64) {
        Task {
            do { try await AppCore.run { try $0.removeAccount(accountId: id) } } catch { show(error.text) }
            await refreshNow()
            if accounts.isEmpty { stack = [.welcome] }
        }
    }

    // ---------------------------------------------------------------- Deep Thought

    /// Deep Thought im Vollbild (Gespräch und Rückfragen: BigThoughtModel).
    func openBigThought() { go(.bigThought) }

    /// Das Spiel „Keine Panik“ (hochkant, Finger steuert).
    func openGame(demo: Bool = false) {
        let g = GameModel(spec: AppCore.engine.game(), demo: demo)
        g.onClose = { [weak self] in Task { @MainActor in self?.back() } }
        go(.game(g))
    }

    // ---------------------------------------------------------------- Kalender

    /// Wird nach jeder Änderung erhöht, damit Monatsansicht und Agenda neu laden.
    @Published var calendarVersion = 0
    /// Ein Termin einer Serie wurde angetippt: erst fragen, ob nur dieser oder die ganze Serie.
    @Published var seriesQuestion: CalendarEvent?
    /// Beginn des zuletzt angetippten Termins: beim Löschen einer Serie ist dieser Tag schon ausgewählt.
    var tappedStart: Int64 = 0

    func calendarChanged() { calendarVersion += 1 }

    func openCalendar() {
        if screen == .calendar { return }
        go(.calendar)
    }

    func openEvent(_ ev: CalendarEvent) {
        tappedStart = ev.start
        if ev.series { seriesQuestion = ev } else { loadEvent("Termin ließ sich nicht öffnen") { try $0.editEvent(eventId: ev.id) } }
    }

    func openOccurrence(_ ev: CalendarEvent, whole: Bool) {
        seriesQuestion = nil
        loadEvent("Termin ließ sich nicht öffnen") { try (whole ? $0.editSeries(eventId: ev.id) : $0.editOccurrence(eventId: ev.id, start: ev.start)) }
    }

    /// Neuer Termin; start 0 heißt: nächste volle Stunde.
    func newEvent(start: Int64) { loadEvent("Neuer Termin ging nicht") { try $0.newEvent(start: start) } }

    /// Termin aus einer Mail (Terminfrage „Anpassen“ oder Menü): Betreff als Titel, erkanntes Datum.
    func eventFromMessage(_ id: Int64, draft: EventDraft? = nil) {
        if let draft { go(.event(EventBox(draft, hintMessage: id))); return }
        Task {
            do {
                let d = try await AppCore.run { try $0.eventFromMessage(messageId: id) }
                go(.event(EventBox(d, hintMessage: id)))
            } catch { show(error.text.isEmpty ? "Termin aus Mail ging nicht" : error.text) }
        }
    }

    private func loadEvent(_ fail: String, _ work: @escaping (MailEngine) throws -> EventDraft) {
        Task {
            do {
                let d = try await AppCore.run(work)
                go(.event(EventBox(d)))
            } catch { show(error.text.isEmpty ? fail : error.text) }
        }
    }

    // ---------------------------------------------------------------- KI-Aufräumen

    /// Ob gerade eine KI eingeschaltet und eingerichtet ist (dann gibt es den Funken und das Aufräumen).
    @Published var aiReady = false
    /// Gelegentlicher Vorschlag, was sich aufzuräumen lohnt (nil = keiner).
    @Published var cleanupHint: CleanupHint?
    /// Anhänge ablegen (FilingView.swift): leise Zeile über der Liste, leer wenn nichts zu tun ist.
    @Published var filingHint = ""
    /// Zählt hoch, wenn etwas abgelegt wurde (Ablage-Seite und Lesefenster laden dann neu).
    @Published var filingVersion = 0
    /// Die Anmeldung bei Google Drive läuft im Browser.
    @Published var driveWaiting = false
    var filingRunning = false
    /// Das letzte Aufräumen, solange es sich zurücknehmen lässt.
    @Published var cleanupLast = CleanupLast(count: 0, label: "")

    func refreshCleanup() async {
        let demo = options.demo
        guard case let (ready, hint, last)? = await AppCore.quiet("Aufräumen", { e in
            // Das Beispielkonto zeigt das Aufräumen auch ohne verbundene KI (mit Beispielvorschlägen).
            (e.aiSetup().ready || (demo && e.settings().aiEnabled), e.cleanupHint(), e.cleanupLast())
        }) else { return }
        aiReady = ready
        cleanupHint = ready && !hint.key.isEmpty ? hint : nil
        cleanupLast = last
    }

    func openCleanup(_ hint: CleanupHint? = nil) {
        if !aiReady { show("Aufräumen geht nur mit eingeschalteter KI (Einstellungen, „KI und Deep Thought“)."); return }
        go(.cleanup(hint?.from ?? 0, hint?.to ?? 0))
    }

    func dismissCleanupHint() {
        cleanupHint = nil
        Task { await AppCore.quiet("Aufräumen") { try $0.cleanupHintDismiss() } }
    }

    func applyCleanup(_ choices: [CleanupChoice]) {
        if case .cleanup = screen { withAnimation(Motion.spec) { _ = stack.popLast() } }
        if choices.isEmpty { return }
        Task {
            do {
                let o = try await AppCore.run { try $0.cleanupApply(choices: choices) }
                cleanupHint = nil
                show(o.message, action: "Rückgängig") { [weak self] in self?.undoCleanup() }
                schedulePush(Double(o.undoSeconds))
                await refreshNow()
            } catch { show(error.text.isEmpty ? "Das Aufräumen hat nicht geklappt" : error.text) }
            await refreshCleanup()
        }
    }

    /// Das letzte Aufräumen zurücknehmen. Was der Server schon bewegt hat, wird nach einem Abgleich gesucht.
    func undoCleanup() {
        Task {
            var back: CleanupUndone
            do { back = try await AppCore.run { try $0.cleanupUndo() } }
            catch { show(error.text.isEmpty ? "Ließ sich nicht zurücknehmen" : error.text); return }
            if back.missing > 0 {
                show("Hole die Mails zurück …")
                await AppCore.quiet("Aufräumen") { e in _ = e.flushChanges(); _ = e.syncAll() }
                if let again = await AppCore.quiet("Aufräumen", { try $0.cleanupUndo() }) {
                    let n = back.restored + again.restored
                    back = CleanupUndone(restored: n, missing: again.missing,
                                         message: again.missing == 0 ? "\(n) Mails wieder an ihrem Platz" : "\(n) Mails wieder an ihrem Platz, \(again.missing) noch nicht gefunden")
                }
            }
            show(back.message)
            await refreshNow()
        }
    }

    // ---------------------------------------------------------------- Postausgang

    @Published var outbox: [OutboxEntry] = []

    func loadOutbox() async {
        outbox = (await AppCore.quiet("Postausgang") { $0.outbox() }) ?? []
    }

    func openOutbox() {
        Task { await loadOutbox() }
        go(.outbox)
    }

    /// Geplant = „Später senden“, ohne Fehler. Alles andere (Bedenkzeit, gescheitert) ist Postausgang.
    static func isPlanned(_ e: OutboxEntry) -> Bool { !e.undo && e.error.isEmpty }
    var plannedMails: [OutboxEntry] { outbox.filter { Self.isPlanned($0) } }
    var waitingMails: [OutboxEntry] { outbox.filter { !Self.isPlanned($0) } }

    func openPlanned() {
        Task { await loadOutbox() }
        go(.planned)
    }
}


/// Merkt, ob gerade WLAN (nicht teuer, nicht eingeschränkt) da ist; Vorladen nur dann.
final class NetWatch {
    static let shared = NetWatch()
    private let monitor = NWPathMonitor()
    private(set) var unmetered = false
    private(set) var online = true
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.online = path.status == .satisfied
            self?.unmetered = path.status == .satisfied && !path.isExpensive && !path.isConstrained
        }
        monitor.start(queue: DispatchQueue(label: "mail42.netwatch"))
    }
}
