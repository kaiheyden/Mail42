import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Eintrag der Seitenleiste mit seinen Unterordnern.
struct SidebarNode: Identifiable {
    enum Kind { case item, group, account }

    let id: String
    let kind: Kind
    let title: String
    let icon: String
    var color: String = ""
    var unread: UInt32 = 0
    var logo: String = ""
    var accountId: Int64 = 0
    var children: [SidebarNode] = []
    var topMargin: CGFloat = 0
    var droppable = false
    /// Art des Eintrags aus dem Kern (für Farbe und Größe in der eingeklappten Leiste).
    var kindIcon: SidebarIcon?
    /// Farbe des Kontos, zu dem der Eintrag gehört.
    var accountColor = ""
}

/// Seitenleiste: „Neue Mail“, Startseite und Sammelordner, je Konto der Posteingang (die übrigen Ordner
/// aufklappbar unter „Weitere Ordner“), Kategorien, unten „Konto hinzufügen“ und „Einstellungen“.
struct SidebarView: View {
    @EnvironmentObject var app: AppModel
    @State private var accountsClosed = AppCore.engine.uiState(key: "sidebar_accounts_closed") == "1"

    /// Eingeklappt bleibt gerade Platz für die Symbole.
    static let collapsedWidth: CGFloat = 48

