import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Postfachansicht: Liste links, Trennlinie zum Ziehen, Lesebereich rechts.
/// Die Trennung ist ein echter Mac-Trenner (NSSplitView) wie in Apple Mail: über die ganze Höhe greifbar,
/// Doppelpfeil als Mauszeiger, beim Ziehen wird nichts neu aufgebaut, deshalb ruckelt nichts.
struct MailView: View {
    /// Absichtlich nicht beobachtet: Liste und Lesebereich beobachten selbst, was sie brauchen. Sonst würde
    /// jede kleine Änderung (Auswahl, Abruf läuft, …) beide Hälften komplett neu aufbauen.
    let model: MailListModel
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = app.palette
        let below = app.readerBelow
        ListSplitView(
            model: model, app: app,
            vertical: !below,
            width: below ? model.listHeight : model.listWidth,
            standard: below ? 320 : app.lightTheme.metrics.listWidth,
            leftColor: NSColor(p.list), rightColor: NSColor(p.background),
            lineColor: NSColor(p.separator), gripColor: NSColor(p.textTertiary), activeColor: NSColor(p.accent),
            onResized: { size in
                if below {
                    model.listHeight = size
                    model.saveListHeight()
                } else {
                    model.listWidth = size
                    model.saveListWidth()
                }
            })
        // Umschalten rechts/unten baut die Teilung neu auf.
        .id(below)
    }
}

/// Linke Hälfte: die Mailliste im richtigen Hell/Dunkel.
private struct ListPane: View {
    let model: MailListModel
    @EnvironmentObject var app: AppModel
    var body: some View {
        MailListView(model: model).environment(\.colorScheme, app.isDark ? .dark : .light)
    }
}

/// Rechte Hälfte: der Lesebereich. Beobachtet nur, was er braucht (Auswahl für „Verschieben nach“).
private struct ReaderPane: View {
    @ObservedObject var model: MailListModel
    @EnvironmentObject var app: AppModel
    var body: some View {
        ReaderView(model: model.reader, palette: app.palette, inWindow: false, moveTargets: model.moveTargetsForSelection)
            .environment(\.colorScheme, app.isDark ? .dark : .light)
    }
}

/// Mac-Trenner zwischen zwei Bereichen. Die Breite links wird erst beim Loslassen gemeldet und gespeichert.
/// Beide Hälften werden genau einmal angelegt und danach nur noch von SwiftUI selbst aufgefrischt.
struct ListSplitView: NSViewRepresentable {
    let model: MailListModel
    let app: AppModel
    /// true = Lesebereich rechts, false = darunter (Kai, 14.12.2026).
    var vertical = true
    /// Breite der Liste (rechts) bzw. ihre Höhe (unten).
    let width: Double
    let standard: Double
    let leftColor, rightColor, lineColor, gripColor, activeColor: NSColor
    let onResized: (Double) -> Void

    final class Coordinator: NSObject, NSSplitViewDelegate {
        var left: NSHostingView<AnyView>?
        var right: NSHostingView<AnyView>?
        var placed = false
        var observer: NSObjectProtocol?
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
            max(proposed, CGFloat(splitView.isVertical ? MailListModel.minListWidth : MailListModel.minListHeight))
        }

        func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
            if !splitView.isVertical {
                return min(proposed, max(CGFloat(MailListModel.minListHeight), splitView.bounds.height - CGFloat(MailListModel.minReaderHeight)))
            }
            return min(proposed, max(CGFloat(MailListModel.minListWidth), splitView.bounds.width - CGFloat(MailListModel.minReaderWidth)))
        }

        func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }

        /// Greifbar über die ganze Höhe und ein gutes Stück links und rechts der Linie.
        func splitView(_ splitView: NSSplitView, effectiveRect proposed: NSRect, forDrawnRect drawn: NSRect, ofDividerAt index: Int) -> NSRect {
            splitView.isVertical
                ? NSRect(x: drawn.minX - 5, y: 0, width: drawn.width + 10, height: splitView.bounds.height)
                : NSRect(x: 0, y: drawn.minY - 5, width: splitView.bounds.width, height: drawn.height + 10)
        }

        /// Beim Größerziehen des Fensters behält die Liste ihre Breite, der Lesebereich wächst.
        func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool { view !== left }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> GripSplitView {
        let split = GripSplitView()
        split.isVertical = vertical
        split.dividerStyle = .thin
        split.delegate = context.coordinator
        let l = NSHostingView(rootView: AnyView(ListPane(model: model).environmentObject(app)))
        let r = NSHostingView(rootView: AnyView(ReaderPane(model: model).environmentObject(app)))
        split.addArrangedSubview(l)
        split.addArrangedSubview(r)
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
        split.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
        context.coordinator.left = l
        context.coordinator.right = r
        update(split, context)
        let c = context.coordinator, target = CGFloat(width)
        Self.kick(split, c: c, target: target)
        // Beim Wechsel von der Startseite zu den Mails frisch zeichnen.
        // Schwach halten: sonst hält die Mitteilungszentrale den Coordinator (und mit ihm Liste und
        // Lesebereich) für immer fest, und jeder Wechsel Startseite ↔ Mails ließ einen Baum liegen.
        c.observer = NotificationCenter.default.addObserver(forName: Self.shown, object: nil, queue: .main) { [weak split, weak c] _ in
            if let split, let c { MainActor.assumeIsolated { Self.kick(split, c: c, target: target) } }
        }
        return split
    }

    static func dismantleNSView(_ split: GripSplitView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
        coordinator.observer = nil
        split.onResized = { _ in }
        split.delegate = nil
        coordinator.left = nil
        coordinator.right = nil
    }

    func updateNSView(_ split: GripSplitView, context: Context) {
        update(split, context)
    }

    static let shown = Notification.Name("mail42.mails.shown")

    /// Kai, 06.12.2026: von der Startseite kommend blieb die Fläche manchmal weiß, bis man nochmal klickte.
    /// Darum ein paar Mal Anordnung und Zeichnen anstoßen und die gespeicherte Breite setzen.
    @MainActor
    static func kick(_ split: GripSplitView, c: Coordinator, target: CGFloat) {
        for delay in [0.02, 0.12, 0.35, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated {
                guard split.window != nil else { return }
                if !c.placed && split.bounds.width > 0 {
                    c.placed = true
                    split.setPosition(target, ofDividerAt: 0)
                }
                split.needsLayout = true
                split.layoutSubtreeIfNeeded()
                for v in split.arrangedSubviews { v.needsLayout = true; v.needsDisplay = true }
                split.needsDisplay = true
                split.displayIfNeeded()
            } }
        }
    }

    private func update(_ split: GripSplitView, _ context: Context) {
        let c = context.coordinator
        let old = split.colors
        if old.left != leftColor || old.right != rightColor || old.line != lineColor || old.grip != gripColor || old.active != activeColor {
            split.colors = (leftColor, rightColor, lineColor, gripColor, activeColor)
            split.needsDisplay = true
        }
        split.standard = CGFloat(standard)
        let report = onResized
        split.onResized = { report(Double($0)) }
        // Die gespeicherte Breite nur einmal setzen, sobald das Fenster seine Größe kennt.
        if !c.placed {
            let target = CGFloat(width)
            DispatchQueue.main.async {
                guard !c.placed, split.bounds.width > 0 else { return }
                c.placed = true
                split.setPosition(target, ofDividerAt: 0)
            }
        }
    }
}

