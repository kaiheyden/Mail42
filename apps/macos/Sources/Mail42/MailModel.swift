import AppKit
import SwiftUI

/// Eine Zeile der Nachrichtenliste. Die Daten kommen fertig aus dem Kern.
struct MailRow: Identifiable, Equatable {
    var row: MessageRow
    var unread: Bool
    var flagged: Bool
    /// So viele Mails gehören zu dieser Unterhaltung (nur bei der neuesten gezeigt).
    var threadCount = 0
    /// Ältere Mail einer Unterhaltung: eingerückt unter der neuesten.
    var threadChild = false

    var id: Int64 { row.id }

    init(_ row: MessageRow) {
        self.row = row
        unread = row.unread
        flagged = row.flagged
    }
}

struct MailGroup: Identifiable {
    let id: String
    let title: String
    var rows: [MailRow]
}

/// Postfachansicht: Liste links, Lesebereich rechts (wie Mac Mail). Entspricht MailView.xaml.cs.
@MainActor
final class MailListModel: ObservableObject {
    @Published var key = "all-inboxes"
    @Published var title = ""
    @Published var filter = "everything"
    /// Frei wählbare Filter-Chips über der Liste (Kai, 05.12.2026; Regeln und Zuordnung macht der Kern).
    @Published var chips: [ListChip] = []
    /// Gewählter Chip; nil = „Alle“ (bzw. Fokus/Sonstige über `filter`).
    @Published var chip: String?
    /// „Filter oben bestimmen“ ist offen; `chipEditorIds` = markierte Mails für einen neuen Filter.
    @Published var chipEditor = false
    var chipEditorIds: [Int64] = []
    /// Nach Wochen gruppieren (UiState „week_groups“, Standard an) und eingeklappte Wochen („weeks_closed“).
    @Published var weekGroups = true
    @Published var closedWeeks: Set<String> = []
    /// KI-Zeilen statt der Vorschau (Kai: Liste mit KI vereinfacht, Pro-Schalter „ai_list“).
    @Published var aiLines: [Int64: String] = [:]
    private var aiLinesTask: Task<Void, Never>?
    /// Vorgeladene Mails (Id und hell/dunkel), damit sie sich ohne Warten öffnen (wie Android).
    var prepared: [String: MessageDetail] = [:]
    private var preloadTask: Task<Void, Never>?
    @Published var groups: [MailGroup] = []
    @Published var selection: Set<Int64> = []
    /// Mails, die gerade gelöscht werden und dabei in Pixelstaub zerfallen (nur im Panik-Modus).
    @Published var dissolving: Set<Int64> = []
    /// Markier-Modus: ein Klick auf das Handtuch vorn an einer Mail startet ihn, ab dann sammelt jeder
    /// weitere Klick aufs Handtuch Mails ein. Ein normaler Klick auf eine Mail beendet ihn wieder.
    @Published var marking = false
    var isMarking: Bool { marking || selection.count >= 2 }
    @Published var countLabel = ""
    /// Zahl der ungelesenen Mails im offenen Ordner (für die schwarze Leiste und den Reiter „Ungelesen“).
    @Published var unreadCount = 0
    @Published var emptyLabel = "Keine Nachrichten"
    @Published var busy = false
    @Published var sort: String
    @Published var threads: Bool
    @Published var previewLines: Int
    /// Kompakte Liste: aufgeklappte Mails (mehr Vorschau, ohne sie zu öffnen).
    @Published var expandedRows: Set<Int64> = []
    /// Nur für Bildschirmfotos: Zeile, die so tut, als stünde der Mauszeiger darüber.
    @Published var testHover: Int64 = 0
    /// Fokus-Posteingang: Newsletter und Werbung (vom Kern gekennzeichnet) stehen unter „Sonstige“.
    @Published var focus: Bool
    @Published var otherCount = 0
    /// Liste in Teilen (Tempo-Runde 3): so viele Zeilen sind geladen, die Stufen wie auf Android.
    static let steps = [300, 900, 2700, 5000]
    private(set) var loadedLimit = 300
    /// Ist die ganze Liste geladen? Sonst kommen die Zahlen an den Reitern aus `listCounts`.
    private(set) var complete = true
    private var counts: ListCounts?
    private var loadingMore = false

    /// Beim Scrollen ans Ende: die nächste Stufe laden.
    func loadMore() {
        guard !complete, !loadingMore, let next = Self.steps.first(where: { $0 > loadedLimit }) else { return }
        loadingMore = true
        loadedLimit = next
        Task {
            await refresh()
            loadingMore = false
        }
    }

    /// Alles laden (für „Alle markieren“).
    func loadAll() async {
        guard !complete else { return }
        loadedLimit = Self.steps.last!
        await refresh()
    }
    /// Kai, 13.12.2026: außer „Alle“ ist jeder Reiter abwählbar, auch Fokus und Sonstige (UiState "0" = aus).
    @Published var tabFocus: Bool
    /// „Zeigen“-Filter, die als feste Reiter angeheftet sind (Kai, 13.12.2026), z. B. ["unread"].
    @Published var pinnedShows: [String] = []
    @Published var tabOther: Bool
    /// Kai, 12.12.2026: ein Konto hat eigene Adressen gewählt (Familienpostfach), dann gibt es „An mich“.
    @Published var hasMine = false
    /// „Zeigen“ im Sortiermenü (Kai, 12.12.2026, wie Android): "" alle, "unread", "flagged", "attach", "tome".
    @Published var show = ""
    /// Läuft gerade die Suche auf dem Server (ältere Mails ohne gespeicherten Text)?
    @Published var serverSearching = false
    private var serverSearchTask: Task<Void, Never>?

    static let showTitles: [(id: String, title: String)] = [
        ("", "Alle"), ("unread", "Ungelesen"), ("flagged", "Markiert"), ("attach", "Mit Anhang"), ("tome", "An mich"),
        ("pinned", "Angeheftet"),
    ]

    /// Kai, 14.12.2026: Ist der Reiter „Angeheftet“ fest eingeblendet, stehen angeheftete Mails nur dort.
    var pinnedApart: Bool { pinnedShows.contains("pinned") }

    func setShow(_ value: String) {
        show = value
        // Ein „Zeigen“-Reiter steht für sich: er gilt über alle Mails, nicht nur innerhalb von Fokus oder einem Filter.
        if !value.isEmpty { chip = nil; filter = "everything" }
        showItems()
    }