    var body: some View {
        // Ansicht D (Kai, 06.12.2026): jedes Konto genau eine Zeile; Ordner nur über „···“ in einem kleinen
        // Fenster mit Suche. Unterordner stehen nie von selbst da. Die Leiste bleibt OLED-schwarz.
        let p = Palette(app.darkTheme)
        let top = app.sections.first(where: { $0.accountId == 0 && $0.title.isEmpty })?.items ?? []
        VStack(alignment: .leading, spacing: 0) {
            Button { Task { await app.compose("new") } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .medium))
                    Text("Neue Mail").font(Fonts.ui(13, .semibold))
                }
                .foregroundColor(p.onAccent)
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Neue Mail schreiben (⌘N)")
            .padding(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if let item = top.first(where: { $0.key == "all-inboxes" }) {
                        PlaceRow(title: "Alle Eingänge", count: item.unread, accent: true,
                                 selected: app.currentKey == item.key && app.page == .mail) { app.navigate(item.key) }
                    }
                    // Kai, 07.12.2026: darunter nur die Favoriten (Stern bei den Ordnern und unter „Mehr …“).
                    ForEach(app.favorites, id: \.key) { item in
                        PlaceRow(title: PlaceMenu.title(item), count: item.unread,
                                 selected: app.currentKey == item.key && app.page == .mail) { app.navigate(item.key) }
                            .contextMenu { Button("Aus den Favoriten nehmen") { app.toggleFavorite(item.key) } }
                    }
                    // Kai, 12.12.2026 (alle Plattformen): „KONTEN“ klappt die Kontozeilen ein und aus, gemerkt in
                    // UiState `sidebar_accounts_closed` („1“ = zu). Eingeklappt steht rechts leise „N · X neu“.
                    let accounts = app.sections.filter { $0.accountId != 0 }
                    accountsHeader(accounts)
                    if !accountsClosed {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(accounts, id: \.accountId) { section in
                                SidebarAccountRow(section: section)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    SidebarMoreRow().padding(.top, 10)
                    // Kai, 06.12.2026: unten ist jetzt Platz, dort stehen die Termine der kommenden 7 Tage.
                    // Kai, 13.12.2026: Sind die Konten aufgeklappt, blenden die Termine weich aus, eingeklappt wieder ein.
                    if accountsClosed {
                        SidebarWeek().padding(.top, 14)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)
            // Kai, 06.12.2026: unter den Terminen der Knopf zum Aufräumen mit KI, nur wenn eine KI an ist.
            // Er steht fest über der Fußzeile, damit er auch in einem kleinen Fenster nie abgeschnitten ist.
            // Aufräumen mit KI steht jetzt hinter dem Funken oben in der Leiste (Kai, 11.12.2026).
            // Kai, 13.12.2026: „Einstellungen“ brach um. Beide Wörter einzeilig auf einer Grundlinie.
            HStack(alignment: .center, spacing: 16) {
                Button { app.sheet = .addAccount } label: {
                    Text("+ Konto hinzufügen").font(Fonts.ui(13)).lineLimit(1).fixedSize().foregroundColor(p.textTertiary).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Konto hinzufügen")
                Button { app.openSettings() } label: {
                    // Kai, 13.12.2026: Zahnrad statt des Wortes.
                    Image(systemName: "gearshape").font(.system(size: 14))
                        .foregroundColor(app.currentKey == "settings" ? p.textPrimary : p.textTertiary)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Einstellungen")
                .accessibilityLabel("Einstellungen")
                Spacer(minLength: 0)
                // Die 42 rechts in der Fußzeile (Kai, 12.12.2026); wer draufklickt, findet das kleine Spiel.
                Button { app.openGame() } label: {
                    // Kai, 14.12.2026: auf eine Höhe mit „+ Konto hinzufügen“ und Zahnrad. Der Punkt oben am Ring
                    // ließ die 42 höher wirken, darum ein Stück nach unten.
                    OrbitLogo(state: .idle, palette: p)
                        .offset(y: 2)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            .padding(EdgeInsets(top: 10, leading: 22, bottom: 16, trailing: 16))
        }
        .frame(width: sidebarWidth)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private func accountsHeader(_ accounts: [SidebarSection]) -> some View {
                Button {
                    withAnimation(animationsEnabled ? .spring(response: 0.45, dampingFraction: 0.9) : nil) { accountsClosed.toggle() }
                    let v = accountsClosed ? "1" : ""
                    Task { await AppCore.quiet("Seitenleiste") { try $0.setUiState(key: "sidebar_accounts_closed", value: v) } }
                } label: {
                    HStack(spacing: 6) {
                        Text("KONTEN").font(Fonts.ui(10.5, .semibold)).tracking(1.3).foregroundColor(Color(hex: "#77777D"))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                            .foregroundColor(Color(hex: "#77777D"))
                            .rotationEffect(.degrees(accountsClosed ? -90 : 0))
                        Spacer(minLength: 0)
                        if accountsClosed {
                            let fresh = accounts.reduce(UInt32(0)) { sum, sec in
                                sum + ((sec.items.first(where: { $0.icon == .inbox }) ?? sec.items.first)?.unread ?? 0)
                            }
                            Text(fresh > 0 ? "\(accounts.count) · \(fresh) neu" : "\(accounts.count)")
                                .font(Fonts.ui(11)).foregroundColor(Color(hex: "#6E6E74"))
                        }
                    }
                    .padding(.leading, 12).padding(.trailing, 10).padding(.top, 18).padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(accountsClosed ? "Konten zeigen" : "Konten einklappen")
    }

    private var sidebarWidth: CGFloat { CGFloat(app.lightTheme.metrics.sidebarWidth) }

}

/// Ruhige Zeile für Leiste und Ortsmenü: Text, rechts leise die Zahl.
struct PlaceRow: View {
    let title: String
    var count: UInt32 = 0
    var accent = false
    var selected = false
    var dot: String = ""
    var indent: CGFloat = 0
    var chevron = false
    var dim = false
    /// Stern für Favoriten: nil = keiner, sonst gesetzt oder nicht.
    var star: Bool? = nil
    var onStar: () -> Void = {}
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            row
            if let star {
                Button(action: onStar) {
                    Image(systemName: star ? "star.fill" : "star").font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color(hex: star ? "#FF9A3C" : "#55555B"))
                        .frame(width: 26, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(star || hover ? 1 : 0.6)
                .help(star ? "Aus den Favoriten nehmen" : "Als Favorit oben in die Leiste")
            }
        }
        .onHover { hover = $0 }
    }

    private var row: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if !dot.isEmpty { Circle().fill(Color(hex: dot)).frame(width: 8, height: 8) }
                Text(title).font(Fonts.ui(13.5, selected ? .medium : .regular))
                    .foregroundColor(dim ? Color(hex: "#77777D") : selected || !dot.isEmpty ? .white : Color(hex: "#D8D8DC")).lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)").font(Fonts.ui(12)).foregroundColor(accent ? Color(hex: "#FF9A3C") : Color(hex: "#8A8A90"))
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Color(hex: "#8A8A90"))
                }
            }
            .padding(.leading, 12 + indent).padding(.trailing, 12).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color(hex: "#1C1C1F") : hover ? Color(hex: "#141416") : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Ein Konto in der Leiste: Klick öffnet den Posteingang, „···“ zeigt die Ordner in einem kleinen Fenster.
struct SidebarAccountRow: View {
    let section: SidebarSection
    @EnvironmentObject var app: AppModel
    @State private var hover = false
    @State private var open = false
    @State private var dropTarget = false

    var body: some View {
        let inbox = section.items.first(where: { $0.icon == .inbox }) ?? section.items.first
        let inside = (section.items.contains { $0.key == app.currentKey } || app.currentKey == "account:\(section.accountId)") && app.page == .mail
        let treeKey = "acct:\(section.accountId)"
        let tree = app.expanded.contains(treeKey)
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
            // Kai, 14.12.2026: Ordner direkt in der Leiste auf- und zuklappen, damit man Mails hineinziehen kann.
            Button {
                withAnimation(animationsEnabled ? Motion.soft : nil) { app.setExpanded(treeKey, !tree) }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color(hex: "#8A8A90"))
                    .rotationEffect(.degrees(tree ? 90 : 0))
                    .frame(width: 14, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tree ? "Ordner einklappen" : "Alle Ordner zeigen")
            mark
            Text(section.title).font(Fonts.ui(13.5, inside ? .medium : .regular)).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 0)
            if let n = inbox?.unread, n > 0 {
                Text("\(n)").font(Fonts.ui(12)).foregroundColor(Color(hex: "#8A8A90"))
            }
            Button { open.toggle() } label: {
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: open ? "#FFFFFF" : "#8A8A90"))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hover || open || inside ? 1 : 0.35)
            .help("Ordner von \(section.title)")
            .popover(isPresented: $open, arrowEdge: .trailing) {
                FolderPopover(section: section) { open = false }.environmentObject(app)
            }
        }
        .padding(.leading, 2).padding(.trailing, 6).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 8).fill(inside ? Color(hex: "#1C1C1F") : hover || dropTarget ? Color(hex: "#141416") : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { app.openAccount(section) }
        .modifier(FolderDrop(enabled: inbox != nil, key: inbox?.key ?? "", target: $dropTarget))
        .contextMenu {
            Button(tree ? "Ordner einklappen" : "Ordner in der Leiste zeigen") { app.setExpanded(treeKey, !tree) }
            Button("Ordner suchen …") { open = true }
            Button("Umbenennen …") {
                app.sheet = .accountLook(id: section.accountId, title: section.title, logo: section.logo)
            }
        }
        if tree {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(section.items.filter { $0.key != "calendar" }, id: \.key) { item in
                    SidebarFolderRow(item: item)
                }
            }
            .padding(.leading, 16)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
        }
    }

    @ViewBuilder private var mark: some View {
        if !section.logo.isEmpty, let image = NSImage(contentsOfFile: section.logo) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 14, height: 14)
        } else {
            Circle().fill(Color(hex: section.color.isEmpty ? "#8E8E93" : section.color)).frame(width: 8, height: 8).frame(width: 14)
        }
    }
}