/// NSSplitView mit feiner Linie und kleiner Griffmarke. Doppelklick auf den Trenner: Standardbreite.
final class GripSplitView: NSSplitView {
    var colors: (left: NSColor, right: NSColor, line: NSColor, grip: NSColor, active: NSColor) =
        (.clear, .clear, .separatorColor, .tertiaryLabelColor, .controlAccentColor)
    var standard: CGFloat = 340
    var onResized: (CGFloat) -> Void = { _ in }
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var dragging = false { didSet { if dragging != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    override var dividerThickness: CGFloat { 5 }

    /// Breite (rechts) bzw. Höhe (unten) der Liste.
    private var listWidth: CGFloat {
        isVertical ? (arrangedSubviews.first?.frame.width ?? 0) : (arrangedSubviews.first?.frame.height ?? 0)
    }

    private var grabRect: NSRect {
        isVertical
            ? NSRect(x: listWidth - 5, y: 0, width: dividerThickness + 10, height: bounds.height)
            : NSRect(x: 0, y: listWidth - 5, width: bounds.width, height: dividerThickness + 10)
    }

    override func drawDivider(in rect: NSRect) {
        if !isVertical { drawFlatDivider(in: rect); return }
        // Links und rechts der Linie die Farbe des jeweiligen Bereichs, damit der Trenner kein Spalt ist.
        colors.left.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height).fill()
        colors.right.setFill()
        NSRect(x: rect.minX + 2, y: rect.minY, width: rect.width - 2, height: rect.height).fill()
        let active = hovering || dragging
        (active ? colors.active : colors.line).setFill()
        let lineWidth: CGFloat = active ? 2 : 1
        NSRect(x: rect.midX - lineWidth / 2, y: rect.minY, width: lineWidth, height: rect.height).fill()
        // Griffmarke: kleine Kapsel mit drei Punkten, mitten auf der Linie.
        let grip = NSRect(x: rect.midX - 2.5, y: rect.midY - 15, width: 5, height: 30)
        let capsule = NSBezierPath(roundedRect: grip, xRadius: 2.5, yRadius: 2.5)
        colors.right.setFill()
        capsule.fill()
        (active ? colors.active : colors.grip.withAlphaComponent(0.6)).setStroke()
        capsule.lineWidth = 1
        capsule.stroke()
        (active ? colors.active : colors.grip).setFill()
        for dy in [-6.0, 0.0, 6.0] {
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 1, y: rect.midY + CGFloat(dy) - 1, width: 2, height: 2)).fill()
        }
    }

    /// Waagerechter Trenner, wenn der Lesebereich unten liegt: oben Listenfarbe, unten Lesebereich.
    private func drawFlatDivider(in rect: NSRect) {
        colors.left.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2).fill()
        colors.right.setFill()
        NSRect(x: rect.minX, y: rect.minY + 2, width: rect.width, height: rect.height - 2).fill()
        let active = hovering || dragging
        (active ? colors.active : colors.line).setFill()
        let lineWidth: CGFloat = active ? 2 : 1
        NSRect(x: rect.minX, y: rect.midY - lineWidth / 2, width: rect.width, height: lineWidth).fill()
        let grip = NSRect(x: rect.midX - 15, y: rect.midY - 2.5, width: 30, height: 5)
        let capsule = NSBezierPath(roundedRect: grip, xRadius: 2.5, yRadius: 2.5)
        colors.right.setFill()
        capsule.fill()
        (active ? colors.active : colors.grip.withAlphaComponent(0.6)).setStroke()
        capsule.lineWidth = 1
        capsule.stroke()
        (active ? colors.active : colors.grip).setFill()
        for dx in [-6.0, 0.0, 6.0] {
            NSBezierPath(ovalIn: NSRect(x: rect.midX + CGFloat(dx) - 1, y: rect.midY - 1, width: 2, height: 2)).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: grabRect, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) {
        hovering = false
        // Sicherheitshalber: Neben dem Trenner gilt wieder der normale Pfeil.
        if !dragging { NSCursor.arrow.set() }
    }

    /// Doppelpfeil nur über dem Trenner: Der Mac setzt den Zeiger beim Verlassen dieser Fläche selbst zurück.
    override func resetCursorRects() {
        addCursorRect(grabRect, cursor: isVertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard grabRect.contains(point) else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            setPosition(standard, ofDividerAt: 0)
            onResized(listWidth)
            return
        }
        dragging = true
        let before = listWidth
        super.mouseDown(with: event) // NSSplitView zieht selbst, bis die Maus losgelassen wird.
        dragging = false
        updateTrackingAreas()
        window?.invalidateCursorRects(for: self)
        if !grabRect.contains(convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) {
            hovering = false
            NSCursor.arrow.set()
        }
        if abs(listWidth - before) >= 1 { onResized(listWidth) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        updateTrackingAreas()
        window?.invalidateCursorRects(for: self)
    }
}

struct MailListView: View {
    /// Zahl der markierten Mails. Bei genau 42 gibt es die Antwort gratis dazu.
    static func markedText(_ n: Int) -> String {
        n == 42 && AppModel.shared.playful ? "42 markiert · die Antwort" : "\(n) markiert"
    }

    @ObservedObject var model: MailListModel
    @EnvironmentObject var app: AppModel
    @ObservedObject private var columnLayout = ColumnLayout.shared
    @State private var searchAccounts: [Account] = []

