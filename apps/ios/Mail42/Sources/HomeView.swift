import SwiftUI
import UIKit

/// Startseite: der Tag auf einen Blick, Kacheln wie im Leitstand, ruhig und aufgeräumt (wie Android).
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var editing = false

    var body: some View {
        VStack(spacing: 0) {
            // Kopf: Big Thought links, Abgleichen und Einstellungen rechts.
            HStack(spacing: 0) {
                BigThoughtButton(large: true).onAppear { model.homeShown() }
                Spacer()
                iconButton("arrow.clockwise", "Abgleichen") { model.sync() }
                iconButton("gearshape", "Einstellungen") { model.go(.settings) }
            }
            .padding(.leading, 0).padding(.trailing, 6).padding(.vertical, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let info = model.indexInfo {
                        // Kai 12.12.2026: der Hinweis zum Suchindex steht oben auf der Startseite.
                        T(info, size: 12, color: p.text3).padding(.top, 8)
                    }
                    if let home = model.home {
                        T(home.dateLabel, size: 13, color: p.text2).padding(.top, 10)
                        // Ohne große Begrüßung (Kai): nur Datum und die kurze Lage.
                        T(home.brief, size: 14.5, color: p.text2).padding(.top, 2)
                        HStack(spacing: 14) {
                            DustLink(title: "Mails", icon: "envelope", strong: true) { model.openMailbox("all-inboxes") }
                            DustLink(title: "Neue Mail", icon: "square.and.pencil") { model.newMail() }
                        }
                        .padding(.vertical, 12)
                        if model.suggestionsOn && !model.suggestions.isEmpty { suggestions }
                        // Kai 09.12.2026: kein Hinweissatz mehr unter den Kacheln, das Mail42-Zeichen sitzt
                        // links in der Zeile von „Kacheln anpassen“ (wie Android).
                        tiles(home)
                    }
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 16)
            }
            .refreshable { await model.syncAndWait() }
        }
        .background(ZStack { p.background; HomeHalo() }.ignoresSafeArea())
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(p.text2).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    // ---------- Big Thought schlägt vor ----------

    private var suggestions: some View {
        let orange = Color(hex: "#FF8A3D")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(orange).frame(width: 9, height: 9)
                Text("BIG THOUGHT SCHLÄGT VOR").font(Fonts.ui(11, .semibold)).tracking(1.6).foregroundColor(orange)
            }
            ForEach(model.suggestions, id: \.key) { sg in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        T(sg.title, size: 14, weight: .semibold, lines: 2)
                        T(sg.detail, size: 12, color: p.text2, lines: 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { if sg.messageId != 0 { model.go(.reader(sg.messageId)) } }
                    Button { model.actOnSuggestion(sg) } label: {
                        T(sg.actionLabel, size: 12.5, weight: .medium)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .overlay(Capsule().stroke(orange.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(FullTap())
                    Button { model.dismissSuggestion(sg.key) } label: {
                        Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(p.text3).frame(width: 30, height: 30)
                    }
                    .buttonStyle(FullTap())
                }
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [orange.opacity(0.10), orange.opacity(0.03)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(orange.opacity(0.22), lineWidth: 1))
        .padding(.bottom, 14)
    }

    // ---------- Kacheln ----------

    /// Raster wie auf dem Handy-Startbildschirm: kleine Kacheln zu zweit, mittlere und große über die ganze Breite.
    @ViewBuilder
    private func tiles(_ home: HomeScreen) -> some View {
        // Wie auf dem Handy-Startbildschirm: gedrückt halten, Kacheln wackeln, mit dem Finger verschieben,
        // die anderen rutschen live zur Seite (wie Android).
        HomeTileGrid(widgets: home.widgets, editing: $editing, onSave: save)
        if editing {
            let missing = home.available
            if !missing.isEmpty {
                Caps("Kachel hinzufügen").padding(.top, 14).padding(.bottom, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(missing, id: \.kind) { c in
                            Pill(text: c.title, icon: "plus") {
                                var list = home.widgets
                                list.append(HomeWidget(kind: c.kind, title: c.title, size: c.kind == "calendar" ? .medium : .small, mailboxKey: "",
                                                       count: 0, cards: [], emptyText: "", hint: "", faces: [], people: "", caption: "", image: ""))
                                save(list)
                            }
                        }
                    }
                }
            }
        }
        HStack(spacing: 8) {
            // Hinter der 42 wartet das Spiel „Keine Panik“ (nur im Panik-Modus, wie Android).
            OrbitLogo(active: model.syncing, size: 22, color: p.text3) { if model.playful { model.openGame() } }
            Text("Mail42").font(Fonts.ui(12.5)).tracking(1).foregroundColor(p.text3)
            Spacer()
            Button { withAnimation(Motion.spec) { editing.toggle() } } label: {
                T(editing ? "Fertig" : "Kacheln anpassen", size: 13.5, color: editing ? p.brand : p.text3, weight: editing ? .semibold : .regular)
                    .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .buttonStyle(FullTap())
        }
        .padding(.top, 10)
    }

    private func save(_ widgets: [HomeWidget]) {
        model.saveHomeLayout(widgets.map { HomeLayoutItem(kind: $0.kind, size: $0.size) })
    }

    static func layoutRows(_ widgets: [HomeWidget]) -> [[HomeWidget]] {
        var rows: [[HomeWidget]] = []
        var pending: HomeWidget?
        for w in widgets {
            if w.size == .small {
                if let left = pending { rows.append([left, w]); pending = nil } else { pending = w }
            } else {
                if let left = pending { rows.append([left]); pending = nil }
                rows.append([w])
            }
        }
        if let left = pending { rows.append([left]) }
        return rows
    }
}

/// Die Kacheln der Startseite, frei angeordnet: jede Kachel hat ihren Platz im Raster und gleitet dorthin.
/// Gedrückt halten startet das Verschieben (und das Bearbeiten mit Wackeln). Kommt die Kachel über eine andere,
/// rutscht diese weg und macht Platz. Beim Loslassen wird die neue Reihenfolge gespeichert.
struct HomeTileGrid: View {
    let widgets: [HomeWidget]
    @Binding var editing: Bool
    let onSave: ([HomeWidget]) -> Void
    /// Zuletzt gemessene Breite: beim Zurückkommen stehen die Kacheln sofort da, statt erst nach dem
    /// Messen hineinzuspringen (Kai 14.12.2026: komische Animation beim Zurück zur Startseite).
    private static var lastWidth: CGFloat = 0
    @State private var width: CGFloat = Self.lastWidth
    @State private var live: [String]?
    @State private var dragging: String?
    @State private var dragBase: CGPoint = .zero
    @State private var drag: CGSize = .zero

    private static let gap: CGFloat = 10

    private func height(_ w: HomeWidget) -> CGFloat { w.size == .large ? 210 : 128 }

    /// Plätze für eine Reihenfolge: kleine Kacheln zu zweit, mittlere und große über die ganze Breite.
    private func slots(_ order: [HomeWidget]) -> (rects: [String: CGRect], height: CGFloat) {
        let gap = Self.gap
        let half = max(0, (width - gap) / 2)
        var rects: [String: CGRect] = [:]
        var y: CGFloat = 0
        var pending: HomeWidget?
        for w in order {
            if w.size == .small {
                if let left = pending {
                    let h = max(height(left), height(w))
                    rects[w.kind] = CGRect(x: half + gap, y: y, width: half, height: h)
                    y += h + gap; pending = nil
                } else {
                    rects[w.kind] = CGRect(x: 0, y: y, width: half, height: height(w)); pending = w
                }
            } else {
                if let left = pending { y += height(left) + gap; pending = nil }
                rects[w.kind] = CGRect(x: 0, y: y, width: width, height: height(w))
                y += height(w) + gap
            }
        }
        if let left = pending { y += height(left) + gap }
        // Die letzte Reihe etwas höher, damit die Seite unten ruhig abschließt (Kai). Nicht beim Bearbeiten.
        if !editing, let lastTop = rects.values.map(\.minY).max() {
            for (k, r) in rects where r.minY == lastTop { rects[k] = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + 44) }
            y += 44
        }
        return (rects, max(0, y - gap))
    }

    var body: some View {
        let byKind = Dictionary(widgets.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })
        let order = (live ?? widgets.map(\.kind)).compactMap { byKind[$0] }
        let layout = slots(order)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: layout.height)
            if width > 0 {
                ForEach(widgets, id: \.kind) { w in
                    if let r = layout.rects[w.kind] { tile(w, r, order: order, rects: layout.rects) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { if width != g.size.width { width = g.size.width }; Self.lastWidth = g.size.width }
                .onChange(of: g.size.width) { width = $0; Self.lastWidth = $0 }
        })
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: order.map(\.kind))
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: order.map { "\($0.size)" })
        .animation(Motion.spec, value: editing)
        .onChange(of: widgets.map(\.kind)) { _ in if dragging == nil { live = nil } }
    }

    @ViewBuilder
    private func tile(_ w: HomeWidget, _ r: CGRect, order: [HomeWidget], rects: [String: CGRect]) -> some View {
        let isDragged = dragging == w.kind
        let origin = isDragged ? CGPoint(x: dragBase.x + drag.width, y: dragBase.y + drag.height) : r.origin
        Wobble(on: editing && !isDragged, seed: w.kind.count) {
            HomeTileView(widget: w, editing: editing, extra: r.height - height(w),
                         onRemove: { onSave(widgets.filter { $0.kind != w.kind }) },
                         onResize: {
                             onSave(widgets.map { x in
                                 var c = x
                                 if c.kind == w.kind { c.size = c.size == .small ? .medium : (c.size == .medium ? .large : .small) }
                                 return c
                             })
                         })
        }
        .frame(width: r.width, height: r.height)
        .scaleEffect(isDragged ? 1.05 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: isDragged ? 14 : 0, y: isDragged ? 6 : 0)
        .opacity(isDragged ? 0.94 : 1)
        .offset(x: origin.x, y: origin.y)
        .zIndex(isDragged ? 2 : 0)
        .transaction { if isDragged { $0.animation = nil } }
        .gesture(
            LongPressGesture(minimumDuration: editing ? 0.2 : 0.4, maximumDistance: 12)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                .onChanged { value in
                    switch value {
                    case .first(true):
                        break
                    case .second(true, let d):
                        if dragging == nil {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            dragBase = r.origin
                            live = widgets.map(\.kind)
                            dragging = w.kind
                            withAnimation(Motion.spec) { editing = true }
                        }
                        guard let d else { return }
                        drag = d.translation
                        moveIfOver(w.kind, size: r.size, rects: rects)
                    default: break
                    }
                }
                .onEnded { _ in finishDrag() }
        )
    }

    private func moveIfOver(_ kind: String, size: CGSize, rects: [String: CGRect]) {
        guard var cur = live else { return }
        let c = CGPoint(x: dragBase.x + drag.width + size.width / 2, y: dragBase.y + drag.height + size.height / 2)
        guard let over = rects.first(where: { $0.key != kind && $0.value.contains(c) })?.key,
              let to = cur.firstIndex(of: over) else { return }
        cur.removeAll { $0 == kind }
        cur.insert(kind, at: min(to, cur.count))
        if cur != live { live = cur }
    }

    private func finishDrag() {
        guard dragging != nil else { return }
        let final = live
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            if let final, final != widgets.map(\.kind) {
                let byKind = Dictionary(widgets.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })
                onSave(final.compactMap { byKind[$0] })
            } else {
                live = nil
            }
            dragging = nil
            drag = .zero
        }
    }
}

