import SwiftUI

/// Die Mailliste wie auf Android: oben ein schmaler schwarzer Streifen, darunter die helle Liste mit runder
/// Kante. Wischen archiviert oder löscht, langes Drücken markiert, links die Ordner, oben „Konto wählen“.
struct MailListView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful
    @State private var drawer = false
    @State private var accountSheet = false
    @State private var moving: [Int64]?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                if model.selecting { selectionBar } else { listBar }
                list
                    .background(p.list)
                    .clipShape(UnevenRoundedCorners(radius: model.selecting ? 0 : p.tileRadius))
                    .background(model.selecting ? p.list : Color.black)
                    .ignoresSafeArea(edges: .bottom)
            }
            if !model.selecting {
                Button { model.newMail() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil").font(.system(size: 16, weight: .semibold))
                        Text("Neue Mail").font(Fonts.ui(15, .semibold))
                    }
                    .foregroundColor(p.onAccent)
                    .padding(.horizontal, 18).frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(p.accent))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 16).padding(.bottom, 8)
            }
            FolderDrawer(open: $drawer)
            AccountSheet(open: $accountSheet)
        }
        .onAppear {
            if model.options.view == "drawer" { drawer = true }
            if model.options.view == "kopf-offen" { accountSheet = true }
        }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            if let ids = moving {
                MoveSheet(ids: ids) { key in
                    moving = nil
                    model.move(ids, to: key)
                }
                .environment(\.palette, p)
            }
        }
        .swipeBack { model.back() }
    }

    // ---------- Kopf ----------

    /// Schmaler schwarzer Streifen mit dezenten Zeichen; Antippen öffnet „Konto wählen“.
    private var listBar: some View {
        let account = model.currentAccount
        let primary = (account?.label ?? "Alle Konten").uppercased()
        return HStack(spacing: 0) {
            ProviderMark(account: account, size: 20)
            Text(primary).font(Fonts.ui(11, .medium)).tracking(2).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                .padding(.leading, 10)
            Spacer(minLength: 8)
            OrbitLogo(active: model.syncing, size: 22, color: .white) {}
            Button { model.goHome() } label: {
                Image(systemName: "house").font(.system(size: 16)).foregroundColor(.white.opacity(0.85))
                    .frame(width: 40, height: 34)
            }
            .accessibilityLabel("Übersicht")
            .padding(.leading, 4)
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(height: 34)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Motion.spec) { accountSheet = true } }
    }

    private var selectionBar: some View {
        let ids = Array(model.selection)
        let rows = model.rows.filter { model.selection.contains($0.id) }
        let all = !model.rows.isEmpty && model.selection.count == model.rows.count
        let allPinned = !rows.isEmpty && rows.allSatisfy(\.pinned)
        let anyUnread = rows.contains(where: \.unread)
        let anyFlagged = rows.contains(where: \.flagged)
        return HStack(spacing: 2) {
            barButton("xmark", "Auswahl beenden") { model.endSelection() }
            T(markedText(ids.count, playful: playful), size: 17, weight: .semibold, lines: 1)
            Button { model.selectAll() } label: {
                T(all ? "Keine" : "Alle", size: 14, color: p.link, weight: .medium).padding(.horizontal, 8).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            barButton("archivebox", "Archivieren") { model.archive(ids) }
            barButton("trash", "Löschen") { model.deleteWithDust(ids) }
            barButton(allPinned ? "pin.fill" : "pin", allPinned ? "Lösen" : "Anheften") { model.setPinned(ids, !allPinned) }
            Menu {
                Button { model.setRead(ids, anyUnread) } label: {
                    Label(anyUnread ? "Gelesen" : "Ungelesen", systemImage: anyUnread ? "envelope.open" : "envelope.badge")
                }
                Button { model.setFlagged(ids, !anyFlagged) } label: {
                    Label(anyFlagged ? "Markierung entfernen" : "Markieren", systemImage: "flag")
                }
                Button { moving = ids } label: { Label("Verschieben …", systemImage: "folder") }
                Button { model.snoozeTomorrow(ids) } label: { Label("Bis morgen weglegen", systemImage: "moon.zzz") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17)).foregroundColor(p.text).frame(width: 40, height: 44)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 52)
        .background(p.list.ignoresSafeArea(edges: .top))
    }

    private func barButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17)).foregroundColor(p.text).frame(width: 40, height: 44)
        }
        .accessibilityLabel(label)
    }

    // ---------- Liste ----------

    private static let noHeader: Set<String> = ["Angeheftet", "Heute", "Gestern", "Diese Woche", "Früher"]

    private var list: some View {
        let rows = model.rows
        return List {
            controls
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(p.list)
            if rows.isEmpty {
                if model.loadingList || model.syncing {
                    PlaceholderRows()
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(p.list)
                } else {
                    VStack(spacing: 6) {
                        T("Keine Mails", size: 17, weight: .semibold)
                        T(model.search.isEmpty ? "Hier ist gerade alles erledigt." : "Nichts gefunden für „\(model.search)“.", size: 14, color: p.text2)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 80)
                    .listRowSeparator(.hidden).listRowBackground(p.list)
                }
            }
            let perSection = Dictionary(grouping: rows, by: \.section).mapValues(\.count)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let prev = i > 0 ? rows[i - 1].section : ""
                let first = row.section != prev
                let week = row.section.hasPrefix("W:") ? row.section : nil
                let weekKey = week.map { String($0.dropFirst(2).prefix { $0 != "|" }) } ?? ""
                let weekLabel = week.map { String($0.split(separator: "|", maxSplits: 1).last ?? "") } ?? ""
                let current = weekLabel == "Diese Woche"
                let closed = week != nil && !current && model.closedWeeks.contains(weekKey)
                let header = first && week == nil && !row.section.isEmpty && !Self.noHeader.contains(row.section)
                let divider = i > 0 && !header && !(first && week != nil)
                VStack(spacing: 0) {
                    if first && week != nil {
                        WeekHeader(label: weekLabel, count: perSection[row.section] ?? 0, open: !closed, foldable: !current) {
                            model.toggleWeek(weekKey)
                        }
                    }
                    if header {
                        Caps(row.section, color: p.text3).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 32).padding(.top, 16).padding(.bottom, 6)
                    }
                    // Eingeklappte Woche: nur die Überschrift bleibt stehen.
                    if !closed {
                        if divider { Rectangle().fill(p.separator).frame(height: 1).padding(.horizontal, 16) }
                        MailRowView(row: row)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(model.selection.contains(row.id) ? p.selection : p.list)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if !model.selecting && !closed { swipeButton(model.swipeRight, row) }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if !model.selecting && !closed { swipeButton(model.swipeLeft, row) }
                }
            }
            Color.clear.frame(height: 90).listRowSeparator(.hidden).listRowBackground(p.list)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .refreshable { await model.syncAndWait() }
        .animation(Motion.spec, value: rows.map(\.id))
    }

    /// Farben nach der Regel: Rot nur für Löschen, Orange für „Später“ und „Anheften“, Grün fürs Archiv.
    @ViewBuilder
    private func swipeButton(_ action: String, _ row: MessageRow) -> some View {
        switch action {
        case "delete":
            Button(role: .destructive) { model.swipe(action, row) } label: { Label("Löschen", systemImage: "trash") }
                .tint(p.danger)
        case "later":
            Button { model.swipe(action, row) } label: { Label("Später", systemImage: "moon.zzz") }.tint(p.brand)
        case "pin":
            Button { model.swipe(action, row) } label: { Label(row.pinned ? "Lösen" : "Anheften", systemImage: "pin") }.tint(p.brand)
        case "read":
            Button { model.swipe(action, row) } label: {
                Label(row.unread ? "Gelesen" : "Ungelesen", systemImage: row.unread ? "envelope.open" : "envelope.badge")
            }.tint(p.link)
        default:
            Button { model.swipe(action, row) } label: { Label("Archivieren", systemImage: "archivebox") }.tint(p.success)
        }
    }

    /// Bedienleiste über der Liste: Ordner, Auswählen, Suche und Filter. Sie scrollt mit weg.
    private var controls: some View {
        let unread = model.rows.filter(\.unread).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                T(model.syncing ? "Deep Thought holt Mails ab …" : "\(model.mailboxTitle) · " + (unread > 0 ? "\(unread) ungelesen" : "\(model.rows.count) Mails"),
                  size: 13.5, color: p.text2, lines: 1)
                Spacer(minLength: 4)
                FolderButton { withAnimation(Motion.spec) { drawer = true } }
                Button { model.marking = true } label: {
                    T("Auswählen", size: 14, color: p.text2).padding(.horizontal, 8).padding(.vertical, 6)
                }
                .buttonStyle(.borderless)
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundColor(p.text3)
                TextField("", text: Binding(get: { model.search }, set: { model.updateSearch($0) }),
                          prompt: Text("In \(model.mailboxTitle) suchen").foregroundColor(p.text3))
                    .font(Fonts.ui(15)).foregroundColor(p.text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                if !model.search.isEmpty {
                    Button { model.updateSearch("") } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(p.text3)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12).frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.separator, lineWidth: 1))
            .padding(.top, 4).padding(.trailing, 8)
            filterRow.padding(.top, 6)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.top, 12).padding(.bottom, 4)
    }

    private var filterRow: some View {
        let other = model.otherCount
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipButton("Alle", on: model.chip == nil && (model.filter == .everything || other == 0)) {
                    model.chip = nil; model.filter = .everything
                }
                if other > 0 {
                    chipButton("Fokus", on: model.chip == nil && model.filter == .focus) { model.chip = nil; model.filter = .focus }
                    chipButton("Sonstige \(other)", on: model.chip == nil && model.filter == .other) { model.chip = nil; model.filter = .other }
                }
                ForEach(model.chips.filter(\.visible), id: \.id) { c in
                    chipButton(c.name, on: model.chip == c.id) { model.chip = model.chip == c.id ? nil : c.id }
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Wie im Leitstand: eckiger, der aktive Filter dunkel gefüllt, die anderen hell mit feinem Rand.
    private func chipButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.spec) { action() } } label: {
            T(title, size: 14, color: on ? p.list : p.text, weight: .medium, lines: 1)
                .padding(.horizontal, 13).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? p.text : p.card))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Color.clear : p.separator, lineWidth: 1))
        }
        .buttonStyle(.borderless)
    }
}