    /// Abschnitte ohne eigene Überschrift (das Datum steht wie im Leitstand nur rechts in der Zeile).
    static let noHeader: Set<String> = ["ANGEHEFTET", "HEUTE", "GESTERN", "DIESE WOCHE", "FRÜHER"]

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 0) {
            header(p)
            // Suche auf dem Server: dezente Zeile über der Liste (der Index-Hinweis steht auf der Startseite).
            if model.serverSearching {
                Text("Suche auch auf dem Server …").font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            // Ohne Ordnerleiste steht der gelegentliche Aufräum-Vorschlag hier über der Liste.
            if app.sidebarCollapsed, let hint = app.cleanupHint {
                CleanupHintStrip(hint: hint, palette: p)
            }
            // Kai, 15.12.2026: statt einer Meldung eine leise graue Zeile, wenn ein Konto 15 Minuten nicht antwortet.
            if let line = app.offlineLine {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash").font(.system(size: 11))
                    Text(line).font(Fonts.ui(11.5)).lineLimit(1)
                }
                .foregroundColor(p.textTertiary)
                .padding(.horizontal, 16).padding(.bottom, 6)
                .transition(.opacity)
            }
            if app.readerBelow { columnHeader(p) }
            ZStack(alignment: .top) {
                let look = RowLook(app: app, layout: columnLayout)
                ScrollViewReader { proxy in
                    // Kai, 19.12.2026: Scrollen ruckelte (Mausrad und Pfeiltasten). Eine echte Liste des Mac
                    // (NSTableView darunter) verwendet Zeilen wieder, statt sie beim Scrollen neu zu bauen.
                    List {
                            ForEach(model.groups) { group in
                                let week = group.title.hasPrefix("W:") ? group.title : nil
                                let weekKey = week.map { String($0.dropFirst(2).prefix(while: { $0 != "|" })) } ?? ""
                                let weekLabel = week.map { String($0.split(separator: "|", maxSplits: 1).last ?? "") } ?? ""
                                let current = weekLabel == "Diese Woche"
                                let closed = week != nil && !current && model.closedWeeks.contains(weekKey)
                                if week != nil {
                                    WeekHeader(label: weekLabel, count: group.rows.count, open: !closed, foldable: !current, palette: p) {
                                        withAnimation(animationsEnabled ? .easeOut(duration: 0.3) : nil) { model.toggleWeek(weekKey) }
                                    }
                                    .plainListRow()
                                } else if !group.title.isEmpty && !Self.noHeader.contains(group.title) {
                                    // Wie im Leitstand ohne Datums-Überschriften („Heute“, „Gestern“ …) und ohne
                                    // eigenen Block für Angeheftetes; echte Bereiche (Wichtig, Newsletter) bleiben.
                                    Text(group.title)
                                        .font(Fonts.ui(11, .semibold)).tracking(0.44)
                                        .foregroundColor(p.textTertiary)
                                        .padding(EdgeInsets(top: 12, leading: 10, bottom: 4, trailing: 10))
                                        .plainListRow()
                                }
                                if !closed {
                                    ForEach(group.rows) { row in
                                        MailRowView(row: row, model: model, palette: p,
                                                    selected: model.selection.contains(row.id), multi: model.isMarking,
                                                    expandedRow: model.expandedRows.contains(row.id), logo: model.logos[row.row.id],
                                                    aiLine: app.aiList ? model.aiLines[row.row.id] : nil, aiReason: model.aiReasons[row.row.id],
                                                    previewLines: model.previewLines, testHover: model.testHover == row.id,
                                                    columns: app.readerBelow, look: look)
                                            .equatable()
                                            .modifier(RowDust(active: model.dissolving.contains(row.id), seed: row.id, color: p.textSecondary))
                                            .id(row.id)
                                            .plainListRow()
                                            .transition(.asymmetric(insertion: .opacity, removal: model.sucking.isEmpty
                                                ? .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                                                // Panik-Modus (Kai, 13.12.2026): beim Löschen knüllt sich die Mail und
                                                // fällt in den Papierkorb, beim Einsortieren schrumpft sie zum Brief.
                                                : model.sucking == "delete"
                                                    ? .modifier(active: Crumple(t: 1), identity: Crumple(t: 0))
                                                    : .opacity.combined(with: .scale(scale: 0.08, anchor: .bottom)).combined(with: .offset(y: 260))))
                                    }
                                }
                            }
                            // Tempo-Runde 3: unten angekommen, die nächsten Mails nachladen.
                            if !model.complete && !model.groups.isEmpty {
                                Color.clear.frame(height: 1).onAppear { model.loadMore() }
                                    .plainListRow()
                            }
                            Color.clear.frame(height: 12).plainListRow()
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 1)
                    // Weich nachrücken: Wird eine Mail gelöscht oder archiviert, blendet sie aus und
                    // die Zeilen darunter gleiten sanft (ohne Federn) nach oben.
                    .animation(animationsEnabled ? MailListModel.closeUp : nil, value: model.closeUpTick)
                    .onChange(of: model.scrollTarget) { target in
                        guard let target else { return }
                        proxy.scrollTo(target)
                    }
                }
                if model.groups.isEmpty {
                    Text(model.emptyLabel).font(Fonts.ui(13)).foregroundColor(p.textTertiary).padding(24)
                }
            }
            .overlay(alignment: .bottom) {
                if model.isMarking && !model.selection.isEmpty {
                    BulkBar(model: model, palette: Palette(app.darkTheme))
                        .padding(.horizontal, 12).padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.soft, value: model.isMarking && !model.selection.isEmpty)
        }
        .background(p.list)
        .sheet(isPresented: $model.chipEditor) {
            ChipEditorView(model: model, ids: model.chipEditorIds).environmentObject(app)
        }
    }

    private func header(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Kai, 13.12.2026: Reiterzeile ruhig. Alle, Fokus, Sonstige in der Schrift der Mails, der aktive dunkel
            // mit orangem Strich darunter, eine dünne Linie unter der Zeile, rechts ein leises „+“.
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    ScrollViewReader { proxy in ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: 18) {
                            tab("Alle", active: model.chip == nil && model.show.isEmpty && (model.filter == "everything" || model.otherCount == 0
                                || (model.filter == "all" && !model.tabFocus) || (model.filter == "other" && !model.tabOther)), p) { model.setFilter("everything") }
                                .help("Alle Mails, auch Newsletter und Werbung")
                            if model.otherCount > 0 {
                                if model.tabFocus {
                                    tab("Fokus", active: model.chip == nil && model.show.isEmpty && model.filter == "all", p) { model.setFilter("all") }
                                        .help("Ohne Newsletter und Werbung")
                                }
                                if model.tabOther {
                                    tab("Sonstige (\(model.otherCount))", active: model.chip == nil && model.show.isEmpty && model.filter == "other", p) { model.setFilter("other") }
                                        .help("Newsletter und Werbung")
                                }
                            }
                            // Angeheftete „Zeigen“-Filter stehen als feste Reiter da (Kai, 13.12.2026).
                            ForEach(model.pinnedShows, id: \.self) { id in
                                let title = MailListModel.showTitles.first { $0.id == id }?.title ?? id
                                tab(title, active: model.show == id, pin: id == "pinned", p) { model.setShow(model.show == id ? "" : id) }
                                    .contextMenu {
                                        Button("Reiter lösen") {
                                            model.togglePinShow(id)
                                            AppModel.shared.showMessage("„\(title)“ gelöst")
                                        }
                                    }
                            }
                            // Aktiver, nicht angehefteter „Zeigen“-Filter: × hebt ihn auf, die Nadel heftet ihn an.
                            if !model.show.isEmpty && !model.pinnedShows.contains(model.show) {
                                let title = MailListModel.showTitles.first { $0.id == model.show }?.title ?? model.show
                                HStack(alignment: .top, spacing: 4) {
                                    tab(title + "  ×", active: true, p) { model.setShow("") }
                                        .help("Filter aufheben")
                                    Button { model.togglePinShow(model.show) } label: {
                                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundColor(Color(hex: "#58B4FF"))
                                            .frame(width: 22, height: 22).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Als festen Reiter behalten")
                                }
                                .id("active-show")
                            }
                            ForEach(model.chips.filter(\.visible), id: \.id) { c in
                                tab(c.name, active: model.chip == c.id && model.show.isEmpty, badge: c.id == "unread" ? model.unreadCount : 0, p) { model.setChip(model.chip == c.id ? nil : c.id) }
                            }
                        }
                        .padding(.leading, 2)
                    }
                    // Neu gewählter Filter: Reiterzeile dorthin rollen, damit × und Nadel zu sehen sind.
                    .onChange(of: model.show) { v in
                        guard !v.isEmpty, !model.pinnedShows.contains(v) else { return }
                        DispatchQueue.main.async { withAnimation(Motion.soft) { proxy.scrollTo("active-show", anchor: .trailing) } }
                    }
                    }
                    // Kai, 14.12.2026: „+“ bietet „Angeheftet“ als eigenen Reiter an (wie Android), dazu die Reiter-Einstellung.
                    Menu {
                        Button("Angeheftete Mails zeigen") { model.setShow(model.show == "pinned" ? "" : "pinned") }
                        Button(model.pinnedApart ? "✓ „Angeheftet“ als festen Reiter" : "„Angeheftet“ als festen Reiter") {
                            let on = !model.pinnedApart
                            model.togglePinShow("pinned")
                            if !on && model.show == "pinned" { model.setShow("") }
                            AppModel.shared.showMessage(on ? "Angeheftete Mails stehen jetzt nur unter „Angeheftet“" : "Angeheftete Mails stehen wieder in „Alle“")
                        }
                        Divider()
                        Button("Reiter bearbeiten …") {
                            model.chipEditorIds = []
                            model.chipEditor = true
                        }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .regular)).foregroundColor(p.textTertiary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    // Kai, 16.12.2026: auf einer Linie mit Funke, Ansicht und Aktualisieren (war nach unten gerutscht).
                    .frame(height: 28).padding(.bottom, 3)
                    .help("Angeheftet zeigen, Reiter bestimmen")
                    // Kai, 16.12.2026 (Vorschlag B): keine eigene Überschriftszeile mehr, die Knöpfe stehen rechts
                    // in der Reiterzeile. Wo man ist, steht oben in der schwarzen Leiste.
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        TomorrowHint()
                        AiSparkButton(inList: true)
                        // Lesebereich rechts oder unten wie Outlook (Kai, 14.12.2026).
                        IconButton(icon: app.readerBelow ? "rectangle.split.2x1" : "rectangle.split.1x2",
                                   tip: app.readerBelow ? "Lesebereich rechts neben der Liste" : "Lesebereich unter der Liste (wie Outlook)",
                                   palette: p) { app.setReaderBelow(!app.readerBelow) }
                        IconButton(icon: "arrow.clockwise", tip: "Neue Mails abrufen (⇧⌘N)", palette: p) {
                            Task { await app.sync(manual: true) }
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
                            Divider()
                            Picker("Zeigen", selection: Binding(get: { model.show }, set: { model.setShow($0) })) {
                                ForEach(MailListModel.showTitles.filter { $0.id != "tome" || model.hasMine }, id: \.id) { item in
                                    Text(item.title).tag(item.id)
                                }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 13))
                                .foregroundColor(model.show.isEmpty ? p.textSecondary : p.link)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .frame(width: 32, height: 28)
                        .help("Sortieren und Ansicht")
                    }
                    .padding(.bottom, 3)
                }
                Rectangle().fill(p.separator).frame(height: 1)
            }
            .padding(.trailing, 6)
            if model.searching || app.searchArmed {
                searchScope(p)
            }
            if model.searching {
                searchFilters(p)
                aiSearchLine(p)
            }
            // Markier-Modus (Kai, 13.12.2026): oben nur X, „N markiert“ und „Alle“; die Aktionen schweben unten.
            if model.isMarking {
                HStack(spacing: 10) {
                    Button { withAnimation(Motion.soft) { model.clearSelection() } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundColor(p.textPrimary)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Markieren beenden (Esc)")
                    Text(Self.markedText(model.selection.count)).font(Fonts.ui(14, .medium)).foregroundColor(p.textPrimary)
                    Spacer(minLength: 0)
                    Button { model.selectAll() } label: {
                        Text("Alle").font(Fonts.ui(13.5)).foregroundColor(p.link).padding(.horizontal, 6).frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Alle Mails dieser Liste markieren (⌘A)")
                }
                .padding(.leading, -4)
                .transition(.opacity)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 10))
        // Kai, 14.12.2026: nach Löschen/Verschieben sprang der Kopf hart zurück; jetzt blendet er weich über.
        .animation(animationsEnabled ? .easeInOut(duration: 0.3) : nil, value: model.isMarking)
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

    /// Unter dem Suchfeld: „Hier · Überall“ und ob Papierkorb und Spam mitgesucht werden (Kai, 13.12.2026).
    private func searchScope(_ p: Palette) -> some View {
        HStack(spacing: 6) {
            scopeChoice("Hier", on: !model.searchEverywhere, p) { model.setSearchScope(everywhere: false, trash: model.searchTrash) }
            scopeChoice("Überall", on: model.searchEverywhere, p) { model.setSearchScope(everywhere: true, trash: model.searchTrash) }
            Spacer(minLength: 0)
            if model.searchEverywhere {
                scopeChoice(model.searchTrash ? "Mit Papierkorb ✓" : "Mit Papierkorb", on: model.searchTrash, p) {
                    model.setSearchScope(everywhere: true, trash: !model.searchTrash)
                }
            }
        }
    }

    private func scopeChoice(_ label: String, on: Bool, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(Fonts.ui(12.5, on ? .semibold : .regular))
                .foregroundColor(on ? p.textPrimary : p.textTertiary)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(on ? p.textPrimary.opacity(0.09) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// „Mit KI suchen“ mit dem Funken: Frage in normaler Sprache über alle Postfächer.
    @ViewBuilder
    private func aiSearchLine(_ p: Palette) -> some View {
        let text = model.searchText
        if let res = model.aiResult {
            Text(res.hits.isEmpty ? "Die KI hat nichts Passendes gefunden." : res.note)
                .font(Fonts.ui(12)).foregroundColor(p.textTertiary).lineLimit(2)
        } else if app.aiReady && text.count >= 3 {
            Button { model.aiSearch() } label: {
                HStack(spacing: 8) {
                    SparkMark(moving: false, working: model.aiSearching).frame(width: 18, height: 18)
                    Text(model.aiSearching ? "Big Thought sucht in allen Postfächern …" : "Mit KI suchen: „\(text)“")
                        .font(Fonts.ui(13)).foregroundColor(p.link).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.aiSearching)
        }
    }

    /// Kopfleiste der Spalten wie bei Outlook (Kai, 15.12.2026): grau hinterlegt, Teilerstriche zum Ziehen,
    /// Klick sortiert, Kopf ziehen verschiebt, rechts „Spalten“ zum Ein- und Ausblenden.
    private func columnHeader(_ p: Palette) -> some View {
        ColumnHeaderBar(model: model, palette: p, gutter: CGFloat(app.lightTheme.metrics.gutter))
    }

    private func listSearch(_ p: Palette) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundColor(p.textTertiary)
            TextField(model.searchEverywhere ? "Überall suchen" : "In \(model.title.isEmpty ? "diesem Ordner" : model.title) suchen", text: $model.localSearch)
                .textFieldStyle(.plain)
                .font(Fonts.ui(12.5))
                .foregroundColor(p.textPrimary)
                .onChange(of: model.localSearch) { _ in model.localSearchChanged() }
                .onExitCommand { model.localSearch = "" }
            if !model.localSearch.isEmpty {
                Button { model.localSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundColor(p.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Suche leeren")
            }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(p.surface))
    }

    /// Ein Reiter: Text wie die Mails, aktiv dunkel mit orangem Strich.
    private func tab(_ title: String, active: Bool, pin: Bool = false, badge: Int = 0, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.soft) { action() } } label: {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    // Kai, 14.12.2026: der Pin blau, nicht orange.
                    if pin { Image(systemName: "pin.fill").font(.system(size: 10.5)).foregroundColor(Color(hex: "#58B4FF")).rotationEffect(.degrees(35)) }
                    Text(title).font(Fonts.ui(13.5, active ? .semibold : .regular))
                        .foregroundColor(active ? p.textPrimary : p.textTertiary)
                        .lineLimit(1).fixedSize()
                    // Zahl der Ungelesenen als kleines oranges Kästchen am Reiter (Kai, 16.12.2026).
                    if badge > 0 {
                        Text(badge > 999 ? "999+" : "\(badge)").font(Fonts.ui(10.5, .semibold)).foregroundColor(.white)
                            .padding(EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 5))
                            .background(Capsule().fill(Color(hex: "#FF8A1F")))
                            .fixedSize()
                    }
                }
                Rectangle().fill(active ? p.accent : Color.clear).frame(height: 2)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Reiter bestimmen …") { model.chipEditorIds = []; model.chipEditor = true }
        }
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

    /// Wie im Leitstand: eckiger, der aktive Filter dunkel gefüllt, die anderen hell mit feinem Rand.
    private func chip(_ title: String, active: Bool, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button(action: action) {
            Text(title).font(Fonts.ui(12.5, .medium))
                .foregroundColor(active ? p.list : p.textPrimary)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 11).frame(height: 28)
                .background(shape.fill(active ? p.textPrimary : p.surface))
                .overlay(shape.stroke(active ? Color.clear : p.separator))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Filter bestimmen …") { model.chipEditorIds = []; model.chipEditor = true }
        }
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

/// Leise Wochen-Überschrift wie im Leitstand: grau, klein, eingeklappt rechts die Anzahl, dazu ein kleiner Pfeil.
struct WeekHeader: View {
    let label: String
    let count: Int
    let open: Bool
    let foldable: Bool
    let palette: Palette
    let onToggle: () -> Void

    var body: some View {
        let p = palette
        HStack(spacing: 6) {
            Text(label).font(Fonts.ui(12, .medium)).foregroundColor(p.textTertiary).lineLimit(1)
            Spacer(minLength: 0)
            if !open { Text("\(count)").font(Fonts.ui(12)).foregroundColor(p.textTertiary) }
            if foldable {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(p.textTertiary)
                    .rotationEffect(.degrees(open ? 0 : -90))
            }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 5, trailing: 14))
        .contentShape(Rectangle())
        .onTapGesture { if foldable { onToggle() } }
        .help(foldable ? (open ? "Woche einklappen" : "Woche aufklappen") : "")
    }
}