/// Leises Wackeln wie auf dem iPhone-Startbildschirm, solange die Kacheln bearbeitet werden.
private struct Wobble<Content: View>: View {
    let on: Bool
    let seed: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        TimelineView(.animation(paused: !on || !animationsEnabled)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate + Double(seed % 7) * 0.09
            content().rotationEffect(.degrees(on && animationsEnabled ? sin(t * 2 * .pi * 3.2) * 0.9 : 0))
        }
    }
}

/// Eine Kachel der Startseite.
struct HomeTileView: View {
    let widget: HomeWidget
    let editing: Bool
    var extra: CGFloat = 0
    let onRemove: () -> Void
    let onResize: () -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful

    var body: some View {
        let large = widget.size == .large
        ZStack(alignment: .topLeading) {
            p.card
            if large || widget.kind == "news" { OrangeHalo(phase: widget.kind == "news" ? 0.5 : 0) }
            if widget.kind == "news" {
                NewsTile(widget: widget)
            } else if widget.kind == "calendar" {
                CalendarTile(large: large, editing: editing)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Caps(widget.title)
                    Spacer(minLength: 0)
                    Text("\(widget.count)").font(Fonts.ui(large ? 64 : 34, .light)).foregroundColor(p.text).lineLimit(1)
                    let line = widget.count == 0 && !widget.emptyText.isEmpty ? widget.emptyText : (large && !widget.caption.isEmpty ? widget.caption : widget.hint)
                    if !line.isEmpty { T(line, size: large ? 15 : 12.5, color: large ? p.text : p.text2, lines: 2) }
                    if large && !widget.people.isEmpty {
                        HStack(spacing: 0) {
                            ForEach(Array(widget.faces.prefix(3).enumerated()), id: \.offset) { i, f in
                                Text(f).font(Fonts.ui(8.5, .semibold)).foregroundColor(p.text)
                                    .frame(width: 22, height: 22).background(Circle().fill(p.surfaceStrong))
                                    .overlay(Circle().stroke(p.card, lineWidth: 1))
                                    .padding(.leading, i == 0 ? 0 : -6)
                            }
                            T(widget.people, size: 12.5, color: p.text2, lines: 1).padding(.leading, 4)
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(16)
            }
            if editing {
                HStack {
                    Button(action: onResize) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12)).foregroundColor(p.text2)
                            .frame(width: 28, height: 28).background(Circle().fill(p.surfaceStrong))
                    }
                    Spacer()
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(p.text)
                            .frame(width: 28, height: 28).background(Circle().fill(p.surfaceStrong))
                    }
                }
                .buttonStyle(FullTap())
                .padding(8)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: (large ? 210 : 128) + extra)
        .clipShape(RoundedRectangle(cornerRadius: p.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: p.tileRadius, style: .continuous)
            .stroke(editing ? p.brand.opacity(0.45) : p.separator, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            if editing { return }
            if widget.kind == "calendar" { model.openCalendar(); return }
            if !widget.mailboxKey.isEmpty { model.openMailbox(widget.mailboxKey) }
        }
    }
}