/// Ein Ordner im aufgeklappten Konto: anklicken öffnet ihn, Mails lassen sich hineinziehen.
struct SidebarFolderRow: View {
    let item: SidebarItem
    @EnvironmentObject var app: AppModel
    @State private var dropTarget = false

    var body: some View {
        PlaceRow(title: item.title, count: item.unread, selected: app.currentKey == item.key && app.page == .mail,
                 indent: item.icon == .folder ? CGFloat(min(item.depth, 4)) * 12 : 0) { app.navigate(item.key) }
            .background(RoundedRectangle(cornerRadius: 8).fill(dropTarget ? Color(hex: "#2A2A30") : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(dropTarget ? Color(hex: "#FF8A1F") : Color.clear, lineWidth: 1))
            .modifier(FolderDrop(enabled: true, key: item.key, target: $dropTarget))
            .contextMenu {
                Button(app.isFavorite(item.key) ? "Aus den Favoriten nehmen" : "Als Favorit nach oben") { app.toggleFavorite(item.key) }
            }
    }
}

/// Leise Zeile „Mehr …“: Anhänge, Kontakte, Kategorien und was sonst selten gebraucht wird.
struct SidebarMoreRow: View {
    @EnvironmentObject var app: AppModel
    @State private var open = false

    var body: some View {
        PlaceRow(title: "Mehr …", dim: true) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(PlaceMenu.extras(app), id: \.key) { item in
                        PlaceRow(title: item.title, count: item.unread, selected: app.currentKey == item.key,
                                 star: app.isFavorite(item.key), onStar: { app.toggleFavorite(item.key) }) {
                            open = false
                            app.navigate(item.key)
                        }
                    }
                }
                .padding(8).frame(width: 250)
                .background(Color(hex: "#1A1A1D"))
                .environment(\.colorScheme, .dark)
            }
    }
}

/// Kleines Fenster mit den Ordnern eines Kontos und einer Suche; nach der Wahl ist es wieder weg.
struct FolderPopover: View {
    let section: SidebarSection
    let close: () -> Void
    @EnvironmentObject var app: AppModel
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlaceSearch(text: $query, hint: "Ordner suchen")
            let rows = FolderRows.count(section, query)
            ScrollView(.vertical, showsIndicators: false) {
                FolderRows(section: section, query: query) { key in
                    close()
                    app.navigate(key)
                }
            }
            .frame(height: min(CGFloat(max(rows, 1)) * 32 + 14, 400))
        }
        .padding(8).frame(width: 240)
        .background(Color(hex: "#1A1A1D"))
        .environment(\.colorScheme, .dark)
    }
}

/// Suchfeld in den kleinen Fenstern.
struct PlaceSearch: View {
    @Binding var text: String
    let hint: String
    @FocusState private var focus: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty { Text(hint).font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#8A8A90")) }
            TextField("", text: $text).textFieldStyle(.plain).font(Fonts.ui(12.5)).foregroundColor(.white).focused($focus)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(hex: "#26262B")))
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focus = true } }
    }
}

/// Die Ordner eines Kontos: erst die festen (Posteingang, Gesendet …), dann die eigenen, eingerückt nach Ebene.
struct FolderRows: View {
    let section: SidebarSection
    let query: String
    let pick: (String) -> Void
    @EnvironmentObject var app: AppModel

    static func matches(_ section: SidebarSection, _ query: String) -> [SidebarItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return section.items.filter { $0.key != "calendar" && (q.isEmpty || $0.title.lowercased().contains(q)) }
    }

    static func count(_ section: SidebarSection, _ query: String) -> Int { matches(section, query).count }

    var body: some View {
        let items = Self.matches(section, query)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let fixed = items.filter { $0.icon != .folder }
        let own = items.filter { $0.icon == .folder }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(fixed, id: \.key) { item in
                PlaceRow(title: item.title, count: item.unread, selected: app.currentKey == item.key,
                         star: app.isFavorite(item.key), onStar: { app.toggleFavorite(item.key) }) { pick(item.key) }
            }
            if !fixed.isEmpty && !own.isEmpty {
                Rectangle().fill(Color(hex: "#2C2C31")).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 6)
            }
            ForEach(own, id: \.key) { item in
                PlaceRow(title: item.title, count: item.unread, selected: app.currentKey == item.key,
                         indent: searching ? 0 : CGFloat(min(item.depth, 4)) * 12,
                         star: app.isFavorite(item.key), onStar: { app.toggleFavorite(item.key) }) { pick(item.key) }
            }
            if items.isEmpty {
                Text("Nichts gefunden").font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#77777D")).padding(12)
            }
        }
    }
}