/// Nur die oberen Ecken rund (die Liste unter dem schwarzen Streifen).
struct UnevenRoundedCorners: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight],
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

/// Eine Mail in der Liste: Punkt für ungelesen im Rand, Absender kräftig, Betreff, Vorschau, Zeit rechts.
struct MailRowView: View {
    let row: MessageRow
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p

    var body: some View {
        let density = model.settings?.density ?? .comfortable
        let pad: CGFloat = density == .compact ? 8 : (density == .medium ? 11 : 13)
        let selected = model.selection.contains(row.id)
        HStack(alignment: .top, spacing: 0) {
            // Normal nutzt die Mail die ganze Breite (Kai). Erst beim Markieren steht vorn ein kleiner Kreis.
            ZStack(alignment: .top) {
                if model.selecting {
                    SelectDot(checked: selected).padding(.top, 4)
                } else if row.unread {
                    Circle().fill(p.unread).frame(width: 8, height: 8).padding(.top, 7)
                }
            }
            .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    // Wie im Leitstand: Absender kaum größer als der Betreff, nur etwas kräftiger.
                    Text(row.sender).font(Fonts.ui(15, row.unread ? .semibold : .medium, exact: true)).foregroundColor(p.text).lineLimit(1)
                    Spacer(minLength: 4)
                    if row.flagged { Image(systemName: "flag.fill").font(.system(size: 11)).foregroundColor(p.flag) }
                    if row.pinned { Image(systemName: "pin.fill").font(.system(size: 12)).foregroundColor(p.unread).rotationEffect(.degrees(35)) }
                    if row.hasAttachments { Image(systemName: "paperclip").font(.system(size: 12)).foregroundColor(p.text3) }
                    if row.answered { Image(systemName: "arrowshape.turn.up.left").font(.system(size: 11)).foregroundColor(p.text3) }
                    Text(row.dateLabel).font(Fonts.ui(13, exact: true)).foregroundColor(p.text3).lineLimit(1).padding(.leading, 4)
                }
                if density == .compact {
                    (Text(row.subject).foregroundColor(p.text)
                        + Text(model.listLine(row).isEmpty ? "" : "  ·  " + model.listLine(row)).foregroundColor(p.text2))
                        .font(Fonts.ui(14)).lineLimit(1)
                } else {
                    Text(row.subject).font(Fonts.ui(15, exact: true)).foregroundColor(p.text).lineLimit(1).padding(.top, 1)
                    if !model.listLine(row).isEmpty {
                        Text(model.listLine(row)).font(Fonts.ui(14, exact: true)).foregroundColor(p.text3)
                            .lineLimit(model.previewLines).padding(.top, 1)
                    }
                    if !row.categories.isEmpty || !workLabel(row).isEmpty {
                        HStack(spacing: 6) {
                            if !workLabel(row).isEmpty { badge(workLabel(row), p.link) }
                            ForEach(row.categories, id: \.name) { c in badge(c.name, Color(hex: c.color)) }
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .padding(.trailing, 20)
        }
        .padding(.vertical, pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? p.selection : p.list)
        .dissolve(model.dusting.contains(row.id))
        .contentShape(Rectangle())
        .onTapGesture {
            if model.selecting { model.toggleSelect(row.id) } else { model.go(.reader(row.id)) }
        }
        .onLongPressGesture(minimumDuration: 0.35) { model.toggleSelect(row.id) }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(Fonts.ui(11.5, .medium)).foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.16)))
    }
}