/// „Neu und wichtig“ wie im Leitstand: ein paar Zeilen mit Konto-Zeichen, Absender fett, Betreff und Uhrzeit.
private struct NewsTile: View {
    let widget: HomeWidget
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p

    var body: some View {
        GeometryReader { geo in
            // So viele Zeilen, wie in die Kachel passen (Kai: bis unten gefüllt).
            content(rows: max(1, Int((geo.size.height - 18 - 24) / 38)))
        }
    }

    private func content(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Caps("Neu & wichtig").frame(height: 24)
            if widget.cards.isEmpty {
                Spacer()
                T(widget.emptyText, size: 13.5, color: p.text2, lines: 1)
                Spacer()
            } else {
                ForEach(Array(widget.cards.prefix(rows).enumerated()), id: \.offset) { _, c in
                    Rectangle().fill(p.separator).frame(height: 0.7)
                    HStack(spacing: 10) {
                        ProviderMark(account: model.accounts.first { $0.id == c.accountId }, size: 20)
                        (Text(c.sender).font(Fonts.ui(14, .semibold)).foregroundColor(p.text)
                            + Text("  ·  " + c.title).font(Fonts.ui(14)).foregroundColor(p.text2))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        T(c.time, size: 12.5, color: p.text3, lines: 1)
                    }
                    .frame(height: 37)
                    .contentShape(Rectangle())
                    .onTapGesture { model.go(.reader(c.messageId)) }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
    }
}

/// Wegweiser auf der Startseite: Symbol und Wort, kein Rahmen. Antippen löst ihn in Pixelstaub auf,
/// erst danach wird gewechselt (im Seriösen Modus sofort).
struct DustLink: View {
    let title: String
    let icon: String
    var strong = false
    let action: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.playful) private var playful
    @State private var started: Date?

    static let duration = 0.42

    var body: some View {
        let color = strong ? p.text : p.text2
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: strong ? .semibold : .regular))
            Text(title).font(Fonts.ui(14, strong ? .semibold : .regular)).lineLimit(1)
        }
        .foregroundColor(color)
        .opacity(started == nil ? 1 : 0)
        .frame(height: 32)
        .contentShape(Rectangle())
        .overlay {
            if let started {
                GeometryReader { geo in
                    TimelineView(.animation) { tl in
                        Canvas { ctx, size in
                            let t = min(max(tl.date.timeIntervalSince(started) / Self.duration, 0), 1)
                            var seed = UInt64(truncatingIfNeeded: title.count &* 7919) | 1
                            func next() -> Double {
                                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                                return Double((seed >> 33) % 10_000) / 10_000
                            }
                            let w = Double(size.width), h = Double(size.height)
                            for _ in 0..<70 {
                                let x0 = next() * (w - 60)
                                let y0 = 30 + h / 2 - 22 + next() * 12
                                let dx = 10 + next() * 34
                                let dy = next() * 8 - (4 + next() * 22)
                                let delay = (x0 / w) * 0.35
                                let local = min(max((t - delay) / (1 - delay), 0), 1)
                                let side = 1.4 + next() * 1.4
                                ctx.fill(Path(CGRect(x: x0 + dx * local, y: y0 + dy * local * local, width: side, height: side)),
                                         with: .color(color.opacity((1 - local) * 0.9)))
                            }
                        }
                    }
                    .frame(width: geo.size.width + 60, height: geo.size.height + 30)
                    .offset(y: -30)
                }
                .allowsHitTesting(false)
            }
        }
        .onTapGesture {
            guard started == nil else { return }
            guard playful && animationsEnabled else { action(); return }
            started = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) {
                action()
                started = nil
            }
        }
        .accessibilityAddTraits(.isButton)
    }
}