/// Ansicht G (Kai, 06.12.2026, Standard): ganz ohne Leiste. Im Kopf steht, wo man ist; ein Klick öffnet dieses Menü
/// mit Eingängen, Konten und Ordnersuche.
struct PlaceMenu: View {
    let close: () -> Void
    @EnvironmentObject var app: AppModel
    @State private var query = ""
    /// Konto oder Gruppe, deren Ordner gerade gezeigt werden.
    @State private var drill: String?


    static func title(_ item: SidebarItem) -> String {
        switch item.key {
        case "all-inboxes": return "Alle Eingänge"
        case "smart:waiting": return "Wartet auf Antwort"
        default: return item.title
        }
    }

    static func id(_ s: SidebarSection) -> String { "\(s.accountId)|\(s.title)" }

    /// „Mehr“: Orte über alle Konten (Gesendet, Entwürfe, Markiert, Wartet auf Antwort), dazu Anhänge, Kontakte,
    /// Zurückgestellt, Geplant und die Kategorien. Jeder lässt sich per Stern zum Favoriten machen.
    static func extras(_ app: AppModel) -> [SidebarItem] {
        let skip: Set<String> = ["home", "calendar", "all-inboxes"]
        let placeKeys = Set(app.places.map(\.key))
        var list: [SidebarItem] = app.places.map { item in
            var it = item
            it.title = title(item)
            return it
        }
        for s in app.sections where s.accountId == 0 {
            list.append(contentsOf: s.items.filter { !skip.contains($0.key) && !placeKeys.contains($0.key) })
        }
        return list
    }

    var body: some View {
        let accounts = app.sections.filter { $0.accountId != 0 }
        let top = app.sections.first(where: { $0.accountId == 0 && $0.title.isEmpty })?.items ?? []
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let go: (String) -> Void = { key in
            close()
            app.navigate(key)
        }
        VStack(alignment: .leading, spacing: 6) {
            PlaceSearch(text: $query, hint: "Konto oder Ordner suchen")
            if searching {
                let total = accounts.reduce(0) { $0 + FolderRows.count($1, query) }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(accounts.filter { FolderRows.count($0, query) > 0 }, id: \.accountId) { section in
                            Text(section.title.uppercased()).font(Fonts.ui(10.5, .semibold)).tracking(1.2)
                                .foregroundColor(Color(hex: "#77777D")).padding(.leading, 12).padding(.top, 8).padding(.bottom, 2)
                            FolderRows(section: section, query: query, pick: go)
                        }
                        if total == 0 {
                            Text("Nichts gefunden").font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#77777D")).padding(12)
                        }
                    }
                }
                .frame(height: min(CGFloat(total) * 32 + CGFloat(accounts.count) * 26 + 20, 420))
            } else if let drill, let section = accounts.first(where: { Self.id($0) == drill }) {
                PlaceRow(title: "‹  " + section.title, dot: section.color.isEmpty ? "#8E8E93" : section.color) { self.drill = nil }
                line
                ScrollView(.vertical, showsIndicators: false) {
                    FolderRows(section: section, query: "", pick: go)
                }
                .frame(height: min(CGFloat(FolderRows.count(section, "")) * 32 + 14, 400))
            } else if drill == "more" {
                PlaceRow(title: "‹  Mehr") { self.drill = nil }
                line
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.extras(app), id: \.key) { item in
                        PlaceRow(title: item.title, count: item.unread, selected: app.currentKey == item.key,
                                 star: app.isFavorite(item.key), onStar: { app.toggleFavorite(item.key) }) { go(item.key) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if let item = top.first(where: { $0.key == "all-inboxes" }) {
                        PlaceRow(title: "Alle Eingänge", count: item.unread, accent: true,
                                 selected: app.currentKey == item.key && app.page == .mail) { go(item.key) }
                    }
                    ForEach(app.favorites, id: \.key) { item in
                        PlaceRow(title: Self.title(item), count: item.unread,
                                 selected: app.currentKey == item.key && app.page == .mail) { go(item.key) }
                    }
                    line
                    ForEach(accounts, id: \.accountId) { section in
                        HStack(spacing: 0) {
                            PlaceRow(title: section.title, count: section.items.first(where: { $0.icon == .inbox })?.unread ?? 0,
                                     selected: section.items.contains { $0.key == app.currentKey } && app.page == .mail,
                                     dot: section.color.isEmpty ? "#8E8E93" : section.color) {
                                close()
                                app.openAccount(section)
                            }
                            Button { drill = Self.id(section) } label: {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(Color(hex: "#8A8A90")).frame(width: 30, height: 32).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Ordner von \(section.title)")
                        }
                    }
                    line
                    PlaceRow(title: "Mehr", chevron: true) { drill = "more" }
                    PlaceRow(title: "Kalender") { go("calendar") }
                    if app.aiReady {
                        PlaceRow(title: "Mails mit KI aufräumen") { close(); app.openCleanup(hint: app.cleanupHint) }
                    }
                    line
                    HStack(spacing: 0) {
                        PlaceRow(title: "+ Konto", dim: true) { close(); app.sheet = .addAccount }
                        PlaceRow(title: "Einstellungen", dim: true) { close(); app.openSettings() }
                    }
                    PlaceRow(title: "Ordnerleiste einblenden", dim: true) { close(); app.toggleSidebar() }
                }
            }
        }
        .padding(8).frame(width: 290)
        .background(Color(hex: "#1A1A1D"))
        .environment(\.colorScheme, .dark)
    }

    private var line: some View {
        Rectangle().fill(Color(hex: "#2C2C31")).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 6)
    }
}

