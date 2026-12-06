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

    /// Eingeklappt bleibt gerade Platz für die Symbole.
    static let collapsedWidth: CGFloat = 48

    var body: some View {
        // Auf Wunsch ist die Seitenleiste schwarz mit heller Schrift, auch wenn der Rest hell ist.
        // Die Ordnerliste ist immer OLED-schwarz (Kai, 03.12.2026), auch im hellen Aussehen.
        let black = true
        let p = black ? Palette(app.darkTheme) : app.palette
        let collapsed = app.sidebarCollapsed
        VStack(alignment: .leading, spacing: 0) {
            if !collapsed { SidebarAccountHeader(palette: p) }
            Button { Task { await app.compose("new") } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 13, weight: .medium))
                    if !collapsed { Text("Neue Mail").font(Fonts.ui(13.5, .semibold)) }
                }
                .foregroundColor(p.onAccent)
                .padding(.horizontal, collapsed ? 13 : 12)
                .padding(.trailing, collapsed ? 0 : 2)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 5).fill(p.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Neue Mail schreiben (⌘N)")
            .padding(EdgeInsets(top: 8, leading: collapsed ? 4 : 12, bottom: 6, trailing: collapsed ? 4 : 12))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(nodes) { node in
                        SidebarRow(node: node, depth: 0, palette: p)
                    }
                    // Der Kalender sitzt jetzt oben im Kopf neben der Suche (Kai, 06.12.2026: „da unten bringt der nix“).
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)
            // Unten sauber abgegrenzt und mit Luft (Kai, 06.12.2026: „etwas gequetscht“).
            Rectangle().fill(p.separator).frame(height: 1).padding(.horizontal, 14)
            if !collapsed {
                Button { app.sheet = .addAccount } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 12))
                        Text("Konto hinzufügen").font(Fonts.ui(13.5))
                    }
                    .foregroundColor(p.link)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(EdgeInsets(top: 14, leading: 18, bottom: 8, trailing: 16))
            }
            SidebarRow(node: SidebarNode(id: "settings", kind: .item, title: "Einstellungen", icon: "gearshape"), depth: 0, palette: p)
                .padding(.horizontal, 4)
                .padding(.bottom, 14)
        }
        .frame(width: collapsed ? Self.collapsedWidth : sidebarWidth)
        .background(black ? Color.black : p.sidebar)
        .environment(\.colorScheme, black || app.windowDark ? .dark : .light)
    }

    private var sidebarWidth: CGFloat { CGFloat(app.lightTheme.metrics.sidebarWidth) }

    /// Für mehr Ruhe: Von jedem Konto steht nur der Posteingang offen da, die übrigen Ordner liegen
    /// aufklappbar unter „Weitere Ordner“. Auch die Kategorien sind ein aufklappbarer Eintrag.
    private var nodes: [SidebarNode] {
        var result: [SidebarNode] = []
        for section in app.sections {
            var group: SidebarNode?
            if section.accountId != 0 {
                result.append(SidebarNode(id: "account:\(section.accountId)", kind: .account, title: section.title, icon: "circle.fill",
                                          color: section.color.isEmpty ? "#8E8E93" : section.color, logo: section.logo,
                                          accountId: section.accountId, topMargin: 10))
                group = SidebarNode(id: "more:\(section.accountId)", kind: .group, title: "Weitere Ordner", icon: "folder")
            } else if !section.title.isEmpty {
                group = SidebarNode(id: "more:\(section.title.lowercased())", kind: .group, title: section.title, icon: "tag", topMargin: 10)
            }
            // Unterordner hängen aufklappbar unter ihrem Elterneintrag (der Kern liefert Eltern zuerst).
            var flat: [String: SidebarNode] = [:]
            var order: [String] = []
            var parentOf: [String: String] = [:]
            for item in section.items where item.key != "calendar" {
                var node = SidebarNode(id: item.key, kind: .item, title: item.title, icon: symbol(item.icon), color: item.color, unread: item.unread)
                node.droppable = item.key.hasPrefix("folder:")
                node.kindIcon = item.icon
                node.accountColor = section.color
                flat[item.key] = node
                order.append(item.key)
                if !item.parentKey.isEmpty && flat[item.parentKey] != nil { parentOf[item.key] = item.parentKey }
            }
            func build(_ key: String) -> SidebarNode {
                var node = flat[key]!
                node.children = order.filter { parentOf[$0] == key }.map(build)
                return node
            }
            let roots = order.filter { parentOf[$0] == nil }
            for key in roots {
                let node = build(key)
                let isInbox = section.items.first(where: { $0.key == key })?.icon == .inbox
                if group != nil && !(section.accountId != 0 && isInbox) {
                    group!.children.append(node)
                } else {
                    result.append(node)
                }
            }
            if let g = group, !g.children.isEmpty { result.append(g) }
        }
        return result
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
            HStack(spacing: 12) {
                icon(p)
                    .frame(width: 20)
                if !collapsed {
                    Text(node.title)
                        .font(Fonts.ui(13, node.kind == .account ? .semibold : .regular))
                        .foregroundColor(p.textPrimary)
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
            .padding(.leading, collapsed ? 10 : 12 + CGFloat(depth) * 16)
            .padding(.trailing, collapsed ? 6 : 8)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? p.selection : (hover || dropTarget) ? p.hover : Color.clear)
            )
            .overlay(alignment: .leading) {
                if selected {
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
                    SidebarRow(node: child, depth: depth + (node.kind == .group ? 0 : 1), palette: p)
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
        Button("Name und Icon ändern …") {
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

/// Kalender im Kopf neben der Suche (Kai, 06.12.2026): zeigt den nächsten Termin von heute,
/// ein Klick öffnet die Termine der nächsten Tage.
struct HeaderAgenda: View {
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var next: String = ""
    @State private var open = false
    @State private var hover = false

    var body: some View {
        let p = palette
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar").font(.system(size: 13))
                if !next.isEmpty {
                    Text(next).font(Fonts.ui(12)).lineLimit(1).frame(maxWidth: 190, alignment: .leading)
                }
            }
            .foregroundColor(hover || open ? p.textPrimary : p.textSecondary)
            .padding(.horizontal, 10).frame(height: 30)
            .background(Capsule().fill(Color.white.opacity(hover || open ? 0.10 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Nächste Termine")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SidebarAgenda(palette: app.palette) { open = false }
                .environmentObject(app)
                .padding(.vertical, 10).padding(.horizontal, 6)
                .frame(width: 320)
                .background(app.palette.background)
                .environment(\.colorScheme, app.isDark ? .dark : .light)
        }
        .task(id: "\(app.calendarVersion)-\(app.accountsVersion)") { await load() }
        .onReceive(Timer.publish(every: 120, on: .main, in: .common).autoconnect()) { _ in Task { await load() } }
    }

    private func load() async {
        let days = (try? await AppCore.run { try $0.calendarAgenda(days: 1) }) ?? []
        // Nur was heute noch kommt oder gerade läuft; Vergangenes zählt nicht.
        let now = Int64(Date().timeIntervalSince1970)
        let today = days.first?.events.filter { $0.allDay || $0.end > now } ?? []
        guard let ev = today.first(where: { !$0.allDay }) ?? today.first else { next = ""; return }
        let time = ev.allDay ? "Heute" : (ev.timeLabel.components(separatedBy: "–").first ?? ev.timeLabel)
        next = time.trimmingCharacters(in: .whitespaces) + "  " + ev.title
    }
}