/// Erster Start ohne Konto: Konto hinzufügen oder erst mal mit Beispielmails schauen.
struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            OrbitLogo(active: true, size: 64) {}
            T("Willkommen bei Mail42", size: 28, weight: .semibold).padding(.top, 20)
            T("Füge dein E-Mail-Konto hinzu. Deine Mails werden direkt vom Server auf dieses iPhone geladen, ohne Umweg über fremde Dienste.",
              size: 15, color: p.text2).padding(.top, 10)
            HStack(spacing: 12) {
                Pill(text: "Konto hinzufügen", filled: true, icon: "plus") { model.go(.addAccount) }
                Pill(text: "Erst mal ansehen") { model.addDemo() }
            }
            .padding(.top, 24)
            Spacer()
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.background.ignoresSafeArea())
    }
}


/// Termine-Kachel wie auf Android: die nächsten Termine statt einer Zahl; Zeitraum 1, 3 oder 7 Tage
/// (beim Bearbeiten der Kacheln umschaltbar, gemerkt in `home_calendar_days`).
private struct CalendarTile: View {
    let large: Bool
    let editing: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var days: UInt32 = 3
    @State private var agenda: [AgendaDay] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caps("Termine")
                Spacer()
                if editing {
                    Button {
                        days = days == 1 ? 3 : (days == 3 ? 7 : 1)
                        let v = days
                        Task { await AppCore.quiet("Termine") { try $0.setUiState(key: "home_calendar_days", value: "\(v)") } }
                    } label: {
                        Text(days == 1 ? "Heute" : "\(days) Tage").font(Fonts.ui(12, .semibold)).foregroundColor(p.text)
                            .padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(p.surfaceStrong))
                    }
                } else {
                    Text(days == 1 ? "Heute" : "\(days) Tage").font(Fonts.ui(11.5)).foregroundColor(p.text3)
                }
            }
            let events = agenda.flatMap { a in a.events.map { (a.title, $0) } }
            if events.isEmpty {
                Spacer(minLength: 0)
                T(days == 1 ? "Heute keine Termine" : "Keine Termine in den nächsten \(days) Tagen", size: 13, color: p.text2, lines: 2)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(events.prefix(large ? 5 : 2).enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: item.1.color)).frame(width: 3, height: 28)
                            VStack(alignment: .leading, spacing: 0) {
                                T(item.1.title.isEmpty ? "(Ohne Titel)" : item.1.title, size: 13.5, weight: .medium, lines: 1)
                                T((item.0 == "Heute" ? "" : item.0 + " · ") + (item.1.allDay ? "ganztägig" : item.1.timeLabel), size: 11.5, color: p.text2, lines: 1)
                            }
                        }
                    }
                }
                .padding(.top, 10)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .task(id: "\(model.calendarVersion)") {
            let stored = (await AppCore.quiet("Termine") { $0.uiState(key: "home_calendar_days") }) ?? ""
            if let n = UInt32(stored), [1, 3, 7].contains(n) { days = n }
            await load()
        }
        .onChange(of: days) { _ in Task { await load() } }
    }

    private func load() async {
        let d = days
        let now = Int64(Date().timeIntervalSince1970)
        let list = (await AppCore.quiet("Termine") { try $0.calendarAgenda(days: d) }) ?? []
        agenda = list.map { a in
            var a = a
            a.events = a.events.filter { $0.allDay || $0.end > now }
            return a
        }.filter { !$0.events.isEmpty }
    }
}

