import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Postfachansicht: Liste links, Trennlinie zum Ziehen, Lesebereich rechts.
struct MailView: View {
    @ObservedObject var model: MailListModel
    @EnvironmentObject var app: AppModel
    @State private var dragStart: Double?
    @State private var splitterHover = false

    var body: some View {
        let p = app.palette
        GeometryReader { geo in
            let maxList = max(MailListModel.minListWidth, geo.size.width - MailListModel.minReaderWidth)
            let width = min(max(model.listWidth, MailListModel.minListWidth), maxList)
            HStack(spacing: 0) {
                MailListView(model: model)
                    .frame(width: width)
                // Feine Linie; der Griff zum Ziehen liegt als breitere Fläche darüber.
                Rectangle().fill(p.separator).frame(width: 1)
                ReaderView(model: model.reader, palette: p, inWindow: false, moveTargets: moveTargetsForSelection)
            }
            .overlay(alignment: .topLeading) {
                // Griff: 14 Punkt breite Trefferfläche, sichtbare Griffmarke, Doppelpfeil als Mauszeiger.
                // Gezogen wird im Fensterraster, damit die Linie der Maus ohne Ruckeln folgt.
                let active = splitterHover || dragStart != nil
                ZStack {
                    ResizeCursorArea()
                    Rectangle().fill(active ? p.accent : Color.clear).frame(width: 2)
                    Capsule()
                        .fill(active ? p.accent : p.textTertiary.opacity(0.55))
                        .frame(width: 4, height: 34)
                        .overlay(Capsule().stroke(p.background, lineWidth: 1))
                }
                .frame(width: 14, height: geo.size.height)
                .contentShape(Rectangle())
                .offset(x: width - 6.5)
                .onHover { splitterHover = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if dragStart == nil { dragStart = width }
                            NSCursor.resizeLeftRight.set()
                            model.listWidth = min(max((dragStart ?? width) + value.translation.width, MailListModel.minListWidth), maxList)
                        }
                        .onEnded { _ in
                            dragStart = nil
                            model.saveListWidth()
                        }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    model.listWidth = app.lightTheme.metrics.listWidth
                    model.saveListWidth()
                })
                .help("Ziehen, um die Breite zu ändern. Doppelklick stellt die Standardbreite wieder her.")
            }
        }
    }

    private var moveTargetsForSelection: [SidebarItem] {
        guard let first = model.selectedRows.first else { return [] }
        return model.moveTargets[first.row.accountId] ?? []
    }
}

/// Legt über die ganze Fläche den Doppelpfeil als Mauszeiger, ohne selbst Klicks abzufangen.
private struct ResizeCursorArea: NSViewRepresentable {
    final class Area: NSView {
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            window?.invalidateCursorRects(for: self)
        }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.window?.invalidateCursorRects(for: view) }
}

struct MailListView: View {
    /// Zahl der markierten Mails. Bei genau 42 gibt es die Antwort gratis dazu.
    static func markedText(_ n: Int) -> String {
        n == 42 ? "42 markiert · die Antwort" : "\(n) markiert"
    }