/// Knopf im Kopf (Ansicht G): zeigt, wo man gerade ist, und öffnet das Ortsmenü.
struct PlaceButton: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var open = false
    @State private var hover = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Text(app.placeTitle.uppercased()).font(Fonts.ui(11.5, .semibold)).tracking(1.2).foregroundColor(.white).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundColor(Color(hex: "#8A8A90"))
            }
            .padding(.horizontal, 12).frame(height: 28)
            .frame(maxWidth: 260, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: hover || open ? "#26262B" : "#1C1C1F")))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Konto oder Ordner wechseln (⌘O)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            PlaceMenu { open = false }.environmentObject(app).darkMenu()
        }
        .onChange(of: app.openPlaces) { _ in open = true }
        .accessibilityLabel("Konto oder Ordner wechseln")
    }
}

/// Kalender in der Seitenleiste: Überschrift zum Öffnen, Umschalter 3 Tage / Woche, darunter die nächsten Termine.
struct SidebarAgenda: View {
    let palette: Palette
    /// Nach einer Wahl (z. B. im Kopf-Popover, das sich dann schließt).
    var done: () -> Void = {}
    @EnvironmentObject var app: AppModel
    @State private var days: [AgendaDay] = []
    @State private var span: UInt32 = 3
    @State private var hover = false

    var body: some View {
        let p = palette
        let selected = app.page == .calendar
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { done(); app.navigate("calendar") } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "calendar").font(.system(size: 13)).frame(width: 18)
                        Text("Kalender").font(Fonts.ui(13.5, selected ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(p.textPrimary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Kalender öffnen")
                HStack(spacing: 0) {
                    spanButton("3 T", 3, p)
                    spanButton("Woche", 7, p)
                }
                .background(Capsule().fill(p.surface))
            }
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? p.selection : hover ? p.hover : Color.clear))
            .onHover { hover = $0 }

            if days.allSatisfy({ $0.events.isEmpty }) {
                Text(span == 3 ? "Keine Termine in den nächsten 3 Tagen" : "Keine Termine in den nächsten 7 Tagen")
                    .font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                    .padding(.leading, 40).padding(.top, 4)
            }
            ForEach(days.filter { !$0.events.isEmpty }, id: \.dateKey) { day in
                Text(day.title).font(Fonts.ui(11, .semibold)).foregroundColor(p.textTertiary)
                    .padding(.leading, 40).padding(.top, 8).padding(.bottom, 2)
                ForEach(Array(day.events.enumerated()), id: \.offset) { _, ev in
                    Button { done(); Task { await app.openEvent(ev) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Circle().fill(Color(hex: ev.color)).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(ev.allDay ? "ganztägig" : ev.timeLabel.components(separatedBy: "–").first ?? ev.timeLabel)
                                .font(Fonts.ui(11.5)).foregroundColor(p.textSecondary)
                                .frame(width: 52, alignment: .leading)
                            Text(ev.title).font(Fonts.ui(12)).foregroundColor(p.textPrimary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 26).padding(.trailing, 8).frame(height: 21)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(ev.location.isEmpty ? "\(ev.title)\n\(ev.timeLabel)" : "\(ev.title)\n\(ev.timeLabel) · \(ev.location)")
                }
            }
        }
        .task(id: "\(span)-\(app.calendarVersion)-\(app.accountsVersion)") { await load() }
        .onAppear {
            if let saved = UInt32(AppCore.engine.uiState(key: "sidebar_agenda_days")), saved == 3 || saved == 7 { span = saved }
        }
    }