    /// Nach kurzer Pause auch auf dem Server suchen (ab 3 Zeichen); bei Treffern die Liste neu laden.
    func searchServerLater(_ text: String) {
        serverSearchTask?.cancel()
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 3 else { serverSearching = false; return }
        serverSearchTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            serverSearching = true
            let found = (try? await AppCore.run { try $0.searchServer(text: query) }) ?? 0
            if Task.isCancelled { return }
            serverSearching = false
            if found > 0 { await refresh() }
        }
    }
    @Published var listWidth: Double
    /// Höhe der Liste, wenn der Lesebereich darunter liegt.
    var listHeight: Double = 320
    /// Ordner zum Verschieben, je Konto.
    @Published var moveTargets: [Int64: [SidebarItem]] = [:]

    let reader = ReaderModel()

    private(set) var all: [MailRow] = []
    /// Firmenlogos der Absender (BIMI) je Mail; nur mit der Pro-Einstellung „Firmenlogos der Absender“.
    @Published var logos: [Int64: NSImage] = [:]
    private var logoFiles: [String: NSImage] = [:]
    private var logoBusy = false
    /// Die angezeigten Mails in der Reihenfolge der Liste.
    private(set) var items: [MailRow] = [] { didSet { itemIds = items.map(\.id) } }
    /// Reihenfolge der sichtbaren Mails (für das weiche Nachrücken der Liste). Einmal je Änderung
    /// gerechnet, nicht bei jedem Aufbau der Liste.
    private(set) var itemIds: [Int64] = []
    /// Weiches Aufrücken der Liste, wenn Mails verschwinden (Löschen, Archivieren, Verschieben).
    static let closeUp = Animation.spring(response: 0.42, dampingFraction: 0.92)
    /// Zählt Entfernen-Vorgänge; nur dann gleitet die Liste weich nach (nicht beim Nachladen).
    private(set) var closeUpTick = 0
    private var search: String?
    var searching: Bool { search != nil }
    /// Suchfeld über der Liste: sucht nur in diesem Ordner.
    @Published var localSearch = ""
    private var localSearchTask: Task<Void, Never>?

    /// Suche „Hier“ oder „Überall“ (voreingestellt, alle Ordner aller Konten), Papierkorb und Spam nur auf Wunsch
    /// (Kai, 13.12.2026, wie Android).
    @Published var searchEverywhere = true
    @Published var searchTrash = false
    /// Aktueller Suchtext (Titelleiste oder Feld über der Liste).
    var searchText: String { search ?? "" }
    private var everywhereActive: Bool { search != nil && (searchEverywhere || key.hasPrefix("everything")) }

    func setSearchScope(everywhere: Bool, trash: Bool) {
        searchEverywhere = everywhere
        searchTrash = trash
        aiResult = nil
        aiReasons = [:]
        // Suchfeld bleibt offen, damit man direkt weitertippen kann.
        if AppModel.shared.searchArmed && AppModel.shared.searchText.isEmpty { AppModel.shared.focusSearch += 1 }
        if !AppModel.shared.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            AppModel.shared.rescopeSearch()
            return
        }
        Task { await refresh(replaceSelection: true, rebuild: true) }
    }

    /// „Mit KI suchen“: Ergebnis zur Frage, solange der Suchtext gleich bleibt. Treffer stehen oben mit Grund.
    @Published var aiResult: AiSearchResult?
    @Published var aiReasons: [Int64: String] = [:]
    @Published var aiSearching = false
    private var aiQuery = ""

    func aiSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3, !aiSearching else { return }
        aiQuery = q
        aiSearching = true
        aiResult = nil
        aiReasons = [:]
        let trash = searchTrash
        AppModel.shared.aiWorking = true
        Task {
            defer { aiSearching = false; AppModel.shared.aiWorking = false }
            do {
                let res = try await AppCore.run { try $0.aiSearch(question: q, withTrash: trash) }
                guard searchText.trimmingCharacters(in: .whitespaces) == q else { return }
                aiResult = res
                aiReasons = Dictionary(res.hits.map { ($0.row.id, $0.reason) }, uniquingKeysWith: { a, _ in a })
                closeUpTick += 1
                withAnimation(animationsEnabled ? Self.closeUp : nil) { showItems(keep: []) }
            } catch {
                Log.write("Mit KI suchen: \(error.text)")
                AppModel.shared.showMessage(error.text)
            }
        }
    }

    /// Text im Suchfeld der Liste hat sich geändert: kurz warten (Tippen), dann suchen.
    func localSearchChanged() {
        localSearchTask?.cancel()
        let text = localSearch.trimmingCharacters(in: .whitespaces)
        localSearchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            search = text.isEmpty ? nil : text
            if text != aiQuery { aiResult = nil; aiReasons = [:] }
            searchServerLater(text)
            if search == nil {
                withAttachment = false
                period = ""; periodTitle = ""; searchSender = ""; searchAccountTitle = ""
                searchAccount = 0
            }
            await refresh(replaceSelection: true, rebuild: true)
        }
    }

    // Suche eingrenzen (nur in der Trefferliste): wird an den Suchtext gehängt, so wie der Kern ihn versteht.
    @Published var withAttachment = false
    @Published var period = ""
    @Published var periodTitle = ""
    @Published var searchSender = ""
    @Published var searchAccount: Int64 = 0
    @Published var searchAccountTitle = ""

    private var searchWithFilters: String? {
        guard var query = search else { return nil }
        if withAttachment { query += " hat:anhang" }
        if !period.isEmpty { query += " seit:" + period }
        if searchAccount != 0 { query += " konto:\(searchAccount)" }
        if !searchSender.isEmpty { query += " von:\"" + searchSender.replacingOccurrences(of: "\"", with: "") + "\"" }
        return query
    }

    /// Eine Eingrenzung der Suche hat sich geändert.
    func searchFiltersChanged() {
        Task { await refresh(replaceSelection: true, rebuild: true) }
    }

    /// Die häufigsten Absender unter den Treffern (für „Absender“).
    var topSenders: [String] {
        var counts: [String: Int] = [:]
        for row in all { counts[row.row.sender, default: 0] += 1 }
        var names = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(10).map(\.key)
        if !searchSender.isEmpty && !names.contains(searchSender) { names.insert(searchSender, at: 0) }
        return names
    }
    private var loadVersion = 0
    private var anchor: Int64?
    private var markReadTask: Task<Void, Never>?

    static let minListWidth = 260.0
    static let minReaderWidth = 440.0
    static let minListHeight = 140.0
    static let minReaderHeight = 200.0

    init() {
        let e = AppCore.engine!
        let savedSort = e.uiState(key: "sort")
        sort = savedSort.isEmpty ? "newest" : savedSort
        threads = e.uiState(key: "threads") == "1"
        focus = e.uiState(key: "focus") != "0"
        tabFocus = e.uiState(key: "tab_focus") != "0"
        tabOther = e.uiState(key: "tab_other") != "0"
        pinnedShows = e.uiState(key: "tab_pins").split(separator: ",").map(String.init)
        if let lines = Int(e.uiState(key: "preview_lines")), (0...3).contains(lines) { previewLines = lines } else { previewLines = 1 }
        let standard = e.theme(dark: false).metrics.listWidth
        if let saved = Double(e.uiState(key: "list_width")), saved >= Self.minListWidth { listWidth = saved } else { listWidth = standard }
        if let saved = Double(e.uiState(key: "list_height")), saved >= Self.minListHeight { listHeight = saved }
        reader.onAction = { [weak self] action in Task { await self?.run(action) } }
        chips = (try? e.listChips()) ?? []
        weekGroups = e.uiState(key: "week_groups") != "0"
        closedWeeks = Set(e.uiState(key: "weeks_closed").split(separator: ",").map(String.init))
    }

    func setWeekGroups(_ on: Bool) {
        weekGroups = on
        Task { await AppCore.quiet("Wochen") { try $0.setUiState(key: "week_groups", value: on ? "1" : "0") } }
        showItems()
    }

    /// Eine Woche ein- oder ausklappen (Schlüssel wie „2026-47“).
    func toggleWeek(_ key: String) {
        if closedWeeks.contains(key) { closedWeeks.remove(key) } else { closedWeeks.insert(key) }
        let value = closedWeeks.sorted().suffix(60).joined(separator: ",")
        Task { await AppCore.quiet("Wochen") { try $0.setUiState(key: "weeks_closed", value: value) } }
    }

    /// „W:2026-48|Diese Woche“: Schlüssel der Woche (ISO) und die leise Überschrift dazu (wie Android).
    static func weekSection(_ ts: Int64, now: Date = Date()) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.locale = Locale(identifier: "de_DE")
        let day = Date(timeIntervalSince1970: TimeInterval(ts))
        let week = cal.component(.weekOfYear, from: day)
        let year = cal.component(.yearForWeekOfYear, from: day)
        let monday = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? day
        let thisMonday = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let weeksAgo = Int((thisMonday.timeIntervalSince(monday) / (7 * 86_400)).rounded())
        let label: String
        if weeksAgo <= 0 {
            label = "Diese Woche"
        } else if weeksAgo == 1 {
            label = "Letzte Woche"
        } else {
            let sunday = cal.date(byAdding: .day, value: 6, to: monday) ?? monday
            let f = DateFormatter()
            f.locale = Locale(identifier: "de_DE")
            f.dateFormat = "d. MMM"
            let sameMonth = cal.component(.month, from: monday) == cal.component(.month, from: sunday)
            let from = sameMonth ? "\(cal.component(.day, from: monday))." : f.string(from: monday)
            let thisYear = cal.component(.year, from: now)
            let y = cal.component(.year, from: monday)
            label = "KW \(week) · \(from)–\(f.string(from: sunday))" + (y != thisYear ? " \(y)" : "")
        }
        return "W:\(year)-\(week)|\(label)"
    }

    /// Gemerkte KI-Zeilen sofort, fehlende für die obersten Mails im Hintergrund (je 20 in einem Aufruf).
    func loadAiLines() {
        guard AppModel.shared.aiList, AppModel.shared.settings.aiEnabled else { return }
        aiLinesTask?.cancel()
        let ids = Array(all.prefix(300).map(\.id))
        aiLinesTask = Task { [weak self] in
            if let known = try? await AppCore.run({ try $0.aiListLines(ids: ids, fetchMissing: false) }) {
                for l in known { self?.aiLines[l.id] = l.text }
            }
            let missing = ids.prefix(60).filter { self?.aiLines[$0] == nil }
            var start = 0
            while start < missing.count {
                if Task.isCancelled { return }
                let batch = Array(missing[start..<min(start + 20, missing.count)])
                start += 20
                guard let got = try? await AppCore.run({ try $0.aiListLines(ids: batch, fetchMissing: true) }), !got.isEmpty else { break }
                for l in got { self?.aiLines[l.id] = l.text }
            }
        }
    }

    var selectedRows: [MailRow] { items.filter { selection.contains($0.id) } }

    /// Ordner für „Verschieben nach“ im Lesebereich: die des Kontos der ersten gewählten Mail.
    var moveTargetsForSelection: [SidebarItem] {
        guard let first = items.first(where: { selection.contains($0.id) }) else { return [] }
        return moveTargets[first.row.accountId] ?? []
    }

    // ---------- Laden ----------

    /// Postfach zeigen. `search` kommt aus dem Suchfeld der Titelleiste.
    func load(_ key: String, select: Int64 = 0, search: String? = nil) async {
        let other = key != self.key
        if other {
            filter = "everything"
            chip = nil
            localSearchTask?.cancel()
            localSearch = ""
        }
        self.key = key
        self.search = (search?.isEmpty ?? true) ? nil : search
        if self.search != aiQuery { aiResult = nil; aiReasons = [:] }
        if self.search == nil && !localSearch.trimmingCharacters(in: .whitespaces).isEmpty {
            self.search = localSearch.trimmingCharacters(in: .whitespaces)
        }
        if self.search == nil {
            withAttachment = false
            period = ""; periodTitle = ""; searchSender = ""; searchAccountTitle = ""
            searchAccount = 0
        }
        title = await AppCore.quiet("Titel") { $0.mailboxTitle(mailboxKey: key) } ?? ""
        // Anderes Postfach: Auswahl nicht mitnehmen und die Liste auf jeden Fall neu aufbauen.
        await refresh(select: select, replaceSelection: other, rebuild: other)
    }

    /// Liste neu laden. Die Auswahl bleibt, außer es wird eine bestimmte Mail verlangt.
    func refresh(select: Int64 = 0, replaceSelection: Bool = false, rebuild: Bool = false) async {
        loadVersion += 1
        let version = loadVersion
        // Suche „Überall“: alle Ordner aller Konten, mit Papierkorb und Spam nur auf Wunsch.
        let key = everywhereActive ? (searchTrash ? "everything-trash" : "everything") : self.key
        let search = searchWithFilters
        do {
            // Tempo-Basis (14.12.2026): Bei neuem Postfach oder neuer Suche zuerst die neuesten 200 zeigen,
            // dann die ganze Liste. Beim Auffrischen derselben Liste nicht, sonst springt sie.
            // Tempo-Runde 3 (17.12.2026, wie Android): Die Liste kommt in Teilen. Zuerst 300 Zeilen, beim
            // Scrollen ans Ende 900, 2700, dann alle (5000). Auffrischen lädt nur, was schon geladen war.
            // Andere Sortierung als „Neueste“ braucht alle Zeilen.
            if rebuild { loadedLimit = Self.steps[0] }
            if sort != "newest" { loadedLimit = Self.steps.last! }
            let limit = loadedLimit
            let rows: [MessageRow]
            if limit >= Self.steps.last! {
                rows = try await AppCore.run { try $0.messages(mailboxKey: key, search: search) }
            } else {
                rows = try await AppCore.run { try $0.messagesFirst(mailboxKey: key, search: search, limit: UInt32(limit)) }
            }
            if version != loadVersion { return }
            complete = limit >= Self.steps.last! || rows.count < limit
            if complete {
                counts = nil
            } else {
                counts = await AppCore.quiet("Listenzahlen") { try $0.listCounts(mailboxKey: key, search: search) }
                if version != loadVersion { return }
            }
            let keep: Set<Int64> = select != 0 || replaceSelection ? [select] : selection
            // Hat sich nichts geändert (häufig nach einem Abgleich), bleibt die Liste, wie sie ist.
            let same = !rebuild && rows.count == all.count && zip(rows, all).allSatisfy { Self.sameRow($0, $1) }
            if same {
                if keep != selection { self.select(ids: keep) }
                return
            }
            all = rows.map(MailRow.init)
            loadLogos()
            preload()
            loadAiLines()
            await loadMoveTargets()
            await loadMenuNames()
            showItems(keep: keep)
        } catch {
            Log.write("Liste: \(error.text)")
            countLabel = error.text
        }
    }

    /// Logos zu den sichtbaren Mails im Hintergrund holen (der Kern lädt fehlende aus dem Netz).
    func loadLogos(extra: [Int64] = []) {
        guard AppModel.shared.senderLogos, !logoBusy else { return }
        let ids = Array(Set(all.prefix(400).map(\.id) + extra)).filter { logos[$0] == nil }
        if ids.isEmpty { return }
        logoBusy = true
        Task {
            let found = await AppCore.quiet("Firmenlogos") { $0.senderLogos(messageIds: ids) } ?? []
            var add: [Int64: NSImage] = [:]
            for l in found {
                if logoFiles[l.path] == nil, let img = NSImage(contentsOfFile: l.path) { logoFiles[l.path] = img }
                if let img = logoFiles[l.path] { add[l.messageId] = img }
            }
            if !add.isEmpty { logos.merge(add) { $1 } }
            logoBusy = false
        }
    }

    /// Die obersten 20 Mails leise vorbereiten (Inhalt holen und aufbereiten), eine nach der anderen.
    private func preload() {
        if LaunchOptions.current.view != nil { return }
        preloadTask?.cancel()
        let dark = AppModel.shared.isDark
        let wanted = items.isEmpty ? Array(all.prefix(20).map(\.id)) : Array(items.prefix(20).map(\.id))
        preloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000) // erst die Liste zeigen und ruhig scrollen lassen
            for id in wanted {
                if Task.isCancelled { return }
                let key = "\(id):\(dark)"
                if self?.prepared[key] != nil { continue }
                if let d = try? await AppCore.run({ try $0.message(messageId: id, dark: dark) }) {
                    self?.prepared[key] = d
                }
            }
            guard let self else { return }
            if self.prepared.count > 80 {
                for k in self.prepared.keys where !wanted.contains(where: { k.hasPrefix("\($0):") }) { self.prepared.removeValue(forKey: k) }
            }
        }
    }

    /// Vorbereitete Fassung holen und vergessen (sie gilt nach dem Öffnen nicht mehr).
    func takePrepared(_ id: Int64, dark: Bool) -> MessageDetail? {
        let d = prepared["\(id):\(dark)"]
        prepared.removeValue(forKey: "\(id):true")
        prepared.removeValue(forKey: "\(id):false")
        return d
    }

    // ---------- Filter-Chips ----------

    func loadChips() {
        chips = (try? AppCore.engine.listChips()) ?? []
        if let c = chip, !chips.contains(where: { $0.id == c && $0.visible }) { chip = nil }
    }

    func setChip(_ id: String?) {
        chip = id
        // Kai, 14.12.2026: Reiter schließen sich gegenseitig aus, ein „Zeigen“-Reiter (Angeheftet, Ungelesen …) geht dann aus.
        show = ""
        showItems()
    }

    func saveChips(_ list: [ListChip]) async {
        chips = list
        _ = await AppCore.quiet("Filter") { try $0.saveChips(chips: list) }
        loadChips()
        await refresh(rebuild: true)
    }

    func addChip(name: String, senders: [String], keywords: [String], ids: [Int64]) async {
        let mails = Array(Set(all.filter { ids.contains($0.id) }.map(\.row.senderEmail).filter { !$0.isEmpty }))
        do {
            let c = try await AppCore.run { e -> ListChip in
                let c = try e.addChip(name: name, senders: senders, keywords: keywords)
                for m in mails { _ = try? e.chipSender(chipId: c.id, senderEmail: m, include: true) }
                return c
            }
            AppModel.shared.showToast("Filter „\(c.name)“ angelegt")
        } catch {
            AppModel.shared.showToast(error.text, seconds: 4)
        }
        clearSelection()
        loadChips()
        await refresh(rebuild: true)
    }

    /// Absender der Mails in einen Chip aufnehmen oder dort nicht mehr zeigen.
    func chipSenders(_ chipId: String, _ rows: [MailRow], include: Bool) async {
        let mails = Array(Set(rows.map(\.row.senderEmail).filter { !$0.isEmpty }))
        let name = chips.first(where: { $0.id == chipId })?.name ?? ""
        var keys: [String] = []
        for m in mails {
            if let k = try? await AppCore.run({ try $0.chipSender(chipId: chipId, senderEmail: m, include: include) }), !keys.contains(k) { keys.append(k) }
        }
        if !keys.isEmpty {
            let who = keys.joined(separator: ", ")
            AppModel.shared.showToast(include ? "\(who) kommt in „\(name)“" : "\(who) nicht mehr in „\(name)“")
        }
        clearSelection()
        loadChips()
        await refresh(rebuild: true)
    }

    /// Wie im Kern: „Heute“, „Gestern“, „Diese Woche“, „Früher“.
    static func dateGroup(_ ts: Int64, now: Date) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(ts)))
        let days = cal.dateComponents([.day], from: day, to: cal.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Heute"
        case 1: return "Gestern"
        case 2...6: return "Diese Woche"
        default: return "Früher"
        }
    }

    private static func sameRow(_ r: MessageRow, _ i: MailRow) -> Bool {
        r.id == i.id && r.unread == i.unread && r.flagged == i.flagged && r.answered == i.row.answered
            && r.section == i.row.section && r.dateLabel == i.row.dateLabel && r.important == i.row.important && r.bulk == i.row.bulk
            && r.categories.map(\.name) == i.row.categories.map(\.name)
            && r.workState == i.row.workState && r.handler == i.row.handler && r.handledByMe == i.row.handledByMe
            && r.pinned == i.row.pinned && r.chips == i.row.chips && r.preview == i.row.preview
    }

    private func loadMoveTargets() async {
        var firstOfAccount: [Int64: Int64] = [:]
        for r in all where firstOfAccount[r.row.accountId] == nil { firstOfAccount[r.row.accountId] = r.id }
        var result = moveTargets
        for (account, message) in firstOfAccount where result[account] == nil {
            if let t = try? await AppCore.run({ try $0.moveTargets(messageId: message) }) { result[account] = t }
        }
        moveTargets = result
    }

    /// Liste nach dem gewählten Filter (Alle, Ungelesen, Wichtig) und in Gruppen anzeigen.
    func showItems(keep: Set<Int64>? = nil) {
        let keep = keep ?? selection
        var list: [MailRow]
        // Fokus-Posteingang: Der Kern kennzeichnet Newsletter und Werbung, sie liegen unter „Sonstige“.
        // Nur teilweise geladen: die Zahl für „Sonstige“ kommt vom Kern (ohne angeheftete, wie `bulk`).
        let other = counts.map { Int($0.bulk) } ?? all.filter(\.row.bulk).count
        otherCount = other
        if filter == "other" && other == 0 { filter = "all" }
        if (filter == "all" && !tabFocus) || (filter == "other" && !tabOther) { filter = "everything" }
        hasMine = AppCore.engine.hasMyAddresses()
        if filter == "tome" && !hasMine { filter = "all" }
        if show == "tome" && !hasMine { show = "" }
        // Bei der Suche „Überall“ gelten Reiter und Filter nicht (alles zeigen, was passt).
        switch everywhereActive ? "everything" : (chip ?? filter) {
        case "tome": list = all.filter(\.row.toMe)
        case "unread": list = all.filter(\.unread)
        case "important": list = all.filter(\.row.important)
        case "other": list = all.filter(\.row.bulk)
        case "everything": list = all
        case "all": list = other > 0 ? all.filter { !$0.row.bulk } : all
        default:
            let c = chip ?? ""
            list = all.filter { $0.row.chips.contains(c) }
        }
        switch show {
        case "unread": list = list.filter(\.unread)
        case "flagged": list = list.filter { $0.row.flagged || $0.row.pinned }
        case "attach": list = list.filter(\.row.hasAttachments)
        case "tome": list = list.filter(\.row.toMe)
        case "pinned": list = list.filter(\.row.pinned)
        default:
            if pinnedApart && !everywhereActive { list = list.filter { !$0.row.pinned } }
        }
        var section: (MailRow) -> String = { $0.row.section }
        // Nur „Fokus“ teilt in „Wichtig“, Datum und „Newsletter und Werbung“. „Alle“, „Ungelesen“ und
        // „Wichtig“ zeigen jede Mail schlicht nach Datum, damit nichts in einem eigenen Bereich verschwindet.
        let focusView = chip == nil && filter == "all" && other > 0
        let coreSections: Set<String> = ["Wichtig", "Newsletter und Werbung", "Braucht dich", "Alles andere"]
        if !focusView && search == nil && list.contains(where: { coreSections.contains($0.row.section) }) {
            list.sort { $0.row.timestamp > $1.row.timestamp }
            let now = Date()
            section = { Self.dateGroup($0.row.timestamp, now: now) }
        }
        let collator: (String, String) -> Bool = { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        switch sort {
        case "oldest":
            list.reverse()
        case "sender":
            list.sort { $0.row.sender == $1.row.sender ? $0.row.timestamp > $1.row.timestamp : collator($0.row.sender, $1.row.sender) }
            section = { $0.row.sender }
        case "subject":
            list.sort {
                let a = Self.plainSubject($0.row.subject), b = Self.plainSubject($1.row.subject)
                return a.caseInsensitiveCompare(b) == .orderedSame ? $0.row.timestamp > $1.row.timestamp : collator(a, b)
            }
            section = { _ in "" }
        default:
            break
        }
        // Angeheftete Mails stehen oben (ohne Suche, nicht bei „Später“), darunter alles wie gehabt.
        if search == nil && key != "smart:snoozed" && list.contains(where: { $0.row.pinned }) {
            list = list.filter { $0.row.pinned } + list.filter { !$0.row.pinned }
            let inner = section
            section = { $0.row.pinned ? "Angeheftet" : inner($0) }
        }
        // Nach Wochen (Kai, wie Android): leise Überschriften, ältere Wochen lassen sich einklappen.
        if weekGroups && !focusView && search == nil && key != "smart:snoozed" && (sort == "newest" || sort == "oldest") {
            let now = Date()
            let inner = section
            section = { $0.row.pinned ? inner($0) : Self.weekSection($0.row.timestamp, now: now) }
        }
        if threads && (sort == "newest" || sort == "oldest") {
            (list, section) = Self.arrangeThreads(list, section: section)
        } else {
            for i in list.indices { list[i].threadCount = 0; list[i].threadChild = false }
        }
        // „Mit KI suchen“: die Treffer der KI oben, darunter alle übrigen Treffer.
        if let res = aiResult, search != nil, !res.hits.isEmpty {
            let hitIds = Set(res.hits.map(\.row.id))
            let hits = res.hits.map { MailRow($0.row) }
            list = hits + list.filter { !hitIds.contains($0.id) }
            for i in list.indices { list[i].threadCount = 0; list[i].threadChild = false }
            section = { hitIds.contains($0.id) ? "Mit KI gefunden" : "Alle Treffer" }
        }
        var built: [MailGroup] = []
        for row in list {
            let key = section(row)
            if built.last?.id != key {
                built.append(MailGroup(id: key, title: key.hasPrefix("W:") ? key : key.uppercased(), rows: []))
            }
            built[built.count - 1].rows.append(row)
        }
        // Gleiche Überschrift zweimal (Sortierung nach Betreff): eindeutig machen.
        var seen: [String: Int] = [:]
        for i in built.indices {
            let n = seen[built[i].id, default: 0]
            seen[built[i].id] = n + 1
            if n > 0 { built[i] = MailGroup(id: "\(built[i].id)#\(n)", title: built[i].title, rows: built[i].rows) }
        }
        items = list
        groups = built
        let unread = all.filter(\.unread).count
        let shownUnread = complete ? unread : max(unread, sidebarUnread() ?? 0)
        if unreadCount != shownUnread { unreadCount = shownUnread }
        if search != nil {
            countLabel = all.count == 1 ? "1 Treffer" : "\(all.count) Treffer"
        } else {
            countLabel = shownUnread > 0 ? "\(shownUnread) ungelesen" : ""
        }
        emptyLabel = search != nil ? "Keine Treffer"
            : (chip ?? filter) == "unread" ? "Alles gelesen"
            : (chip ?? filter) == "important" ? "Nichts Wichtiges"
            : chip != nil ? "Hier ist gerade nichts"
            : "Keine Nachrichten"
        select(ids: keep)
    }

    /// Betreff ohne „AW:“, „WG:“ und Ähnliches, damit ein Gespräch beim Sortieren zusammenbleibt.
    static func plainSubject(_ subject: String) -> String {
        var s = subject.trimmingCharacters(in: .whitespaces)
        while true {
            guard let cut = s.firstIndex(of: ":") else { return s }
            let length = s.distance(from: s.startIndex, to: cut)
            if length < 2 || length > 3 { return s }
            let prefix = s[..<cut].lowercased()
            if !["aw", "re", "wg", "fw", "fwd"].contains(prefix) { return s }
            s = String(s[s.index(after: cut)...]).trimmingCharacters(in: .whitespaces)
        }
    }

    /// Unterhaltungen bilden: Die neueste Mail bleibt an ihrem Platz und zeigt die Anzahl, die älteren
    /// Mails derselben Unterhaltung rücken eingerückt direkt darunter. Was zusammengehört, bestimmt der Kern:
    /// Mails, die aufeinander antworten (nicht bloß derselbe Betreff).
    private static func arrangeThreads(_ items: [MailRow], section: @escaping (MailRow) -> String) -> ([MailRow], (MailRow) -> String) {
        var threads: [String: Int] = [:]
        var order: [[MailRow]] = []
        for item in items {
            let key = item.row.threadId
            if !key.isEmpty, let index = threads[key] {
                order[index].append(item)
            } else {
                order.append([item])
                if !key.isEmpty { threads[key] = order.count - 1 }
            }
        }
        var result: [MailRow] = []
        var sections: [Int64: String] = [:]
        for thread in order {
            for (i, original) in thread.enumerated() {
                var item = original
                item.threadCount = thread.count
                item.threadChild = i > 0
                // Die ganze Unterhaltung steht in der Gruppe (Heute, Gestern …) ihrer ersten Mail.
                sections[item.id] = section(thread[0])
                result.append(item)
            }
        }
        return (result, { sections[$0.id] ?? section($0) })
    }

    // ---------- Ansicht ----------

    func setFilter(_ f: String) {
        guard f != filter || chip != nil || !show.isEmpty else { return }
        filter = f
        chip = nil
        show = ""
        showItems()
    }

    func setSort(_ s: String) {
        guard s != sort else { return }
        sort = s
        Task { await AppCore.quiet("Sortierung") { try $0.setUiState(key: "sort", value: s) } }
        showItems()
    }

    /// Einen „Zeigen“-Filter als festen Reiter anheften oder lösen.
    func togglePinShow(_ id: String) {
        withAnimation(Motion.soft) {
            if pinnedShows.contains(id) { pinnedShows.removeAll { $0 == id } } else { pinnedShows.append(id) }
        }
        if id == "pinned" { showItems() }
        let value = pinnedShows.joined(separator: ",")
        Task { await AppCore.quiet("Reiter") { try $0.setUiState(key: "tab_pins", value: value) } }
    }

    /// Reiter Fokus und Sonstige zeigen oder ausblenden.
    func setTabs(focus: Bool, other: Bool) async {
        tabFocus = focus
        tabOther = other
        await AppCore.quiet("Reiter") { e in
            try e.setUiState(key: "tab_focus", value: focus ? "1" : "0")
            try e.setUiState(key: "tab_other", value: other ? "1" : "0")
        }
        closeUpTick += 1
        withAnimation(animationsEnabled ? Self.closeUp : nil) { showItems() }
    }

    /// Fokus-Posteingang ein- oder ausschalten; der Kern sortiert, die Liste lädt neu.
    func setFocus(_ on: Bool) {
        focus = on
        let value = on ? "1" : "0"
        Task {
            await AppCore.quiet("Fokus-Posteingang") { try $0.setUiState(key: "focus", value: value) }
            await refresh(rebuild: true)
        }
    }

    func setThreads(_ on: Bool) {
        threads = on
        let value = on ? "1" : "0"
        Task { await AppCore.quiet("Unterhaltungen") { try $0.setUiState(key: "threads", value: value) } }
        showItems()
    }

    func setPreviewLines(_ n: Int) {
        previewLines = n
        Task { await AppCore.quiet("Vorschau") { try $0.setUiState(key: "preview_lines", value: String(n)) } }
    }

    func saveListHeight() {
        let value = String(Int(listHeight))
        Task { await AppCore.quiet("Listenhöhe") { try $0.setUiState(key: "list_height", value: value) } }
    }

    func saveListWidth() {
        let value = String(Int(listWidth))
        Task { await AppCore.quiet("Listenbreite") { try $0.setUiState(key: "list_width", value: value) } }
    }

    // ---------- Auswahl ----------

    /// Genau diese Mails auswählen (soweit sie in der Liste stehen) und den Lesebereich nachziehen.
    func select(ids: Set<Int64>) {
        let present = Set(items.map(\.id))
        selection = ids.intersection(present)
        if let first = items.first(where: { selection.contains($0.id) }) { anchor = first.id }
        applySelection()
    }

    /// Klick auf eine Mail: allein auswählen, mit ⌘ dazunehmen, mit ⇧ einen Bereich.
    func click(_ row: MailRow, command: Bool, shift: Bool) {
        if command {
            toggle(row)
            return
        }
        if shift, let anchor, let a = items.firstIndex(where: { $0.id == anchor }), let b = items.firstIndex(where: { $0.id == row.id }) {
            selection = Set(items[min(a, b)...max(a, b)].map(\.id))
            applySelection()
            return
        }
        anchor = row.id
        marking = false
        selection = [row.id]
        applySelection()
    }

    /// Der Kreis vorn an einer Mail: nimmt sie zur Auswahl dazu oder wieder heraus.
    func toggle(_ row: MailRow) {
        if !isMarking {
            // Erstes Handtuch: nur diese Mail markieren, nicht die gerade geöffnete gleich mit.
            selection = [row.id]
            marking = true
        } else if selection.contains(row.id) {
            selection.remove(row.id)
            if selection.isEmpty { marking = false }
        } else {
            selection.insert(row.id)
        }
        anchor = row.id
        applySelection()
    }

    /// Ungelesene laut Seitenleiste, solange die Liste nur zum Teil geladen ist.
    private func sidebarUnread() -> Int? {
        for section in AppModel.shared.sections {
            if let item = section.items.first(where: { $0.key == key }) { return Int(item.unread) }
        }
        return nil
    }

    func selectAll() {
        // Tempo-Runde 3: erst alles laden, dann markieren.
        if !complete {
            Task {
                await loadAll()
                selectAll()
            }
            return
        }
        if !items.isEmpty && selection.count == items.count { selection = [] } else { selection = Set(items.map(\.id)) }
        marking = !selection.isEmpty
        applySelection()
    }

    func clearSelection() {
        marking = false
        selection = []
        applySelection()
    }

    /// Pfeiltasten: nächste oder vorige Mail, mit ⇧ die Auswahl erweitern.
    func moveSelection(_ step: Int, extend: Bool) {
        guard !items.isEmpty else { return }
        let current = items.lastIndex(where: { selection.contains($0.id) }) ?? (step > 0 ? -1 : items.count)
        let next = min(max(current + step, 0), items.count - 1)
        if extend {
            selection.insert(items[next].id)
        } else {
            selection = [items[next].id]
            anchor = items[next].id
        }
        scrollTarget = items[next].id
        // Kai, 19.12.2026: Beim schnellen Durchgehen mit den Pfeiltasten nicht jede Mail ganz laden, sondern
        // erst, wenn man kurz stehen bleibt. Die Liste bleibt so flüssig.
        applySelection(delay: true)
    }
    private var readerTask: Task<Void, Never>?

    @Published var scrollTarget: Int64?

    /// Lesebereich an die Auswahl anpassen: keine, eine oder mehrere Mails.
    private func applySelection(delay: Bool = false) {
        markReadTask?.cancel()
        readerTask?.cancel()
        let rows = selectedRows
        if rows.isEmpty {
            reader.clear()
            return
        }
        if rows.count > 1 {
            reader.showSelection(count: rows.count, anyUnread: rows.contains(where: \.unread), allFlagged: rows.allSatisfy(\.flagged))
            return
        }
        let row = rows[0]
        if row.id == reader.currentId {
            // Dieselbe Mail nach einem Abgleich: nicht neu laden, das würde flackern.
            reader.updateState(unread: row.unread, flagged: row.flagged)
            return
        }
        if row.unread {
            // Wie in Mac Mail: Nach kurzem Lesen gilt die Mail als gelesen.
            markReadTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
                await self?.markRead(row.id)
            }
        }
        readerTask = Task { [weak self] in
            if delay {
                try? await Task.sleep(nanoseconds: 120_000_000)
                if Task.isCancelled { return }
            }
            await self?.reader.show(row.row, unread: row.unread, flagged: row.flagged)
        }
    }

    private func markRead(_ id: Int64) async {
        guard selection == [id], let i = all.firstIndex(where: { $0.id == id }), all[i].unread else { return }
        setLocal(ids: [id]) { $0.unread = false }
        _ = await AppCore.quiet("Gelesen") { try $0.setRead(messageId: id, read: true) }
        AppModel.shared.pushChangesSoon()
        await AppModel.shared.refreshSidebar()
    }

    /// Gelesen/Markiert sofort in der Liste zeigen, ohne neu zu laden.
    private func setLocal(ids: Set<Int64>, _ change: (inout MailRow) -> Void) {
        for i in all.indices where ids.contains(all[i].id) { change(&all[i]) }
        for i in items.indices where ids.contains(items[i].id) { change(&items[i]) }
        for g in groups.indices {
            for r in groups[g].rows.indices where ids.contains(groups[g].rows[r].id) { change(&groups[g].rows[r]) }
        }
        let rows = selectedRows
        if rows.count == 1 { reader.updateState(unread: rows[0].unread, flagged: rows[0].flagged) }
        if rows.count > 1 { reader.showSelection(count: rows.count, anyUnread: rows.contains(where: \.unread), allFlagged: rows.allSatisfy(\.flagged)) }
        if search == nil {
            let unread = all.filter(\.unread).count
            let shownUnread = complete ? unread : max(unread, sidebarUnread() ?? 0)
            countLabel = shownUnread > 0 ? "\(shownUnread) ungelesen" : ""
            if unreadCount != shownUnread { unreadCount = shownUnread }
        }
    }

    // ---------- Aktionen ----------

    /// Führt eine Aktion für alle ausgewählten Mails aus (oder nur für `only`).
    /// Welcher Knopf der schwebenden Leiste gerade Mails „einsaugt“ (nur im Panik-Modus, sonst leer).
    @Published var sucking = ""

    /// Aktion aus der schwebenden Leiste. Im Panik-Modus werden die Zeilen in den Knopf gesaugt
    /// (Papierkorb/Ordner geht kurz auf), im Seriös-Modus verschwinden sie nur weich.
    func bulk(_ action: String, folder: String = "") {
        let leaves = ["delete", "archive", "move"].contains(action)
        let suck = leaves && AppModel.shared.playful && animationsEnabled
        Task {
            if suck {
                sucking = action
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            if action == "move" { await move(selectedRows, to: folder) } else { await run(action) }
            if suck {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                sucking = ""
            }
        }
    }

    func run(_ action: String, only: [MailRow]? = nil) async {
        let rows = only ?? selectedRows
        guard !rows.isEmpty else { return }
        let ids = rows.map(\.id)
        let app = AppModel.shared
        do {
            switch action {
            case "reply", "reply-all", "forward":
                // Schreiben geht immer von genau einer Mail aus.
                if rows.count == 1 { await app.compose(action, messageId: ids[0]) }
            case "delete":
                // Panik-Modus: die Zeilen zerfallen erst in Pixelstaub, dann sind sie weg (wie auf Android).
                if app.playful && animationsEnabled && ids.count <= 200 && sucking.isEmpty {
                    dissolving = Set(ids)
                    try? await Task.sleep(nanoseconds: UInt64(RowDust.duration * 1_000_000_000))
                }
                defer { dissolving = [] }
                try await relocate(rows) { try $0.deleteMessages(messageIds: ids) }
            case "archive":
                try await relocate(rows) { try $0.archiveMessages(messageIds: ids) }
            case "toggle-read":
                // Ist etwas ungelesen, wird alles gelesen; sonst alles ungelesen.
                markReadTask?.cancel()
                let read = rows.contains(where: \.unread)
                setLocal(ids: Set(ids)) { $0.unread = !read }
                try await AppCore.run { try $0.setReadMany(messageIds: ids, read: read) }
                app.pushChangesSoon()
                await app.refreshSidebar()
            case "toggle-pin":
                // Anheften: bleibt oben in der Liste, liegt als Schlüsselwort am Server (alle Geräte).
                let pin = rows.contains(where: { !$0.row.pinned })
                try await AppCore.run { try $0.setPinned(messageIds: ids, pinned: pin) }
                app.pushChangesSoon()
                await refresh(rebuild: true)
                app.showMessage(pin ? (rows.count == 1 ? "Angeheftet" : "\(rows.count) Mails angeheftet") : "Gelöst")
            case "toggle-flag":
                let flag = rows.contains(where: { !$0.flagged })
                setLocal(ids: Set(ids)) { $0.flagged = flag }
                try await AppCore.run { try $0.setFlaggedMany(messageIds: ids, flagged: flag) }
                app.pushChangesSoon()
                await app.refreshSidebar()
            case "unsnooze":
                try await AppCore.run { try $0.unsnoozeMessages(messageIds: ids) }
                await afterLeaving(rows)
                app.showMessage(rows.count == 1 ? "Wieder im Eingang" : "\(rows.count) Mails wieder im Eingang")
            default:
                if action.hasPrefix("move:") { await move(rows, to: String(action.dropFirst(5))) }
            }
        } catch {
            Log.write("Aktion \(action): \(error.text)")
            app.showMessage(error.text)
            await refresh(rebuild: true)
        }
    }

    /// Alle Kategorien (für das Menü „Kategorie“). Im Hintergrund geholt, nie beim Zeichnen einer Zeile:
    /// Das Kontextmenü wird für jede sichtbare Zeile mit aufgebaut.
    private(set) var categoryNames: [String] = ["Wichtig", "Kunde", "Rechnung", "Intern", "Privat"]
    /// Kolleginnen und Kollegen, denen schon etwas zugewiesen wurde oder deren Name an einer Mail steht.
    private(set) var teamMembers: [String] = []

    private func loadMenuNames() async {
        if let names = await AppCore.quiet("Kategorien", { try $0.categoryNames() }) { categoryNames = names }
        if let names = await AppCore.quiet("Team", { try $0.teamMembers() }) { teamMembers = names }
    }

    func assign(_ rows: [MailRow], to name: String) async {
        let ids = rows.map(\.id)
        await team { try $0.assignMessages(messageIds: ids, name: name) }
    }

    /// Zuweisen an jemanden, der noch nicht in der Liste steht. Bekannte Namen stehen zur Auswahl.
    func assignToOther(_ rows: [MailRow]) async {
        let alert = NSAlert()
        alert.messageText = "Zuweisen an"
        alert.informativeText = "Die Mail ist dann in Arbeit und trägt diesen Namen."
        let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        box.addItems(withObjectValues: teamMembers)
        box.placeholderString = "Name, z. B. Simone"
        box.completes = true
        alert.accessoryView = box
        alert.addButton(withTitle: "Zuweisen")
        alert.addButton(withTitle: "Abbrechen")
        alert.window.initialFirstResponder = box
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = box.stringValue.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return }
        await assign(rows, to: name)
    }

    func setCategory(_ rows: [MailRow], name: String, on: Bool) async {
        let ids = rows.map(\.id)
        await team { try $0.setCategory(messageIds: ids, name: name, on: on); return "" }
    }

    func setWorkState(_ rows: [MailRow], _ state: WorkState) async {
        let ids = rows.map(\.id)
        await team { try $0.setWorkState(messageIds: ids, state: state) }
    }

    func newCategory(_ rows: [MailRow]) async {
        let alert = NSAlert()
        alert.messageText = "Neue Kategorie"
        let box = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        box.placeholderString = "Name, z. B. Angebot"
        alert.accessoryView = box
        alert.addButton(withTitle: "Anlegen")
        alert.addButton(withTitle: "Abbrechen")
        alert.window.initialFirstResponder = box
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = String(box.stringValue.trimmingCharacters(in: .whitespaces).prefix(40))
        if name.isEmpty { return }
        await setCategory(rows, name: name, on: true)
    }

    /// Kategorie oder Bearbeitungsstand ändern, Liste neu laden, kurze Meldung zeigen.
    private func team(_ change: @escaping (MailEngine) throws -> String) async {
        do {
            let said = try await AppCore.run(change)
            await refresh()
            if !said.isEmpty { AppModel.shared.showMessage(said) }
        } catch {
            Log.write("Kategorie oder Bearbeitung: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    /// Zurückstellen: Die Mails verschwinden bis `at` (Unix-Zeit) und kommen dann ungelesen wieder.
    func snooze(_ rows: [MailRow], at: Int64) async {
        let ids = rows.map(\.id)
        do {
            let said = try await AppCore.run { try $0.snoozeMessages(messageIds: ids, until: at) }
            await afterLeaving(rows)
            AppModel.shared.showMessage(said)
        } catch {
            Log.write("Zurückstellen: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    /// Nach dem Zurückstellen oder Zurückholen: Liste und Seitenleiste neu, Auswahl sinnvoll weiter.
    private func afterLeaving(_ rows: [MailRow]) async {
        let gone = Set(rows.map(\.id))
        let stay = stayAfter(gone)
        await refresh(select: stay, replaceSelection: true)
        await AppModel.shared.refreshSidebar()
        MessageWindow.closeWindows(for: gone)
        // Ist „Zurückgestellt“ leer, verschwindet der Eintrag links: dann zurück in den Eingang.
        if key == "smart:snoozed" && all.isEmpty { AppModel.shared.navigate("all-inboxes") }
    }

    /// Welche Mail ausgewählt sein soll, wenn `gone` gleich aus der Liste verschwindet: die bisherige,
    /// wenn sie bleibt (Schnellaktion an einer anderen Zeile), sonst die nächste darunter.
    private func stayAfter(_ gone: Set<Int64>) -> Int64 {
        let chosen = selectedRows
        // Nichts war geöffnet (Schnellaktion an der Zeile): Dann öffnet sich auch danach nichts von selbst.
        if chosen.isEmpty { return 0 }
        if let first = chosen.first, !chosen.contains(where: { gone.contains($0.id) }) { return first.id }
        let last = items.lastIndex(where: { gone.contains($0.id) }) ?? -1
        let after = items.dropFirst(last + 1).first(where: { !gone.contains($0.id) })
        let before = items.prefix(max(last, 0)).last(where: { !gone.contains($0.id) })
        return (after ?? before)?.id ?? 0
    }

    func move(_ rows: [MailRow], to folderKey: String) async {
        let ids = rows.map(\.id)
        do {
            try await relocate(rows) { try $0.moveMessages(messageIds: ids, folderKey: folderKey) }
        } catch {
            Log.write("Verschieben: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    /// Mails, die auf einen Ordner der Seitenleiste gezogen wurden.
    func move(ids: [Int64], to folderKey: String) async {
        let rows = items.filter { ids.contains($0.id) }
        if rows.isEmpty { return }
        await move(rows, to: folderKey)
    }

    /// Löschen, Archivieren oder Verschieben. Die Mails verschwinden sofort, danach ist die
    /// nächste Mail ausgewählt, und unten rechts steht „Rückgängig“.
    private func relocate(_ rows: [MailRow], _ work: @escaping (MailEngine) throws -> MoveOutcome) async throws {
        let gone = Set(rows.map(\.id))
        let next = stayAfter(gone)
        // Kai, 13.12.2026: Beim Löschen ruckelte das Aufrücken. Die Zeilen gehen jetzt sofort und weich aus der
        // Liste (eine Feder-Animation, die übrigen rücken sanft nach), der Kern arbeitet danach.
        // Im Panik-Modus mit der Leiste langsamer, damit man das Knüllen und Einsaugen sieht.
        let started = Date()
        let length = !animationsEnabled ? 0.0 : (sucking.isEmpty ? 0.55 : 0.95)
        closeUpTick += 1
        withAnimation(animationsEnabled ? (sucking.isEmpty ? MailListModel.closeUp : .easeIn(duration: 0.85)) : nil) {
            all.removeAll { gone.contains($0.id) }
            showItems(keep: next == 0 ? [] : [next])
        }
        // Kai, 14.12.2026: am Ende zuckte die Liste, weil sie neu geladen wurde, während die Animation noch lief.
        // Jetzt erst die Animation sauber zu Ende laufen lassen, dann still neu laden.
        func settle() async {
            let rest = length - Date().timeIntervalSince(started)
            if rest > 0 { try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000)) }
        }
        let outcome: MoveOutcome
        do {
            outcome = try await AppCore.run(work)
        } catch {
            await refresh(rebuild: true)
            throw error
        }
        if outcome.ids.isEmpty {
            AppModel.shared.showMessage(outcome.message)
            await refresh(rebuild: true)
            return
        }
        await settle()
        await refresh(select: next, replaceSelection: true)
        AppModel.shared.showMoved(outcome)
        MessageWindow.closeWindows(for: gone)
    }

    /// Doppelklick: die Mail in einem eigenen Fenster öffnen. Ein Entwurf öffnet sich zum Weiterschreiben.
    func openInWindow(_ row: MessageRow) {
        // Im Ordner „Entwürfe“ immer zum Weiterschreiben öffnen, auch wenn der Ordner beim Server anders heißt.
        let key = AppModel.shared.currentKey
        let inDrafts = key == "all-drafts" || AppModel.shared.placeTitle.lowercased().contains("entw")
        if AppCore.engine.isDraft(messageId: row.id) || inDrafts {
            Task { await AppModel.shared.compose("draft", messageId: row.id) }
        } else {
            MessageWindow.show(row)
        }
    }

    /// Für Mails, deren Rechtsklick-Menü geöffnet wird: die Auswahl, wenn die Mail dazugehört, sonst nur sie.
    func targets(for row: MailRow) -> [MailRow] {
        selection.contains(row.id) ? selectedRows : [row]
    }

    /// Nur für Bildschirmfotos: mehrere Mails auswählen und eine löschen, damit „Rückgängig“ zu sehen ist.
    func showTestSelection(_ ids: [Int64], delete: Int64) async {
        select(ids: [delete])
        await run("delete")
        select(ids: Set(ids))
    }
}

/// Lesebereich: eine Mail, mehrere ausgewählte oder keine. Wird auch von Mails im eigenen Fenster benutzt.
@MainActor
final class ReaderModel: ObservableObject {
    enum Mode { case empty, multi, message }

    @Published var mode: Mode = .empty
    @Published var detail: MessageDetail?
    @Published var error: String?
    @Published var unread = false
    @Published var flagged = false
    @Published var multiCount = 0
    @Published var row: MessageRow?
    /// Ändert sich bei jedem Laden, damit der Lesebereich weich einblendet.
    @Published var shownId: Int64 = 0
    /// Bilder unter den Anhängen (Index des Anhangs → Bild), für die Vorschau in der Mail.
    @Published var pictures: [(index: Int, name: String, image: NSImage)] = []
    /// Original statt aufgeräumter Ansicht bzw. Chat (Knopf „Original“ in der Werkzeugleiste).
    @Published var original = false
    /// Die Mailkette als Chat (nur mit dem Schalter „Mailketten als Chat“), sonst nil.
    @Published var chat: ChatView?
    /// Eben im Chat gesendete Antworten, bis die Mail im Gesendet-Ordner auftaucht.
    @Published var pending: [String] = []
    /// „Worum geht's“ in einem Satz (nur wenn die KI von selbst mitlesen darf).
    @Published var gist: String?
    /// KI-aufbereitete Fassung (Kai, Pro-Schalter „ai_tidy“); „Original“ zeigt die Mail unverändert.
    @Published var tidy: AiTidy?
    @Published var tidyBusy = false
    /// Antwort-Bausteine der KI; nil = noch nicht geholt.
    @Published var replyOptions: [ReplyOption]?
    @Published var optionsBusy = false
    /// Eigene Adressen (für „an dich“ im Mailkopf).
    var ownEmails: Set<String> = []

    var onAction: ((String) -> Void)?
    private var version = 0
    var currentId: Int64 { mode == .message ? (row?.id ?? 0) : 0 }

    func clear() {
        mode = .empty
        row = nil
        detail = nil
    }

    func showSelection(count: Int, anyUnread: Bool, allFlagged: Bool) {
        mode = .multi
        multiCount = count
        unread = anyUnread
        flagged = allFlagged
        row = nil
    }

    func updateState(unread: Bool, flagged: Bool) {
        self.unread = unread
        self.flagged = flagged
    }

    func show(_ row: MessageRow, unread: Bool, flagged: Bool) async {
        self.row = row
        self.unread = unread
        self.flagged = flagged
        mode = .message
        await load()
    }

    func reload() async {
        if mode == .message { await load() }
    }

    func load(withImages: Bool = false) async {
        guard let id = row?.id else { return }
        version += 1
        let v = version
        let dark = AppModel.shared.isDark
        error = nil
        do {
            // Vorgeladen? Dann steht die Mail sofort da, ohne Warten.
            let ready = withImages ? nil : AppModel.shared.mail.takePrepared(id, dark: dark)
            let d: MessageDetail
            if let ready { d = ready } else {
                d = try await AppCore.run { e in
                    try (withImages ? e.messageWithImages(messageId: id, dark: dark) : e.message(messageId: id, dark: dark))
                }
            }
            if v != version { return }
            let same = detail?.id == d.id
            if ownEmails.isEmpty, let list = try? AppCore.engine.accounts() {
                ownEmails = Set(list.map { $0.email.lowercased() })
            }
            if !same {
                original = false
                pending = []
                gist = nil
                tidy = nil
                tidyBusy = false
                replyOptions = nil
                optionsBusy = false
            }
            detail = d
            if shownId != d.id {
                shownId = d.id
            }
            if !same {
                AppModel.shared.mail.loadLogos(extra: [d.id])
                await loadChat(version: v)
                startTidy(d.id, version: v)
                startAi(d, version: v)
                await loadPictures(d, version: v)
            }
        } catch {
            if v != version { return }
            Log.write("Nachricht: \(error.text)")
            detail = nil
            self.error = "Diese Nachricht konnte nicht geladen werden: \(error.text)"
        }
    }

    /// Chat-Ansicht der Kette holen (nil, wenn ausgeschaltet oder keine Kette).
    func loadChat(version v: Int? = nil) async {
        guard let id = row?.id else { return }
        guard AppModel.shared.chatView else { chat = nil; return }
        let c = try? await AppCore.run { try $0.chatView(messageId: id) }
        if let v, v != version { return }
        chat = c ?? nil
    }

    /// „Worum geht's“ und die Antwort-Bausteine, wenn die KI von selbst mitlesen darf.
    /// Aufbereitete Fassung holen: ein KI-Aufruf pro Mail, der Kern merkt sie sich. Geht es nicht, bleibt die normale Ansicht.
    func startTidy(_ id: Int64, version v: Int) {
        let app = AppModel.shared
        guard app.aiTidy, app.settings.aiEnabled, chat == nil else { tidy = nil; return }
        tidyBusy = true
        Task {
            let t = try? await AppCore.run { try $0.aiTidy(messageId: id) }
            guard v == version else { return }
            tidyBusy = false
            if let t, !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { tidy = t }
        }
    }

    private func startAi(_ d: MessageDetail, version v: Int) {
        let app = AppModel.shared
        guard app.aiAuto else { return }
        let id = d.id
        if !d.cleanDocument.isEmpty {
            Task {
                let a = try? await AppCore.run { try $0.aiGist(messageId: id) }
                if v == version, let t = a?.text.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { gist = t }
            }
        }
        loadReplyOptions()
    }

    func loadReplyOptions() {
        guard let id = detail?.id, !optionsBusy, AppCore.engine.settings().aiEnabled else { return }
        optionsBusy = true
        let v = version
        Task {
            do {
                let list = try await AppCore.run { try $0.aiReplyOptions(messageId: id) }
                if v == version { replyOptions = list }
            } catch {
                // Automatisch geholt: kein Fehler-Toast (z. B. Mails ohne Text, Kai 11.12.2026).
                if v == version { replyOptions = [] }
            }
            if v == version { optionsBusy = false }
        }
    }

    /// „Das bin ich“: die Absenderadresse gehört mir (z. B. die private), warnt dann nicht mehr.
    func addOwnAddress() async {
        guard let email = detail?.senderEmail, !email.isEmpty else { return }
        if await AppCore.quiet("Eigene Adresse", { try $0.addOwnAddress(email: email) }) != nil {
            AppModel.shared.showToast("Gemerkt: \(email) gehört zu dir", seconds: 3)
            await load()
        }
    }

    /// Bild-Anhänge im Hintergrund laden (höchstens 12, je bis 20 MB), damit sie in der Mail als Vorschau stehen.
    private func loadPictures(_ d: MessageDetail, version v: Int) async {
        pictures = []
        let id = d.id
        var found: [(index: Int, name: String, image: NSImage)] = []
        for (i, a) in d.attachments.enumerated() where Self.isImage(a) {
            if found.count >= 12 { break }
            guard let data = try? await AppCore.run({ try $0.attachment(messageId: id, index: UInt32(i)) }),
                  data.data.count <= 20_000_000, let image = NSImage(data: data.data) else { continue }
            if v != version { return }
            found.append((i, a.name, image))
            pictures = found
        }
    }

    static func isImage(_ a: Attachment) -> Bool {
        let mime = a.mimeType.lowercased()
        let ext = (a.name as NSString).pathExtension.lowercased()
        return mime.hasPrefix("image/") && !mime.contains("svg") || ["jpg", "jpeg", "png", "gif", "heic", "webp", "tif", "tiff", "bmp"].contains(ext)
    }

    /// Alle Anhänge dieser Mail in einen gewählten Ordner sichern.
    func saveAllAttachments() async {
        guard let d = detail, !d.attachments.isEmpty else { return }
        await Self.saveAll(messageId: d.id, names: d.attachments.map(\.name))
    }

    func trustImages() async {
        guard let d = detail else { return }
        let email = d.senderEmail
        let trust = !d.senderTrusted
        if await AppCore.quiet("Bilder freigeben", { try $0.trustImages(senderEmail: email, trusted: trust) }) != nil {
            await load()
        }
    }

    /// Die offene Mail drucken: Druckansicht mit Kopf, danach der Druckdialog.
    func print() async {
        guard let d = detail else { return }
        let id = d.id
        do {
            let html = try await AppCore.run { try $0.printDocument(messageId: id) }
            PrintWindow.show(html: html, title: d.subject)
        } catch {
            Log.write("Drucken: \(error.text)")
            AppModel.shared.showMessage("Die Mail ließ sich nicht drucken: \(error.text)")
        }
    }

    // ---------- Anhänge ----------

    /// Dateiarten, die Programme ausführen können. Mail42 öffnet sie nicht direkt.
    /// Der zuletzt gewählte Ordner zum Sichern: Beim nächsten Mal startet die Auswahl wieder dort.
    static var lastFolder: URL? {
        get {
            if let path = UserDefaults.standard.string(forKey: "attachment_folder"),
               FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
        set { UserDefaults.standard.set(newValue?.path, forKey: "attachment_folder") }
    }

    /// Mehrere Anhänge auf einmal: Ordner wählen, dann alle hinein (gleiche Namen bekommen eine Nummer).
    static func saveAll(messageId id: Int64, names: [String]) async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Hier sichern"
        panel.message = names.count == 1 ? "Wohin soll der Anhang?" : "Wohin sollen die \(names.count) Anhänge?"
        panel.directoryURL = lastFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        lastFolder = folder
        var saved = 0
        for (i, original) in names.enumerated() {
            var name = safeName(original)
            let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            var n = 2
            while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
                name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
                n += 1
            }
            do {
                let data = try await AppCore.run { try $0.attachment(messageId: id, index: UInt32(i)) }
                try data.data.write(to: folder.appendingPathComponent(name))
                saved += 1
            } catch {
                Log.write("Anhang sichern: \(error.text)")
            }
        }
        AppModel.shared.showMessage(saved == names.count ? "\(saved) Anhänge gesichert in \(folder.lastPathComponent)"
                                    : "\(saved) von \(names.count) Anhängen gesichert")
    }

    static let risky: Set<String> = [
        "app", "pkg", "dmg", "command", "sh", "tool", "scpt", "workflow", "jar", "exe", "com", "scr", "bat", "cmd", "ps1",
        "vbs", "js", "jse", "wsf", "hta", "msi", "lnk", "reg", "dll", "iso", "img", "docm", "xlsm", "pptm", "dotm", "xlam",
        "html", "htm", "svg", "terminal", "webloc", "inetloc",
    ]

    static func safeName(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let cleaned = base.components(separatedBy: CharacterSet(charactersIn: "/:\\\0")).joined().trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? "Anhang" + cleaned : cleaned
    }

    static func isPdf(_ a: Attachment) -> Bool {
        a.mimeType.lowercased() == "application/pdf" || a.name.lowercased().hasSuffix(".pdf")
    }

    /// Ist gerade eine Abmeldung unterwegs? (kein doppeltes Abmelden durch Doppelklick)
    @Published var unsubscribing = false

    /// Vom Newsletter abmelden. Muss der Absender dafür eine Webseite zeigen, öffnet sie sich im Browser.
    func unsubscribe() async {
        guard let d = detail, !unsubscribing else { return }
        let id = d.id
        unsubscribing = true
        defer { unsubscribing = false }
        do {
            let outcome = try await AppCore.run { try $0.unsubscribe(messageId: id) }
            if !outcome.openUrl.isEmpty {
                if !Shell.open(outcome.openUrl) { AppModel.shared.showMessage("Die Abmeldeseite ließ sich nicht öffnen.") ; return }
                AppModel.shared.showMessage(outcome.message)
                return
            }
            AppModel.shared.showMessage(outcome.message)
            if detail?.id == id { await reload() }
        } catch {
            Log.write("Abmelden: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    @Published var answering = false

    /// Auf eine Einladung antworten (oder einen abgesagten Termin aus dem Kalender nehmen).
    func answerInvitation(_ answer: InviteAnswer) async {
        guard let d = detail, !answering else { return }
        let id = d.id
        answering = true // keine doppelte Antwort
        defer { answering = false }
        do {
            let outcome = try await AppCore.run { try $0.answerInvitation(messageId: id, answer: answer) }
            AppModel.shared.showMessage(outcome.warning.isEmpty ? outcome.message : "\(outcome.message). \(outcome.warning)")
            AppModel.shared.calendarVersion += 1
            if detail?.id == id { await reload() }
        } catch {
            Log.write("Einladung beantworten: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    /// Aus der offenen Mail einen Auftrag machen (für den Leitstand oder ES Office).
    func orderFromMessage() async {
        guard let d = detail else { return }
        let id = d.id
        do {
            let draft = try await AppCore.run { try $0.orderFromMessage(messageId: id) }
            AppModel.shared.sheet = .order(draft)
        } catch {
            Log.write("Auftrag aus Mail: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    /// Aus der offenen Mail einen Termin machen: Betreff und erkanntes Datum sind schon eingetragen.
    func eventFromMessage() async {
        guard let d = detail else { return }
        let id = d.id
        do {
            let draft = try await AppCore.run { try $0.eventFromMessage(messageId: id) }
            AppModel.shared.sheet = .event(draft)
        } catch {
            Log.write("Termin aus Mail: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    func openAttachment(_ index: Int) async {
        guard let d = detail, index >= 0, index < d.attachments.count else { return }
        lookIndex = index
        let a = d.attachments[index]
        await Self.openAttachment(messageId: d.id, index: index, name: a.name, mimeType: a.mimeType)
    }

    /// Der zuletzt geöffnete Anhang dieser Mail; die Leertaste zeigt ihn (sonst den ersten) als Vorschau.
    var lookIndex: Int?

    /// Leertaste im Hauptfenster: Anhang der offenen Mail ansehen oder die Vorschau wieder schließen.
    func previewAttachment() async -> Bool {
        guard let d = detail, !d.attachments.isEmpty else { return false }
        let i = min(lookIndex ?? 0, d.attachments.count - 1)
        let a = d.attachments[i]
        let name = Self.safeName(a.name)
        if Self.risky.contains((name as NSString).pathExtension.lowercased()) { return false }
        let id = d.id
        guard let data = await AppCore.quiet("Anhang ansehen", { try $0.attachment(messageId: id, index: UInt32(i)) }) else { return true }
        let dir = (AppCore.dataDir as NSString).appendingPathComponent("Anhaenge/\(id)")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent(name)
        try? data.data.write(to: URL(fileURLWithPath: path))
        await Preview.toggle(path: path, name: name, mime: a.mimeType)
        return true
    }

    func saveAttachment(_ index: Int, confirmed: Bool = false) async {
        guard let d = detail, index >= 0, index < d.attachments.count else { return }
        await Self.saveAttachment(messageId: d.id, index: index, name: d.attachments[index].name, confirmed: confirmed)
    }

    /// Anhang öffnen: PDFs im eingebauten Betrachter, alles andere mit dem Programm des Mac.
    /// Gilt für den Lesebereich und die Anhang-Übersicht.
    static func openAttachment(messageId id: Int64, index: Int, name original: String, mimeType: String) async {
        let name = safeName(original)
        let ext = (name as NSString).pathExtension.lowercased()
        if risky.contains(ext) {
            let alert = NSAlert()
            alert.messageText = "Diese Datei öffnet Mail42 nicht direkt"
            alert.informativeText = "„\(name)“ kann Programme ausführen oder Inhalte nachladen. Solche Anhänge sind ein häufiger Weg für Schadsoftware. Wenn du dem Absender vertraust, kannst du die Datei speichern und selbst öffnen."
            alert.addButton(withTitle: "Abbrechen")
            alert.addButton(withTitle: "Sichern unter …")
            if alert.runModal() == .alertSecondButtonReturn {
                await saveAttachment(messageId: id, index: index, name: original, confirmed: true)
            }
            return
        }
        do {
            let data = try await AppCore.run { try $0.attachment(messageId: id, index: UInt32(index)) }
            let dir = (AppCore.dataDir as NSString).appendingPathComponent("Anhaenge/\(id)")
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let path = (dir as NSString).appendingPathComponent(name)
            try data.data.write(to: URL(fileURLWithPath: path))
            let pdf = mimeType.lowercased() == "application/pdf" || name.lowercased().hasSuffix(".pdf")
            if pdf, PdfWindow.show(path: path, title: name) { return }
            // Word, Excel, PowerPoint & Co. direkt in Mail42 lesen (Kai, 15.12.2026, wie Android).
            if !pdf && !AppCore.engine.officeKind(name: name, mime: mimeType).isEmpty {
                let bytes = data.data
                let dark = AppModel.shared.isDark
                if let html = try? await AppCore.run({ try $0.officeHtmlBytes(name: name, data: bytes, dark: dark) }) {
                    OfficeWindow.show(html: html, path: path, title: name)
                    return
                }
            }
            if !Shell.open(path) {
                Shell.reveal(path)
                AppModel.shared.showMessage("Für „\(name)“ ist auf diesem Mac kein Programm eingerichtet. Die Datei liegt jetzt im geöffneten Ordner.")
            }
        } catch {
            Log.write("Anhang öffnen: \(error.text)")
            AppModel.shared.showMessage("Der Anhang ließ sich nicht öffnen: \(error.text)")
        }
    }

    /// Anhang an einem selbst gewählten Ort sichern.
    static func saveAttachment(messageId id: Int64, index: Int, name original: String, confirmed: Bool = false) async {
        let name = safeName(original)
        if !confirmed && risky.contains((name as NSString).pathExtension.lowercased()) {
            let alert = NSAlert()
            alert.messageText = "Wirklich sichern?"
            alert.informativeText = "„\(name)“ kann Programme ausführen oder Inhalte nachladen. Sichere die Datei nur, wenn du dem Absender vertraust."
            alert.addButton(withTitle: "Abbrechen")
            alert.addButton(withTitle: "Sichern")
            if alert.runModal() != .alertSecondButtonReturn { return }
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = lastFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        lastFolder = url.deletingLastPathComponent()
        do {
            let data = try await AppCore.run { try $0.attachment(messageId: id, index: UInt32(index)) }
            try data.data.write(to: url)
            AppModel.shared.showMessage("Gesichert: \(url.path)")
        } catch {
            Log.write("Anhang sichern: \(error.text)")
            AppModel.shared.showMessage("Der Anhang ließ sich nicht sichern: \(error.text)")
        }
    }
}