    @ObservedObject var model: MailListModel
    @EnvironmentObject var app: AppModel
    @State private var searchAccounts: [Account] = []

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 0) {
            header(p)
            ZStack(alignment: .top) {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 1, pinnedViews: []) {
                            ForEach(model.groups) { group in
                                if !group.title.isEmpty {
                                    Text(group.title)
                                        .font(Fonts.ui(11, .semibold)).tracking(0.44)
                                        .foregroundColor(p.textTertiary)
                                        .padding(EdgeInsets(top: 12, leading: 10, bottom: 4, trailing: 10))
                                }
                                ForEach(group.rows) { row in
                                    MailRowView(row: row, model: model, palette: p)
                                        .id(row.id)
                                }
                            }
                        }
                        .padding(EdgeInsets(top: 0, leading: 8, bottom: 12, trailing: 8))
                    }
                    .onChange(of: model.scrollTarget) { target in
                        guard let target else { return }
                        proxy.scrollTo(target)
                    }
                }
                if model.groups.isEmpty {
                    Text(model.emptyLabel).font(Fonts.ui(13)).foregroundColor(p.textTertiary).padding(24)
                }
            }
        }
        .background(p.list)
    }

    private func header(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(model.title).font(Fonts.ui(CGFloat(app.lightTheme.typography.title), .semibold))
                    .foregroundColor(p.textPrimary).lineLimit(1)
                Text(model.countLabel).font(Fonts.ui(CGFloat(app.lightTheme.typography.caption)))
                    .foregroundColor(p.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                IconButton(icon: "arrow.clockwise", tip: "Neue Mails abrufen (⇧⌘N)", palette: p) {
                    Task { await app.sync() }
                }
                .disabled(model.busy)
                Menu {
                    Picker("Sortieren", selection: Binding(get: { model.sort }, set: { model.setSort($0) })) {
                        Text("Neueste zuerst").tag("newest")
                        Text("Älteste zuerst").tag("oldest")
                        Text("Nach Absender").tag("sender")
                        Text("Nach Betreff").tag("subject")
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Fokus-Posteingang (Wichtiges oben, Newsletter getrennt)", isOn: Binding(get: { model.focus }, set: { model.setFocus($0) }))
                    Toggle("Unterhaltungen zusammenfassen", isOn: Binding(get: { model.threads }, set: { model.setThreads($0) }))
                    Picker("Vorschau", selection: Binding(get: { model.previewLines }, set: { model.setPreviewLines($0) })) {
                        Text("Nur Betreff").tag(0)
                        Text("1 Zeile").tag(1)
                        Text("2 Zeilen").tag(2)
                        Text("3 Zeilen").tag(3)
                    }
                    .pickerStyle(.menu)
                } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 13)).foregroundColor(p.textSecondary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .frame(width: 32, height: 28)
                .help("Sortieren und Ansicht")
            }
            HStack(spacing: 6) {
                chip(model.otherCount > 0 ? "Fokus" : "Alle", "all", p)
                if model.otherCount > 0 {
                    chip("Sonstige \(model.otherCount)", "other", p).help("Newsletter und Werbung")
                }
                chip("Ungelesen", "unread", p)
                chip("Wichtig", "important", p)
            }
            if model.searching { searchFilters(p) }
            // Mehrere Mails markieren: Kreis vorn an jeder Mail (erscheint beim Überfahren),
            // ⌘-Klick, ⇧-Klick, ⌘A und hier „Alle auswählen“.
            let multi = model.isMarking
            let allSelected = !model.items.isEmpty && model.selection.count == model.items.count
            HStack(spacing: 2) {
                Button { model.selectAll() } label: {
                    HStack(spacing: 8) {
                        TowelMark(checked: allSelected, palette: p).frame(width: 16)
                        Text(multi ? Self.markedText(model.selection.count) : "Alle auswählen")
                            .font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                    .padding(.horizontal, 4).frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Alle Mails dieser Liste markieren (⌘A)")
                if multi {
                    Button { model.clearSelection() } label: {
                        Text("Auswahl aufheben").font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                            .padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, -4)
            .padding(.vertical, -4)
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 10, trailing: 10))
    }

    /// Suche eingrenzen: Mit Anhang, Zeitraum, Absender, Konto. Nur in der Trefferliste sichtbar.
    private func searchFilters(_ p: Palette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
            Button { model.withAttachment.toggle(); model.searchFiltersChanged() } label: {
                chipLabel("Mit Anhang", active: model.withAttachment, p)
            }
            .buttonStyle(.plain)
            Menu {
                ForEach([("", "Jederzeit"), ("heute", "Heute"), ("7", "Letzte 7 Tage"), ("30", "Letzte 30 Tage"), ("jahr", "Dieses Jahr")], id: \.0) { item in
                    Button((model.period == item.0 ? "✓ " : "") + item.1) {
                        model.period = item.0
                        model.periodTitle = item.1
                        model.searchFiltersChanged()
                    }
                }
            } label: {
                menuText(model.period.isEmpty ? "Zeitraum" : model.periodTitle, active: !model.period.isEmpty, p)
            }
            .modifier(MenuChip(active: !model.period.isEmpty, palette: p))
            Menu {
                Button("Alle Absender") { model.searchSender = ""; model.searchFiltersChanged() }
                Divider()
                ForEach(model.topSenders, id: \.self) { name in
                    Button(name) { model.searchSender = name; model.searchFiltersChanged() }
                }
            } label: {
                menuText(model.searchSender.isEmpty ? "Absender" : model.searchSender, active: !model.searchSender.isEmpty, p)
            }
            .modifier(MenuChip(active: !model.searchSender.isEmpty, palette: p))
            Menu {
                Button("Alle Konten") { model.searchAccount = 0; model.searchFiltersChanged() }
                Divider()
                ForEach(searchAccounts, id: \.id) { a in
                    let title = a.label.isEmpty ? a.email : a.label
                    Button(title) {
                        model.searchAccount = a.id
                        model.searchAccountTitle = title
                        model.searchFiltersChanged()
                    }
                }
            } label: {
                menuText(model.searchAccount == 0 ? "Konto" : model.searchAccountTitle, active: model.searchAccount != 0, p)
            }
            .modifier(MenuChip(active: model.searchAccount != 0, palette: p))
        }
        .padding(1)
        }
        .task { searchAccounts = (try? await AppCore.run { try $0.accounts() }) ?? [] }
    }

    private func menuText(_ title: String, active: Bool, _ p: Palette) -> some View {
        Text(title).font(Fonts.ui(12, active ? .semibold : .regular))
            .foregroundColor(active ? p.textPrimary : p.textSecondary)
            .lineLimit(1)
    }

    private func chipLabel(_ title: String, active: Bool, _ p: Palette) -> some View {
        Text(title).font(Fonts.ui(12, active ? .semibold : .regular))
            .foregroundColor(active ? p.textPrimary : p.textSecondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(height: 26)
            .background(Capsule().fill(active ? p.surfaceStrong : p.list))
            .overlay(Capsule().stroke(active ? p.surfaceStrong : p.separator))
            .contentShape(Capsule())
    }

    private func chip(_ title: String, _ filter: String, _ p: Palette) -> some View {
        let active = model.filter == filter
        return Button { model.setFilter(filter) } label: {
            Text(title).font(Fonts.ui(12, active ? .semibold : .regular))
                .foregroundColor(active ? p.textPrimary : p.textSecondary)
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(active ? p.surfaceStrong : p.list))
                .overlay(Capsule().stroke(active ? p.surfaceStrong : p.separator))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Ein Menü im Aussehen der Filter-Chips (die Fläche liegt außen, weil macOS sie am Menü-Etikett weglässt).
private struct MenuChip: ViewModifier {
    let active: Bool
    let palette: Palette

    func body(content: Content) -> some View {
        content
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 12).frame(height: 26)
            .background(Capsule().fill(active ? palette.surfaceStrong : palette.list))
            .overlay(Capsule().stroke(active ? palette.surfaceStrong : palette.separator))
            .contentShape(Capsule())
    }
}

/// Zum Markieren: ein kleines Handtuch statt eines Kreises. Wer weiß, wo sein Handtuch ist, hat alles im Griff.
/// Leer ist es nur ein feiner Umriss mit zwei Streifen, markiert ist es in der Akzentfarbe gefüllt.
struct TowelMark: View {
    let checked: Bool
    let palette: Palette

    var body: some View {
        let p = palette
        let color = checked ? p.link : p.textTertiary
        let stripe = checked ? Color.white.opacity(0.9) : p.textTertiary
        // Eine kleine Stange, darüber hängt das Handtuch mit zwei Streifen.
        VStack(spacing: 0) {
            Capsule().fill(color).frame(width: 14, height: 1.6)
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(checked ? p.link : Color.clear)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(color, lineWidth: 1)
                VStack(spacing: 1.6) {
                    Spacer(minLength: 0)
                    Rectangle().fill(stripe).frame(height: 1)
                    Rectangle().fill(stripe).frame(height: 1)
                }
                .padding(EdgeInsets(top: 0, leading: 1, bottom: 2.6, trailing: 1))
            }
            .frame(width: 10, height: 12)
        }
        .frame(width: 14, height: 14)
        .animation(.easeOut(duration: 0.15), value: checked)
    }
}