/// Blau-oranger Nebel, der langsam über die Startseite wabert (Kai 19.12.2026, wie Mac 0.9.194): vier weiche
/// runde Verläufe, die träge treiben. Im Seriös-Modus und bei „Animationen aus“ stehen sie still.
struct HomeHalo: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p

    private struct Blob {
        let color: String
        let x, y, r, sx, sy, phase: Double
    }

    private static let blobs: [Blob] = [
        Blob(color: "#58B4FF", x: 0.18, y: 0.16, r: 0.62, sx: 0.050, sy: 0.037, phase: 0.0),
        Blob(color: "#FF8A1F", x: 0.86, y: 0.34, r: 0.55, sx: 0.041, sy: 0.053, phase: 1.7),
        Blob(color: "#3B7BFF", x: 0.74, y: 0.86, r: 0.66, sx: 0.033, sy: 0.045, phase: 3.1),
        Blob(color: "#FFB25C", x: 0.12, y: 0.70, r: 0.48, sx: 0.047, sy: 0.031, phase: 4.6),
    ]

    var body: some View {
        let still = !model.playful || !animationsEnabled
        let strength: Double = p.dark ? 0.26 : 0.20
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { tl in
            Canvas { ctx, size in
                let t: Double = still ? 0 : tl.date.timeIntervalSinceReferenceDate
                HomeHalo.draw(&ctx, size, t, strength)
            }
        }
        .allowsHitTesting(false)
    }

    private static func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double, _ strength: Double) {
        let w = Double(size.width), h = Double(size.height)
        let side = max(w, h)
        for b in blobs {
            let dx: Double = Foundation.sin(t * b.sx * 2 * Double.pi + b.phase) * 0.16
            let dy: Double = Foundation.cos(t * b.sy * 2 * Double.pi + b.phase * 1.3) * 0.12
            let grow: Double = 1 + 0.10 * Foundation.sin(t * 0.21 + b.phase)
            let c = CGPoint(x: (b.x + dx) * w, y: (b.y + dy) * h)
            let r = CGFloat(b.r * side * 0.5 * grow)
            let col = Color(hex: b.color)
            let shade = Gradient(stops: [
                Gradient.Stop(color: col.opacity(strength), location: 0),
                Gradient.Stop(color: col.opacity(strength * 0.45), location: 0.45),
                Gradient.Stop(color: col.opacity(0), location: 1),
            ])
            let box = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: box), with: .radialGradient(shade, center: c, startRadius: 0, endRadius: r))
        }
    }
}
