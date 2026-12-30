import AppKit
import Combine
import Network
import SwiftUI

enum Page: Equatable {
    case home, mail, settings, welcome, attachments, outbox, calendar, contacts
}

enum OrbitState {
    /// Punkt steht oben und ist grau.
    case idle
    /// Punkt kreist in Klug-Rot.
    case busy
    /// Ring orange, keine Drehung.
    case error
}

struct Toast: Equatable {
    let id = UUID()
    let text: String
    let undo: Bool
    let seconds: Double
}

enum Sheet: Identifiable {
    case addAccount
    case folderSort([FolderSuggestion])
    case accountLook(id: Int64, title: String, logo: String)
    case signature(Account)
    case event(EventDraft)
    case contact(Contact?)
    case servers
    case accountServers(Account)
    case order(OrderDraft)
    case outOfOffice(Account)
    case ai(messageId: Int64, reply: Bool)
    /// „Mails mit KI aufräumen“. Zeitraum 0/0 = erst fragen.
    case cleanup(from: Int64, to: Int64)
    /// Regel für neue Mails anlegen oder bearbeiten (id 0 = neu).
    case rule(MailRule)

    var id: String {
        switch self {
        case .addAccount: return "account"
        case .folderSort: return "sort"
        case let .accountLook(id, _, _): return "look\(id)"
        case let .signature(a): return "signature\(a.id)"
        case let .event(d): return "event\(d.id)-\(d.start)"
        case let .contact(c): return "contact\(c?.id ?? 0)"
        case .servers: return "servers"
        case let .accountServers(a): return "accountServers\(a.id)"
        case let .order(d): return "order\(d.messageId)"
        case let .outOfOffice(a): return "away\(a.id)"
        case let .ai(id, reply): return "ai\(id)-\(reply)"
        case let .cleanup(from, to): return "cleanup\(from)-\(to)"
        case let .rule(r): return "rule\(r.id)"
        }
    }
}