/// Markieren (Kai, 05.12.2026, wie Android): kein Handtuch mehr, sondern ein kleiner Kreis im Rand, so groß
/// wie der Ungelesen-Punkt. Leer ein feiner Ring, markiert ein roter Punkt mit sanft pulsierendem Hof
/// (Rot = gleich weg). Im Modus „Seriös“ pulsiert nichts.
struct SelectDot: View {
    let checked: Bool
    let palette: Palette

    var body: some View {
        let p = palette
        ZStack {
            if checked && AppModel.shared.playful && animationsEnabled {
                TimelineView(.animation) { time in
                    let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.3) / 1.3
                    Circle().fill(p.danger.opacity(0.35 * (1 - t)))
                        .frame(width: 9 * (1 + 0.9 * t), height: 9 * (1 + 0.9 * t))
                }
            }
            Circle().strokeBorder(p.textTertiary.opacity(0.55), lineWidth: 1.2)
                .frame(width: 9, height: 9)
                .opacity(checked ? 0 : 1)
            Circle().fill(p.danger)
                .frame(width: 9, height: 9)
                .scaleEffect(checked ? 1 : 0.01)
        }
        .frame(width: 16, height: 16)
        .animation(.easeOut(duration: 0.3), value: checked)
    }
}

/// Eine Mail in der Liste. Beim Überfahren blendet ein zartes Blau weich ein, die Auswahl ist ebenfalls blau.
struct MailRowView: View, Equatable {
    let row: MailRow
    /// Bewusst nicht beobachtet (Kai, 14.12.2026: Ruckeln beim Scrollen): sonst baute jede kleine Änderung
    /// im Modell alle sichtbaren Zeilen neu auf. Was die Zeile zeigt, kommt als fester Wert herein.
    let model: MailListModel
    let palette: Palette
    var selected = false
    var multi = false
    var expandedRow = false
    var logo: NSImage? = nil
    var aiLine: String? = nil
    var aiReason: String? = nil
    var previewLines = 1
    var testHover = false
    /// Kai, 15.12.2026 (wie Outlook): bei Lesebereich unten Absender, Betreff und Datum nebeneinander in einer Zeile.
    var columns = false
    /// Kai, 16.12.2026 (Ruckeln beim Scrollen, Outlook ist flüssig): Die Zeile beobachtet weder AppModel noch
    /// die Spaltenbreiten. Alles, was sie zeigt, kommt als Wert herein (`look`), und sie ist `Equatable`.
    /// So baut SwiftUI beim Scrollen und bei jeder Statusmeldung („Deep Thought holt Mails ab …“) nicht
    /// mehr alle sichtbaren Zeilen neu auf, sondern nur die, die sich wirklich geändert haben.
    let look: RowLook
    @State private var hover = false
    private var layout: RowLook { look }
    private var app: RowLook { look }