    private func spanButton(_ label: String, _ value: UInt32, _ p: Palette) -> some View {
        let on = span == value
        return Button {
            span = value
            let text = String(value)
            Task { await AppCore.quiet("Kalender in der Seitenleiste") { try $0.setUiState(key: "sidebar_agenda_days", value: text) } }
        } label: {
            Text(label).font(Fonts.ui(10.5, on ? .semibold : .regular))
                .foregroundColor(on ? p.textPrimary : p.textTertiary)
                .padding(.horizontal, 7).frame(height: 18)
                .background(Capsule().fill(on ? p.list : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(value == 3 ? "Termine der nächsten 3 Tage" : "Termine der nächsten Woche")
    }

    private func load() async {
        let n = span
        days = (try? await AppCore.run { try $0.calendarAgenda(days: n) }) ?? []
    }
}

struct SidebarRow: View {
    let node: SidebarNode
    let depth: Int
    let palette: Palette
    /// In den Karten der Leiste: ohne Symbole, eingerückt, leiser (Kai, Variante B).
    var quiet = false
    @EnvironmentObject var app: AppModel
    @State private var hover = false
    @State private var dropTarget = false

    var body: some View {
        let p = palette
        let collapsed = app.sidebarCollapsed
        let expandable = !node.children.isEmpty
        let expanded = app.expanded.contains(node.id)
        let selected = node.kind == .item && app.currentKey == node.id && app.page != .welcome
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: quiet ? 8 : 12) {
                if !quiet || node.icon == "circle.fill" {
                    icon(p)
                        .frame(width: quiet ? 10 : 20)
                }
                if !collapsed {
                    Text(node.title)
                        .font(Fonts.ui(13, node.kind == .account ? .semibold : .regular))
                        .foregroundColor(quiet && !selected ? Color(hex: "#A9A9AF") : p.textPrimary)
                        .opacity(node.kind == .group ? 0.72 : 1)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if node.unread > 0 {
                        Text("\(node.unread)").font(Fonts.ui(12)).foregroundColor(p.textPrimary).opacity(0.62)
                    }
                    if expandable {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold)).foregroundColor(p.textSecondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                            .onTapGesture { toggle() }
                    }
                }
            }
            .padding(.leading, quiet ? 30 + CGFloat(depth) * 14 : (collapsed ? 10 : 12 + CGFloat(depth) * 16))
            .padding(.trailing, collapsed ? 6 : 8)
            .frame(height: quiet ? 32 : 40)
            .background(
                RoundedRectangle(cornerRadius: quiet ? 8 : 5)
                    .fill(selected ? (quiet ? Color(hex: "#1F1F23") : p.selection) : (hover || dropTarget) ? p.hover : Color.clear)
            )
            .padding(.horizontal, quiet ? 4 : 0)
            .overlay(alignment: .leading) {
                if selected && !quiet {
                    Capsule().fill(p.textPrimary).frame(width: 3, height: 16)
                }
            }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture { activate() }
            .help(node.kind == .account ? "Klicken für Ordner, Name und Icon dieses Kontos" : node.title)
            .contextMenu { if node.kind == .account { accountMenu() } }
            .modifier(FolderDrop(enabled: node.droppable, key: node.id, target: $dropTarget))
            .padding(.top, node.topMargin)

            if expandable && expanded && !collapsed {
                ForEach(node.children) { child in
                    SidebarRow(node: child, depth: depth + (node.kind == .group ? 0 : 1), palette: p, quiet: quiet)
                }
            }
            if node.kind == .account && collapsed {
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func icon(_ p: Palette) -> some View {
        switch node.kind {
        case .account:
            if !node.logo.isEmpty, let image = NSImage(contentsOfFile: node.logo) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 18, height: 18)
            } else {
                Circle().fill(Color(hex: node.color)).frame(width: 9, height: 9)
            }
        case .group:
            Image(systemName: node.icon).font(.system(size: 14)).foregroundColor(p.textPrimary).opacity(0.72)
        case .item:
            if node.icon == "circle.fill" {
                // Kategorien zeigen einen kleinen farbigen Punkt statt eines Symbols.
                Circle().fill(node.color.isEmpty ? p.textSecondary : Color(hex: node.color)).frame(width: 9, height: 9)
            } else if app.sidebarCollapsed {
                // In der eingeklappten Leiste stehen die Symbole für sich: etwas größer und in einer ruhigen Farbe,
                // an der man sie ohne Beschriftung wiedererkennt. Posteingänge tragen die Kontofarbe mit zartem Schein.
                let tint = collapsedColor(p)
                let inbox = node.kindIcon == .inbox && !node.accountColor.isEmpty
                Image(systemName: node.icon).font(.system(size: 17)).foregroundColor(tint ?? p.textPrimary)
                    .background {
                        if inbox, let tint {
                            Circle()
                                .fill(RadialGradient(colors: [tint.opacity(0.43), tint.opacity(0.18), tint.opacity(0)],
                                                     center: .center, startRadius: 0, endRadius: 20))
                                .frame(width: 40, height: 40)
                        }
                    }
            } else {
                Image(systemName: node.icon).font(.system(size: 14)).foregroundColor(p.textPrimary)
            }
        }
    }

    private func collapsedColor(_ p: Palette) -> Color? {
        switch node.kindIcon {
        case .home: return p.textPrimary
        case .inbox: return node.accountColor.isEmpty ? Color(hex: "#3B82F6") : Color(hex: node.accountColor)
        case .unread: return Color(hex: "#3B82F6")
        case .flagged: return p.flag
        case .waiting: return Color(hex: "#9B7FE6")
        case .attachment: return Color(hex: "#2FA9A0")
        case .scheduled: return Color(hex: "#E0719A")
        case .calendar: return Color(hex: "#E8833A")
        case .contacts: return Color(hex: "#22A06B")
        case .sent: return Color(hex: "#4C9BE8")
        case .drafts: return Color(hex: "#D49A3A")
        case .trash: return p.danger
        default: return nil
        }
    }

    private func toggle() {
        app.setExpanded(node.id, !app.expanded.contains(node.id))
    }

    private func activate() {
        switch node.kind {
        case .group:
            if app.sidebarCollapsed { app.toggleSidebar() }
            toggle()
        case .account:
            // Ein Klick auf das Konto zeigt oder verbirgt dessen weitere Ordner.
            app.setExpanded("more:\(node.accountId)", !app.expanded.contains("more:\(node.accountId)"))
        case .item:
            if node.id == "settings" { app.openSettings() } else { app.navigate(node.id) }
        }
    }

    @ViewBuilder
    private func accountMenu() -> some View {
        let key = "more:\(node.accountId)"
        Button(app.expanded.contains(key) ? "Nur den Posteingang zeigen" : "Alle Ordner zeigen") {
            app.setExpanded(key, !app.expanded.contains(key))
        }
        Button("Umbenennen …") {
            app.sheet = .accountLook(id: node.accountId, title: node.title, logo: node.logo)
        }
    }
}

/// Mails aus der Liste lassen sich auf einen Ordner ziehen.
struct FolderDrop: ViewModifier {
    let enabled: Bool
    let key: String
    @Binding var target: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.onDrop(of: [UTType.plainText], isTargeted: $target) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                    guard let text = value as? String, text.hasPrefix("mail42-mails:") else { return }
                    let ids = text.dropFirst("mail42-mails:".count).split(separator: ",").compactMap { Int64($0) }
                    Task { @MainActor in await AppModel.shared.mail.move(ids: ids, to: key) }
                }
                return true
            }
        } else {
            content
        }
    }
}


