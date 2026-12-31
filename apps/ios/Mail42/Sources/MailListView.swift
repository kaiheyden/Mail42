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
    @State private var team: [Int64]?
    @State private var searching = false
    @State private var sucking: Int?
    @State private var ghosts = 0
    @State private var ghostsGone = false
    @State private var crumple = false
    @FocusState private var searchFocus: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                // Kai 14.12.2026: nach Löschen/Verschieben kein Zucken. Kopf blendet weich über,
                // Ecken und Farbe unter der Liste wandern mit (wie Android 18169f4).
                ZStack(alignment: .top) {
                    if model.selecting {
                        selectionBar.transition(.opacity)
                    } else {
                        listBar.transition(.opacity)
                    }
                }
                list
                    .background(p.list)
                    .clipShape(UnevenRoundedCorners(radius: model.selecting ? 0 : p.tileRadius))
                    .background(model.selecting ? p.list : Color.black)
                    .ignoresSafeArea(edges: .bottom)
            }
            .animation(animationsEnabled ? .easeInOut(duration: 0.3) : nil, value: model.selecting)
            if !model.selecting {
                // Kai 13.12.2026: „Neue Mail“ nur als runder Stift-Knopf.
                Button { model.newMail() } label: {
                    Image(systemName: "pencil").font(.system(size: 22, weight: .medium))
                        .foregroundColor(.white)
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(Color(hex: "#151517")))
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Neue Mail")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 18).padding(.bottom, 10)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else {
                actionBar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if ghosts > 0 {
                GeometryReader { geo in ghostLayer(size: geo.size) }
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
                    // Briefe fliegen in den Ordner, sobald das Blatt zu ist (nur im Panik-Modus).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { suck(into: 1, ids: ids) { model.move(ids, to: key) } }
                }
                .environment(\.palette, p)
            }
        }
        .sheet(isPresented: Binding(get: { team != nil }, set: { if !$0 { team = nil } })) {
            if let ids = team { TeamSheet(ids: ids) { team = nil }.environment(\.palette, p) }
        }
        .swipeBack { model.back() }
        .sheet(isPresented: $model.showTomorrow, onDismiss: { model.tomorrowSeen() }) {
            TomorrowSheet(events: model.tomorrowEvents).environment(\.palette, p)
        }
        .onAppear { model.loadTomorrow() }
    }

    // ---------- Kopf ----------

    /// Schmaler schwarzer Streifen (Kai 07.12.2026): das Zeichen links öffnet die Ordner, der Name daneben
    /// wechselt das Konto, rechts das Haus zur Übersicht.
    private var listBar: some View {
        let account = model.currentAccount
        let primary = (account?.label ?? "Alle Konten").uppercased()
        return HStack(spacing: 0) {
            Button { withAnimation(Motion.spec) { drawer = true } } label: {
                ProviderMark(account: account, size: 26).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
            .accessibilityLabel("Ordner")
            Button { withAnimation(Motion.spec) { accountSheet = true } } label: {
                Text(primary).font(Fonts.ui(11, .medium)).tracking(2).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.leading, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
            .accessibilityLabel("Konto wählen")
            if !model.tomorrowEvents.isEmpty {
                // Kai 13.12.2026: morgen stehen Termine an, leise Zeile links vom pulsierenden Funken.
                Button { model.showTomorrow = true } label: {
                    Text(model.tomorrowEvents.count == 1 ? "Morgen 1 Termin" : "Morgen \(model.tomorrowEvents.count) Termine")
                        .font(Fonts.ui(13, .medium)).foregroundColor(Color(hex: "#FFB27A")).lineLimit(1)
                        .padding(.horizontal, 6).frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            // Funke (wie Android/Mac, Kai 12.12.2026): immer da, grau bei KI aus, orange bei KI an.
            Menu {
                if model.aiReady {
                    Button { model.openCleanup(model.cleanupHint) } label: { Label("Mails mit KI aufräumen", systemImage: "sparkles") }
                    if let hint = model.cleanupHint { Text(hint.text) }
                    if model.cleanupLast.count > 0 {
                        Button { model.undoCleanup() } label: { Label("Letztes Aufräumen rückgängig", systemImage: "arrow.uturn.backward") }
                    }
                }
                Button { model.openBigThought() } label: { Label("Deep Thought fragen", systemImage: "bubble.left") }
                Toggle(isOn: Binding(get: { model.settings?.aiEnabled ?? false }, set: { model.setAiEnabled($0) })) {
                    Text("KI eingeschaltet")
                }
                if !model.aiReady {
                    Button { model.go(.settings) } label: { Label("KI einrichten …", systemImage: "gearshape") }
                }
            } label: {
                // Kai 19.12.2026: in der Mailbox steht der Funke still (kein Nebel dahinter); er bewegt sich nur,
                // während Deep Thought arbeitet. Dauer-Animationen ließen die Liste ruckeln.
                BigThoughtMark(size: 24, spin: false, follow: true,
                               off: !model.aiReady && model.tomorrowEvents.isEmpty)
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("KI")
            .environment(\.colorScheme, .dark)
            // Kalender direkt links neben dem Haus, gleich groß (wie Android).
            Button { model.openCalendar() } label: {
                Image(systemName: "calendar").font(.system(size: 19)).foregroundColor(.white.opacity(0.85))
                    .frame(width: 40, height: 44)
            }
            .buttonStyle(FullTap())
            .accessibilityLabel("Kalender")
            Button { model.goHome() } label: {
                Image(systemName: "house").font(.system(size: 20)).foregroundColor(.white.opacity(0.85))
                    .frame(width: 48, height: 44)
            }
            .buttonStyle(FullTap())
            .accessibilityLabel("Übersicht")
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(height: 46)
    }

    /// Markier-Modus (Kai 13.12.2026): oben ruhig nur X, „N markiert“ und „Alle“, die Aktionen unten.
    private var selectionBar: some View {
        let ids = Array(model.selection)
        let all = !model.rows.isEmpty && model.selection.count == model.rows.count
        return HStack(spacing: 2) {
            barButton("xmark", "Auswahl beenden") { model.endSelection() }
            T(markedText(ids.count, playful: playful), size: 17, weight: .medium, lines: 1)
            Spacer(minLength: 0)
            Button { model.selectAll() } label: {
                T(all ? "Keine" : "Alle", size: 16, color: p.link).padding(.horizontal, 12).frame(height: 44)
            }
            .buttonStyle(FullTap())
        }
        .padding(.horizontal, 4)
        .frame(height: 52)
        .background(p.list.ignoresSafeArea(edges: .top))
    }

    /// Schwebende Leiste unten: Archiv, Verschieben, Gelesen, Löschen (rot), Mehr.
    private var actionBar: some View {
        let ids = Array(model.selection)
        let rows = model.rows.filter { model.selection.contains($0.id) }
        let allPinned = !rows.isEmpty && rows.allSatisfy(\.pinned)
        let anyUnread = rows.contains(where: \.unread)
        let anyFlagged = rows.contains(where: \.flagged)
        return HStack(spacing: 0) {
            actionButton(sucking == 0 ? "archivebox.fill" : "archivebox", "Archiv", slot: 0) {
                suck(into: 0, ids: ids) { model.archive(ids) }
            }
            actionButton(sucking == 1 ? "folder.fill" : "folder", "Verschieben", slot: 1) { moving = ids }
            actionButton(anyUnread ? "envelope.open" : "envelope", anyUnread ? "Gelesen" : "Ungelesen", slot: 2) {
                model.setRead(ids, anyUnread)
            }
            actionButton(sucking == 3 ? "trash.fill" : "trash", "Löschen", slot: 3, color: Color(hex: "#FF5A52")) {
                suck(into: 3, ids: ids, then: { model.delete(ids) }, plain: { model.deleteWithDust(ids) })
            }
            Menu {
                // Kai 21.12.2026 (wie Android a95d233): alle markierten Mails als Anhang in eine neue Mail.
                Button { model.forwardMany(ids) } label: { Label("Weiterleiten", systemImage: "arrowshape.turn.up.right") }
                Button { model.setPinned(ids, !allPinned) } label: {
                    Label(allPinned ? "Lösen" : "Anheften", systemImage: "pin")
                }
                Button { model.setRead(ids, !anyUnread) } label: {
                    Label(anyUnread ? "Gelesen" : "Ungelesen", systemImage: "envelope.badge")
                }
                Button { model.setFlagged(ids, !anyFlagged) } label: {
                    Label(anyFlagged ? "Markierung entfernen" : "Markieren", systemImage: "flag")
                }
                Button { model.snoozeTomorrow(ids) } label: { Label("Bis morgen weglegen", systemImage: "moon.zzz") }
                Button { team = ids } label: { Label("Bearbeitung und Kategorie …", systemImage: "person.2") }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .medium)).frame(height: 24)
                    Text("Mehr").font(Fonts.ui(12.5))
                }
                .foregroundColor(Color(hex: "#E8E8EA"))
                .frame(maxWidth: .infinity).frame(height: 58).contentShape(Rectangle())
            }
            .environment(\.colorScheme, .dark)
        }
        .padding(.horizontal, 6)
        // Kai 13.12.2026: muss sich klar abheben, hell wie dunkel.
        // Kai 13.12.2026: dunkelgrau wie die aufgeklappten Menüs, helle Zeichen, Löschen bleibt rot.
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: "#18181B"))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(p.dark ? 0.7 : 0.25), radius: 18, y: 6))
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private func actionButton(_ icon: String, _ label: String, slot: Int, color: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19)).frame(height: 24)
                    .scaleEffect(sucking == slot ? 1.18 : 1)
                Text(label).font(Fonts.ui(12.5)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundColor(color ?? Color(hex: "#E8E8EA"))
            .frame(maxWidth: .infinity).frame(height: 58).contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
        .accessibilityLabel(label)
    }

    /// Animation (nur im Panik-Modus, Kai 13.12.2026): beim Löschen werden die Mails zerknüllt und wandern in
    /// den Papierkorb, beim Einsortieren fliegen kleine Briefe in den Ordner. Der Knopf geht kurz auf.
    private func suck(into slot: Int, ids: [Int64], then run: @escaping () -> Void, plain: (() -> Void)? = nil) {
        guard playful && animationsEnabled else { (plain ?? run)(); return }
        ghosts = min(max(ids.count, 1), 5)
        sucking = slot
        crumple = false
        ghostsGone = false
        // Die echten Zeilen gehen sofort weg (sie sind jetzt die fliegenden Mails), so springt am Ende nichts mehr.
        model.hideNow(ids)
        let crush = slot == 3
        withAnimation(.easeInOut(duration: crush ? 0.35 : 0.2)) { crumple = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + (crush ? 0.38 : 0.22)) {
            withAnimation(.easeIn(duration: 0.55)) { ghostsGone = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (crush ? 0.95 : 0.79)) {
            // Sauberer Abschluss: Knopf federt ohne Überschwingen zurück, Geister erst danach entfernt.
            run()
            withAnimation(.easeOut(duration: 0.25)) { sucking = nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { ghosts = 0; ghostsGone = false; crumple = false }
            }
        }
    }

    /// Mails als zerknüllte Kugeln (Löschen) oder kleine Briefe (Archiv/Verschieben) auf dem Weg in den Knopf.
    private func ghostLayer(size: CGSize) -> some View {
        let slot = sucking ?? 0
        let target = CGPoint(x: 20 + (size.width - 40) * (CGFloat(slot) + 0.5) / 5, y: size.height - 44)
        let crush = slot == 3
        return ZStack {
            ForEach(0..<ghosts, id: \.self) { i in
                let start = CGPoint(x: size.width / 2 + CGFloat(i % 2 == 0 ? -1 : 1) * CGFloat(i) * 14,
                                    y: size.height * 0.32 + CGFloat(i) * 62)
                Group {
                    if crumple && crush {
                        // Zerknülltes Papier: unregelmäßige Kugel mit Falten.
                        ZStack {
                            Circle().fill(p.dark ? Color(hex: "#D8D8DC") : Color(hex: "#F2F2F4"))
                            ForEach(0..<4, id: \.self) { k in
                                Capsule().fill(Color.black.opacity(0.12)).frame(width: 18, height: 1.5)
                                    .rotationEffect(.degrees(Double(k) * 47 + Double(i) * 13))
                                    .offset(x: CGFloat(k - 2) * 3, y: CGFloat(k % 2 == 0 ? -3 : 4))
                            }
                        }
                        .frame(width: 34, height: 30)
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
                    } else if crumple {
                        Image(systemName: "envelope.fill").font(.system(size: 26))
                            .foregroundColor(p.dark ? Color(hex: "#E8E8EC") : Color.white)
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(p.list)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
                            .frame(width: size.width - 48, height: 58)
                    }
                }
                .rotationEffect(.degrees(ghostsGone ? Double(crush ? 220 : 25) * (i % 2 == 0 ? 1 : -1) : 0))
                .scaleEffect(ghostsGone ? 0.25 : 1)
                .opacity(ghostsGone ? 0 : 1)
                .position(ghostsGone ? target : start)
            }
        }
        .allowsHitTesting(false)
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
            if let res = model.aiResult, !model.search.isEmpty, !model.selecting {
                // „Mit KI suchen“ (Kai 13.12.2026): die Treffer der KI oben, jeweils mit Grund.
                T(res.hits.isEmpty ? "Die KI hat nichts Passendes gefunden." : "MIT KI GEFUNDEN", size: 11.5, color: p.text3, weight: .semibold)
                    .padding(.leading, 32).padding(.top, 10).padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(p.list)
                ForEach(res.hits.indices, id: \.self) { i in
                    let hit = res.hits[i]
                    VStack(alignment: .leading, spacing: 0) {
                        MailRowView(row: hit.row)
                        if !hit.reason.isEmpty {
                            T(hit.reason, size: 12.5, color: p.brand, lines: 2)
                                .padding(.leading, 32).padding(.trailing, 20).padding(.bottom, 10)
                        }
                    }
                    .id("ki-\(hit.row.id)")
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(p.list)
                }
                T(res.note + "  ·  Alle Treffer:", size: 11.5, color: p.text3)
                    .padding(.leading, 32).padding(.trailing, 20).padding(.top, 4).padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(p.list)
            }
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
            // Nur mit Wochen-Gruppen gebraucht; sonst nicht bei jedem Zeichnen alle Zeilen zählen.
            let perSection: [String: Int] = model.weekGroups ? Dictionary(grouping: rows, by: \.section).mapValues(\.count) : [:]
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
                        if divider {
                            Rectangle()
                                .fill(model.rowLines == 0 ? p.separator : p.text3.opacity(model.rowLines == 1 ? 0.32 : 0.55))
                                .frame(height: model.rowLines == 2 ? 1.5 : 1).padding(.horizontal, 16)
                        }
                        MailRowView(row: row)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(model.selection.contains(row.id) ? p.selection : p.list)
                // Kurz vor dem Ende der Liste den nächsten Teil laden (Tempo Runde 3).
                .onAppear { if i >= rows.count - 25 { model.loadMore() } }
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
        // Zeigt ein Filter aus dem geladenen Teil fast nichts, gleich mehr holen (wie Android).
        .task(id: "\(rows.count)-\(model.listComplete)") { if rows.count < 40 { model.loadMore() } }
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .refreshable { await model.syncAndWait() }
        // Billiger Zähler statt aller Ids bei jedem Zeichnen; Nachladen beim Scrollen animiert nicht.
        .animation(Motion.spec, value: "\(model.listStamp)-\(model.hidden.count)-\(model.filter)-\(model.chip ?? "")-\(model.sort)")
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
            Button { model.swipe(action, row) } label: { Label(row.pinned ? "Lösen" : "Anheften", systemImage: "pin") }.tint(MailListView.pinBlue)
        case "read":
            Button { model.swipe(action, row) } label: {
                Label(row.unread ? "Gelesen" : "Ungelesen", systemImage: row.unread ? "envelope.open" : "envelope.badge")
            }.tint(p.link)
        default:
            Button { model.swipe(action, row) } label: { Label("Archivieren", systemImage: "archivebox") }.tint(p.success)
        }
    }

    /// Bedienleiste über der Liste (Vorbild Outlook, Kai 06./07.12.2026): ruhig, ohne Kästen. Oben nur die
    /// blaue Lupe; erst nach dem Tippen erscheint eine schlichte Eingabezeile. Darunter Fokus / Sonstige.
    private var controls: some View {
        let unread = model.rows.filter(\.unread).count
        let open = searching || !model.search.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if open {
                    Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundColor(p.text3)
                    TextField("", text: Binding(get: { model.search }, set: { model.updateSearch($0) }),
                              prompt: Text(model.searchEverywhere ? "Überall suchen" : "In \(model.mailboxTitle) suchen").foregroundColor(p.text3))
                        .font(Fonts.ui(15.5)).foregroundColor(p.text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocus)
                        .padding(.leading, 12)
                    Button {
                        model.updateSearch("")
                        searching = false
                        searchFocus = false
                    } label: {
                        T("Abbrechen", size: 14, color: p.link).padding(.horizontal, 10).frame(height: 44)
                    }
                    .buttonStyle(FullTap())
                } else {
                    T(model.syncing ? "Deep Thought holt Mails ab …" : "\(model.mailboxTitle) · " + (unread > 0 ? "\(unread) ungelesen" : "\(model.rows.count) Mails"),
                      size: 13.5, color: p.text2, lines: 1)
                    Spacer(minLength: 4)
                    Button {
                        searching = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searchFocus = true }
                    } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 20, weight: .medium))
                            .foregroundColor(Color(hex: "#58B4FF")).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .accessibilityLabel("Suchen")
                    sortMenu
                }
            }
            .padding(.leading, 16).padding(.trailing, 6)
            .frame(height: 52)
            // Kai 13.12.2026: sobald die Suche offen ist (auch vor dem Tippen) gleich die Wahl „Nur … / Überall“.
            if open && !model.selecting {
                searchScope
                if model.canAiSearch && model.search.trimmingCharacters(in: .whitespaces).count >= 3 && model.aiResult == nil {
                    aiSearchLine
                }
            }
            if model.serverSearching && open {
                T("Suche auch auf dem Server …", size: 12.5, color: p.text3).padding(.leading, 16).padding(.bottom, 6)
            }
            if !open { tabs }
            if let line = model.offlineLine {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.slash").font(.system(size: 12)).foregroundColor(p.text3)
                    T(line, size: 12.5, color: p.text3, lines: 2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .transition(.opacity)
            }
            if let hint = model.cleanupHint {
                // Gelegentlicher Vorschlag als schmale Zeile über der Liste (wie Android).
                HStack(spacing: 8) {
                    Circle().fill(p.brand).frame(width: 6, height: 6)
                    T(hint.text, size: 13, color: p.text2, lines: 2)
                    Spacer(minLength: 4)
                    Button { model.openCleanup(hint) } label: {
                        T("Aufräumen", size: 13.5, color: p.brand, weight: .semibold).padding(.horizontal, 8).frame(height: 40)
                    }
                    .buttonStyle(FullTap())
                    Button { model.dismissCleanupHint() } label: {
                        Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(p.text3).frame(width: 36, height: 40)
                    }
                    .buttonStyle(FullTap())
                }
                .padding(.leading, 16).padding(.trailing, 6)
                .background(p.surface)
            }
            // Leise Zeile, nur wenn die Ablage etwas braucht (z. B. ein neuer Ordner wartet auf ein Ja).
            FilingHintStrip()
        }
    }

    /// Kai 12.12.2026: kleiner Knopf neben der Lupe zum Sortieren und Filtern (wie Android/Mac).
    private var sortMenu: some View {
        let active = model.sort != "newest" || (model.chip == nil && model.filter.extra)
        let sorts: [(String, String)] = [("newest", "Neueste zuerst"), ("oldest", "Älteste zuerst"), ("sender", "Nach Absender"), ("subject", "Nach Betreff")]
        let shows: [(ListFilter, String)] = [(.focus, "Fokus"), (.everything, "Alle"), (.unread, "Ungelesen"), (.flagged, "Markiert"), (.attachments, "Mit Anhang")]
            + (model.hasMine ? [(.toMe, "An mich")] : [])
        return Menu {
            Section("Sortieren") {
                ForEach(sorts.indices, id: \.self) { i in
                    let item = sorts[i]
                    Button { model.changeSort(item.0) } label: {
                        if model.sort == item.0 { Label(item.1, systemImage: "checkmark") } else { Text(item.1) }
                    }
                }
            }
            Section("Zeigen") {
                ForEach(shows.indices, id: \.self) { i in
                    let item = shows[i]
                    let on = model.chip == nil && (model.filter == item.0 || (item.0 == .focus && model.filter == .other))
                    Button { model.chip = nil; model.filter = item.0 } label: {
                        if on { Label(item.1, systemImage: "checkmark") } else { Text(item.1) }
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 17, weight: .medium))
                .foregroundColor(active ? Color(hex: "#58B4FF") : p.text3).frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Sortieren und Filtern")
        .environment(\.colorScheme, .dark)
    }

    /// Unter dem Suchfeld: „Hier · Überall“ und ob Papierkorb und Spam mitgesucht werden (Kai 13.12.2026).
    private var searchScope: some View {
        HStack(spacing: 6) {
            scopeChoice("Nur \(model.mailboxTitle)", on: !model.searchEverywhere) { withAnimation(Motion.spec) { model.setSearchScope(everywhere: false, trash: model.searchTrash) } }
            scopeChoice("Überall", on: model.searchEverywhere) { model.setSearchScope(everywhere: true, trash: model.searchTrash) }
            Spacer(minLength: 4)
            if model.searchEverywhere {
                scopeChoice(model.searchTrash ? "Mit Papierkorb ✓" : "Mit Papierkorb", on: model.searchTrash) {
                    model.setSearchScope(everywhere: true, trash: !model.searchTrash)
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 12).padding(.bottom, 6)
    }

    private func scopeChoice(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            T(label, size: 13, color: on ? p.text : p.text3, weight: on ? .semibold : .regular)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Capsule().fill(on ? p.text.opacity(0.09) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(FullTap())
    }

    /// „Mit KI suchen“ mit dem Funken: Frage in normaler Sprache über alle Postfächer.
    private var aiSearchLine: some View {
        Button { model.aiSearch() } label: {
            HStack(spacing: 10) {
                SparkMark(working: model.aiSearching).frame(width: 20, height: 20)
                T(model.aiSearching ? "Deep Thought sucht in allen Postfächern …" : "Mit KI suchen: „\(model.search.trimmingCharacters(in: .whitespaces))“",
                  size: 14, color: p.link, lines: 1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 16).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
        .disabled(model.aiSearching)
    }

    /// Kai 13.12.2026 (ruhig wie im Vorbild): nur Alle, Fokus (N), Sonstige (N) in Mail-Schriftgröße, ein
    /// gewählter Filter erscheint als Reiter mit ×. Weitere Filter holt das leise „+“ rechts.
    private var tabs: some View {
        let other = model.otherCount
        let extra = model.chip == nil && model.filter.extra && !model.filterPins.contains(model.filter)
        let plain = model.chip == nil
        let all = model.chips
        let chosen = all.first { $0.id == model.chip }
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 0) {
                        tab("Alle", on: plain && (model.filter == .everything || (other == 0 && model.filter == .focus))) {
                            model.chip = nil; model.filter = .everything
                        }
                        if other > 0 {
                            if model.showFocusTab {
                                tab("Fokus (\(model.focusCount))", on: plain && model.filter == .focus) { model.chip = nil; model.filter = .focus }
                            }
                            if model.showOtherTab {
                                tab("Sonstige (\(other))", on: plain && model.filter == .other) { model.chip = nil; model.filter = .other }
                            }
                        }
                        // Kai 14.12.2026: angeheftete Filter aus „Zeigen“ bleiben immer stehen; Antippen an/aus,
                        // lange drücken löst sie wieder.
                        ForEach(model.filterPins.indices, id: \.self) { i in
                            let f = model.filterPins[i]
                            tab(f.title, icon: f == .pinned ? "pin.fill" : nil, on: plain && model.filter == f, onLong: {
                                model.setFilterPinned(f, false)
                                model.show("„\(f.title)“ gelöst")
                            }) {
                                model.chip = nil
                                model.filter = model.filter == f ? model.defaultFilter : f
                            }
                        }
                        // Kai 13.12.2026: fixierte Filter stehen als feste Reiter da (Antippen an/aus).
                        ForEach(all.indices, id: \.self) { i in
                            if all[i].visible {
                                let c = all[i]
                                tab(c.name, on: model.chip == c.id, onLong: {
                                    model.setChipVisible(c.id, false)
                                    model.show("„\(c.name)“ gelöst")
                                }) { model.chip = model.chip == c.id ? nil : c.id }
                            }
                        }
                        if let chosen, !chosen.visible {
                            HStack(spacing: 0) {
                                tab("\(chosen.name)  ×", on: true) { model.chip = nil }
                                pinButton { model.setChipVisible(chosen.id, true) }
                            }
                            .id("gewaehlt")
                        }
                        // Filter aus dem Sortierknopf: Reiter mit ×, die orange Nadel heftet ihn an.
                        if extra {
                            HStack(spacing: 0) {
                                tab("\(model.filter.title)  ×", on: true) { model.filter = model.defaultFilter }
                                pinButton { model.setFilterPinned(model.filter, true) }
                            }
                            .id("gewaehlt")
                        }
                    }
                }
                .onChange(of: model.filter) { _ in scrollToChosen(reader) }
                .onChange(of: model.chip) { _ in scrollToChosen(reader) }
                }
                Menu {
                    Section("Filter") {
                        ForEach(all.indices, id: \.self) { i in
                            let c = all[i]
                            Button { withAnimation(Motion.spec) { model.chip = model.chip == c.id ? nil : c.id } } label: {
                                if model.chip == c.id { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                            }
                        }
                    }
                    // Kai 14.12.2026: angeheftete Mails als eigener Reiter; mit der Nadel fest eingeblendet stehen sie nur dort.
                    Section {
                        Button { withAnimation(Motion.spec) { model.chip = nil; model.filter = .pinned } } label: {
                            Label(model.chip == nil && model.filter == .pinned ? "Angeheftet ✓" : "Angeheftet", systemImage: "pin.fill")
                        }
                        Button { withAnimation(Motion.spec) { model.setFilterPinned(.pinned, !model.pinnedApart) } } label: {
                            Label(model.pinnedApart ? "„Angeheftet“ als Reiter lösen" : "„Angeheftet“ als Reiter anheften",
                                  systemImage: model.pinnedApart ? "pin.slash" : "pin")
                        }
                    }
                    Section("Als Reiter fixieren") {
                        ForEach(all.indices, id: \.self) { i in
                            let c = all[i]
                            Button { withAnimation(Motion.spec) { model.setChipVisible(c.id, !c.visible) } } label: {
                                if c.visible { Label(c.name, systemImage: "pin.fill") } else { Label(c.name, systemImage: "pin") }
                            }
                        }
                    }
                    Section("Reiter") {
                        Button { withAnimation(Motion.spec) { model.setFocusTabs(focus: !model.showFocusTab, other: model.showOtherTab) } } label: {
                            if model.showFocusTab { Label("Fokus", systemImage: "checkmark") } else { Text("Fokus") }
                        }
                        Button { withAnimation(Motion.spec) { model.setFocusTabs(focus: model.showFocusTab, other: !model.showOtherTab) } } label: {
                            if model.showOtherTab { Label("Sonstige", systemImage: "checkmark") } else { Text("Sonstige") }
                        }
                    }
                } label: {
                    Image(systemName: "plus").font(.system(size: 16, weight: .light)).foregroundColor(p.text3)
                        .frame(width: 40, height: 38).contentShape(Rectangle())
                }
                .accessibilityLabel("Filter wählen")
                .environment(\.colorScheme, .dark)
            }
            .padding(.leading, 8).padding(.trailing, 6)
            Rectangle().fill(p.separator).frame(height: 0.5)
        }
    }

    /// Anheft-Nadel überall in diesem Blau (Kai 15.12.2026, wie Android/Mac).
    static let pinBlue = Color(hex: "#58B4FF")

    private func scrollToChosen(_ reader: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(Motion.spec) { reader.scrollTo("gewaehlt", anchor: .trailing) }
        }
    }

    /// Kleine orange Nadel neben dem ×: heftet den gewählten Filter als festen Reiter an.
    private func pinButton(_ action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Motion.spec) { action() }
            Haptics.tap()
        } label: {
            Image(systemName: "pin.fill").font(.system(size: 12, weight: .semibold))
                .foregroundColor(Self.pinBlue)
                .rotationEffect(.degrees(35))
                .frame(width: 30, height: 38).contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
        .accessibilityLabel("Als Reiter anheften")
    }

    @ViewBuilder
    private func tab(_ title: String, icon: String? = nil, on: Bool, onLong: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        if let onLong {
            tabLabel(title, on: on, icon: icon)
                .onTapGesture { withAnimation(Motion.spec) { action() } }
                .onLongPressGesture(minimumDuration: 0.5) {
                    Haptics.tap()
                    withAnimation(Motion.spec) { onLong() }
                }
                .accessibilityAddTraits(.isButton)
        } else {
            Button { withAnimation(Motion.spec) { action() } } label: { tabLabel(title, on: on, icon: icon) }
                .buttonStyle(FullTap())
        }
    }

    private func tabLabel(_ title: String, on: Bool, icon: String? = nil) -> some View {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if let icon {
                        Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundColor(Self.pinBlue).rotationEffect(.degrees(35))
                    }
                    Text(title).font(Fonts.ui(15, on ? .semibold : .medium, exact: true))
                        .foregroundColor(on ? p.text : p.text3).lineLimit(1)
                }
                    .padding(.top, 6).padding(.bottom, 9)
                RoundedRectangle(cornerRadius: 2).fill(on ? p.brand : Color.clear).frame(height: 2.5)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        
    }
}