    static func == (a: MailRowView, b: MailRowView) -> Bool {
        a.row == b.row && a.model === b.model && a.palette.dark == b.palette.dark && a.palette.raw == b.palette.raw
            && a.selected == b.selected && a.multi == b.multi && a.expandedRow == b.expandedRow
            && a.logo === b.logo && a.aiLine == b.aiLine && a.aiReason == b.aiReason
            && a.previewLines == b.previewLines && a.testHover == b.testHover && a.columns == b.columns && a.look == b.look
    }

    var body: some View {
        let p = palette
        let r = row.row
        let showCheck = hover || multi
        let metrics = look.metrics
        let typo = look.typo
        // Kompakte Liste: zwei Zeilen je Mail, oben Absender und Uhrzeit, darunter „Betreff · Vorschau“.
        // Der kleine Pfeil klappt eine Mail auf.
        let compact = look.density == .compact
        // Mittel: wie luftig, aber dichter und mit höchstens einer Zeile Vorschau.
        let medium = look.density == .medium
        let expanded = compact && expandedRow
        HStack(alignment: .top, spacing: 0) {
            // Volle Breite für die Mail (Kai, 04.12.2026, wie Android): Die Spalte mit dem Handtuch fährt
            // erst im Markier-Modus herein. Sonst sitzen Punkt und Handtuch (beim Überfahren) im Rand.
            if multi {
                SelectDot(checked: selected, palette: p)
                    .frame(width: 22, height: 26, alignment: .center)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded { model.toggle(row) })
                    .padding(.leading, -6).padding(.top, -3)
                    .frame(width: 18, alignment: .leading)
                    .help("Markieren")
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if columns {
                columnLine(r, p, CGFloat(typo.body), CGFloat(typo.caption))
                    .padding(.leading, row.threadChild ? 16 : 0)
            } else {
            VStack(alignment: .leading, spacing: compact ? 3 : 2) {
                HStack(spacing: 6) {
                    if let logo {
                        Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(width: 16, height: 16).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    // Wie im Leitstand: nur der Absender ist kräftig, halbfett wenn ungelesen, sonst mittel.
                    Text(r.sender).font(Fonts.ui(CGFloat(typo.body) + 0.5, row.unread ? .semibold : .medium))
                        .foregroundColor(p.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                    if r.pinned { smallIcon("pin.fill", Color(hex: "#58B4FF")).rotationEffect(.degrees(35)).help("Angeheftet") }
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
                // Mit KI (Pro-Schalter): kurze Einordnung statt der Vorschau, sonst die normale Vorschau.
                let preview = (app.aiList ? aiLine : nil) ?? r.preview
                // Suche „Überall“: klein, wo die Mail liegt (Kai, 13.12.2026).
                if !r.place.isEmpty {
                    Text(r.place).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
                }
                if compact && !expanded && !preview.isEmpty {
                    (Text(r.subject).font(Fonts.ui(CGFloat(typo.body))).foregroundColor(p.textPrimary)
                     + Text("  ·  " + preview).font(Fonts.ui(12.5)).foregroundColor(p.textTertiary))
                        .lineLimit(1)
                } else {
                    Text(r.subject).font(Fonts.ui(CGFloat(typo.body)))
                        .foregroundColor(p.textPrimary).lineLimit(1).padding(.top, 1)
                }
                if compact ? expanded : previewLines > 0 {
                    Text(preview).font(Fonts.ui(12.5)).foregroundColor(p.textTertiary)
                        .lineLimit(compact ? 4 : medium ? 1 : previewLines).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let reason = aiReason, !reason.isEmpty {
                    Text(reason).font(Fonts.ui(12.5)).foregroundColor(p.brand).lineLimit(2)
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
        }
        // Kompakt soll dicht sein, aber nicht gequetscht: etwas mehr Luft als der Grundwert vorgibt.
        .padding(EdgeInsets(top: compact || columns ? 5 : metrics.rowPadding, leading: metrics.gutter,
                            bottom: compact || columns ? 5 : metrics.rowPadding, trailing: metrics.gutter))
        .overlay(alignment: .topLeading) {
            if !multi {
                ZStack {
                    Circle().fill(p.unreadDot).frame(width: 7, height: 7)
                        .opacity(row.unread && !hover ? 1 : 0)
                    SelectDot(checked: false, palette: p)
                        .opacity(hover ? 1 : 0.001)
                        .help("Markieren")
                }
                .frame(width: CGFloat(metrics.gutter), height: 24)
                .contentShape(Rectangle())
                .highPriorityGesture(TapGesture().onEnded { model.toggle(row) })
                .padding(.top, (compact || columns ? 5 : CGFloat(metrics.rowPadding)) - 2)
            }
        }
        .animation(.easeOut(duration: 0.22), value: multi)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(p.rowHover).opacity(hover ? 1 : 0)
                    .animation(.easeOut(duration: 0.28), value: hover)
                if selected { RoundedRectangle(cornerRadius: 10).fill(p.rowSelected) }
            }
        )
        .overlay(alignment: .bottom) {
            // Wie im Leitstand: feine Haarlinie mit Rand links und rechts (gilt auf allen Plattformen).
            // Kai, 16.12.2026: Stärke in den Einstellungen (Aussehen) wählbar: fein, mittel, kräftig.
            Rectangle().fill(look.lines == 0 ? p.separator : p.textTertiary.opacity(look.lines == 1 ? 0.32 : 0.55))
                .frame(height: look.lines == 2 ? 1.5 : 1).padding(.horizontal, 14)
        }
        .overlay(alignment: .leading) {
            // Ältere Mails einer Unterhaltung: eingerückt, mit einem feinen Strich davor.
            if row.threadChild {
                RoundedRectangle(cornerRadius: 1).fill(p.separator).frame(width: 2).padding(.vertical, 10).padding(.leading, 30)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if hover || testHover { QuickActions(row: row, model: model, palette: p).padding(.trailing, 8).padding(.bottom, 5) }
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

    static let longDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EE, dd.MM.yy, HH:mm"
        return f
    }()

    /// Eine Zeile im Spaltenstil wie Outlook, in Kais Reihenfolge und Breiten.
    private func columnLine(_ r: MessageRow, _ p: Palette, _ body: CGFloat, _ caption: CGFloat) -> some View {
        let cols = layout.visible
        return HStack(alignment: .center, spacing: ColumnLayout.gap) {
            ForEach(cols, id: \.self) { id in
                columnCell(id, r, p, body, caption)
            }
            if !cols.contains("betreff") { Spacer(minLength: 0) }
        }
        .frame(minHeight: 22)
    }

    @ViewBuilder
    private func columnCell(_ id: String, _ r: MessageRow, _ p: Palette, _ body: CGFloat, _ caption: CGFloat) -> some View {
        let w = layout.width(id)
        switch id {
        case "wichtig":
            Text(r.important ? "!" : " ").font(Fonts.ui(12.5, .bold)).foregroundColor(Color(hex: "#D93025")).frame(width: w)
        case "anhang":
            Image(systemName: "paperclip").font(.system(size: 10.5)).foregroundColor(p.textSecondary)
                .opacity(r.hasAttachments ? 1 : 0).frame(width: w)
        case "von":
            HStack(spacing: 6) {
                if let logo {
                    Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: 15, height: 15).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text(r.sender).font(Fonts.ui(body, row.unread ? .semibold : .medium))
                    .foregroundColor(p.textPrimary).lineLimit(1)
                if row.threadCount > 1 && !row.threadChild {
                    Text("\(row.threadCount)").font(Fonts.ui(10.5, .semibold)).foregroundColor(p.textSecondary)
                        .padding(EdgeInsets(top: 0, leading: 5, bottom: 1, trailing: 5))
                        .background(Capsule().fill(p.separator))
                }
            }
            .frame(width: w, alignment: .leading)
        case "betreff":
            let preview = (app.aiList ? aiLine : nil) ?? r.preview
            (Text(r.subject).font(Fonts.ui(body, row.unread ? .semibold : .regular)).foregroundColor(p.textPrimary)
             + Text(layout.columns.contains("vorschau") && !preview.isEmpty ? "  ·  " + preview : "").font(Fonts.ui(12.5)).foregroundColor(p.textTertiary))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        case "datum":
            Text(Self.longDate.string(from: Date(timeIntervalSince1970: TimeInterval(r.timestamp))))
                .font(Fonts.ui(caption + 0.5, row.unread ? .semibold : .regular))
                .foregroundColor(row.unread ? p.textPrimary : p.textSecondary).lineLimit(1)
                .frame(width: w, alignment: .leading)
        case "kategorien":
            HStack(spacing: 4) {
                ForEach(Self.chips(r), id: \.0) { chip in
                    Text(chip.0).font(Fonts.ui(10.5)).foregroundColor(categoryText(chip.1, dark: p.dark)).lineLimit(1)
                        .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                        .background(Capsule().fill(Color(hex: chip.1, alpha: p.dark ? 60.0 / 255 : 34.0 / 255)))
                }
            }
            .frame(width: w, alignment: .leading)
            .clipped()
        case "zeichen":
            HStack(spacing: 5) {
                if r.answered { smallIcon("arrowshape.turn.up.left", p.textSecondary).help("Beantwortet") }
                if r.pinned { smallIcon("pin.fill", Color(hex: "#58B4FF")).rotationEffect(.degrees(35)).help("Angeheftet") }
                if row.flagged { smallIcon("flag.fill", p.flag) }
            }
            .frame(width: w, alignment: .trailing)
        default:
            EmptyView()
        }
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
            Button("Regel erstellen …") {
                let id = rows[0].id
                Task {
                    if let r = await AppCore.quiet("Regel aus Mail", { try $0.mailRuleFromMessage(messageId: id) }) { AppModel.shared.sheet = .rule(r) }
                }
            }
            Divider()
        }
        Button(anyUnread ? "Als gelesen markieren" : "Als ungelesen markieren") { Task { await model.run("toggle-read", only: rows) } }
        Button(anyUnflagged ? "Markieren" : "Markierung entfernen") { Task { await model.run("toggle-flag", only: rows) } }
        Button(rows.contains(where: { !$0.row.pinned }) ? "Anheften" : "Lösen") { Task { await model.run("toggle-pin", only: rows) } }
        // Filter oben (Kai, 05.12.2026): Absender in einen Filter aufnehmen oder dort nicht mehr zeigen.
        Menu("In Filter aufnehmen") {
            ForEach(model.chips.filter { !["unread", "important"].contains($0.id) }, id: \.id) { c in
                Button(c.visible ? c.name : c.name + " (ausgeblendet)") { Task { await model.chipSenders(c.id, rows, include: true) } }
            }
            Divider()
            Button("Neuer Filter …") {
                model.chipEditorIds = rows.map(\.id)
                model.chipEditor = true
            }
        }
        if let c = model.chips.first(where: { $0.id == model.chip && !["unread", "important"].contains($0.id) }) {
            Button("Nicht mehr in „\(c.name)“") { Task { await model.chipSenders(c.id, rows, include: false) } }
        }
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


/// Gelöschte Mail zerfällt in Pixelstaub (Kai, 04.12.2026): die Zeile blendet aus, feine Körner treiben
/// von links nach rechts versetzt nach oben weg.
struct RowDust: ViewModifier {
    let active: Bool
    let seed: Int64
    let color: Color
    @State private var started: Date?

    static let duration = 0.5

    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .animation(.easeOut(duration: Self.duration * 0.7), value: active)
            .overlay {
                if let started {
                    GeometryReader { geo in
                        TimelineView(.animation) { time in
                            Canvas { context, size in
                                let t = min(max(time.date.timeIntervalSince(started) / Self.duration, 0), 1)
                                var state = UInt64(bitPattern: seed) &* 2654435761 | 1
                                func next() -> Double {
                                    state = state &* 6364136223846793005 &+ 1442695040888963407
                                    return Double((state >> 33) % 10_000) / 10_000
                                }
                                let w = Double(size.width), h = Double(size.height)
                                for _ in 0..<220 {
                                    let x0 = 8 + next() * (w - 16)
                                    let y0 = 6 + next() * (h - 12)
                                    let dx = 6 + next() * 40
                                    let rise = 8 + next() * 34
                                    let delay = (x0 / w) * 0.4
                                    let local = min(max((t - delay) / (1 - delay), 0), 1)
                                    let side = 1.4 + next() * 1.6
                                    let rect = CGRect(x: x0 + dx * local, y: y0 - rise * local * local, width: side, height: side)
                                    context.fill(Path(rect), with: .color(color.opacity((1 - local) * 0.85)))
                                }
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                    .allowsHitTesting(false)
                }
            }
            .onChange(of: active) { on in started = on ? Date() : nil }
    }
}

/// Schwebende Leiste im Markier-Modus (Kai, 13.12.2026): Archiv, Verschieben, Gelesen, Löschen (rot), Mehr.
private struct BulkBar: View {
    @ObservedObject var model: MailListModel
    let palette: Palette

    var body: some View {
        let p = palette
        let rows = model.selectedRows
        let anyUnread = rows.contains(where: \.unread)
        let anyUnpinned = rows.contains(where: { !$0.row.pinned })
        let targets = model.moveTargetsForSelection
        HStack(spacing: 0) {
            item("archivebox", "Archiv", p, open: model.sucking == "archive") { model.bulk("archive") }
            Menu {
                ForEach(targets, id: \.key) { t in
                    Button(String(repeating: "    ", count: Int(t.depth)) + t.title) { model.bulk("move", folder: t.key) }
                }
            } label: {
                label("folder", "Verschieben", tint: p.textPrimary, open: model.sucking == "move", p)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
            .disabled(targets.isEmpty)
            item(anyUnread ? "envelope.open" : "envelope", anyUnread ? "Gelesen" : "Ungelesen", p) { model.bulk("toggle-read") }
            item("trash", "Löschen", p, tint: p.danger, open: model.sucking == "delete") { model.bulk("delete") }
            Menu {
                Button(anyUnpinned ? "Anheften" : "Lösen") { model.bulk("toggle-pin") }
                Button(anyUnread ? "Als ungelesen lassen" : "Als gelesen markieren") { model.bulk("toggle-read") }
                Button("Markieren / Markierung weg") { model.bulk("toggle-flag") }
            } label: {
                label("ellipsis", "Mehr", tint: p.textPrimary, open: false, p)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .frame(maxWidth: 460)
        // Kai, 13.12.2026: Die Leiste muss sich klar abheben, auch im dunklen Grau.
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: "#18181B")))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 22, y: 8)
        .overlay(alignment: .top) {
            // Beim Einsortieren fliegen kleine Briefe in den Knopf.
            if model.sucking == "move" || model.sucking == "archive" {
                FlyingLetters(target: model.sucking == "move" ? 0.3 : 0.1, color: p.textSecondary)
                    .allowsHitTesting(false)
            }
        }
    }

    private func item(_ icon: String, _ title: String, _ p: Palette, tint: Color? = nil, open: Bool = false,
                      _ action: @escaping () -> Void) -> some View {
        Button(action: action) { label(icon, title, tint: tint ?? p.textPrimary, open: open, p) }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .help(title)
    }

    /// Symbol mit Wort darunter. `open`: der Knopf „geht kurz auf“, während die Mails hineingesaugt werden.
    private func label(_ icon: String, _ title: String, tint: Color, open: Bool, _ p: Palette) -> some View {
        VStack(spacing: 4) {
            Image(systemName: open && icon == "folder" ? "folder.fill" : icon)
                .font(.system(size: 16))
                .scaleEffect(open ? 1.3 : 1)
                .rotationEffect(.degrees(open && icon == "trash" ? -14 : 0), anchor: .bottomLeading)
                .animation(.spring(response: 0.3, dampingFraction: 0.5), value: open)
            Text(title).font(Fonts.ui(11.5))
        }
        .foregroundColor(tint)
        .frame(maxWidth: .infinity).frame(height: 46)
        .contentShape(Rectangle())
    }
}

/// Löschen im Panik-Modus: die Zeile knüllt sich zusammen, dreht sich und fällt nach unten in den Papierkorb.
struct Crumple: ViewModifier {
    let t: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 1 - 0.9 * t, y: 1 - 0.8 * t, anchor: .bottom)
            .rotationEffect(.degrees(Double(t) * 32))
            .blur(radius: t * 1.5)
            .offset(x: t * 60, y: t * 320)
            .opacity(Double(1 - t * t))
    }
}

/// Kleine Briefe fliegen von oben in einen Knopf der Leiste (`target` = Lage des Knopfs, 0 links bis 1 rechts).
private struct FlyingLetters: View {
    let target: CGFloat
    let color: Color
    @State private var landed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(0..<6, id: \.self) { i in
                    let startX = geo.size.width * (0.15 + 0.14 * CGFloat(i))
                    Image(systemName: "envelope.fill").font(.system(size: 13))
                        .foregroundColor(color)
                        .position(x: landed ? geo.size.width * target : startX, y: landed ? 24 : -180 - CGFloat(i % 3) * 40)
                        .scaleEffect(landed ? 0.4 : 1)
                        .opacity(landed ? 0 : 0.9)
                        .animation(.easeIn(duration: 0.7).delay(Double(i) * 0.06), value: landed)
                }
            }
        }
        .frame(height: 50)
        .onAppear { landed = true }
    }
}

/// Hinweis auf morgige Termine (Kai, 13.12.2026, alle Plattformen): leiser Text, daneben ein orange pulsierender
/// Nebel mit Funken. Ein Klick zeigt die Termine von morgen; danach lösen sich Text und Pulsieren auf (gemerkt je
/// Tag in UiState `tomorrow_seen`). Geht auch mit ausgeschalteter KI.
struct TomorrowHint: View {
    @EnvironmentObject var app: AppModel
    @State private var day: AgendaDay?
    @State private var open = false

    var body: some View {
        let p = app.modePalette
        ZStack {
            if let day {
                Button { open = true } label: {
                    HStack(spacing: 6) {
                        Text(day.events.count == 1 ? "Morgen 1 Termin" : "Morgen \(day.events.count) Termine")
                            .font(Fonts.ui(12.5)).foregroundColor(Color(hex: "#E86F00")).lineLimit(1).fixedSize()
                        ZStack {
                            PulseNebula().frame(width: 34, height: 34)
                            Image(systemName: "sparkle").font(.system(size: 13)).foregroundColor(Color(hex: "#E86F00"))
                        }
                        .frame(width: 28, height: 28)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Termine für morgen ansehen")
                .transition(.asymmetric(insertion: .opacity,
                                        removal: .opacity.combined(with: .scale(scale: 1.25)).combined(with: .offset(y: -6))))
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Morgen").font(Fonts.ui(12, .semibold)).foregroundColor(Color(hex: "#C8C8CD"))
                            .padding(.horizontal, 6)
                        ForEach(Array(day.events.enumerated()), id: \.offset) { _, ev in
                            SidebarWeekRow(event: ev).environmentObject(app)
                        }
                    }
                    .padding(10)
                    .frame(width: 300)
                    .darkMenu()
                }
            }
        }
        .onChange(of: open) { now in
            // Popover zu: gesehen, Text und Pulsieren lösen sich auf.
            guard !now, let seen = day?.dateKey else { return }
            withAnimation(animationsEnabled ? .easeOut(duration: 0.9) : nil) { day = nil }
            Task { await AppCore.quiet("Morgen-Termine") { try $0.setUiState(key: "tomorrow_seen", value: seen) } }
        }
        .task(id: "\(app.calendarVersion)-\(app.accountsVersion)") { await load() }
        .foregroundColor(p.textPrimary)
    }

    private func load() async {
        let days = (try? await AppCore.run { try $0.calendarAgenda(days: 2) }) ?? []
        guard let tomorrow = days.first(where: { $0.title == "Morgen" }), !tomorrow.events.isEmpty else { day = nil; return }
        if AppCore.engine.uiState(key: "tomorrow_seen") == tomorrow.dateKey { day = nil; return }
        withAnimation(Motion.soft) { day = tomorrow }
    }
}

/// Orange Nebel, der langsam atmet (hinter dem Funken).
private struct PulseNebula: View {
    var body: some View {
        TimelineView(.animation(paused: !animationsEnabled)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            let breathe = 0.82 + 0.18 * (0.5 + 0.5 * Foundation.sin(t * 2.4))
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(hex: "#FF8A2A", alpha: 0.55), Color(hex: "#FF7A1A", alpha: 0)],
                                             center: .center, startRadius: 0, endRadius: 17))
                    .scaleEffect(breathe)
                Circle().fill(RadialGradient(colors: [Color(hex: "#FFC27A", alpha: 0.35), Color(hex: "#FF7A1A", alpha: 0)],
                                             center: UnitPoint(x: 0.5 + 0.12 * Foundation.cos(t * 0.9), y: 0.5 + 0.12 * Foundation.sin(t * 1.1)),
                                             startRadius: 0, endRadius: 12))
                    .scaleEffect(2 - breathe)
            }
            .blur(radius: 2)
        }
    }
}