/// Eine Mail in der Liste. Beim Überfahren blendet ein zartes Blau weich ein, die Auswahl ist ebenfalls blau.
struct MailRowView: View {
    let row: MailRow
    @ObservedObject var model: MailListModel
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var hover = false

    var body: some View {
        let p = palette
        let r = row.row
        let selected = model.selection.contains(row.id)
        let multi = model.isMarking
        let showCheck = hover || multi
        let metrics = app.lightTheme.metrics
        let typo = app.lightTheme.typography
        // Kompakte Liste: zwei Zeilen je Mail, oben Absender und Uhrzeit, darunter „Betreff · Vorschau“.
        // Der kleine Pfeil klappt eine Mail auf.
        let compact = app.settings.density == .compact
        // Mittel: wie luftig, aber dichter und mit höchstens einer Zeile Vorschau.
        let medium = app.settings.density == .medium
        let expanded = compact && model.expandedRows.contains(row.id)
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Circle().fill(p.unreadDot).frame(width: 8, height: 8).padding(.top, 6)
                    .opacity(row.unread && !showCheck ? 1 : 0)
                // Das Handtuch: sichtbar beim Überfahren und im Markier-Modus. Die Trefferfläche ist
                // deutlich größer als das Handtuch, damit kein Klick danebengeht.
                TowelMark(checked: multi && selected, palette: p)
                    .frame(width: 22, height: 26, alignment: .center)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded { model.toggle(row) })
                    .padding(.leading, -6).padding(.top, -3)
                    .opacity(showCheck ? 1 : 0.001)
                .help("Markieren")
            }
            .frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: compact ? 3 : 2) {
                HStack(spacing: 6) {
                    Text(r.sender).font(Fonts.ui(CGFloat(typo.body), row.unread ? .semibold : .regular))
                        .foregroundColor(p.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                    if r.answered { smallIcon("arrowshape.turn.up.left", p.textSecondary).help("Beantwortet") }
                    if r.hasAttachments { smallIcon("paperclip", p.textSecondary).help("Anhang") }
                    if row.flagged { smallIcon("flag.fill", p.flag) }
                    Text(r.dateLabel).font(Fonts.ui(CGFloat(typo.caption))).foregroundColor(p.textSecondary).lineLimit(1)
                    if row.threadCount > 1 && !row.threadChild {
                        Text("\(row.threadCount)").font(Fonts.ui(10.5, .semibold)).foregroundColor(p.textSecondary)
                            .padding(EdgeInsets(top: 0, leading: 5, bottom: 1, trailing: 5))
                            .frame(minWidth: 18)
                            .background(Capsule().fill(p.separator))
                            .help("Mails in dieser Unterhaltung")
                    }
                    if compact {
                        Button {
                            if expanded { model.expandedRows.remove(row.id) } else { model.expandedRows.insert(row.id) }
                        } label: {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold)).foregroundColor(p.textSecondary)
                                .frame(width: 22, height: 18).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .opacity(hover || expanded ? 1 : 0)
                        .help(expanded ? "Zuklappen" : "Aufklappen: mehr Vorschau zeigen")
                        .accessibilityLabel("Vorschau aufklappen")
                    }
                }
                if compact && !expanded && !r.preview.isEmpty {
                    (Text(r.subject).font(Fonts.ui(CGFloat(typo.body), row.unread ? .semibold : .regular)).foregroundColor(p.textPrimary)
                     + Text("  ·  " + r.preview).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary))
                        .lineLimit(1)
                } else {
                    Text(r.subject).font(Fonts.ui(CGFloat(typo.body), row.unread ? .semibold : .regular))
                        .foregroundColor(p.textPrimary).lineLimit(1)
                }
                if compact ? expanded : model.previewLines > 0 {
                    Text(r.preview).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                        .lineLimit(compact ? 4 : medium ? 1 : model.previewLines).lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let chips = Self.chips(r)
                if !chips.isEmpty && (!compact || expanded) {
                    HStack(spacing: 6) {
                        ForEach(chips, id: \.0) { c in
                            Text(c.0).font(Fonts.ui(11))
                                .foregroundColor(categoryText(c.1, dark: p.dark))
                                .padding(EdgeInsets(top: 1, leading: 8, bottom: 2, trailing: 8))
                                .background(Capsule().fill(Color(hex: c.1, alpha: p.dark ? 60.0 / 255 : 34.0 / 255)))
                        }
                    }
                    .padding(.top, 3)
                }
            }
            .padding(.leading, row.threadChild ? 16 : 0)
        }
        // Kompakt soll dicht sein, aber nicht gequetscht: etwas mehr Luft als der Grundwert vorgibt.
        .padding(EdgeInsets(top: compact ? 5 : metrics.rowPadding, leading: metrics.gutter,
                            bottom: compact ? 5 : metrics.rowPadding, trailing: metrics.gutter))
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(p.rowHover).opacity(hover ? 1 : 0)
                    .animation(.easeOut(duration: 0.28), value: hover)
                if selected { RoundedRectangle(cornerRadius: 10).fill(p.rowSelected) }
            }
        )
        .overlay(alignment: .bottom) {
            // Haarfeine, dezente Trennlinie zwischen den Mails (Kai: gilt auf allen Plattformen).
            Rectangle().fill(p.textTertiary).frame(height: 0.5).opacity(0.8).padding(.leading, 30).padding(.trailing, 10)
        }
        .overlay(alignment: .leading) {
            // Ältere Mails einer Unterhaltung: eingerückt, mit einem feinen Strich davor.
            if row.threadChild {
                RoundedRectangle(cornerRadius: 1).fill(p.separator).frame(width: 2).padding(.vertical, 10).padding(.leading, 30)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if hover || model.testHover == row.id { QuickActions(row: row, model: model, palette: p).padding(.trailing, 8).padding(.bottom, 5) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture {
            let event = NSApp.currentEvent
            let flags = event?.modifierFlags ?? []
            if event?.clickCount == 2 {
                model.openInWindow(r)
                return
            }
            model.click(row, command: flags.contains(.command), shift: flags.contains(.shift))
        }
        .onDrag {
            // Bewegt sich die Maus beim Klicken ein wenig, wird aus dem Klick ein Ziehen. Die Mail soll
            // dann trotzdem ausgewählt sein, wie beim Klick, sonst wirkt der Klick verloren.
            if !model.selection.contains(row.id) {
                DispatchQueue.main.async { model.click(row, command: false, shift: false) }
            }
            let ids = model.targets(for: row).map { String($0.id) }.joined(separator: ",")
            return NSItemProvider(object: "mail42-mails:\(ids)" as NSString)
        }
        .contextMenu { contextMenu() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(r.sender): \(r.subject)")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// Kategorien der Mail, davor aus gemeinsamen Postfächern der Bearbeitungsstand: wer dran ist oder wer es erledigt hat.
    static func chips(_ r: MessageRow) -> [(String, String)] {
        var list = r.categories.map { ($0.name, $0.color) }
        if r.workState != .open {
            let done = r.workState == .done
            let who = r.handler.isEmpty ? "" : r.handledByMe ? " · ich" : " · " + r.handler
            list.insert(((done ? "Erledigt" : "In Arbeit") + who, done ? "#3C9A5F" : "#C98A00"), at: 0)
        }
        return list
    }

    private func smallIcon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 10.5)).foregroundColor(color)
    }

    /// Rechtsklick: Menü für diese Mail oder, wenn sie zur Auswahl gehört, für alle ausgewählten.
    @ViewBuilder
    private func contextMenu() -> some View {
        let rows = model.targets(for: row)
        let single = rows.count == 1
        let anyUnread = rows.contains(where: \.unread)
        let anyUnflagged = rows.contains(where: { !$0.flagged })
        if single {
            Button("Antworten") { Task { await model.run("reply", only: rows) } }
            Button("Allen antworten") { Task { await model.run("reply-all", only: rows) } }
            Button("Weiterleiten") { Task { await model.run("forward", only: rows) } }
            Divider()
        }
        Button(anyUnread ? "Als gelesen markieren" : "Als ungelesen markieren") { Task { await model.run("toggle-read", only: rows) } }
        Button(anyUnflagged ? "Markieren" : "Markierung entfernen") { Task { await model.run("toggle-flag", only: rows) } }
        Divider()
        // Kategorien und Bearbeitungsstand liegen auf dem Server, alle im Team sehen sie.
        Menu("Kategorie") {
            ForEach(model.categoryNames, id: \.self) { name in
                let has = rows.allSatisfy { r in r.row.categories.contains { $0.name == name } }
                Button((has ? "✓ " : "") + name) { Task { await model.setCategory(rows, name: name, on: !has) } }
            }
            Divider()
            Button("Neue Kategorie …") { Task { await model.newCategory(rows) } }
        }
        Menu("Bearbeitung") {
            Button("Ich übernehme (in Arbeit)") { Task { await model.setWorkState(rows, .inProgress) } }
            Menu("Zuweisen an") {
                ForEach(model.teamMembers, id: \.self) { name in
                    Button(name) { Task { await model.assign(rows, to: name) } }
                }
                if !model.teamMembers.isEmpty { Divider() }
                Button("Andere Person …") { Task { await model.assignToOther(rows) } }
            }
            Button("Erledigt") { Task { await model.setWorkState(rows, .done) } }
            Button("Wieder offen") { Task { await model.setWorkState(rows, .open) } }
        }
        Divider()
        Button("Archivieren") { Task { await model.run("archive", only: rows) } }
        if model.key == "smart:snoozed" {
            Button("Jetzt zurückholen") { Task { await model.run("unsnooze", only: rows) } }
        } else {
            Menu("Zurückstellen") {
                ForEach(AppCore.engine.sendLaterOptions(), id: \.at) { option in
                    Button(option.label) { Task { await model.snooze(rows, at: option.at) } }
                }
            }
        }
        let targets = model.moveTargets[row.row.accountId] ?? []
        if !targets.isEmpty {
            Menu("Verschieben nach") {
                ForEach(targets, id: \.key) { t in
                    Button(String(repeating: "    ", count: Int(t.depth)) + t.title) {
                        Task { await model.move(rows, to: t.key) }
                    }
                }
            }
        }
        Button(single ? "Löschen" : "\(rows.count) Mails löschen") { Task { await model.run("delete", only: rows) } }
    }
}