/// „In Arbeit · Simone“ oder „Erledigt“ für gemeinsame Postfächer.
func workLabel(_ row: MessageRow) -> String {
    switch row.workState {
    case .inProgress: return row.handler.isEmpty ? "In Arbeit" : "In Arbeit · \(row.handler)"
    case .done: return "Erledigt"
    case .open: return ""
    }
}

/// Ordner-Symbol: beim Antippen springt der Ordner auf, dann gleitet die Ordnerliste herein.
private struct FolderButton: View {
    let action: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful
    @State private var opening = false

    var body: some View {
        Button {
            guard playful && animationsEnabled else { action(); return }
            if opening { return }
            withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) { opening = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { action() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { withAnimation(Motion.spec) { opening = false } }
        } label: {
            Image(systemName: opening ? "folder.fill" : "folder").font(.system(size: 19))
                .foregroundColor(opening ? p.brand : p.text2)
                .scaleEffect(opening ? 1.3 : 1).rotationEffect(.degrees(opening ? -14 : 0))
                .frame(width: 40, height: 36)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Ordner")
    }
}

/// Ordner, Konten und Kategorien: gleitet von links herein, immer OLED-schwarz (Kai).
private struct FolderDrawer: View {
    @Binding var open: Bool
    @EnvironmentObject private var model: AppModel
    @State private var expanded: Set<String> = []

    var body: some View {
        let p = model.paletteDark
        ZStack(alignment: .leading) {
            if open {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { withAnimation(Motion.spec) { open = false } }
                    .transition(.opacity)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            ProviderMark(account: model.currentAccount)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((model.currentAccount?.label ?? "Alle Konten").uppercased())
                                    .font(Fonts.ui(14, .semibold)).tracking(2.2).foregroundColor(p.text).lineLimit(1)
                                if let mail = model.currentAccount?.email, !mail.isEmpty {
                                    Text(mail).font(Fonts.ui(11.5)).foregroundColor(p.text3).lineLimit(1)
                                }
                            }
                        }
                        .frame(height: 50).padding(.horizontal, 16)
                        ForEach(Array(model.sidebar.enumerated()), id: \.offset) { _, section in
                            let items = section.items.filter { $0.key != "calendar" }
                            if !items.isEmpty {
                                if !section.title.isEmpty {
                                    HStack(spacing: 8) {
                                        if !section.color.isEmpty { Circle().fill(Color(hex: section.color)).frame(width: 8, height: 8) }
                                        Caps(section.title, color: p.text2)
                                    }
                                    .padding(.leading, 20).padding(.top, 18).padding(.bottom, 4)
                                }
                                let parents = Set(items.map(\.parentKey).filter { !$0.isEmpty })
                                ForEach(items, id: \.key) { item in
                                    if item.parentKey.isEmpty || expanded.contains(item.parentKey) {
                                        row(item, p: p, hasChildren: parents.contains(item.key))
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 16)
                        plainRow("plus", "Konto hinzufügen", p: p) { close(); model.go(.addAccount) }
                        plainRow("gearshape", "Einstellungen", p: p) { close(); model.go(.settings) }
                    }
                    .padding(.bottom, 20)
                }
                .frame(width: 300)
                .background(Color.black.ignoresSafeArea())
                .transition(.move(edge: .leading))
                .environment(\.palette, p)
            }
        }
        .animation(Motion.spec, value: open)
    }

    private func close() { withAnimation(Motion.spec) { open = false } }

    private func row(_ item: SidebarItem, p: Palette, hasChildren: Bool) -> some View {
        let selected = item.key == model.mailboxKey
        return HStack(spacing: 0) {
            if item.icon == .category && !item.color.isEmpty {
                Circle().fill(Color(hex: item.color)).frame(width: 9, height: 9).frame(width: 20)
            } else {
                Image(systemName: symbol(item.icon)).font(.system(size: 16)).foregroundColor(p.text2).frame(width: 20)
            }
            Text(item.title).font(Fonts.ui(15, selected ? .semibold : .regular)).foregroundColor(p.text).lineLimit(1)
                .padding(.leading, 14)
            Spacer(minLength: 4)
            if item.unread > 0 { Text("\(item.unread)").font(Fonts.ui(13)).foregroundColor(p.text2) }
            if hasChildren {
                Button {
                    if expanded.contains(item.key) { expanded.remove(item.key) } else { expanded.insert(item.key) }
                } label: {
                    Text(expanded.contains(item.key) ? "−" : "+").font(Fonts.ui(16)).foregroundColor(p.text2).frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, CGFloat(12 + 14 * Int(item.depth))).padding(.trailing, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? p.selection : Color.clear))
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            close()
            model.openMailbox(item.key)
        }
    }

    private func plainRow(_ icon: String, _ title: String, p: Palette, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 16)).foregroundColor(p.text2).frame(width: 20)
            Text(title).font(Fonts.ui(15)).foregroundColor(p.text)
            Spacer()
        }
        .padding(.leading, 12).frame(height: 44).padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