/// Spalten der Liste bei Lesebereich unten (Kai, 15.12.2026: „die selben Möglichkeiten wie bei Outlook“).
/// Eigenes Modell, damit beim Ziehen eines Teilers nur Kopfleiste und Zeilen neu zeichnen, nicht die ganze App.
@MainActor
final class ColumnLayout: ObservableObject {
    static let shared = ColumnLayout()
    /// Abstand zwischen zwei Spalten; genau so breit ist der Teiler in der Kopfleiste.
    static let gap: CGFloat = 12
    static let choices: [(id: String, title: String)] = [
        ("wichtig", "Wichtigkeit (!)"), ("anhang", "Anhang"), ("von", "Von"), ("betreff", "Betreff"),
        ("vorschau", "Vorschau hinter dem Betreff"), ("datum", "Empfangsdatum"), ("kategorien", "Kategorien"),
        ("zeichen", "Markiert, angeheftet, beantwortet"),
    ]
    static let standard = ["wichtig", "anhang", "von", "betreff", "datum", "kategorien", "zeichen"]
    static let defaultWidths: [String: CGFloat] = ["wichtig": 10, "anhang": 14, "von": 210, "datum": 124, "kategorien": 130, "zeichen": 46]
    static let minWidths: [String: CGFloat] = ["wichtig": 8, "anhang": 12, "zeichen": 20]