/// Oben in der Seitenleiste: Logo, Kontoname und Adresse. Der Name gleitet beim Aufklappen weich von links herein
/// (im seriösen Modus steht er sofort da).
struct SidebarAccountHeader: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var shown = false

    var body: some View {
        let p = palette
        let now = AccountSwitcher.current(app)
        let email = now.map { app.accountEmails[$0.accountId] ?? "" } ?? ""
        HStack(spacing: 10) {
            if let now {
                AccountMark(title: now.title, color: now.color, logo: now.logo, email: email,
                            brand: app.accountBrands[now.accountId] ?? "", size: 22)
            } else {
                Mail42Mark(size: 22)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text((now?.title ?? "Alle Konten").uppercased())
                    .font(Fonts.ui(11.5, .semibold)).tracking(2.2)
                    .foregroundColor(p.textPrimary).lineLimit(1)
                if !email.isEmpty {
                    Text(email).font(Fonts.ui(11)).foregroundColor(p.textSecondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : -14)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 4, trailing: 12))
        .onAppear {
            if animationsEnabled && app.playful {
                shown = false
                withAnimation(.easeOut(duration: 0.45).delay(0.14)) { shown = true }
            } else {
                shown = true
            }
        }
        .onDisappear { shown = false }
    }
}

/// Im Kopf zwischen Suche und KI (Kai, 06.12.2026): nur der nächste anstehende Termin, heute oder morgen,
/// ohne Symbol. Ein Klick zeigt die nächsten Tage.
struct HeaderAgenda: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var next: String = ""
    @State private var open = false
    @State private var hover = false

    var body: some View {
        let p = palette
        // ZStack statt Group: an einer leeren Group hängt kein .task, dann würde nie geladen.
        ZStack {
            Color.clear.frame(width: 1, height: 1)
            if !next.isEmpty {
                Button { open.toggle() } label: {
                    // Kai, 16.12.2026: auf dem Schwarz kaum zu sehen. Jetzt orange (Orange = Aufmerksamkeit)
                    // mit kleinem Kalendersymbol und leicht orangem Grund.
                    // Kai, 16.12.2026: Feld etwas größer; passt der Text nicht hinein, läuft er langsam durch
                    // (hält an, solange die Maus darauf steht; im Seriös-Modus steht er still).
                    HStack(spacing: 7) {
                        Image(systemName: "calendar").font(.system(size: 12, weight: .semibold))
                        // Kai, 19.12.2026: keine Laufschrift mehr, alles muss flüssig sein. Zu lang = „…“, voller Text als Tooltip.
                        MarqueeText(text: next, size: 13, maxWidth: 340, running: false)
                    }
                        .foregroundColor(Color(hex: "#FF9A3C"))
                        .padding(.horizontal, 14).frame(height: 30)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(Capsule().fill(Color(hex: "#FF8A1F").opacity(hover || open ? 0.26 : 0.16)))
                        .overlay(Capsule().stroke(Color(hex: "#FF8A1F").opacity(0.35), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .help("\(next)\nKlick zeigt die kommenden Tage.")
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    SidebarAgenda(palette: app.palette) { open = false }
                        .environmentObject(app)
                        .padding(.vertical, 10).padding(.horizontal, 6)
                        .frame(width: 320)
                        .background(app.palette.background)
                        .environment(\.colorScheme, app.isDark ? .dark : .light)
                }
            }
        }
        .task(id: "\(app.calendarVersion)-\(app.accountsVersion)") { await load() }
        .onReceive(Timer.publish(every: 120, on: .main, in: .common).autoconnect()) { _ in Task { await load() } }
    }

    private func load() async {
        let days = (try? await AppCore.run { try $0.calendarAgenda(days: 2) }) ?? []
        // Was heute noch kommt oder gerade läuft; sonst der erste Termin von morgen.
        let now = Int64(Date().timeIntervalSince1970)
        for (index, day) in days.prefix(2).enumerated() {
            let open = day.events.filter { index > 0 || $0.allDay || $0.end > now }
            guard let ev = open.first(where: { !$0.allDay }) ?? open.first else { continue }
            let time = ev.allDay ? "ganztägig" : (ev.timeLabel.components(separatedBy: "–").first ?? ev.timeLabel).trimmingCharacters(in: .whitespaces)
            next = (index == 0 ? "Heute " : "Morgen ") + time + "  ·  " + ev.title
            return
        }
        next = ""
    }
}

/// Termine der kommenden 7 Tage, untereinander in der schwarzen Leiste. Tage ohne Termin fehlen.
/// Kai, 12.12.2026 (alle Plattformen): feine Linie darüber, „Heute“ orange mit Punkt und Datum, jeder Termin
/// als dunkle Karte mit Farbstreifen links.
struct SidebarWeek: View {
    @EnvironmentObject var app: AppModel
    @State private var days: [AgendaDay] = []

    private static let orange = Color(hex: "#FF8A2A")
    private static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "d. MMMM"
        return f
    }()

    var body: some View {
        let busy = days.filter { !$0.events.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                .padding(.horizontal, 12).padding(.bottom, 10)
            Button { app.navigate("calendar") } label: {
                HStack {
                    Text("TERMINE").font(Fonts.ui(10.5, .semibold)).tracking(1.3).foregroundColor(Color(hex: "#77777D"))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Kalender öffnen")
            if busy.isEmpty {
                Text("Keine Termine in den nächsten 7 Tagen").font(Fonts.ui(12)).foregroundColor(Color(hex: "#77777D"))
                    .padding(.horizontal, 12).padding(.top, 2)
            }
            ForEach(busy, id: \.dateKey) { day in
                dayTitle(day).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(day.events.enumerated()), id: \.offset) { _, ev in
                        SidebarWeekRow(event: ev)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .task(id: "\(app.calendarVersion)-\(app.accountsVersion)") { await load() }
        .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in Task { await load() } }
    }

    /// „Heute“ orange mit Punkt, bei Heute und Morgen dahinter grau das Datum („12. Dezember“).
    private func dayTitle(_ day: AgendaDay) -> some View {
        let today = day.title == "Heute"
        let tomorrow = day.title == "Morgen"
        let date = Calendar.current.date(byAdding: .day, value: tomorrow ? 1 : 0, to: Date()) ?? Date()
        return HStack(spacing: 6) {
            if today { Circle().fill(Self.orange).frame(width: 6, height: 6) }
            Text(day.title).font(Fonts.ui(12, .semibold))
                .foregroundColor(today ? Self.orange : Color(hex: "#C8C8CD"))
            if today || tomorrow {
                Text(Self.dayMonth.string(from: date)).font(Fonts.ui(11.5)).foregroundColor(Color(hex: "#77777D"))
            }
            Spacer(minLength: 0)
        }
    }

    private func load() async {
        days = (try? await AppCore.run { try $0.calendarAgenda(days: 7) }) ?? []
    }
}

struct SidebarWeekRow: View {
    let event: CalendarEvent
    @EnvironmentObject var app: AppModel
    @State private var hover = false

    var body: some View {
        let ev = event
        Button { Task { await app.openEvent(ev) } } label: {
            // Dunkle Karte: Zeit klein oben, darunter der Titel (bis 3 Zeilen), dann der Ort.
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: ev.color)).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ev.allDay ? "Ganztägig" : ev.timeLabel)
                        .font(Fonts.ui(11.5)).foregroundColor(Color(hex: "#8A8A90")).lineLimit(1)
                    Text(ev.title).font(Fonts.ui(14, .medium)).foregroundColor(Color(hex: "#E8E8EC"))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if !ev.location.isEmpty {
                        Text(ev.location).font(Fonts.ui(11.5)).foregroundColor(Color(hex: "#77777D"))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(EdgeInsets(top: 9, leading: 8, bottom: 9, trailing: 10))
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: hover ? "#1B1B1F" : "#141417")))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(ev.location.isEmpty ? "\(ev.title)\n\(ev.timeLabel)" : "\(ev.title)\n\(ev.timeLabel) · \(ev.location)")
    }
}