/// Nur die oberen Ecken rund (die Liste unter dem schwarzen Streifen).
struct UnevenRoundedCorners: Shape {
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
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
                    if row.pinned { Image(systemName: "pin.fill").font(.system(size: 12)).foregroundColor(MailListView.pinBlue).rotationEffect(.degrees(35)) }
                    if row.hasAttachments { Image(systemName: "paperclip").font(.system(size: 12)).foregroundColor(p.text3) }
                    if row.answered { Image(systemName: "arrowshape.turn.up.left").font(.system(size: 11)).foregroundColor(p.text3) }
                    Text(row.dateLabel).font(Fonts.ui(13, exact: true)).foregroundColor(p.text3).lineLimit(1).padding(.leading, 4)
                }
                if !row.place.isEmpty {
                    // Suche „Überall“: klein, wo die Mail liegt.
                    Text(row.place).font(Fonts.ui(12, exact: true)).foregroundColor(p.text3).lineLimit(1)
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

/// Seitenleiste wie am Mac und auf Android (Kai 06./07.12.2026): oben die drei Sammelorte, dann jedes Konto
/// genau eine Zeile. Ordner stehen nie von selbst da: „···“ (oder langes Tippen) öffnet die Ordner des Kontos
/// mit Suche, „Mehr …“ das Seltene. Darunter die Termine der nächsten 7 Tage. Immer OLED-schwarz.
private struct FolderDrawer: View {
    @Binding var open: Bool
    @EnvironmentObject private var model: AppModel
    /// Welche Ordnerliste offen ist: Konto-ID, -1 = „Mehr …“, nil = Übersicht.
    @State private var drill: Int64?
    @State private var query = ""
    @State private var agenda: [AgendaDay] = []
    /// „KONTEN“ eingeklappt (Kai 12.12.2026, wie Android 0.1.200), gemerkt in `sidebar_accounts_closed`.
    @State private var accountsClosed = AppCore.engine?.uiState(key: "sidebar_accounts_closed") == "1"

    /// Kai 07.12.2026: fest steht nur „Alle Eingänge“, darunter die Favoriten (Stern in den Ordnerlisten).
    private let dim = Color(hex: "#8A8A90")

    var body: some View {
        let p = model.paletteDark
        ZStack(alignment: .leading) {
            if open {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Kai 13.12.2026: dasselbe Zeichen oben links klappt die Leiste auch wieder zu.
                    .onTapGesture { close() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Ordner schließen")
                    // Kai 13.12.2026: auch das Öffnen der Ordner eines Kontos gleitet weich herein.
                    ZStack(alignment: .topLeading) {
                        if let d = drill {
                            folderPanel(d, p: p)
                                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                        removal: .move(edge: .trailing).combined(with: .opacity)))
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                overview(p: p)
                                // Kai 13.12.2026: „+ Konto hinzufügen“ etwas größer, rechts nur das Zahnrad.
                                HStack(spacing: 8) {
                                    Button { close(); model.go(.addAccount) } label: {
                                        Text("+  Konto hinzufügen").font(Fonts.ui(16, .medium)).foregroundColor(Color(hex: "#B0B0B6"))
                                            .padding(.horizontal, 10).frame(height: 44)
                                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }
                                    .buttonStyle(FullTap())
                                    Button { close(); model.go(.settings) } label: {
                                        Image(systemName: "gearshape").font(.system(size: 21)).foregroundColor(Color(hex: "#B0B0B6"))
                                            .frame(width: 44, height: 44).contentShape(Rectangle())
                                    }
                                    .buttonStyle(FullTap())
                                    .accessibilityLabel("Einstellungen")
                                }
                                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 6)
                            }
                            .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .animation(Motion.spec, value: drill)
                }
                .frame(width: 304)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color.black.ignoresSafeArea())
                .transition(.move(edge: .leading))
                .environment(\.palette, p)
                .gesture(DragGesture(minimumDistance: 20).onEnded { v in if v.translation.width < -60 { close() } })
            }
        }
        .animation(Motion.spec, value: open)
        .onChange(of: open) { o in
            if !o { drill = nil; query = "" }
            else {
                Task { agenda = ((await AppCore.quiet("Termine") { try $0.calendarAgenda(days: 7) }) ?? []).filter { !$0.events.isEmpty } }
                Task { await model.loadOutbox() }
            }
        }
    }

    private func close() { withAnimation(Motion.spec) { open = false } }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Fonts.ui(14)).foregroundColor(dim).padding(.horizontal, 10).frame(height: 44)
        }
        .buttonStyle(FullTap())
    }

    private var accounts: [SidebarSection] { model.sidebar.filter { $0.accountId != 0 } }

    /// „Mehr …“: die Orte über alle Konten (Markiert, Wartet, Gesendet, Entwürfe) und das Seltene.
    private var moreItems: [SidebarItem] {
        let placeKeys = Set(model.places.map(\.key))
        let skip: Set<String> = Set(["home", "calendar", "all-inboxes"]).union(placeKeys)
        let rest = model.sidebar.filter { $0.accountId == 0 }.flatMap(\.items).filter { !skip.contains($0.key) }
        var seen = Set<String>()
        return (model.places + rest).filter { seen.insert($0.key).inserted }
    }

    private func overview(p: Palette) -> some View {
        let top = model.sidebar.first { $0.accountId == 0 && $0.title.isEmpty }?.items ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let inbox = top.first { $0.key == "all-inboxes" }
                placeRow("Alle Eingänge", count: inbox?.unread ?? 0, accent: true, selected: model.mailboxKey == "all-inboxes", p: p) { pick("all-inboxes") }
                ForEach(model.favorites, id: \.key) { item in
                    placeRow(item.title, count: item.unread, selected: model.mailboxKey == item.key, p: p) { pick(item.key) }
                }
                // Postausgang immer sichtbar (Kai: muss bei den Ordnern stehen), Zahl = noch nicht verschickt.
                placeRow("Postausgang", count: UInt32(model.waitingMails.count), accent: model.outbox.contains { !$0.error.isEmpty }, p: p) {
                    close(); model.openOutbox()
                }
                // Kai 30.12.2026: geplante Mails („Später senden“) haben einen eigenen Bereich, nur wenn es welche gibt.
                if !model.plannedMails.isEmpty {
                    placeRow("Geplant", count: UInt32(model.plannedMails.count), p: p) { close(); model.openPlanned() }
                }
                if !accounts.isEmpty {
                    Button {
                        withAnimation(Motion.spec) { accountsClosed.toggle() }
                        let v = accountsClosed ? "1" : "0"
                        Task { await AppCore.quiet("Seitenleiste") { try $0.setUiState(key: "sidebar_accounts_closed", value: v) } }
                    } label: {
                        HStack(spacing: 6) {
                            Caps("Konten", color: Color(hex: "#77777D"))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(Color(hex: "#77777D"))
                                .rotationEffect(.degrees(accountsClosed ? -90 : 0))
                            Spacer()
                        }
                        .padding(.leading, 12).padding(.top, 20).padding(.bottom, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .accessibilityLabel(accountsClosed ? "Konten aufklappen" : "Konten einklappen")
                }
                if !accountsClosed {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(accounts, id: \.accountId) { section in accountRow(section, p: p) }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if !moreItems.isEmpty {
                    placeRow("Mehr …", count: 0, dim: true, chevron: true, p: p) { withAnimation(Motion.spec) { drill = -1 } }
                        .padding(.top, 10)
                }
                placeRow("Anhänge", count: 0, dim: true, p: p) { close(); model.go(.attachments) }
                placeRow("Kontakte", count: 0, dim: true, p: p) { close(); model.go(.contacts) }
                // Kai 13.12.2026: Sind die Konten aufgeklappt, blendet der Kalender weich aus (und wieder ein).
                if accountsClosed || accounts.isEmpty {
                    week(p: p).transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 12)
        }
    }

    private func accountRow(_ section: SidebarSection, p: Palette) -> some View {
        let inbox = section.items.first { $0.icon == .inbox } ?? section.items.first
        let inside = section.items.contains { $0.key == model.mailboxKey }
        let acc = model.accounts.first { $0.id == section.accountId }
        return HStack(spacing: 0) {
            ProviderMark(account: acc, size: 20)
            Text(section.title).font(Fonts.ui(15, inside ? .medium : .regular)).foregroundColor(.white).lineLimit(1)
                .padding(.leading, 12)
            Spacer(minLength: 4)
            if let n = inbox?.unread, n > 0 { Text("\(n)").font(Fonts.ui(13)).foregroundColor(dim) }
            Button { withAnimation(Motion.spec) { drill = section.accountId } } label: {
                Text("···").font(Fonts.ui(16, .semibold)).foregroundColor(dim).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
            .accessibilityLabel("Ordner von \(section.title)")
        }
        .padding(.leading, 12)
        .frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 10).fill(inside ? Color(hex: "#1C1C1F") : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { if let k = inbox?.key { pick(k) } }
        .onLongPressGesture { withAnimation(Motion.spec) { drill = section.accountId } }
    }

    private func placeRow(_ title: String, count: UInt32, accent: Bool = false, selected: Bool = false, dim dimmed: Bool = false,
                          chevron: Bool = false, indent: Int = 0, dot: String = "", star: String? = nil,
                          p: Palette, action: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            if !dot.isEmpty { Circle().fill(Color(hex: dot)).frame(width: 8, height: 8).padding(.trailing, 10) }
            Text(title).font(Fonts.ui(15, selected || accent ? .medium : .regular))
                .foregroundColor(dimmed ? Color(hex: "#C8C8CC") : .white).lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 { Text("\(count)").font(Fonts.ui(13)).foregroundColor(accent ? Color(hex: "#FF9A3C") : dim) }
            if chevron { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(dim).padding(.leading, 6) }
            if let key = star {
                // Stern: Ordner als Favorit nach vorne holen (oder lösen). Eigene große Tippfläche.
                let on = model.isFavorite(key)
                Button { model.toggleFavorite(key) } label: {
                    Image(systemName: on ? "star.fill" : "star").font(.system(size: 15))
                        .foregroundColor(on ? Color(hex: "#FF9A3C") : Color(hex: "#5A5A60"))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .accessibilityLabel(on ? "Aus Favoriten nehmen" : "Als Favorit")
            }
        }
        .padding(.leading, CGFloat(12 + 16 * indent)).padding(.trailing, star == nil ? 12 : 0)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color(hex: "#1C1C1F") : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    private func folderPanel(_ d: Int64, p: Palette) -> some View {
        let section = d == -1 ? nil : accounts.first { $0.accountId == d }
        let items = d == -1 ? moreItems : (section?.items ?? []).filter { $0.key != "calendar" }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? items : items.filter { $0.title.lowercased().contains(q) }
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.spec) { drill = nil; query = "" } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    Text(section?.title ?? "Mehr").font(Fonts.ui(15.5, .semibold)).lineLimit(1)
                }
                .foregroundColor(.white).padding(.horizontal, 16).frame(height: 44)
            }
            .buttonStyle(FullTap())
            if d != -1 {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundColor(dim)
                    TextField("", text: $query, prompt: Text("Ordner suchen").foregroundColor(dim))
                        .font(Fonts.ui(15)).foregroundColor(.white)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#151517")))
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.key) { item in
                        placeRow(item.title, count: item.unread, selected: item.key == model.mailboxKey,
                                 indent: q.isEmpty ? Int(item.depth) : 0, dot: item.icon == .category ? item.color : "",
                                 star: item.key == "all-inboxes" ? nil : item.key, p: p) { pick(item.key) }
                    }
                    if shown.isEmpty {
                        Text("Kein Ordner gefunden").font(Fonts.ui(14)).foregroundColor(dim).padding(16)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 16)
            }
        }
    }

    /// Termine der nächsten 7 Tage; Tage ohne Termin fallen weg.
    private func week(p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { close(); model.openCalendar() } label: {
                HStack(spacing: 6) {
                    Caps("Termine", color: Color(hex: "#77777D"))
                    Spacer()
                    Text("Kalender").font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#58B4FF"))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(Color(hex: "#58B4FF"))
                }
                .padding(.horizontal, 12).padding(.top, 22).padding(.bottom, 4)
            }
            .buttonStyle(FullTap())
            if agenda.isEmpty {
                Text("Keine Termine in den nächsten 7 Tagen").font(Fonts.ui(13)).foregroundColor(Color(hex: "#77777D"))
                    .padding(.horizontal, 12).padding(.vertical, 4)
            }
            ForEach(agenda, id: \.dateKey) { day in
                // Kopf: „● Heute 12. Dezember“ (orange), „Morgen 13. Dezember“, sonst der volle Tag.
                let today = day.title == "Heute"
                HStack(spacing: 6) {
                    if today { Circle().fill(Color(hex: "#FF9A3C")).frame(width: 6, height: 6) }
                    Text(day.title).font(Fonts.ui(15, .semibold))
                        .foregroundColor(today ? Color(hex: "#FF9A3C") : Color(hex: "#D8D8DC"))
                    if today || day.title == "Morgen" {
                        Text(Self.dayLabel(day.dateKey)).font(Fonts.ui(13)).foregroundColor(dim)
                    }
                }
                .padding(.leading, 12).padding(.top, 16).padding(.bottom, 6)
                ForEach(day.events, id: \.id) { ev in
                    // Dunkle Karte mit Farbstreifen links, Zeit klein oben, Titel bis 3 Zeilen, Ort.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ev.allDay ? "ganztägig" : ev.timeLabel).font(Fonts.ui(12.5, exact: true)).foregroundColor(dim).lineLimit(1)
                        Text(ev.title.isEmpty ? "(Ohne Titel)" : ev.title).font(Fonts.ui(15, .medium))
                            .foregroundColor(Color(hex: "#F0F0F2")).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if !ev.location.isEmpty {
                            Text(ev.location).font(Fonts.ui(13)).foregroundColor(dim).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: "#141417")))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color(hex: ev.color)).frame(width: 3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 8).padding(.bottom, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { close(); model.openEvent(ev) }
                }
            }
        }
    }

    /// „2026-12-12“ → „12. Dezember“.
    private static func dayLabel(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return "" }
        let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
        return "\(parts[2]). \(months[max(0, min(11, parts[1] - 1))])"
    }

    private func pick(_ key: String) {
        close()
        model.openMailbox(key)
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
                            Image(systemName: "xmark").font(.system(size: 15)).foregroundColor(.white.opacity(0.8)).frame(width: 44, height: 44).contentShape(Rectangle())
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
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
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



/// Orangener Nebel hinter dem Funken, der langsam pulsiert, solange morgen Termine anstehen.
struct TomorrowGlow: View {
    let active: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Color(hex: "#FF7A1A").opacity(0.75), Color(hex: "#FF7A1A").opacity(0.25), .clear],
                                 center: .center, startRadius: 2, endRadius: 24))
            .frame(width: 48, height: 48)
            .blur(radius: 4)
            .scaleEffect(pulse ? 1.15 : 0.8)
            .opacity(active ? (pulse ? 1 : 0.55) : 0)
            .animation(active && animationsEnabled ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .easeOut(duration: 0.8), value: pulse)
            .animation(.easeOut(duration: 0.9), value: active)
            .onAppear { pulse = true }
            .allowsHitTesting(false)
    }
}

/// Kurzer Blick auf die Termine von morgen; beim Schließen gelten sie als gesehen.
struct TomorrowSheet: View {
    let events: [CalendarEvent]
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                T("Morgen", size: 20, weight: .semibold)
                Spacer()
                Button("Gesehen") { dismiss() }.font(Fonts.ui(15, .semibold)).foregroundColor(p.brand)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(events, id: \.id) { ev in
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(hex: ev.color.isEmpty ? "#FF7A1A" : ev.color)).frame(width: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                T(ev.allDay ? "Ganztägig" : ev.timeLabel, size: 12.5, color: p.text3)
                                T(ev.title, size: 16, weight: .medium)
                                if !ev.location.isEmpty { T(ev.location, size: 13, color: p.text2, lines: 1) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        Rectangle().fill(p.separator).frame(height: 0.5)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .background(p.page.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