/// Kleiner runder Knopf mit Symbol (Titelleiste, Kopf der Liste).
struct IconButton: View {
    let icon: String
    let tip: String
    let palette: Palette
    var size: CGFloat = 13
    var color: Color?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size))
                .foregroundColor(color ?? palette.textSecondary)
                .frame(width: 32, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? palette.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(tip)
    }
}

/// Schnellaktionen an der Zeile, wie unter Windows: Archivieren, Zurückstellen, Löschen. Sie erscheinen unter dem
/// Mauszeiger, gelten nur für diese eine Mail und lassen die Auswahl, wie sie ist.
private struct QuickActions: View {
    let row: MailRow
    @ObservedObject var model: MailListModel
    let palette: Palette

    var body: some View {
        let p = palette
        let snoozed = model.key == "smart:snoozed"
        HStack(spacing: 1) {
            QuickButton(icon: "archivebox", tip: "Archivieren", palette: p) { Task { await model.run("archive", only: [row]) } }
            if snoozed {
                QuickButton(icon: "clock.arrow.circlepath", tip: "Jetzt zurückholen", palette: p) { Task { await model.run("unsnooze", only: [row]) } }
            } else {
                Menu {
                    ForEach(AppCore.engine.sendLaterOptions(), id: \.at) { option in
                        Button(option.label) { Task { await model.snooze([row], at: option.at) } }
                    }
                } label: {
                    Image(systemName: "clock").font(.system(size: 12)).foregroundColor(p.textPrimary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: 28, height: 24)
                .help("Zurückstellen")
                .accessibilityLabel("Zurückstellen")
            }
            QuickButton(icon: "trash", tip: "Löschen", palette: p) { Task { await model.run("delete", only: [row]) } }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(p.separator))
    }
}

private struct QuickButton: View {
    let icon: String
    let tip: String
    let palette: Palette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(palette.textPrimary)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(hover ? palette.surfaceHover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(tip)
    }
}