/// Zustand des Hauptfensters: Navigation, Seitenleiste, „Deep Thought“-Anzeige, Meldungen und Abgleich.
/// Entspricht MainWindow.xaml.cs der Windows-App.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // ---------- Aussehen ----------
    @Published var settings: AppSettings
    @Published private(set) var lightTheme: Theme
    @Published private(set) var darkTheme: Theme
    @Published private(set) var systemDark: Bool = AppModel.readSystemDark()

    /// Gerade gewählter Modus (ohne die dunkle Startseite).
    var isDark: Bool {
        switch settings.themeMode {
        case .light: return false
        case .dark: return true
        case .system: return systemDark
        }
    }

    /// Das Hauptfenster: Die Startseite ist wie im Leitstand dunkel, wenn das so eingestellt ist.
    var windowDark: Bool { (page == .home && settings.homeDark) || isDark }
    var palette: Palette { Palette(windowDark ? darkTheme : lightTheme) }
    var modePalette: Palette { Palette(isDark ? darkTheme : lightTheme) }
    var theme: Theme { windowDark ? darkTheme : lightTheme }

    // ---------- Navigation ----------
    @Published var page: Page = .home
    @Published var currentKey = "home"
    @Published var sections: [SidebarSection] = []
    /// Kai, 07.12.2026: Favoriten oben in Leiste und Ortsmenü (unter „Alle Eingänge“), per Stern gesetzt.
    @Published var favorites: [SidebarItem] = []
    /// Orte über alle Konten, die Favorit werden können (Gesendet, Entwürfe, Markiert, Wartet auf Antwort).
    @Published var places: [SidebarItem] = []
    /// Adresse je Konto: daraus liest der Kopf den Anbieter für das farbige Zeichen.
    @Published var accountEmails: [Int64: String] = [:]
    /// Hinterlegtes Anbieterzeichen je Konto aus dem Kern: "google", "microsoft", "strato", "klug" oder leer.
    @Published var accountBrands: [Int64: String] = [:]
    /// „Konto wählen“: fährt unter dem schwarzen Kopf herunter (Klick aufs Kontologo).
    @Published var accountPanel = false
    /// Bilder groß ansehen (Klick auf eine Vorschau in der Mail).
    @Published var imageViewer: ImageViewerState?
    /// Deep Thought: KI-Chat im Vollbild (nil, solange zu).
    @Published var bigThought: BigThoughtModel?
    /// Deep Thought oder das Aufräumen arbeitet gerade: der Funke zeigt einen kreisenden Punkt.
    @Published var aiWorking = false
    /// Zählt hoch, wenn sich die Regeln geändert haben (Einstellungen laden neu).
    @Published var rulesVersion = 0
    /// Standbild, das beim Öffnen von Deep Thought in Pixel zerfällt.
    @Published var dissolve: PixelDissolveState?

    func openBigThought(example: Bool = false) {
        guard bigThought == nil else { return }
        let model = BigThoughtModel()
        if example { model.showExample() }
        if playful && animationsEnabled && !example, let shot = PixelDissolveState.capture() {
            dissolve = shot
            bigThought = model
            DispatchQueue.main.asyncAfter(deadline: .now() + PixelDissolveState.duration + 0.05) {
                if PixelDissolveState.freeze == nil { self.dissolve = nil }
            }
        } else {
            withAnimation(.easeOut(duration: 0.25)) { bigThought = model }
        }
    }

    func closeBigThought() {
        withAnimation(.easeOut(duration: 0.25)) { bigThought = nil }
    }

    func toggleAccountPanel() {
        withAnimation(animationsEnabled && playful ? .spring(response: 0.36, dampingFraction: 0.86) : nil) { accountPanel.toggle() }
    }
    @Published var expanded: Set<String> = []
    @Published var sidebarCollapsed = false
    @Published var sidebarBlack = false
    /// Suchfeld offen (fokussiert), auch bevor getippt wurde: dann steht unter den Reitern schon „Hier · Überall“ (Kai, 13.12.2026).
    @Published var searchArmed = false
    @Published var searchText = "" {
        didSet { if !suppressSearch { scheduleSearch() } }
    }
    @Published var focusSearch = 0
    /// Zählt hoch, wenn das Ortsmenü im Kopf aufgehen soll (⌘O).
    @Published var openPlaces = 0
    private var keyBeforeSearch = "all-inboxes"
    private var suppressSearch = false
    private var searchTask: Task<Void, Never>?

    // ---------- Deep Thought ----------
    @Published var orbit: OrbitState = .idle
    @Published var statusText = ""
    @Published var statusDetail: String?
    private var lastSync: Date?
    private var statusHoldUntil = Date.distantPast
    private var syncFailed = false
    private var syncing = false

    // ---------- Mails mit KI aufräumen ----------
    /// Ob gerade eine KI eingeschaltet und eingerichtet ist (dann gibt es den Aufräum-Knopf).
    @Published var aiReady = false
    /// Gelegentlicher Vorschlag, was sich aufzuräumen lohnt (nil = keiner).
    @Published var cleanupHint: CleanupHint?
    /// Das letzte Aufräumen, solange es sich zurücknehmen lässt.
    @Published var cleanupLast = CleanupLast(count: 0, label: "")

    // ---------- Meldungen ----------
    @Published var toast: Toast?
    private var toastTask: Task<Void, Never>?
    private var undoIds: [Int64]?
    private var undoUntil = Date.distantPast
    private var moveTask: Task<Void, Never>?

    // ---------- Sonstiges ----------
    @Published var introShown = false
    /// Panik-Modus (verspielt: Intro, Pixelstaub, Spiel hinter der 42, kleine Anspielungen) oder seriöser Modus
    /// (alles davon aus, direkt zu den Mails). Gemeinsamer Wert im Kern unter „fun_mode“: „1“ oder „0“, Standard „1“.
    @Published var playful = true
    /// Name des Kontos (bzw. der Firma) oben im Kopf: Standard aus, nur das Logo. Ein Klick aufs Logo blendet ihn ein
    /// oder aus. Gemeinsamer Wert im Kern unter „header_name“: „1“ an, sonst aus.
    @Published var headerName = false
    /// Mailadressen im Kopf einer Mail zeigen („header_addresses“ = „1“), sonst nur Namen (Kai, 04.12.2026).
    @Published var headerAddresses = false
    /// Trennstriche zwischen den Mails (Kai, 16.12.2026, alle Plattformen): UiState „row_lines“ = „0“ fein (Standard),
    /// „1“ mittel, „2“ kräftig.
    @Published var rowLines = 0
    /// Mailketten als Chat (Sprechblasen). Auf dem Mac Standard aus (UiState „chat_view“ = „1“ schaltet ein).
    @Published var chatView = false
    /// Firmenlogos der Absender (BIMI), Pro-Einstellung, Standard aus (UiState „sender_logos“).
    @Published var senderLogos = false
    /// Die KI liest von selbst mit („Worum geht's“, Antwort-Bausteine). Kern entscheidet: eigene KI an, Claude nur nach Wahl.
    @Published var aiAuto = false
    /// Liste mit KI vereinfacht (Pro, UiState „ai_list“, Standard an) und Mails aufbereitet zeigen („ai_tidy“).
    @Published var aiList = true
    @Published var aiTidy = true
    /// Das versteckte Mini-Spiel hinter der 42 (nil, solange es zu ist).
    @Published var game: GameModel?
    @Published var sheet: Sheet?
    /// Nur für Testbilder: so ist die Adresse im Dialog „Konto hinzufügen“ schon eingetragen.
    var testAccountEmail = ""
    @Published var accountsCount = 0
    /// Zählt bei jeder Änderung an Konten oder Ordnern hoch, damit die Einstellungen die Kontoliste neu laden.
    @Published var accountsVersion = 0
    /// Zählt hoch, wenn Textbausteine gespeichert oder gelöscht wurden.
    @Published var snippetsVersion = 0
    /// Zählt hoch, wenn sich im Postausgang etwas getan hat (für die Seite „Geplant“).
    @Published var outboxVersion = 0
    /// Zählt hoch, wenn ein Termin oder ein Kontakt gespeichert oder gelöscht wurde.
    @Published var calendarVersion = 0
    /// Läuft einmal, nachdem der Termin-Dialog gespeichert oder gelöscht hat (zum Beispiel: Terminfrage in der Mail ausblenden).
    var onEventSaved: (() async -> Void)?
    @Published var contactsVersion = 0
    /// Kontakt, den die Kontaktseite nach dem Speichern auswählt.
    var contactToSelect: Int64 = 0
    private var undoSendId: Int64 = 0
    private var outboxTimer: Timer?
    private var sendingDue = false

    let mail = MailListModel()
    let home = HomeModel()

    private var syncTimer: Timer?
    private var retryTimer: Timer?
    private var statusTimer: Timer?
    private var keyMonitor: Any?
    private var themeObserver: NSObjectProtocol?

    private init() {
        let engine = AppCore.engine!
        settings = engine.settings()
        lightTheme = engine.theme(dark: false)
        darkTheme = engine.theme(dark: true)
        Fonts.family = settings.fontFamily
        // Kai, 06.12.2026: Standard ist die Ansicht ohne Ordnerleiste (G); „d“ = mit Leiste (D).
        sidebarCollapsed = engine.uiState(key: "sidebar_view") != "d"
        AnimationSwitch.off = engine.uiState(key: "anim_off") == "1"
        animationsOff = AnimationSwitch.off
        readerBelow = engine.uiState(key: "reader_below") == "1"
        sidebarBlack = engine.uiState(key: "sidebar_black") == "1"
        expanded = Set(engine.uiState(key: "expanded_folders").split(separator: "|").map(String.init))
        let options = LaunchOptions.current
        playful = engine.uiState(key: "fun_mode") != "0"
        headerAddresses = engine.uiState(key: "header_addresses") == "1"
        rowLines = min(2, max(0, Int(engine.uiState(key: "row_lines")) ?? 0))
        chatView = engine.uiState(key: "chat_view") == "1" || options.view == "chat"
        aiAuto = engine.aiAuto()
        aiList = engine.uiState(key: "ai_list") != "0"
        aiTidy = engine.uiState(key: "ai_tidy") != "0"
        senderLogos = engine.uiState(key: "sender_logos") == "1"
        Voice.shared.load()
        headerName = engine.uiState(key: "header_name") == "1"
        introShown = options.view == "intro" || (!options.noIntro && settings.showIntro)

        // Hell/Dunkel des Systems verfolgen (für „Wie System“).
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.systemDark = AppModel.readSystemDark() }
        }
    }

    nonisolated private static func readSystemDark() -> Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?.lowercased() == "dark"
    }

    // ---------- Start ----------

    func start() {
        installKeyMonitor()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.showIdleStatus() }
        }
        reminderTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkReminders()
                await self?.checkBriefing()
            }
        }
        Task { await startAsync() }
    }

    private func startAsync() async {
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            accountsCount = accounts.count
            await refreshSidebar()
            refreshCleanup()
            if accounts.isEmpty {
                showWelcome()
                return
            }
            if let view = LaunchOptions.current.view {
                await showTestView(view)
                return
            }
            // Wer das Startbild sieht, landet danach immer auf der Startseite (Kai, 03.12.2026).
            navigate(settings.startOnHome || introShown ? "home" : "all-inboxes")
            syncTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.sync() }
            }
            Task { await offerUpdate() }
            startOutbox() // holt nach, was beim letzten Mal noch wartete
            await sync()
            startPush()
        } catch {
            Log.write("Start: \(error.text)")
            setStatus(.error, error.text)
        }
    }

    /// Kurz nach dem Start still nachsehen, ob die Firma eine andere Version freigegeben hat, und sie dann anbieten.
    /// Fehler (Server nicht erreichbar, keine Adresse) stören niemanden und landen nur im Protokoll.
    private func offerUpdate() async {
        do {
            try await Task.sleep(nanoseconds: 20_000_000_000)
            guard Updater.ready(AppCore.engine.updateSetup()) else { return }
            let info = try await Updater.check()
            guard info.install else { return }
            let alert = NSAlert()
            alert.messageText = "Neue Version von Mail42"
            alert.informativeText = info.notes.isEmpty ? info.message : info.message + "\n\n" + info.notes
            alert.addButton(withTitle: "Installieren und neu starten")
            alert.addButton(withTitle: "Später")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            setStatus(.busy, "Die neue Version wird geladen und geprüft …")
            try await Updater.install()
        } catch {
            Log.write("Update: \(error.text)")
            showIdleStatus()
        }
    }

    /// Ansicht für Tests und Bildschirmfotos direkt öffnen (siehe LaunchOptions).
    private func showTestView(_ view: String) async {
        let rows = (try? await AppCore.run { try $0.messages(mailboxKey: "all-inboxes", search: nil) }) ?? []
        switch view {
        case "inbox":
            navigate("all-inboxes")
        case "message":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
        case "verlauf", "chat":
            // Bildschirmfoto: eine Antwortkette aufgeräumt bzw. als Chat (Markus Becker, Demo).
            let hit = rows.first { r in
                (try? AppCore.engine.message(messageId: r.id, dark: false))?.cleanDocument.isEmpty == false
            }
            navigate("all-inboxes", select: hit?.id ?? rows.first?.id ?? 0)
        case "selection":
            navigate("all-inboxes")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if rows.count > 4 { await mail.showTestSelection(Array(rows.dropFirst().prefix(3)).map(\.id), delete: rows[0].id) }
        case "compose":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            if let first = rows.first { await compose("reply", messageId: first.id) }
        case "snippets":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            if let first = rows.first { await compose("reply", messageId: first.id) }
            try? await Task.sleep(nanoseconds: 800_000_000)
            SnippetsWindow.show()
        case "outbox":
            // Eine Antwort für später planen, dann die Seite „Geplant“ zeigen.
            if let first = rows.first, var draft = try? await AppCore.run({ try $0.replyDraft(messageId: first.id, all: false) }),
               let at = AppCore.engine.sendLaterOptions().first?.at {
                draft.body = "Hallo Frau Schmidt,\n\ndas Angebot kommt bis Freitag.\n\nViele Grüße"
                let planned = draft
                _ = try? await AppCore.run { try $0.sendLater(draft: planned, at: at) }
            }
            await refreshSidebar()
            navigate("outbox")
        case "compact":
            var s = settings
            s.density = .compact
            save(s)
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            if rows.count > 1 { mail.expandedRows = [rows[1].id] }
        case "medium":
            var s = settings
            s.density = .medium
            save(s)
            navigate("all-inboxes", select: rows.first?.id ?? 0)
        case "dust":
            DustLink.freeze = 0.45
            navigate("home")
            try? await Task.sleep(nanoseconds: 800_000_000)
            NotificationCenter.default.post(name: DustLink.testNote, object: nil)
        case "header":
            // Kopf mit Anbieter-Zeichen: das Demo-Konto tut für das Bild so, als läge es bei Google.
            if let section = sections.first(where: { $0.accountId != 0 }), let inbox = section.items.first {
                testAccountEmail = "demo@gmail.com"
                await refreshSidebar()
                navigate(inbox.key, select: rows.first?.id ?? 0)
            }
        case "leiste":
            sidebarCollapsed = false
            navigate("all-inboxes", select: rows.first?.id ?? 0)
        case "aufraeumen", "aufraeumen-start":
            if !settings.aiEnabled { toggleAi() }
            sidebarCollapsed = false
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            aiReady = true
            let now = Int64(Date().timeIntervalSince1970)
            sheet = LaunchOptions.current.view == "aufraeumen" ? .cleanup(from: 1, to: now + 86_400 * 400) : .cleanup(from: 0, to: 0)
        case "ortsmenue":
            sidebarCollapsed = true
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            try? await Task.sleep(nanoseconds: 600_000_000)
            openPlaces += 1
        case "collapsed":
            sidebarCollapsed = true
            navigate("all-inboxes", select: rows.first?.id ?? 0)
        case "bigthought":
            navigate("home")
            try? await Task.sleep(nanoseconds: 800_000_000)
            openBigThought(example: true)
        case "bigthought-dust":
            PixelDissolveState.freeze = 0.42
            navigate("home")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            openBigThought()
        case "widgets-drag":
            _ = try? await AppCore.run {
                try $0.setHomeLayout(items: [
                    HomeLayoutItem(kind: "reply", size: .large), HomeLayoutItem(kind: "unread", size: .small),
                    HomeLayoutItem(kind: "waiting", size: .small), HomeLayoutItem(kind: "flagged", size: .small),
                    HomeLayoutItem(kind: "invoices", size: .medium), HomeLayoutItem(kind: "invites", size: .medium),
                ])
            }
            navigate("home")
            try? await Task.sleep(nanoseconds: 800_000_000)
            home.editing = true
            try? await Task.sleep(nanoseconds: 400_000_000)
            home.showTestDrag(kind: "flagged", over: "unread", shift: CGSize(width: -40, height: -26))
        case "widgets":
            _ = try? await AppCore.run {
                try $0.setHomeLayout(items: [
                    HomeLayoutItem(kind: "reply", size: .large), HomeLayoutItem(kind: "unread", size: .small),
                    HomeLayoutItem(kind: "waiting", size: .small), HomeLayoutItem(kind: "flagged", size: .small),
                    HomeLayoutItem(kind: "invoices", size: .medium), HomeLayoutItem(kind: "invites", size: .medium),
                ])
            }
            navigate("home")
            try? await Task.sleep(nanoseconds: 800_000_000)
            home.editing = true
        case "signature":
            openSettings()
            if let account = try? await AppCore.run({ try $0.accounts() }).first { sheet = .signature(account) }
        case "window":
            navigate("all-inboxes")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let first = mail.items.first { MessageWindow.show(first.row) }
        case "pdf":
            guard let withPdf = rows.first(where: { $0.hasAttachments }) else { break }
            navigate("all-inboxes", select: withPdf.id)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await mail.reader.openAttachment(0)
        case "print":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await mail.reader.print()
        case "sort":
            navigate("all-inboxes")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await showFolderSort()
        case "attachments":
            navigate("attachments")
        case "other":
            navigate("all-inboxes")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            mail.setFilter("other")
        case "ai":
            if !settings.aiEnabled { toggleAi() }
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            askAi(reply: true)
        case "gmail":
            testAccountEmail = "kai.muster@gmail.com"
            sheet = .addAccount
        case "team":
            if rows.count > 2 {
                let first = rows[0].id, second = rows[1].id
                _ = try? await AppCore.run { try $0.setWorkState(messageIds: [first], state: .inProgress) }
                _ = try? await AppCore.run { try $0.setWorkState(messageIds: [second], state: .done) }
                if rows.count > 3 {
                    let fourth = rows[3].id
                    _ = try? await AppCore.run { try $0.assignMessages(messageIds: [fourth], name: "Simone") }
                }
                let third = rows[2].id
                _ = try? await AppCore.run { try $0.setCategory(messageIds: [third], name: "Angebot", on: true) }
            }
            navigate("all-inboxes", select: rows.first?.id ?? 0)
        case "order":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await mail.reader.orderFromMessage()
        case "away":
            openSettings()
            if let account = try? await AppCore.run({ try $0.accounts() }).first { sheet = .outOfOffice(account) }
        case "search":
            searchText = "Angebot"
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            mail.withAttachment = false
            mail.period = "30"; mail.periodTitle = "Letzte 30 Tage"
            mail.searchFiltersChanged()
        case "quick":
            navigate("all-inboxes", select: rows.first?.id ?? 0)
            if rows.count > 1 { mail.testHover = rows[1].id }
        case "snoozed":
            if rows.count > 2, let at = AppCore.engine.sendLaterOptions().first?.at {
                let ids = [rows[1].id, rows[2].id]
                _ = try? await AppCore.run { try $0.snoozeMessages(messageIds: ids, until: at) }
            }
            await refreshSidebar()
            navigate("smart:snoozed")
        case "servers":
            navigate("calendar")
            try? await Task.sleep(nanoseconds: 600_000_000)
            sheet = .servers
        case "calendar":
            _ = try? await AppCore.run { try $0.setUiState(key: "calendar_mode", value: "month") }
            navigate("calendar")
        case "calsearch":
            CalendarView.testQuery = "Team"
            navigate("calendar")
        case "reminder":
            navigate("calendar")
            reminders = [Reminder(eventId: 1, start: 0, title: "Baubesprechung Neubau Kita", whenLabel: "Heute, 10:00 – 11:00",
                                  location: "Baustelle Lindenweg", color: "#E8833A", distance: "In 15 Minuten")]
        case "attendees":
            navigate("calendar")
            if var draft = try? await AppCore.run({ try $0.newEvent(start: 0) }) {
                draft.title = "Abnahme Videoanlage"
                draft.attendees = [
                    Attendee(name: "Anna Schmidt", email: "anna.schmidt@bau-schmidt.example", status: "accepted", statusLabel: "Zugesagt"),
                    Attendee(name: "", email: "m.becker@becker-logistik.example", status: "", statusLabel: "Offen"),
                ]
                sheet = .event(draft)
            }
        case "week", "day":
            let which = view
            _ = try? await AppCore.run { try $0.setUiState(key: "calendar_mode", value: which) }
            navigate("calendar")
        case "contacts":
            navigate("contacts")
        case "invitation":
            let invite = rows.first { $0.subject.contains("Einladung: Baubesprechung") } ?? rows.first
            navigate("all-inboxes", select: invite?.id ?? 0)
        case "eventhint":
            let source = rows.first { $0.subject.contains("Wartungstermin Alarmanlage") } ?? rows.first
            navigate("all-inboxes", select: source?.id ?? 0)
        case "event":
            let source = rows.first { $0.subject.contains("Wartungstermin Alarmanlage") } ?? rows.first
            navigate("all-inboxes", select: source?.id ?? 0)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await self.mail.reader.eventFromMessage()
        case "liste-ki", "aufbereitet":
            // Bildschirmfoto: KI an (das Beispielkonto antwortet ohne echte KI): Liste mit KI-Zeilen bzw. Mail aufbereitet.
            var st = settings
            st.aiEnabled = true
            save(st)
            navigate("all-inboxes", select: view == "aufbereitet" ? (rows.dropFirst().first?.id ?? 0) : 0)
        case "newsletter":
            let letter = rows.first { $0.subject.contains("Videoüberwachung") && $0.sender.contains("aktuell") } ?? rows.first
            navigate("all-inboxes", select: letter?.id ?? 0)
        case "settings", "updates", "settings-pro":
            openSettings()
        case "game", "spiel-boss", "spiel-warp":
            navigate("home")
            try? await Task.sleep(nanoseconds: 500_000_000)
            openGame(demo: true)
        default:
            navigate("home")
        }
        lastSync = Date()
        showIdleStatus()
    }

    func endIntro() {
        withAnimation(.easeOut(duration: 0.22)) { introShown = false }
    }

    // ---------- Mini-Spiel hinter der 42 ----------

    func toggleHeaderName() {
        withAnimation(.easeOut(duration: 0.18)) { headerName.toggle() }
        let value = headerName ? "1" : "0"
        Task { await AppCore.quiet("Kopf") { try $0.setUiState(key: "header_name", value: value) } }
    }

    func setRowLines(_ level: Int) {
        rowLines = level
        let value = String(level)
        Task { await AppCore.quiet("Trennstriche") { try $0.setUiState(key: "row_lines", value: value) } }
    }

    func setHeaderAddresses(_ on: Bool) {
        headerAddresses = on
        let value = on ? "1" : "0"
        Task { await AppCore.quiet("Adressen im Mailkopf") { try $0.setUiState(key: "header_addresses", value: value) } }
    }

    func setChatView(_ on: Bool) {
        chatView = on
        let value = on ? "1" : "0"
        Task {
            await AppCore.quiet("Ansicht") { try $0.setUiState(key: "chat_view", value: value) }
            await mail.reader.loadChat()
        }
    }

    func setSenderLogos(_ on: Bool) {
        senderLogos = on
        let value = on ? "1" : "0"
        Task {
            await AppCore.quiet("Firmenlogos") { try $0.setUiState(key: "sender_logos", value: value) }
            if on { mail.loadLogos() } else { mail.logos = [:] }
        }
    }

    func refreshAiAuto() {
        aiAuto = AppCore.engine.aiAuto()
        refreshCleanup()
    }

    func setAiList(_ on: Bool) {
        aiList = on
        Task { await AppCore.quiet("KI") { try $0.setUiState(key: "ai_list", value: on ? "1" : "0") } }
        if on { mail.loadAiLines() }
    }

    func setAiTidy(_ on: Bool) {
        aiTidy = on
        Task { await AppCore.quiet("KI") { try $0.setUiState(key: "ai_tidy", value: on ? "1" : "0") } }
    }

    func setAiAuto(_ on: Bool) {
        let value = on ? "1" : "0"
        Task {
            await AppCore.quiet("KI") { try $0.setUiState(key: "ai_auto", value: value) }
            aiAuto = AppCore.engine.aiAuto()
        refreshCleanup()
            if on && !aiAuto { showToast("Erst die KI einrichten, dann geht das automatisch", seconds: 4) }
        }
    }

    /// Antwortfenster mit einem Antwort-Baustein der KI (der Text steht schon über der Signatur).
    func replyWithOption(messageId: Int64, text: String) async {
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            let draft = try await AppCore.run { try $0.replyDraftWith(messageId: messageId, text: text) }
            ComposeWindow.open(draft: draft, accounts: accounts)
        } catch {
            Log.write("Antwort-Baustein: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Antwort aus dem Chat: der Kern macht daraus eine normale Mail (Anrede, Signatur, Verlauf).
    /// `edit` öffnet sie zum Bearbeiten, sonst geht sie mit Bedenkzeit raus.
    func chatReply(replyTo: Int64, text: String, edit: Bool) async -> Bool {
        do {
            let draft = try await AppCore.run { try $0.chatReply(replyTo: replyTo, text: text) }
            if edit {
                let accounts = try await AppCore.run { try $0.accounts() }
                ComposeWindow.open(draft: draft, accounts: accounts)
                return false
            }
            let wait = try await AppCore.run { $0.undoSendSeconds() }
            if wait > 0 {
                let entry = try await AppCore.run { try $0.sendWithUndo(draft: draft) }
                await afterQueued(entry)
            } else {
                let outcome = try await AppCore.run { try $0.send(draft: draft) }
                await afterSent(outcome)
            }
            return true
        } catch {
            Log.write("Chat-Antwort: \(error.text)")
            showMessage(error.text)
            return false
        }
    }

    /// Antwort direkt aus der Mitteilung (wie Android): kurzer Text, Zitat und Empfänger macht der Kern.
    func quickReply(messageId: Int64, text: String) async {
        do {
            let draft = try await AppCore.run { try $0.replyDraftWith(messageId: messageId, text: text) }
            let wait = try await AppCore.run { $0.undoSendSeconds() }
            if wait > 0 {
                let entry = try await AppCore.run { try $0.sendWithUndo(draft: draft) }
                await afterQueued(entry)
            } else {
                let outcome = try await AppCore.run { try $0.send(draft: draft) }
                await afterSent(outcome)
            }
        } catch {
            Log.write("Antworten aus Mitteilung: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Moduswahl auf dem Startbild (Kai, 14.12.2026): still, ohne Meldung.
    func setPlayful(_ on: Bool) {
        guard playful != on else { return }
        playful = on
        Task { await AppCore.quiet("Modus") { try $0.setUiState(key: "fun_mode", value: on ? "1" : "0") } }
    }

    /// Performance-Modus vom Startbild: Bild festhalten, zur Startseite, das Bild zerfällt in feinen Staub.
    func startPerformance() {
        setPlayful(false)
        if animationsEnabled, let shot = PixelDissolveState.capture(columns: 90) {
            dissolve = shot
            DispatchQueue.main.asyncAfter(deadline: .now() + PixelDissolveState.duration + 0.05) {
                if PixelDissolveState.freeze == nil { self.dissolve = nil }
            }
        }
        if accountsCount > 0 { navigate("home") }
        introShown = false
    }

    func togglePlayful() {
        playful.toggle()
        let value = playful ? "1" : "0"
        Task { await AppCore.quiet("Modus") { try $0.setUiState(key: "fun_mode", value: value) } }
        showToast(playful ? "Panik-Modus: alles Verspielte ist an" : "Seriöser Modus: ohne Effekte", seconds: 2.5)
    }

    func openGame(demo: Bool = false) {
        if introShown || (!playful && !demo) { return }
        if game != nil { GameWindow.focus(); return }
        let level = LaunchOptions.current.view == "spiel-boss" ? 4 : 0
        let model = GameModel(spec: AppCore.engine.game(), demo: demo, demoLevel: level)
        // Übergang ins Spiel: das Bild der Mails zerfällt im Spielfenster zu einem Pixel-Strudel.
        if animationsEnabled && (!demo || LaunchOptions.current.view == "spiel-warp") { model.warpImage = Self.windowImage() }
        model.onClose = { Task { @MainActor in AppModel.shared.closeGame() } }
        game = model
        // Das Spiel läuft in einem eigenen, handlichen Fenster neben den Mails.
        GameWindow.show(model)
    }

    /// Bild des Hauptfensters (für den Pixel-Strudel ins Spiel).
    static func windowImage() -> CGImage? {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) ?? NSApp.keyWindow,
              let view = window.contentView, view.bounds.width > 10,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    func closeGame() {
        game = nil
        GameWindow.closeCurrent()
    }

    // ---------- Seitenleiste ----------

    func refreshSidebar() async {
        guard let s = try? await AppCore.run({ try $0.sidebar() }) else { return }
        let accounts = (try? await AppCore.run { try $0.accounts() }) ?? []
        accountEmails = Dictionary(accounts.map { ($0.id, testAccountEmail.isEmpty ? $0.email : testAccountEmail) },
                                   uniquingKeysWith: { a, _ in a })
        var brands: [Int64: String] = [:]
        for a in accounts {
            let id = a.id
            brands[id] = await AppCore.quiet("Anbieterzeichen") { try $0.accountBrand(accountId: id) } ?? ""
        }
        accountBrands = brands
        sections = s
        await refreshFavorites()
        accountsVersion += 1
    }

    func refreshFavorites() async {
        if let f = try? await AppCore.run({ try $0.sidebarFavorites() }) { favorites = f }
        if let p = try? await AppCore.run({ try $0.sidebarPlaces() }) { places = p }
    }

    func isFavorite(_ key: String) -> Bool { favorites.contains { $0.key == key } }

    func toggleFavorite(_ key: String) {
        let on = !isFavorite(key)
        Task {
            do {
                try await AppCore.run { try $0.setSidebarFavorite(key: key, favorite: on) }
                await refreshFavorites()
                showToast(on ? "Als Favorit oben in der Leiste" : "Aus den Favoriten genommen")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    func setExpanded(_ key: String, _ on: Bool) {
        if on { expanded.insert(key) } else { expanded.remove(key) }
        let value = expanded.sorted().joined(separator: "|")
        Task { await AppCore.quiet("Ordner merken") { try $0.setUiState(key: "expanded_folders", value: value) } }
    }

    /// Animationen aus: alles erscheint sofort (ältere Macs). Mit „Bewegung reduzieren“ in macOS ohnehin aus.
    @Published var animationsOff = AnimationSwitch.off

    /// Lesebereich unter der Liste wie Outlook/Thunderbird (Kai, 14.12.2026); Standard rechts.
    @Published var readerBelow = false
    func setReaderBelow(_ on: Bool) {
        withAnimation(animationsEnabled ? .easeInOut(duration: 0.25) : nil) { readerBelow = on }
        Task { await AppCore.quiet("Lesebereich") { try $0.setUiState(key: "reader_below", value: on ? "1" : "0") } }
    }

    func setAnimationsOff(_ on: Bool) {
        AnimationSwitch.off = on
        animationsOff = on
        Task { await AppCore.quiet("Animationen") { try $0.setUiState(key: "anim_off", value: on ? "1" : "0") } }
    }

    func toggleSidebar() {
        withAnimation(Motion.soft) { sidebarCollapsed.toggle() }
        let value = sidebarCollapsed ? "g" : "d"
        Task { await AppCore.quiet("Seitenleiste") { try $0.setUiState(key: "sidebar_view", value: value) } }
    }

    /// Wo man gerade ist, für den Knopf im Kopf (Ansicht ohne Leiste).
    var placeTitle: String {
        switch page {
        case .settings: return "Einstellungen"
        case .calendar: return "Kalender"
        case .contacts: return "Kontakte"
        case .attachments: return "Anhänge"
        case .outbox: return "Geplant"
        default: break
        }
        if currentKey == "all-inboxes" { return "Alle Eingänge" }
        if currentKey.hasPrefix("account:"), let id = Int64(currentKey.dropFirst(8)),
           let section = sections.first(where: { $0.accountId == id }) { return section.title }
        for section in sections {
            if let item = section.items.first(where: { $0.key == currentKey }) {
                return section.accountId != 0 ? section.title + " · " + item.title : item.title
            }
        }
        return mail.title.isEmpty ? "Mails" : mail.title
    }

    func setSidebarBlack(_ on: Bool) {
        sidebarBlack = on
        let value = on ? "1" : "0"
        Task { await AppCore.quiet("Seitenleiste in Schwarz") { try $0.setUiState(key: "sidebar_black", value: value) } }
    }

    // ---------- Navigation ----------

    /// Zeigt ein Postfach (oder die Startseite) und wählt es in der Seitenleiste aus.
    /// Ein Konto öffnen: seinen Posteingang. Hat das Konto noch keine Ordner (frisch angemeldet, erster Abgleich
    /// läuft noch oder ging schief), trotzdem hinspringen und den Abgleich anstoßen, statt gar nichts zu tun
    /// (Kai, 07.12.2026: neues Google-Konto ließ sich weder oben noch in der Leiste anklicken).
    func openAccount(_ section: SidebarSection) {
        if let inbox = section.items.first(where: { $0.icon == .inbox }) ?? section.items.first(where: { $0.key != "calendar" }) {
            navigate(inbox.key)
            return
        }
        let id = section.accountId
        navigate("account:\(id)")
        let email = accountEmails[id] ?? ""
        Task {
            showToast("Die Ordner von \(section.title) werden gerade abgeholt …", seconds: 30)
            // Alle Ordner holen (der Abgleich nur des Eingangs reicht für ein Konto ohne Ordner nicht).
            let report = await AppCore.quiet("Konto abgleichen") { e -> SyncReport in
                _ = e.flushChanges()
                return e.syncAll()
            }
            await refreshSidebar()
            if let now = sections.first(where: { $0.accountId == id }),
               let inbox = now.items.first(where: { $0.icon == .inbox }) ?? now.items.first(where: { $0.key != "calendar" }) {
                showToast("\(section.title) ist jetzt abgeglichen.", seconds: 3)
                if currentKey == "account:\(id)" { navigate(inbox.key) }
                return
            }
            // Sagen, woran es liegt, statt einen leeren Eingang stehen zu lassen.
            let problems = (report?.errors ?? []) + (report?.offline ?? [])
            let mine = problems.filter { p in
                (!email.isEmpty && p.localizedCaseInsensitiveContains(email)) || p.localizedCaseInsensitiveContains(section.title)
            }
            let why = (mine.isEmpty ? (problems.count == 1 ? problems : []) : mine).joined(separator: " ")
            Log.write("Konto \(section.title) ohne Ordner: \(why.isEmpty ? "kein Fehler gemeldet" : why)")
            showMessage(why.isEmpty
                ? "\(section.title) hat noch keine Ordner vom Server bekommen. Bitte unter Einstellungen > Konten die Servereinstellungen prüfen oder das Konto neu anmelden."
                : "\(section.title) lässt sich nicht abgleichen: \(why)")
        }
    }

    func navigate(_ key: String, select: Int64 = 0) {
        if key != "everything" { clearSearch() }
        show(key, select: select)
    }

    private func show(_ key: String, select: Int64) {
        currentKey = key
        if key == "home" {
            withAnimation(Motion.page) { page = .home }
            Task { await home.open() }
            return
        }
        if key == "outbox" {
            // Geplante Mails: eine eigene Seite, keine Mailliste.
            withAnimation(Motion.page) { page = .outbox }
            return
        }
        if key == "attachments" {
            // Die Übersicht aller Anhänge ist eine eigene Seite, keine Mailliste.
            withAnimation(Motion.page) { page = .attachments }
            return
        }
        if key == "calendar" || key == "contacts" {
            withAnimation(Motion.page) { page = key == "calendar" ? .calendar : .contacts }
            return
        }
        // Kai: Wer in den Posteingang kommt, landet immer auf „Alle“.
        let fresh = page != .mail
        if fresh { mail.filter = "everything"; mail.chip = nil }
        withAnimation(Motion.page) { page = .mail }
        if fresh { NotificationCenter.default.post(name: ListSplitView.shown, object: nil) }
        let search = key == "everything" ? searchText.trimmingCharacters(in: .whitespaces) : nil
        Task { await mail.load(key, select: select, search: search) }
    }

    func openSettings() {
        clearSearch()
        currentKey = "settings"
        withAnimation(Motion.page) { page = .settings }
    }

    /// Einstellungen mit einem bestimmten Bereich aufgeklappt öffnen (z. B. „Anhänge ablegen“ aus der Liste).
    @Published var settingsSectionWanted: String?

    func openSettings(section: String) {
        settingsSectionWanted = section
        openSettings()
    }

    // ---------- Anhänge ablegen (Kai, 13.12.2026; Mac 29.12.2026 wie Android) ----------

    /// Die eine leise Zeile über der Liste, leer wenn nichts zu tun ist.
    @Published var filingHint = ""
    /// Zählt hoch, wenn etwas abgelegt wurde (Ablage-Bereich und Lesefenster laden dann neu).
    @Published var filingVersion = 0
    /// Die Anmeldung bei Google Drive läuft im Browser.
    @Published var driveWaiting = false
    private var filingRunning = false

    /// Im Hintergrund neue Anhänge einordnen und hochladen bzw. in den Ordner schreiben. Ist die Ablage aus,
    /// kostet das nichts. Läuft nach jedem Abgleich.
    func runFiling() {
        guard !filingRunning else { return }
        filingRunning = true
        Task {
            var filed = 0
            for _ in 0..<40 {
                guard let st = try? await AppCore.run({ $0.filingStep(limit: 5) }) else { break }
                filed += Int(st.filed)
                if !st.more { break }
            }
            let hint = (try? await AppCore.run { $0.filingHint() }) ?? ""
            if hint != filingHint { withAnimation(Motion.soft) { filingHint = hint } }
            if filed > 0 { filingVersion += 1 }
            filingRunning = false
        }
    }

    func filingChanged() {
        filingVersion += 1
        Task {
            let hint = (try? await AppCore.run { $0.filingHint() }) ?? ""
            if hint != filingHint { withAnimation(Motion.soft) { filingHint = hint } }
        }
        runFiling()
    }

    /// Google Drive verbinden: Anmeldung im Browser, danach legt Mail42 seinen Ordner „Mail42“ an.
    func connectDrive() {
        guard !driveWaiting else { return }
        Task {
            let url: String
            do { url = try await AppCore.run { try $0.filingDriveBegin() } } catch {
                showMessage(error.text.isEmpty ? "Drive-Anmeldung ging nicht" : error.text)
                return
            }
            guard let link = URL(string: url), NSWorkspace.shared.open(link) else {
                AppCore.engine.filingDriveCancel()
                showMessage("Der Browser ließ sich nicht öffnen.")
                return
            }
            driveWaiting = true
            do {
                let s = try await AppCore.run { try $0.filingDriveFinish() }
                driveWaiting = false
                NSApp.activate(ignoringOtherApps: true)
                showToast(s.driveEmail.isEmpty ? "Google Drive verbunden" : "Google Drive verbunden (\(s.driveEmail))")
                filingChanged()
            } catch {
                let wasWaiting = driveWaiting
                driveWaiting = false
                if wasWaiting { showMessage(error.text.isEmpty ? "Drive-Anmeldung fehlgeschlagen" : error.text) }
            }
        }
    }

    func cancelDrive() {
        driveWaiting = false
        AppCore.engine.filingDriveCancel()
    }

    func showWelcome() {
        currentKey = "welcome"
        page = .welcome
    }

    /// Nach Konto- oder Einstellungsänderungen alles neu aufbauen.
    func reloadAll(_ key: String? = nil) async {
        let accounts = (try? await AppCore.run { try $0.accounts() }) ?? []
        accountsCount = accounts.count
        await refreshSidebar()
        if accounts.isEmpty {
            syncTimer?.invalidate()
            syncTimer = nil
            showWelcome()
            return
        }
        if syncTimer == nil {
            syncTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.sync() }
            }
        }
        let fallback = ["welcome", "settings", "everything", "attachments", "outbox", "calendar", "contacts"].contains(currentKey) ? "home" : currentKey
        navigate(key ?? fallback)
    }

    func addDemo() async {
        _ = await AppCore.quiet("Demo") { try $0.addDemoAccount() }
        await reloadAll("all-inboxes")
    }

    // ---------- Suche ----------

    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.applySearch()
        }
    }

    private func clearSearch() {
        guard !searchText.isEmpty else { return }
        suppressSearch = true
        searchText = ""
        suppressSearch = false
    }

    /// „Hier“ oder „Überall“ gewechselt, während oben schon etwas steht: Suche im neuen Bereich wiederholen.
    func rescopeSearch() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        if mail.searchEverywhere {
            mail.localSearch = ""
            mail.localSearchChanged()
            applySearch()
        } else if currentKey == "everything" {
            navigate(keyBeforeSearch)
            suppressSearch = true
            searchText = query
            suppressSearch = false
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self else { return }
                self.mail.localSearch = query
                self.mail.localSearchChanged()
            }
        } else {
            applySearch()
        }
    }

    /// Sucht in allen Konten. Leeres Feld führt dorthin zurück, wo man vorher war.
    /// Kai, 15.12.2026: das Feld oben ist die einzige Suche; mit „Hier“ sucht es nur im offenen Ordner.
    private func applySearch() {
        if currentKey == "welcome" { return }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !mail.searchEverywhere && page == .mail && currentKey != "everything" {
            mail.localSearch = query
            mail.localSearchChanged()
            return
        }
        if query.isEmpty {
            if currentKey == "everything" { navigate(keyBeforeSearch) }
            return
        }
        if currentKey != "everything" {
            keyBeforeSearch = ["settings", "home", "attachments", "outbox", "calendar", "contacts"].contains(currentKey) ? "all-inboxes" : currentKey
        }
        show("everything", select: 0)
        mail.searchServerLater(query)
    }

    // ---------- Volltext-Index ----------

    /// Stand des Suchindex (Kai, 12.12.2026): solange viel fehlt, steht dezent „Mail-Index wird erstellt … N %“.
    @Published var indexState: SearchIndexState?
    private var indexing = false

    /// Baut den Volltext-Index im Hintergrund in kleinen Schritten auf (nach jedem Abgleich).
    func buildSearchIndex() {
        guard !indexing else { return }
        indexing = true
        Task {
            defer { indexing = false }
            // Tempo-Basis (14.12.2026, alle Plattformen): erst die Inhalte der letzten 12 Monate im Hintergrund
            // nachladen, dann den Suchindex weiterbauen. Mails öffnen sich danach ohne Warten.
            while true {
                let left = await AppCore.quiet("Inhalte vorladen") { $0.prefetchBodies(max: 100) } ?? 0
                if left == 0 { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            while true {
                guard let state = try? await AppCore.run({ try $0.searchIndexStep(limit: 150) }) else { break }
                // Nur weitergeben, wenn sich die angezeigte Prozentzahl ändert (Kai, 19.12.2026: Ruckeln).
                // Jede Zuweisung zeichnet sonst alle 150 ms die ganze App neu.
                func pct(_ s: SearchIndexState?) -> Int { guard let s, s.total > 0 else { return -1 }; return Int(s.indexed * 100 / s.total) }
                let showBefore = indexState.map { $0.total > $0.indexed + 300 } ?? false
                let showNow = state.total > state.indexed + 300
                if indexState == nil || state.done || showBefore != showNow || pct(indexState) != pct(state) { indexState = state }
                if state.done { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    // ---------- KI und Hell/Dunkel ----------

    func toggleAi() {
        var s = settings
        s.aiEnabled.toggle()
        save(s)
        Task {
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
        }
    }

    func toggleTheme() {
        var s = settings
        s.themeMode = windowDark ? .light : .dark
        save(s)
    }

    /// Einstellungen speichern und sofort anwenden (Farben, Schriften, Abstände).
    func save(_ s: AppSettings) {
        do {
            try AppCore.engine.saveSettings(settings: s)
        } catch {
            Log.write("Einstellungen: \(error.text)")
        }
        settings = AppCore.engine.settings()
        lightTheme = AppCore.engine.theme(dark: false)
        darkTheme = AppCore.engine.theme(dark: true)
        Fonts.family = settings.fontFamily
        aiAuto = AppCore.engine.aiAuto()
        refreshCleanup()
    }

    // ---------- Mails mit KI aufräumen ----------

    /// Liest neu, ob eine KI bereit ist, ob es einen Vorschlag gibt und was sich zurücknehmen lässt.
    func refreshCleanup() {
        Task {
            // Das Beispielkonto zeigt das Aufräumen auch ohne verbundene KI (mit Beispielvorschlägen).
            let demo = LaunchOptions.current.demo
            let state = await AppCore.quiet("Aufräumen") { e -> (Bool, CleanupHint, CleanupLast) in
                let ready = e.aiSetup().ready || (demo && e.settings().aiEnabled)
                return (ready, e.cleanupHint(), e.cleanupLast())
            }
            guard let state else { return }
            aiReady = state.0
            cleanupHint = state.0 && !state.1.key.isEmpty ? state.1 : nil
            cleanupLast = state.2
        }
    }

    /// Öffnet das Aufräumen; mit einem Vorschlag gleich für dessen Zeitraum.
    func openCleanup(hint: CleanupHint? = nil) {
        guard aiReady else {
            showMessage("Aufräumen geht nur mit eingeschalteter KI (Einstellungen, Pro, „KI“).")
            return
        }
        sheet = .cleanup(from: hint?.from ?? 0, to: hint?.to ?? 0)
    }

    func dismissCleanupHint() {
        cleanupHint = nil
        Task { await AppCore.quiet("Aufräumen") { try $0.cleanupHintDismiss() } }
    }

    func applyCleanup(_ choices: [CleanupChoice]) async {
        do {
            let outcome = try await AppCore.run { try $0.cleanupApply(choices: choices) }
            cleanupHint = nil
            showMoved(outcome)
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
            refreshCleanup()
        } catch {
            Log.write("Aufräumen: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Das letzte Aufräumen zurücknehmen. Was der Server schon bewegt hat, wird nach einem Abgleich gesucht.
    func undoCleanup() async {
        do {
            var back = try await AppCore.run { try $0.cleanupUndo() }
            if back.missing > 0 {
                showToast("Hole die Mails zurück …", seconds: 20)
                _ = await AppCore.quiet("Aufräumen") { e -> SyncReport in
                    _ = e.flushChanges()
                    return e.syncAll()
                }
                let again = try await AppCore.run { try $0.cleanupUndo() }
                back = CleanupUndone(restored: back.restored + again.restored, missing: again.missing,
                                     message: again.missing == 0
                                        ? "\(back.restored + again.restored) Mails wieder an ihrem Platz"
                                        : "\(back.restored + again.restored) Mails wieder an ihrem Platz, \(again.missing) noch nicht gefunden")
            }
            showMessage(back.message)
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
            await refreshSidebar()
            refreshCleanup()
        } catch {
            Log.write("Aufräumen rückgängig: \(error.text)")
            showMessage(error.text)
        }
    }

    // ---------- Mails in Ordner sortieren ----------

    func showFolderSort() async {
        do {
            let suggestions = try await AppCore.run { try $0.suggestFolders() }
            sheet = .folderSort(suggestions)
        } catch {
            Log.write("Ordner sortieren: \(error.text)")
            showMessage(error.text)
        }
    }

    func applyFolderMoves(_ moves: [FolderMove]) async {
        guard !moves.isEmpty else { return }
        do {
            let outcome = try await AppCore.run { try $0.applyMoves(moves: moves) }
            showMoved(outcome)
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
        } catch {
            Log.write("Ordner sortieren: \(error.text)")
            showMessage(error.text)
        }
    }

    // ---------- Abgleich und „Deep Thought“ ----------

    /// Seit wann der Server nicht erreichbar ist (nil = alles gut) und ob das schon gesagt wurde.
    private var offlineSince: Date?
    private var offlineTold = false
    /// Je Konto: seit wann der Server nicht antwortet (nur gezählt, solange der Mac Netz hat).
    private var accountDownSince: [String: Date] = [:]
    /// Leise Zeile über der Liste, z. B. „Klug: Server nicht erreichbar seit 14:05“ (erst nach 15 Minuten am Stück).
    @Published var offlineLine: String?

    /// `onlyClear`: aus dem Abgleich der übrigen Ordner. Ein Konto, das dort geantwortet hat, ist erreichbar;
    /// neue Einträge kommen nur aus dem Posteingangs-Abgleich (Kai 15.12.2026: Zeile stand da, obwohl Mails kamen).
    func trackOffline(_ offline: [String], onlyClear: Bool = false) {
        if netWasDown { accountDownSince = [:]; offlineLine = nil; return }
        let names = Set(offline.map { line -> String in
            if let r = line.range(of: ": ") { return String(line[..<r.lowerBound]) }
            return line
        })
        let now = Date()
        accountDownSince = accountDownSince.filter { names.contains($0.key) }
        if !onlyClear { for n in names where accountDownSince[n] == nil { accountDownSince[n] = now } }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let long = accountDownSince.filter { now.timeIntervalSince($0.value) >= 15 * 60 }
            .sorted { $0.key < $1.key }
            .map { "\($0.key): Server nicht erreichbar seit \(f.string(from: $0.value))" }
        let line = long.isEmpty ? nil : long.joined(separator: " · ")
        if line != offlineLine { withAnimation(Motion.soft) { offlineLine = line } }
    }
    /// Läuft gerade der leise Abgleich der übrigen Ordner, Kalender und Kontakte?
    private var restSyncing = false

    /// Abgleich wie auf Android: erst nur die Posteingänge (alle Konten gleichzeitig, dafür läuft die
    /// Anzeige), danach leise der Rest. Ist der Server nur kurz weg, bleibt es still; ein Hinweis kommt
    /// erst nach 15 Minuten oder gleich, wenn man selbst abgleicht. Fehler zum Handeln (Passwort) immer.
    func sync(manual: Bool = false) async {
        if syncing || accountsCount == 0 { return }
        syncing = true
        retryTimer?.invalidate()
        setStatus(.busy, "Deep Thought holt Mails ab …")
        mail.busy = true
        defer {
            syncing = false
            mail.busy = false
        }
        let began = Date()
        guard let report = try? await AppCore.run({ $0.syncInbox() }) else { return }
        Log.write(String(format: "Abgleich Posteingang: %d neue Mails in %.1f s%@%@", Int(report.newMessages), Date().timeIntervalSince(began),
                         report.errors.isEmpty ? "" : ", Fehler: " + report.errors.joined(separator: " | "),
                         report.offline.isEmpty ? "" : ", nicht erreichbar: " + report.offline.joined(separator: " | ")))
        syncFailed = !report.errors.isEmpty
        // Kai, 15.12.2026: keine Meldung mehr, nur nach 15 Minuten eine leise Zeile über der Liste, je Konto.
        trackOffline(report.offline)
        if syncFailed {
            setStatus(.error, "Deep Thought kommt nicht durch.", report.errors.joined(separator: "\n"))
        } else {
            lastSync = Date()
        }
        if !report.offline.isEmpty {
            // Still neu versuchen, die Mails stehen ja da.
            retryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                Task { @MainActor in await self?.sync() }
            }
        }
        if report.newMessages > 0 || !syncFailed {
            await refreshSidebar()
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
        }
        if !syncFailed {
            if report.newMessages > 0 { await announceNewMails(report.newMessages) } else { showIdleStatus(force: true) }
            await notifySuggestion()
            refreshCleanup()
            buildSearchIndex()
            runFiling()
        }
        if !restSyncing {
            restSyncing = true
            let told = syncFailed
            Task {
                let rest = try? await AppCore.run { $0.syncAll() }
                restSyncing = false
                if let rest {
                    trackOffline(rest.offline, onlyClear: true)
                    if !told, let first = rest.errors.first { Log.write("Abgleich Rest: \(first)") ; showToast(first, seconds: 5) }
                    if rest.newMessages > 0 {
                        await refreshSidebar()
                        if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
                    }
                }
            }
        }
    }

    /// Ist Mail42 nicht vorn, meldet Deep Thought den ersten Vorschlag, der noch nicht gemeldet wurde
    /// (wie Android: „bt_suggestions“ = „0“ schaltet aus, gemeldete Schlüssel stehen in „bt_notified“).
    private func notifySuggestion() async {
        guard !NSApp.isActive, AppCore.engine.uiState(key: "bt_suggestions") != "0" else { return }
        guard let list = try? await AppCore.run({ try $0.bigThoughtSuggestions(limit: 5) }) else { return }
        var done = AppCore.engine.uiState(key: "bt_notified").split(separator: "\n").map(String.init)
        guard let next = list.first(where: { !done.contains($0.key) }) else { return }
        Notifier.suggestion(next)
        done.append(next.key)
        let value = done.suffix(200).joined(separator: "\n")
        _ = await AppCore.quiet("Vorschläge merken") { try $0.setUiState(key: "bt_notified", value: value) }
    }

    private func setStatus(_ state: OrbitState, _ text: String, _ detail: String? = nil) {
        orbit = state
        statusText = text
        statusDetail = detail
    }

    /// Ruhezustand: „Alles aktuell · vor 3 Min.“
    func showIdleStatus(force: Bool = false) {
        if syncing || syncFailed { return }
        if !force && Date() < statusHoldUntil { return }
        guard let last = lastSync else {
            setStatus(.idle, accountsCount == 0 ? "" : "Mail42")
            return
        }
        let minutes = Int(Date().timeIntervalSince(last) / 60)
        setStatus(.idle, minutes < 1 ? "Alles aktuell · gerade eben" : "Alles aktuell · vor \(minutes) Min.")
    }

    /// Die Zahl neuer Mails „rechnet“ kurz, dann steht sie fest. Dazu eine kleine Meldung unten rechts.
    private func announceNewMails(_ count: UInt32) async {
        // Nur Wichtiges meldet sich (Kai): keine Newsletter, kein „noreply“, nichts doppelt. Ist Mail42 vorn,
        // gilt alles als gesehen und wird später nicht noch einmal gemeldet.
        if LaunchOptions.current.view == nil, let worth = await AppCore.quiet("Meldungen", { $0.mailsToNotify() }) {
            if !NSApp.isActive { Notifier.mails(worth) }
        }
        orbit = .idle
        statusDetail = nil
        if animationsEnabled {
            for _ in 0..<11 {
                statusText = "\(Int.random(in: 10..<100)) neue Mails"
                try? await Task.sleep(nanoseconds: 55_000_000)
            }
        }
        switch count {
        case 42: statusText = "42 neue Mails. Die Antwort. Natürlich."
        case 1: statusText = "1 neue Mail"
        default: statusText = "\(count) neue Mails"
        }
        statusHoldUntil = Date().addingTimeInterval(8)
        showToast(count == 1 ? "Keine Panik. 1 neue Mail." : "Keine Panik. \(count) neue Mails.")
    }

    // ---------- Meldung unten rechts ----------

    func showToast(_ text: String, seconds: Double = 3, undo: Bool = false) {
        toastTask?.cancel()
        let t = Toast(text: text, undo: undo, seconds: seconds)
        withAnimation(.easeOut(duration: 0.18)) { toast = t }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.toast?.id == t.id else { return }
            withAnimation(.easeIn(duration: 0.2)) { self.toast = nil }
        }
    }

    /// Kurze Meldung unten rechts, z. B. wenn etwas nicht geklappt hat.
    func showMessage(_ text: String) { showToast(text, seconds: 4.5) }

    /// Nach dem Speichern oder Löschen eines Termins: sagt, ob Einladungen hinausgingen oder was hakte.
    func showOutcome(_ outcome: SendOutcome) {
        let text = [outcome.message, outcome.warning].filter { !$0.isEmpty }.joined(separator: " ")
        if !text.isEmpty { showMessage(text) }
    }

    // ---------- Erinnerungen an Termine ----------

    /// Fällige Erinnerungen, die älteste zuerst. Die Karte unten rechts zeigt die erste.
    @Published var reminders: [Reminder] = []
    private var reminderTimer: Timer?

    // ---------- Push (IMAP IDLE) und Netz ----------

    private var pushRunning = false
    private var pathMonitor: NWPathMonitor?
    private var netWasDown = false
    private var lastRoute: String?
    private var pushActivity: NSObjectProtocol?

    /// Push statt Abholen (wie Android): Der Kern wartet per IMAP IDLE, bis der Server eine neue Mail meldet,
    /// dann wird nur der Posteingang leise abgeglichen. Läuft auch bei minimiertem oder verdecktem Fenster.
    /// Der Abgleich alle drei Minuten bleibt als Netz darunter.
    func startPush() {
        if pushRunning || LaunchOptions.current.view != nil { return }
        pushRunning = true
        // Kein App Nap, solange gewartet wird: sonst kommen Mails bei verdecktem Fenster verspätet an.
        pushActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                             reason: "Mail42 wartet auf neue Mails")
        watchNetwork()
        Task { [weak self] in
            var quiet = 0
            while let self, self.pushRunning {
                if self.accountsCount == 0 {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    continue
                }
                let changed = await Self.waitForMail(seconds: 25 * 60)
                if !self.pushRunning { break }
                if changed {
                    quiet = 0
                    await self.pushSync()
                } else {
                    quiet += 1
                    if quiet > 3 { try? await Task.sleep(nanoseconds: 30_000_000_000) } // Server ohne IDLE: nicht im Kreis drehen
                }
            }
        }
    }

    /// Wartet auf einem eigenen Faden (das Warten blockiert bis zu 25 Minuten).
    nonisolated private static func waitForMail(seconds: UInt32) async -> Bool {
        await withCheckedContinuation { done in
            Thread.detachNewThread {
                let changed = AppCore.engine.waitForMail(maxSeconds: seconds)
                done.resume(returning: changed)
            }
        }
    }

    func stopPush() {
        pushRunning = false
        if let a = pushActivity { ProcessInfo.processInfo.endActivity(a) }
        pushActivity = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        Thread.detachNewThread { AppCore.engine.stopWaiting() }
    }

    /// Meldet, wenn das Netz zurück ist: Wartendes im Postausgang geht sofort raus, der Eingang wird abgeglichen.
    private func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            let route = path.availableInterfaces.map(\.name).joined(separator: ",")
            Task { @MainActor in
                guard let self else { return }
                if !up { self.netWasDown = true; self.accountDownSince = [:]; self.offlineLine = nil; return }
                // Netzwechsel (z. B. WLAN → Kabel): die alte IDLE-Verbindung ist tot. Sofort neu warten und
                // den Eingang abgleichen, damit keine Mail verloren geht (Kai, 11.12.2026: neue Mails sofort).
                let switched = self.lastRoute != nil && self.lastRoute != route
                self.lastRoute = route
                if switched && !self.netWasDown {
                    Thread.detachNewThread { AppCore.engine.stopWaiting() }
                    await self.pushSync()
                    return
                }
                guard self.netWasDown else { return }
                self.netWasDown = false
                Thread.detachNewThread { AppCore.engine.stopWaiting() }
                if let r = await AppCore.quiet("Postausgang", { $0.networkBack() }) {
                    for line in r.sent { self.showToast(line) }
                }
                self.offlineSince = nil
                self.offlineTold = false
                self.accountDownSince = [:]
                self.offlineLine = nil
                await self.pushSync()
            }
        }
        monitor.start(queue: DispatchQueue(label: "mail42.netz"))
        pathMonitor = monitor
    }

    /// Nur den Posteingang leise abgleichen (ohne „Deep Thought holt …“ oben).
    private func pushSync() async {
        if syncing { return }
        guard let report = try? await AppCore.run({ $0.syncInbox() }) else { return }
        trackOffline(report.offline)
        if report.errors.isEmpty && report.offline.isEmpty { lastSync = Date() }
        if report.newMessages > 0 {
            await refreshSidebar()
            if page == .home { await home.load() } else if page == .mail { await mail.refresh() }
            await announceNewMails(report.newMessages)
        }
    }

    // ---------- Morgenbriefing ----------

    /// Deep Thought als Morgenbriefing (wie Android): einmal am Tag zwischen 7:30 und 11 Uhr eine Mitteilung,
    /// was heute ansteht. Abschaltbar in den Einstellungen (UiState „briefing“ = „0“).
    func checkBriefing() async {
        guard LaunchOptions.current.view == nil, accountsCount > 0, settings.notifications else { return }
        let now = Date()
        let cal = Calendar.current
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        guard minutes >= 7 * 60 + 30, minutes < 11 * 60 else { return }
        let e = AppCore.engine!
        guard e.uiState(key: "briefing") != "0" else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: now)
        guard e.uiState(key: "briefing_last") != today else { return }
        _ = await AppCore.quiet("Briefing") { try $0.setUiState(key: "briefing_last", value: today) }
        let text = await AppCore.quiet("Briefing") { $0.morningBriefing() } ?? ""
        if !text.isEmpty { Notifier.briefing(text) }
    }

    func checkReminders() async {
        // Kai, 14.12.2026: keine Termin-Erinnerungskarte mehr, Termine nur in den Kacheln. Nichts mehr abfragen.
        if !reminders.isEmpty { reminders = [] }
    }

    /// „OK“ (0) oder „In 5 Minuten“ (5).
    func answerReminder(_ reminder: Reminder, again: UInt32) async {
        let id = reminder.eventId, start = reminder.start
        await AppCore.quiet("Erinnerung") { try $0.reminderDone(eventId: id, start: start, againMinutes: again) }
        await checkReminders()
    }

    // ---------- Löschen, Verschieben, Rückgängig ----------

    /// Nach dem Löschen oder Verschieben: Meldung mit „Rückgängig“. Lokal ist alles sofort erledigt,
    /// der Server folgt erst nach der Bedenkzeit.
    func showMoved(_ outcome: MoveOutcome) {
        let seconds = max(3, Int(outcome.undoSeconds) - 2)
        undoIds = outcome.ids
        undoSendId = 0 // die Meldung gehört jetzt dem Verschieben; die Mail geht wie geplant raus
        undoUntil = Date().addingTimeInterval(Double(seconds))
        showToast(outcome.message, seconds: Double(seconds), undo: true)
        moveTask?.cancel()
        let wait = UInt64(outcome.undoSeconds + 1) * 1_000_000_000
        moveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard !Task.isCancelled else { return }
            await self?.pushMoves()
        }
        Task { await refreshSidebar() }
    }

    /// Das letzte Löschen oder Verschieben zurücknehmen (Knopf in der Meldung oder ⌘Z).
    func undoLastMove() async {
        guard let ids = undoIds, !ids.isEmpty, Date() <= undoUntil else { return }
        undoIds = nil
        do {
            let back = try await AppCore.run { try $0.undoMove(messageIds: ids) }
            switch back {
            case 0: showToast("Dafür war es schon zu spät.")
            case 1: showToast("1 Mail ist wieder da.")
            default: showToast("\(back) Mails sind wieder da.")
            }
            if page == .mail { await mail.refresh(select: back > 0 ? ids[0] : 0) }
            await refreshSidebar()
        } catch {
            Log.write("Rückgängig: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Verschobenes nach der Bedenkzeit zum Server bringen.
    private func pushMoves() async {
        guard let report = try? await AppCore.run({ $0.pushChanges() }) else { return }
        for e in report.errors { Log.write("Verschieben: \(e)") }
        if report.errors.contains(where: { $0.contains("abgelehnt") }) {
            showMessage("Der Server hat das Verschieben abgelehnt. Die Mails liegen wieder am alten Platz.")
        }
        if page == .mail { await mail.refresh() }
        await refreshSidebar()
    }

    /// Lokale Änderungen (gelesen, markiert) im Hintergrund zum Server schicken.
    func pushChangesSoon() {
        Task { _ = try? await AppCore.run { $0.pushChanges() } }
    }

    // ---------- Schreiben ----------

    /// Fenster zum Schreiben öffnen: new, reply, reply-all, forward oder draft.
    func compose(_ kind: String, messageId: Int64 = 0) async {
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            if accounts.isEmpty {
                showMessage("Richte zuerst ein Konto ein.")
                return
            }
            let draft = try await AppCore.run { e -> Draft in
                switch kind {
                case "reply": return try e.replyDraft(messageId: messageId, all: false)
                case "reply-all": return try e.replyDraft(messageId: messageId, all: true)
                case "forward": return try e.forwardDraft(messageId: messageId)
                case "draft": return try e.editDraft(messageId: messageId)
                default: return try e.newDraft(accountId: 0)
                }
            }
            ComposeWindow.open(draft: draft, accounts: accounts)
            // Gemeinsames Postfach: vor einer doppelten Antwort warnen.
            if kind == "reply" || kind == "reply-all",
               let warning = try? await AppCore.run({ try $0.replyWarning(messageId: messageId) }), !warning.isEmpty {
                showMessage(warning + " Sprecht euch ab, bevor zwei Antworten rausgehen.")
            }
        } catch {
            Log.write("Schreiben: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Mehrere Mails weiterleiten (Kai 21.12.2026): eine neue Mail, jede markierte Mail hängt als .eml daran.
    func forwardMany(_ ids: [Int64]) async {
        guard !ids.isEmpty else { return }
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            let draft = try await AppCore.run { try $0.forwardMany(messageIds: ids) }
            ComposeWindow.open(draft: draft, accounts: accounts)
        } catch {
            Log.write("Weiterleiten: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Zusammenfassung oder Antwortvorschlag der KI zur offenen Mail.
    func askAi(reply: Bool) {
        let id = page == .mail ? mail.reader.currentId : 0
        if id == 0 {
            showMessage("Öffne zuerst eine Mail, dann kann die KI sie lesen.")
            return
        }
        sheet = .ai(messageId: id, reply: reply)
    }

    /// Antwortfenster mit dem Vorschlag der KI über dem eigenen Text (Signatur, Verlauf).
    func replyWithText(messageId: Int64, text: String) async {
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            var draft = try await AppCore.run { try $0.replyDraft(messageId: messageId, all: false) }
            let own = draft.body.drop(while: { $0 == "\n" || $0 == "\r" })
            let mine = text.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.body = own.isEmpty ? mine : mine + "\n\n" + own
            ComposeWindow.open(draft: draft, accounts: accounts)
        } catch {
            Log.write("KI-Antwort: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Käfer auf der Startseite (wie Android, 06.12.2026): Mail an den Entwickler mit Version und System.
    /// Die Adresse wird einmal gefragt und nur auf diesem Gerät gemerkt (UiState bug_address), nie im Code.
    /// „Fehler melden“ (Kai, 13.12.2026): nur ein Feld für die Beschreibung, die Mail geht direkt an den
    /// Entwickler. Die Adresse ist beim Bauen eingesetzt (Repo-Geheimnis); nur ohne sie gibt es ein Adressfeld.
    func reportBug() async {
        let builtIn = bugReportAddress()
        let saved = AppCore.engine.uiState(key: "bug_address").trimmingCharacters(in: .whitespaces)
        let alert = NSAlert()
        alert.messageText = "Fehler melden"
        alert.informativeText = "Beschreib kurz, was passiert ist. Version und macOS hängt Mail42 selbst an."
        let width: CGFloat = 340
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 120))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isRichText = false
        text.font = NSFont.systemFont(ofSize: 13)
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 4, height: 6)
        scroll.documentView = text
        var addressField: NSTextField?
        if builtIn.isEmpty {
            let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 154))
            scroll.frame.origin.y = 34
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
            field.placeholderString = "An: name@firma.de"
            field.stringValue = saved
            box.addSubview(scroll)
            box.addSubview(field)
            addressField = field
            alert.accessoryView = box
        } else {
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: "Senden")
        alert.addButton(withTitle: "Abbrechen")
        alert.window.initialFirstResponder = text
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let description = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty { showMessage("Bitte kurz beschreiben, was passiert ist."); return }
        let to = builtIn.isEmpty ? (addressField?.stringValue ?? "").trimmingCharacters(in: .whitespaces) : builtIn
        guard to.contains("@") else { showMessage("Bitte eine Adresse eintragen."); return }
        if builtIn.isEmpty { await AppCore.quiet("Fehler melden") { try $0.setUiState(key: "bug_address", value: to) } }
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            guard let account = accounts.first else { showMessage("Richte zuerst ein Konto ein."); return }
            var draft = try await AppCore.run { try $0.newDraft(accountId: account.id) }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            let os = ProcessInfo.processInfo.operatingSystemVersionString
            let first = String(description.split(separator: "\n", omittingEmptySubsequences: true).first ?? "").prefix(60)
            draft.to = to
            draft.subject = "Mail42 Fehler: \(first)"
            draft.body = description + "\n\n---\nMail42 \(version) · macOS \(os)\n"
            let ready = draft
            _ = try await AppCore.run { try $0.send(draft: ready) }
            showMessage("Danke, der Fehlerbericht ist raus.")
        } catch {
            Log.write("Fehler melden: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Neue Mail an eine Adresse (aus dem Adressbuch).
    func writeTo(_ address: String) async {
        do {
            let accounts = try await AppCore.run { try $0.accounts() }
            if accounts.isEmpty {
                showMessage("Richte zuerst ein Konto ein.")
                return
            }
            var draft = try await AppCore.run { try $0.newDraft(accountId: 0) }
            draft.to = address
            ComposeWindow.open(draft: draft, accounts: accounts)
        } catch {
            Log.write("Schreiben: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Termin öffnen (oder einen neuen ab `start`, Unix-Zeit).
    /// Klick auf einen Termin. Gehört er zu einer Serie, erst fragen: nur dieser oder die ganze Serie.
    /// Ein Termin wurde im Raster an eine andere Stelle gezogen. Nach einem Fehler springt er zurück.
    func moveEvent(_ event: CalendarEvent, to start: Int64) async {
        do {
            let outcome = try await AppCore.run { try $0.moveEvent(eventId: event.id, start: event.start, newStart: start) }
            if outcome.message != "Gespeichert" || !outcome.warning.isEmpty { showOutcome(outcome) }
        } catch {
            showOutcome(SendOutcome(message: error.text, warning: ""))
        }
        calendarVersion += 1
        await checkReminders()
    }

    func openEvent(_ event: CalendarEvent) async {
        guard event.series else {
            await editEvent(event.id)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Termin einer Serie"
        alert.informativeText = "„\(event.title)“ wiederholt sich. Was möchtest du ändern?"
        alert.addButton(withTitle: "Nur diesen Termin")
        alert.addButton(withTitle: "Ganze Serie")
        alert.addButton(withTitle: "Abbrechen")
        let answer = alert.runModal()
        if answer == .alertThirdButtonReturn { return }
        let id = event.id, start = event.start, single = answer == .alertFirstButtonReturn
        do {
            let draft = try await AppCore.run { e in single ? try e.editOccurrence(eventId: id, start: start) : try e.editSeries(eventId: id) }
            sheet = .event(draft)
        } catch {
            Log.write("Serientermin öffnen: \(error.text)")
            showMessage(error.text)
        }
    }

    func editEvent(_ eventId: Int64, start: Int64 = 0) async {
        do {
            let draft = try await AppCore.run { e in eventId != 0 ? try e.editEvent(eventId: eventId) : try e.newEvent(start: start) }
            sheet = .event(draft)
        } catch {
            Log.write("Termin öffnen: \(error.text)")
            showMessage(error.text)
        }
    }

    func afterDraftSaved() async {
        showToast("Entwurf gespeichert", seconds: 2.5)
        await refreshSidebar()
        if page == .mail { await mail.refresh() }
    }

    // ---------- Postausgang: Senden rückgängig, später senden ----------

    /// Die Mail liegt im Postausgang: kurz zum Zurückholen oder bis zum gewählten Zeitpunkt.
    func afterQueued(_ entry: OutboxEntry) async {
        if entry.undo {
            undoSendId = entry.id
            undoIds = nil
            let seconds = max(2, Double(entry.due) - Date().timeIntervalSince1970)
            showToast("Wird gesendet …", seconds: seconds, undo: true)
        } else {
            showToast("Geplant: \(entry.dueLabel). Zu finden links unter „Geplant“.", seconds: 5)
            await refreshSidebar()
            // Kai 30.12.2026: der Kern nimmt den Entwurf gleich aus „Entwürfe“, also die Liste neu laden.
            if page == .mail { await mail.refresh() }
        }
        outboxVersion += 1
        startOutbox()
    }

    /// „Rückgängig“ in der Meldung: gehört entweder zum Senden oder zum Löschen/Verschieben.
    func undoFromToast() async {
        if undoSendId != 0 {
            let id = undoSendId
            undoSendId = 0
            withAnimation(.easeIn(duration: 0.15)) { toast = nil }
            await reopenFromOutbox(id)
        } else {
            await undoLastMove()
        }
    }

    /// Eine wartende Mail zurückholen und zum Weiterschreiben öffnen.
    func reopenFromOutbox(_ id: Int64) async {
        do {
            let draft = try await AppCore.run { try $0.cancelOutbox(id: id) }
            let accounts = try await AppCore.run { try $0.accounts() }
            showToast("Senden abgebrochen", seconds: 2.5)
            ComposeWindow.open(draft: draft, accounts: accounts)
            outboxVersion += 1
            await refreshSidebar()
        } catch {
            Log.write("Senden rückgängig: \(error.text)")
            showMessage(error.text)
        }
    }

    /// Schaut alle 2 Sekunden in den Postausgang, solange dort etwas wartet.
    func startOutbox() {
        guard outboxTimer == nil, LaunchOptions.current.shot == nil else { return }
        outboxTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sendDue() }
        }
    }

    /// Fälliges aus dem Postausgang verschicken. Der Zeitgeber stoppt, wenn nichts mehr wartet.
    func sendDue() async {
        if sendingDue { return }
        sendingDue = true
        defer { sendingDue = false }
        guard let report = try? await AppCore.run({ $0.sendDue() }) else { return }
        if report.waiting == 0 {
            outboxTimer?.invalidate()
            outboxTimer = nil
        }
        if report.sent.isEmpty && report.failed.isEmpty { return }
        undoSendId = 0
        if let failed = report.failed.first {
            showToast(failed, seconds: 9)
        } else {
            showToast(report.sent.count == 1 ? report.sent[0] : "\(report.sent.count) Mails gesendet")
        }
        outboxVersion += 1
        if page == .mail { await mail.refresh() } else if page == .home { await home.load() }
        await refreshSidebar()
        if currentKey == "outbox" && report.waiting == 0 { navigate("all-inboxes") }
    }

    func afterSent(_ outcome: SendOutcome) async {
        showToast(outcome.warning.isEmpty ? outcome.message : "\(outcome.message). \(outcome.warning)",
                  seconds: outcome.warning.isEmpty ? 3 : 7)
        if page == .mail { await mail.refresh() } else if page == .home { await home.load() }
        await refreshSidebar()
    }

    // ---------- Tastatur ----------

    /// Tasten wie in Mac Mail. Nur, wenn gerade nicht in ein Textfeld geschrieben wird.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let mainKey = NSApp.keyWindow?.identifier?.rawValue == "main"
        if let game, GameWindow.owns(event) || NSApp.keyWindow?.identifier?.rawValue == "game" {
            if event.type == .keyDown { game.keyDown(event) } else { game.keyUp(event) }
            return true
        }
        guard event.type == .keyDown else { return false }
        // Startbild: Enter, Leertaste oder Esc gehen weiter, auch wenn das Fenster noch nicht als vorderstes gilt
        // (Kai, 06.12.2026: „Enter klappt nicht“).
        let introKey = mainKey || NSApp.keyWindow == nil || event.window?.identifier?.rawValue == "main"
        if introShown && introKey {
            // Enter, Leertaste oder Esc starten; andere Tasten tun nichts.
            if [36, 76, 49, 53].contains(event.keyCode) { endIntro() }
            return true
        }
        // Leertaste in einer offenen Vorschau (PDF, Office, Quick Look): schließen, wie im Finder.
        if event.keyCode == 49, !(NSApp.keyWindow?.firstResponder is NSText), Preview.closeIfFront() { return true }
        guard let window = NSApp.keyWindow, window.identifier?.rawValue == "main", sheet == nil else { return false }
        if window.firstResponder is NSText || window.firstResponder is NSTextView { return false }
        // Leertaste in der Mailliste: Anhang der offenen Mail ansehen (Kai, 17.12.2026).
        if event.keyCode == 49, page == .mail, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           mail.reader.detail?.attachments.isEmpty == false {
            Task { _ = await mail.reader.previewAttachment() }
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if cmd && !shift && key == "z" {
            Task { await undoFromToast() }
            return true
        }
        guard page == .mail else { return false }
        if cmd && !shift && key == "a" {
            mail.selectAll()
            return true
        }
        switch event.keyCode {
        case 51, 117: // Rücktaste, Entf
            if flags.isDisjoint(with: [.command, .option, .control]) {
                Task { await mail.run("delete") }
                return true
            }
        case 53: // Esc: Markieren beenden
            if mail.isMarking {
                withAnimation(Motion.soft) { mail.clearSelection() }
                return true
            }
        case 125: // Pfeil runter
            mail.moveSelection(1, extend: shift)
            return true
        case 126: // Pfeil hoch
            mail.moveSelection(-1, extend: shift)
            return true
        case 36: // Eingabe: Mail im eigenen Fenster
            if let row = mail.selectedRows.first, mail.selectedRows.count == 1 { mail.openInWindow(row.row) }
            return true
        default:
            break
        }
        return false
    }
}