    /// Sichtbare Spalten in ihrer Reihenfolge („vorschau“ ist nur ein Schalter für den Betreff).
    @Published private(set) var columns: [String]
    @Published private(set) var widths: [String: CGFloat] = [:]

    private init() {
        let e: MailEngine = AppCore.engine
        let saved = e.uiState(key: "list_columns")
        columns = saved.isEmpty ? Self.standard : saved.split(separator: ",").map(String.init).filter { $0 != "-" }
        for pair in e.uiState(key: "list_column_widths").split(separator: ",") {
            let kv = pair.split(separator: ":")
            if kv.count == 2, let w = Double(kv[1]) { widths[String(kv[0])] = CGFloat(w) }
        }
    }

    var visible: [String] { columns.filter { $0 != "vorschau" } }
    func width(_ id: String) -> CGFloat { widths[id] ?? Self.defaultWidths[id] ?? 100 }

    func toggle(_ id: String) {
        if let i = columns.firstIndex(of: id) {
            // Ohne Von und Betreff wäre die Liste leer: die beiden bleiben mindestens einzeln.
            if (id == "von" && !columns.contains("betreff")) || (id == "betreff" && !columns.contains("von")) { return }
            columns.remove(at: i)
        } else {
            let order = Self.choices.map(\.id)
            let pos = order.firstIndex(of: id) ?? order.count
            let at = columns.firstIndex { (order.firstIndex(of: $0) ?? 0) > pos } ?? columns.count
            columns.insert(id, at: at)
        }
        saveColumns()
    }