/// „Konto wählen“: fährt schwarz von oben herunter, Konten als Karten (gewähltes leuchtet in seiner Farbe).
private struct AccountSheet: View {
    @Binding var open: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack(alignment: .top) {
            if open {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("KONTO WÄHLEN").font(Fonts.ui(13, .semibold)).tracking(2.5).foregroundColor(.white.opacity(0.7))
                        Spacer()
                        Button { close() } label: {
                            Image(systemName: "xmark").font(.system(size: 15)).foregroundColor(.white.opacity(0.8)).frame(width: 44, height: 44)
                        }
                    }
                    .padding(.leading, 20).padding(.trailing, 6)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            let current = model.currentAccount
                            ForEach(model.accounts, id: \.id) { a in card(a, selected: a.id == current?.id) }
                            VStack(alignment: .leading, spacing: 2) {
                                Image(systemName: "plus").font(.system(size: 24)).foregroundColor(.white.opacity(0.7)).frame(height: 30)
                                Text("Konto hinzufügen").font(Fonts.ui(15.5, .semibold)).foregroundColor(.white.opacity(0.85)).padding(.top, 16)
                                Text("Google oder andere").font(Fonts.ui(12.5)).foregroundColor(.white.opacity(0.5))
                            }
                            .padding(16).frame(width: 184, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.18), lineWidth: 1))
                            .contentShape(Rectangle())
                            .onTapGesture { close(); model.go(.addAccount) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                    }
                }
                .padding(.bottom, 18)
                .background(UnevenBottomCorners(radius: 26).fill(Color.black).ignoresSafeArea(edges: .top))
                .transition(.move(edge: .top))
            }
        }
        .animation(Motion.spec, value: open)
    }

    private func close() { withAnimation(Motion.spec) { open = false } }

    private func card(_ a: Account, selected: Bool) -> some View {
        let glow = brandColor(model.brands[a.id] ?? "", account: a)
        let provider = providerName(a.email).lowercased().capitalized
        let title = provider.isEmpty || provider.lowercased() == a.label.lowercased() ? a.label : "\(a.label) · \(provider)"
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                ProviderMark(account: a, size: 30)
                Spacer()
                if a.unread > 0 { Text("\(a.unread)").font(Fonts.ui(13.5, .semibold)).foregroundColor(glow) }
            }
            Text(title).font(Fonts.ui(15.5, .semibold)).foregroundColor(.white).lineLimit(1).padding(.top, 16)
            Text(a.email).font(Fonts.ui(12.5)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
        }
        .padding(16)
        .frame(width: 196, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: "#0E0E10")))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? glow.opacity(0.75) : Color.white.opacity(0.14), lineWidth: selected ? 1.5 : 1))
        .shadow(color: selected ? glow.opacity(0.35) : .clear, radius: 14)
        .contentShape(Rectangle())
        .onTapGesture {
            let inbox = model.sidebar.first { $0.accountId == a.id }?.items.first { $0.icon == .inbox }?.key
            model.openMailbox(inbox ?? "account:\(a.id)")
            close()
        }
    }
}