/// Eine Zeile, die nur dann langsam durchläuft, wenn sie nicht in `maxWidth` passt.
struct MarqueeText: View {
    let text: String
    let size: CGFloat
    let maxWidth: CGFloat
    let running: Bool
    /// Beginn des laufenden Durchgangs; nil = Pause (Zeile steht still am Anfang).
    @State private var start: Date?

    private var textWidth: CGFloat {
        let font = NSFont(name: "Inter-Medium", size: size) ?? NSFont.systemFont(ofSize: size, weight: .medium)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
    }

    var body: some View {
        let label = Text(text).font(Fonts.ui(size, .medium)).lineLimit(1).fixedSize()
        let width = textWidth
        if width <= maxWidth {
            label
        } else if !running {
            Text(text).font(Fonts.ui(size, .medium)).lineLimit(1).truncationMode(.tail)
                .frame(width: maxWidth, alignment: .leading)
        } else {
            // Mac 19.12.2026: läuft einmal durch und ruht dann 12 s. Ein Dauerlauf zeichnete 30-mal pro Sekunde
            // das ganze Fenster neu und ließ die Mailliste ruckeln (gemessen auf Kais Mac).
            let gap: CGFloat = 48
            let cycle = Double(width + gap)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { ctx in
                let elapsed = start.map { ctx.date.timeIntervalSince($0) } ?? 0
                let x = min(max(elapsed * 28, 0), cycle)
                HStack(spacing: gap) { label; label }
                    .offset(x: -CGFloat(x))
                    .frame(width: maxWidth, alignment: .leading)
                    .clipped()
            }
            .task(id: text) {
                while !Task.isCancelled {
                    start = Date()
                    try? await Task.sleep(nanoseconds: UInt64(cycle / 28 * 1_000_000_000))
                    start = nil
                    try? await Task.sleep(nanoseconds: 12_000_000_000)
                }
            }
        }
    }
}
