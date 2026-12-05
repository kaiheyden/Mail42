import SwiftUI

/// Startseite: der Tag auf einen Blick, Kacheln wie im Leitstand, ruhig und aufgeräumt (wie Android).
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var editing = false

    var body: some View {
        VStack(spacing: 0) {
            // Kopf: Big Thought links, Abgleichen und Einstellungen rechts.
            HStack(spacing: 0) {
                BigThoughtButton(large: true)
                Spacer()
                iconButton("arrow.clockwise", "Abgleichen") { model.sync() }
                iconButton("gearshape", "Einstellungen") { model.go(.settings) }
            }
            .padding(.leading, 0).padding(.trailing, 6).padding(.vertical, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let home = model.home {
                        T(home.dateLabel, size: 13, color: p.text2).padding(.top, 10)
                        // Ohne große Begrüßung (Kai): nur Datum und die kurze Lage.
                        T(home.brief, size: 14.5, color: p.text2).padding(.top, 2)
                        HStack(spacing: 14) {
                            DustLink(title: "Mails", icon: "envelope", strong: true) { model.openMailbox("all-inboxes") }
                            DustLink(title: "Neue Mail", icon: "square.and.pencil") { model.newMail() }
                            DustLink(title: "Einstellungen", icon: "gearshape") { model.go(.settings) }
                        }
                        .padding(.vertical, 12)
                        if model.suggestionsOn && !model.suggestions.isEmpty { suggestions }
                        tiles(home)
                        if !home.chips.isEmpty && !editing {
                            Caps("Alles andere").padding(.top, 10).padding(.bottom, 8)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(home.chips, id: \.mailboxKey) { c in
                                        Button { model.openMailbox(c.mailboxKey) } label: {
                                            HStack(spacing: 0) {
                                                T(c.title, size: 13.5, weight: .semibold)
                                                T("  \(c.count)", size: 13.5, color: p.text2)
                                            }
                                            .padding(.horizontal, 14).frame(height: 34)
                                            .overlay(Capsule().stroke(p.separator, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        if !home.note.isEmpty {
                            T(home.note, size: 11.5, color: p.text3).padding(.top, 18).padding(.bottom, 24)
                        }
                    }
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 16)
            }
            .refreshable { await model.syncAndWait() }
        }
        .background(p.background.ignoresSafeArea())
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(p.text2).frame(width: 44, height: 44)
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
                    .buttonStyle(.plain)
                    Button { model.dismissSuggestion(sg.key) } label: {
                        Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(p.text3).frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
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
        let rows = Self.layout(home.widgets)
        VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.kind) { w in
                        HomeTileView(widget: w, editing: editing,
                                     onRemove: { save(home.widgets.filter { $0.kind != w.kind }) },
                                     onResize: {
                                         save(home.widgets.map { x in
                                             var c = x
                                             if c.kind == w.kind { c.size = c.size == .small ? .medium : (c.size == .medium ? .large : .small) }
                                             return c
                                         })
                                     })
                    }
                    if row.count == 1 && row[0].size == .small { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
        .animation(Motion.spec, value: home.widgets.map(\.kind))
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
        HStack {
            Spacer()
            Button { withAnimation(Motion.spec) { editing.toggle() } } label: {
                T(editing ? "Fertig" : "Kacheln anpassen", size: 13.5, color: editing ? p.brand : p.text3, weight: editing ? .semibold : .regular)
                    .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }

    private func save(_ widgets: [HomeWidget]) {
        model.saveHomeLayout(widgets.map { HomeLayoutItem(kind: $0.kind, size: $0.size) })
    }

    static func layout(_ widgets: [HomeWidget]) -> [[HomeWidget]] {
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

/// Eine Kachel der Startseite.
struct HomeTileView: View {
    let widget: HomeWidget
    let editing: Bool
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
                .buttonStyle(.plain)
                .padding(8)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: large ? 210 : 128)
        .clipShape(RoundedRectangle(cornerRadius: p.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: p.tileRadius, style: .continuous)
            .stroke(editing ? p.brand.opacity(0.45) : p.separator, lineWidth: 1))
        .rotationEffect(.degrees(editing && playful && animationsEnabled ? 0.4 : 0))
        .contentShape(Rectangle())
        .onTapGesture {
            if editing { return }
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
        let rows = widget.size == .large ? 4 : 2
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