    func move(_ id: String, before target: String) {
        guard id != target, let from = columns.firstIndex(of: id) else { return }
        withAnimation(Motion.soft) {
            columns.remove(at: from)
            columns.insert(id, at: columns.firstIndex(of: target) ?? columns.count)
        }
        saveColumns()
    }

    func setWidth(_ id: String, _ w: CGFloat) {
        let v = (min(max(w, Self.minWidths[id] ?? 50), 700)).rounded()
        if widths[id] != v { widths[id] = v }
    }

    func saveWidths() {
        let value = widths.map { "\($0.key):\(Int($0.value))" }.sorted().joined(separator: ",")
        Task { await AppCore.quiet("Spalten") { try $0.setUiState(key: "list_column_widths", value: value) } }
    }

    func reset() {
        withAnimation(Motion.soft) {
            columns = Self.standard
            widths = [:]
        }
        saveColumns()
        saveWidths()
    }

    private func saveColumns() {
        let value = columns.joined(separator: ",")
        Task { await AppCore.quiet("Spalten") { try $0.setUiState(key: "list_columns", value: value.isEmpty ? "-" : value) } }
    }
}

/// Die graue Kopfleiste über der Liste.
private struct ColumnHeaderBar: View {
    @ObservedObject var model: MailListModel
    let palette: Palette
    let gutter: CGFloat
    @ObservedObject private var layout = ColumnLayout.shared

    var body: some View {
        let p = palette
        let cols = layout.visible
        HStack(spacing: 0) {
            ForEach(Array(cols.enumerated()), id: \.element) { i, id in
                ColumnHead(id: id, model: model, palette: p)
                if i < cols.count - 1 {
                    ColumnDivider(left: id, right: cols[i + 1], palette: p)
                }
            }
            if !cols.contains("betreff") { Spacer(minLength: 0) }
        }
        .padding(EdgeInsets(top: 0, leading: 8 + gutter, bottom: 0, trailing: 8 + gutter))
        .frame(height: 26)
        .background(p.surface)
        // Spalten wählen, gut sichtbar ganz links im Rand (dort, wo in den Zeilen der Ungelesen-Punkt sitzt).
        .overlay(alignment: .leading) {
            Menu {
                ForEach(ColumnLayout.choices, id: \.id) { col in
                    Toggle(col.title, isOn: Binding(get: { layout.columns.contains(col.id) }, set: { _ in layout.toggle(col.id) }))
                }
                Divider()
                Button("Spalten zurücksetzen") { layout.reset() }
            } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 11)).foregroundColor(p.textSecondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Spalten ein- und ausblenden")
            .padding(.leading, 2)
        }
        .overlay(alignment: .top) { Rectangle().fill(p.separator).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(p.separator).frame(height: 1) }
        .contextMenu {
            ForEach(ColumnLayout.choices, id: \.id) { col in
                Button((layout.columns.contains(col.id) ? "✓ " : "    ") + col.title) { layout.toggle(col.id) }
            }
            Divider()
            Button("Spalten zurücksetzen") { layout.reset() }
        }
    }
}

/// Ein Spaltenkopf: Klick sortiert, Ziehen verschiebt die Spalte.
private struct ColumnHead: View {
    let id: String
    @ObservedObject var model: MailListModel
    let palette: Palette
    @ObservedObject private var layout = ColumnLayout.shared
    @State private var dropHere = false

    private var sortKey: String? {
        switch id {
        case "von": return "sender"
        case "betreff": return "subject"
        case "datum": return "newest"
        default: return nil
        }
    }

    var body: some View {
        let p = palette
        let flex = id == "betreff"
        let on = sortKey.map { $0 == model.sort || ($0 == "newest" && model.sort == "oldest") } ?? false
        HStack(spacing: 3) {
            switch id {
            case "wichtig": Text("!").font(Fonts.ui(11.5, .bold)).foregroundColor(Color(hex: "#D93025"))
            case "anhang": Image(systemName: "paperclip").font(.system(size: 10)).foregroundColor(p.textSecondary)
            case "zeichen": Image(systemName: "flag").font(.system(size: 10)).foregroundColor(p.textSecondary)
            default:
                Text(ColumnLayout.choices.first { $0.id == id }.map { $0.id == "datum" ? "Empfangsdatum" : $0.title } ?? id)
                    .font(Fonts.ui(11.5, .medium)).foregroundColor(on ? p.textPrimary : p.textSecondary).lineLimit(1)
            }
            if on {
                Image(systemName: model.sort == "oldest" ? "chevron.up" : "chevron.down").font(.system(size: 7.5, weight: .bold))
                    .foregroundColor(p.textSecondary)
            }
            if !flex { Spacer(minLength: 0) }
        }
        .frame(width: flex ? nil : layout.width(id), alignment: id == "zeichen" ? .trailing : .leading)
        .frame(maxWidth: flex ? .infinity : nil, alignment: .leading)
        .frame(height: 26)
        .clipped()
        .contentShape(Rectangle())
        .background(dropHere ? Color(hex: "#58B4FF", alpha: 0.18) : Color.clear)
        .onTapGesture {
            guard let sortKey else { return }
            if sortKey == "newest" { model.setSort(model.sort == "newest" ? "oldest" : "newest") }
            else { model.setSort(model.sort == sortKey ? "newest" : sortKey) }
        }
        .onDrag { NSItemProvider(object: "mail42-column:\(id)" as NSString) }
        .onDrop(of: [.plainText], isTargeted: $dropHere) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
                guard let text = obj as? String, text.hasPrefix("mail42-column:") else { return }
                let moved = String(text.dropFirst("mail42-column:".count))
                DispatchQueue.main.async { ColumnLayout.shared.move(moved, before: id) }
            }
            return true
        }
        .help(sortKey == nil ? "Ziehen verschiebt die Spalte" : "Klick sortiert, Ziehen verschiebt die Spalte")
    }
}

/// Teiler zwischen zwei Spaltenköpfen wie bei Outlook: ziehen ändert nur die Breite der Spalte links davon.
/// Links vom Teiler „Betreff“ (nimmt immer den Rest): dann die Spalte rechts.
private struct ColumnDivider: View {
    let left: String
    let right: String
    let palette: Palette
    @State private var start: CGFloat?
    @State private var hover = false

    var body: some View {
        let target = left == "betreff" ? right : left
        let sign: CGFloat = left == "betreff" ? -1 : 1
        let active = hover || start != nil
        Rectangle().fill(active ? Color(hex: "#58B4FF") : palette.separator)
            .frame(width: active ? 2 : 1)
            .frame(width: ColumnLayout.gap, height: 26)
            .contentShape(Rectangle())
            .onHover { inside in
                hover = inside
                if inside { NSCursor.resizeLeftRight.set() } else if start == nil { NSCursor.arrow.set() }
            }
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { g in
                    NSCursor.resizeLeftRight.set()
                    let layout = ColumnLayout.shared
                    if start == nil { start = layout.width(target) }
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { layout.setWidth(target, (start ?? 0) + sign * g.translation.width) }
                }
                .onEnded { _ in
                    start = nil
                    ColumnLayout.shared.saveWidths()
                    if !hover { NSCursor.arrow.set() }
                })
            .help("Ziehen ändert die Breite")
    }
}


/// Was eine Mailzeile vom Rest der App braucht, als fester Wert (Kai, 16.12.2026: flüssiges Scrollen).
/// Heißt bewusst wie die alten Quellen (`app.…`, `layout.…`), damit der Zeilencode gleich bleibt.
struct RowLook: Equatable {
    let density: Density
    let metrics: ThemeMetrics
    let typo: ThemeTypography
    let aiList: Bool
    let visible: [String]
    let columns: [String]
    let widths: [String: CGFloat]
    let lines: Int

    @MainActor init(app: AppModel, layout: ColumnLayout) {
        density = app.settings.density
        metrics = app.lightTheme.metrics
        typo = app.lightTheme.typography
        aiList = app.aiList
        lines = app.rowLines
        columns = layout.columns
        visible = layout.visible
        widths = Dictionary(uniqueKeysWithValues: layout.visible.map { ($0, layout.width($0)) })
    }

    func width(_ id: String) -> CGFloat { widths[id] ?? 100 }
}


extension View {
    /// Zeile einer schlichten Mac-Liste: ohne eigene Trennlinie, Auswahlfarbe oder Abstände (das macht die Zeile selbst).
    func plainListRow() -> some View {
        self.listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 1, trailing: 8))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