struct UnevenBottomCorners: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.bottomLeft, .bottomRight],
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

/// Zielordner wählen.
struct MoveSheet: View {
    let ids: [Int64]
    let pick: (String) -> Void
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [SidebarItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                T("Verschieben nach", size: 19, weight: .semibold)
                Spacer()
                Button("Abbrechen") { dismiss() }.font(Fonts.ui(15)).foregroundColor(p.text)
            }
            .padding(20)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(targets, id: \.key) { t in
                        HStack(spacing: 12) {
                            Image(systemName: symbol(t.icon)).foregroundColor(p.text2).frame(width: 22)
                            T(t.title, size: 15)
                            Spacer()
                        }
                        .padding(.leading, CGFloat(20 + 14 * Int(t.depth))).padding(.vertical, 12)
                        .contentShape(Rectangle())
                        .onTapGesture { pick(t.key) }
                    }
                }
            }
        }
        .background(p.card.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .task {
            guard let first = ids.first else { return }
            targets = (await AppCore.quiet("Ordner") { try $0.moveTargets(messageId: first) }) ?? []
        }
    }
}

/// Leise Wochen-Überschrift wie im Leitstand: grau, klein, rechts die Anzahl und ein kleiner Pfeil.
struct WeekHeader: View {
    let label: String
    let count: Int
    let open: Bool
    let foldable: Bool
    let onToggle: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(Fonts.ui(13, .medium, exact: true)).foregroundColor(p.text3).lineLimit(1)
            Spacer()
            if !open { Text("\(count)").font(Fonts.ui(13, exact: true)).foregroundColor(p.text3) }
            if foldable {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundColor(p.text3)
                    .rotationEffect(.degrees(open ? 0 : -90))
            }
        }
        .padding(.leading, 32).padding(.trailing, 20).padding(.top, 14).padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture { if foldable { Haptics.tap(); onToggle() } }
        .accessibilityAddTraits(.isButton)
    }
}
