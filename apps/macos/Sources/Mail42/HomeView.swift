import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Startseite im Stil des Leitstands: Begrüßung, Kacheln in einem Raster mit vier Spalten und darunter
/// „Alles andere“. Über „Anpassen“ lassen sich Kacheln hinzufügen, entfernen, verschieben und in der Größe
/// ändern. Inhalt und Regeln kommen komplett aus dem Kern (wie HomeView.xaml.cs unter Windows).
@MainActor
final class HomeModel: ObservableObject {
    @Published var screen: HomeScreen?
    @Published var editing = false
    @Published var error: String?
    /// Wird bei jedem frischen Öffnen erhöht: Die Kacheln steigen dann nacheinander auf.
    @Published var riseToken = 0
    /// „Big Thought schlägt vor“: bis zu drei Vorschläge aus festen Regeln (Kern, ohne KI).
    @Published var suggestions: [BtSuggestion] = []

    // ---------- Ziehen wie App-Symbole (Kai, 03.12.2026) ----------
    // Während eine Kachel gezogen wird, gilt eine vorläufige Reihenfolge: Die anderen Kacheln rutschen sofort
    // und federnd zur Seite, nicht erst beim Loslassen. Gespeichert wird beim Loslassen.
    /// Vorläufige Reihenfolge (Arten der Kacheln) oder nil.
    @Published var preview: [String]?
    /// Die Kachel, die gerade an der Maus hängt.
    @Published var dragKind: String?
    /// Wo die gezogene Kachel beim Anfassen stand (nil = an ihrem jetzigen Platz, nur für Testbilder).
    @Published var dragOrigin: CGPoint?
    /// Wie weit die Maus seit dem Anfassen gewandert ist.
    @Published var dragShift: CGSize = .zero
    /// Über welcher Kachel zuletzt getauscht wurde: verhindert Hin-und-her-Springen.
    var lastTarget: String?

    func ordered(_ widgets: [HomeWidget]) -> [HomeWidget] {
        guard let preview else { return widgets }
        let byKind = Dictionary(widgets.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })
        let list = preview.compactMap { byKind[$0] }
        return list.count == widgets.count ? list : widgets
    }

    /// Die gezogene Kachel schiebt sich vor oder hinter die Kachel unter der Maus.
    func dragOver(_ target: String) {
        guard let kind = dragKind, var order = preview, target != kind, target != lastTarget,
              let from = order.firstIndex(of: kind), let over = order.firstIndex(of: target) else { return }
        lastTarget = target
        order.remove(at: from)
        let to = order.firstIndex(of: target) ?? over
        order.insert(kind, at: from < over ? to + 1 : to)
        withAnimation(animationsEnabled ? .spring(response: 0.36, dampingFraction: 0.78) : nil) { preview = order }
    }

    func endDrag() {
        let order = preview
        withAnimation(animationsEnabled ? .spring(response: 0.38, dampingFraction: 0.8) : nil) {
            dragKind = nil
            dragShift = .zero
            dragOrigin = nil
        }
        lastTarget = nil
        let widgets = screen?.widgets ?? []
        guard let order, order != widgets.map(\.kind) else { preview = nil; return }
        let sizes = Dictionary(widgets.map { ($0.kind, $0.size) }, uniquingKeysWith: { a, _ in a })
        let items = order.compactMap { kind in sizes[kind].map { HomeLayoutItem(kind: kind, size: $0) } }
        Task {
            await save(items)
            preview = nil
        }
    }

    /// Nur für Testbilder: Kachel mitten im Ziehen zeigen.
    func showTestDrag(kind: String, over target: String, shift: CGSize) {
        preview = (screen?.widgets ?? []).map(\.kind)
        dragKind = kind
        dragShift = shift
        lastTarget = nil
        dragOver(target)
    }

    func open() async {
        editing = false
        riseToken += 1
        await load()
    }

    func load() async {
        do {
            screen = try await AppCore.run { try $0.home(dark: false) }
            error = nil
            if AppCore.engine.uiState(key: "bt_suggestions") != "0" {
                suggestions = (try? await AppCore.run { try $0.bigThoughtSuggestions(limit: 3) }) ?? []
            } else {
                suggestions = []
            }
        } catch {
            Log.write("Startseite: \(error.text)")
            self.error = error.text
        }
    }

    var layout: [HomeLayoutItem] { (screen?.widgets ?? []).map { HomeLayoutItem(kind: $0.kind, size: $0.size) } }

    func save(_ items: [HomeLayoutItem]) async {
        do {
            try await AppCore.run { try $0.setHomeLayout(items: items) }
            await load()
        } catch {
            Log.write("Startseite anpassen: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    func add(_ kind: String) async {
        var items = layout
        items.append(HomeLayoutItem(kind: kind, size: .small))
        await save(items)
    }

    func dismiss(_ s: BtSuggestion) async {
        withAnimation(.easeOut(duration: 0.2)) { suggestions.removeAll { $0.key == s.key } }
        _ = await AppCore.quiet("Vorschlag wegklicken") { try $0.dismissSuggestion(key: s.key) }
    }

    func act(_ s: BtSuggestion) async {
        let app = AppModel.shared
        if s.kind == "termin" {
            do {
                _ = try await AppCore.run { try $0.enterEventHint(messageId: s.messageId) }
                app.showMessage("Termin eingetragen")
                app.calendarVersion += 1
            } catch {
                app.showMessage(error.text)
            }
            await load()
        } else {
            await app.compose("reply", messageId: s.messageId)
        }
    }

    func remove(_ index: Int) async {
        var items = layout
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        await save(items)
    }

    func move(_ index: Int, by step: Int) async {
        var items = layout
        let target = index + step
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        items.swapAt(index, target)
        await save(items)
    }

    func move(from: Int, to: Int) async {
        var items = layout
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return }
        let moved = items.remove(at: from)
        items.insert(moved, at: to)
        await save(items)
    }

    func resize(_ index: Int, _ size: HomeSize) async {
        var items = layout
        guard items.indices.contains(index) else { return }
        items[index] = HomeLayoutItem(kind: items[index].kind, size: size)
        await save(items)
    }

    func reset() async {
        _ = await AppCore.quiet("Startseite zurücksetzen") { try $0.resetHomeLayout() }
        await load()
    }

    func chooseImage(_ kind: String) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .ico, .tiff, .heic]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.path
        _ = await AppCore.quiet("Kachelbild wählen") { try $0.setHomeTileImage(kind: kind, path: path) }
        await load()
    }

    func clearImage(_ kind: String) async {
        _ = await AppCore.quiet("Kachelbild entfernen") { try $0.setHomeTileImage(kind: kind, path: "") }
        await load()
    }
}

struct HomeView: View {
    @ObservedObject var model: HomeModel
    @EnvironmentObject var app: AppModel

    private let columns = 4
    private let rowHeight: CGFloat = 164
    /// So viel höher ist die letzte Kachelreihe (nicht beim Anpassen).
    private var lastRowExtra: CGFloat { model.editing ? 0 : 44 }
    private let spacing: CGFloat = 12
    /// Volle Breite der Seite samt Rand. Breiter wird sie auch auf großen Bildschirmen nicht.
    private let fullWidth: CGFloat = 1184
    /// Schmaler werden die Kacheln nicht angeordnet; darunter wird die Seite verkleinert.
    private let narrowWidth: CGFloat = 924

    var body: some View {
        let p = app.palette
        GeometryReader { geo in
            let total = min(max(geo.size.width, narrowWidth), fullWidth)
            let sheetWidth = total - 64
            let placed = place(model.ordered(model.screen?.widgets ?? []))
            let rows = (placed.map { $0.row + $0.height }.max() ?? 0)
            let height = sheetHeight(rows: rows)
            // Passt die Seite nicht ins Fenster, wird sie im Ganzen verkleinert, damit alles auf einen Blick
            // zu sehen ist. Erst wenn das zu klein würde, lässt sie sich rollen.
            let scale = max(0.6, min(1, geo.size.width / total, geo.size.height / height))
            ScrollView(.vertical) {
                sheet(width: sheetWidth, placed: placed, rows: rows, palette: p)
                    .frame(width: sheetWidth)
                    .padding(EdgeInsets(top: 26, leading: 32, bottom: 40, trailing: 32))
                    .scaleEffect(scale, anchor: .top)
                    .frame(width: total * scale, height: height * scale, alignment: .top)
                    .frame(maxWidth: .infinity)
            }
            .scrollDisabled(scale > 0.6)
        }
        .background(ZStack { p.page; HomeNebula() })
    }

    private func sheetHeight(rows: Int) -> CGFloat {
        let header: CGFloat = 46
        let tiles = rows > 0 ? 22 + CGFloat(rows) * rowHeight + CGFloat(rows - 1) * spacing + lastRowExtra : 40
        let chips: CGFloat = 0
        let ideas: CGFloat = model.suggestions.isEmpty || model.editing ? 0 : 22 + 50 + CGFloat(model.suggestions.count) * 56
        return 26 + header + ideas + tiles + chips + 60 + 40
    }

    @ViewBuilder
    private func sheet(width: CGFloat, placed: [Placed], rows: Int, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(p)
            if !model.suggestions.isEmpty && !model.editing {
                SuggestionCard(model: model, palette: p).padding(.top, 22)
            }
            if let screen = model.screen, !screen.widgets.isEmpty {
                let cell = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
                ZStack(alignment: .topLeading) {
                    ForEach(placed, id: \.widget.kind) { item in
                        let w = CGFloat(item.width) * cell + CGFloat(item.width - 1) * spacing
                        // Die letzte Reihe etwas höher, damit die Seite unten ruhig abschließt (Kai, wie Android).
                        let last = item.row + item.height == rows
                        let h = CGFloat(item.height) * rowHeight + CGFloat(item.height - 1) * spacing + (last ? lastRowExtra : 0)
                        let origin = CGPoint(x: CGFloat(item.column) * (cell + spacing), y: CGFloat(item.row) * (rowHeight + spacing))
                        let lifted = model.dragKind == item.widget.kind
                        let base = lifted ? (model.dragOrigin ?? origin) : origin
                        HomeTile(widget: item.widget, index: item.index, count: screen.widgets.count, model: model, palette: p, lifted: lifted)
                            .frame(width: w, height: h)
                            .modifier(RiseIn(delay: Double(item.index) * 0.07, token: model.riseToken))
                            .scaleEffect(lifted ? 1.04 : 1)
                            .shadow(color: lifted ? Color.black.opacity(0.22) : .clear, radius: 18, y: 8)
                            .offset(x: base.x + (lifted ? model.dragShift.width : 0), y: base.y + (lifted ? model.dragShift.height : 0))
                            // Die anderen Kacheln rutschen federnd an ihren neuen Platz.
                            .animation(lifted || !animationsEnabled ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: origin)
                            .zIndex(lifted ? 1 : 0)
                            .gesture(tileDrag(item, origin: origin, cell: cell), including: model.editing ? .all : .subviews)
                    }
                }
                .coordinateSpace(name: "tiles")
                .frame(width: width, height: CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * spacing + lastRowExtra, alignment: .topLeading)
                .padding(.top, 22)
            } else if model.screen != nil {
                Text("Die Startseite ist leer. Über „Anpassen“ kannst du Kacheln hinzufügen.")
                    .font(Fonts.ui(14)).foregroundColor(p.textSecondary).padding(.top, 22)
            }
            // Die „Alles andere“-Pillen sind weg (Kai, 05.12.2026); dafür ist die letzte Kachelreihe höher.
            if let note = model.error ?? model.screen?.note, !note.isEmpty {
                Text(note).font(Fonts.ui(12)).foregroundColor(p.textTertiary).padding(.top, 24)
            }
        }
    }

    private func header(_ p: Palette) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                // Big Thought steht über dem Datum, bündig mit Datum und Kacheln (Kai, 06.12.2026).
                BigThoughtButton(large: true, inset: -14)
                    .padding(.bottom, 10)
                Text(model.screen?.dateLabel ?? "").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                // Keine Begrüßung („Guten Morgen …“) mehr: bringt nur Unruhe (Kai, 04.12.2026).
                Text(model.screen?.brief ?? "").font(Fonts.ui(15)).foregroundColor(p.textSecondary)
                // Volltext-Index im Aufbau (Kai, 12.12.2026: gehört auf die Startseite, nicht über die Liste).
                if let st = app.indexState, st.total > st.indexed + 300 {
                    Text("Mail-Index wird erstellt … \(Int(Double(st.indexed) * 100 / Double(max(st.total, 1)))) %")
                        .font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 10) {
                if let logo = companyLogo {
                    Image(nsImage: logo).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 11))
                }
                HStack(spacing: 6) {
                    if model.editing {
                        if let available = model.screen?.available, !available.isEmpty {
                            Menu {
                                ForEach(available, id: \.kind) { choice in
                                    Button(choice.title) { Task { await model.add(choice.kind) } }
                                }
                            } label: {
                                Text("Kachel hinzufügen").font(Fonts.ui(12))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .padding(.horizontal, 12).frame(height: 30)
                            .overlay(Capsule().stroke(p.separator))
                        }
                        Button("Zurücksetzen") { Task { await model.reset() } }.buttonStyle(PillButtonStyle(palette: p))
                    } else {
                        // Drei ruhige Wegweiser ohne Rahmen. Beim Klick zerfällt der Punkt zu Pixelstaub,
                        // dann geht es dorthin.
                        DustLink(title: "Mails", icon: "envelope", strong: true, palette: p) { app.navigate("all-inboxes") }
                            .help("Ordner, Mailliste und Lesebereich öffnen")
                        DustLink(title: "Neue Mail", icon: "square.and.pencil", palette: p) { Task { await app.compose("new") } }
                            .help("Neue Mail schreiben (⌘N)")
                        DustLink(title: "Einstellungen", icon: "gearshape", palette: p) { app.openSettings() }
                    }
                    if model.editing {
                        Button("Fertig") {
                            withAnimation(.easeOut(duration: 0.2)) { model.editing = false }
                        }
                        .buttonStyle(PillButtonStyle(palette: p))
                    } else {
                        DustLink(title: "Anpassen", icon: "slider.horizontal.3", palette: p, dust: false) {
                            withAnimation(.easeOut(duration: 0.2)) { model.editing = true }
                        }
                        .help("Kacheln hinzufügen, entfernen, verschieben und in der Größe ändern")
                    }
                }
            }
        }
    }

    /// Im Anpassen-Modus: Kachel anfassen und ziehen. Die anderen weichen schon während des Ziehens aus.
    private func tileDrag(_ item: Placed, origin: CGPoint, cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("tiles"))
            .onChanged { value in
                if model.dragKind == nil {
                    model.preview = place(model.ordered(model.screen?.widgets ?? [])).map(\.widget.kind)
                    model.dragOrigin = origin
                    model.lastTarget = nil
                    model.dragKind = item.widget.kind
                }
                model.dragShift = value.translation
                // Über welcher anderen Kachel steht die Maus gerade (nach der vorläufigen Reihenfolge)?
                let now = place(model.ordered(model.screen?.widgets ?? []))
                let hit = now.first { other in
                    let x = CGFloat(other.column) * (cell + spacing), y = CGFloat(other.row) * (rowHeight + spacing)
                    let w = CGFloat(other.width) * cell + CGFloat(other.width - 1) * spacing
                    let h = CGFloat(other.height) * rowHeight + CGFloat(other.height - 1) * spacing
                    return CGRect(x: x, y: y, width: w, height: h).contains(value.location)
                }
                if let hit, hit.widget.kind != model.dragKind {
                    model.dragOver(hit.widget.kind)
                } else {
                    model.lastTarget = nil
                }
            }
            .onEnded { _ in model.endDrag() }
    }

    private var companyLogo: NSImage? {
        let path = app.settings.companyLogo
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
        return NSImage(contentsOfFile: path)
    }

    // ---------- Anordnung ----------

    struct Placed {
        let widget: HomeWidget
        let index: Int
        let row: Int
        let column: Int
        let width: Int
        let height: Int
    }

    private func span(_ size: HomeSize) -> (Int, Int) {
        switch size {
        case .small: return (1, 1)
        case .medium: return (2, 1)
        case .large: return (2, 2)
        }
    }

    /// Legt die Kacheln der Reihe nach ins Raster: jede auf den ersten freien Platz, an den sie passt.
    /// So bleiben keine Löcher, und die gewählte Reihenfolge bleibt erkennbar.
    private func place(_ widgets: [HomeWidget]) -> [Placed] {
        var taken: [[Bool]] = []
        func free(_ row: Int, _ column: Int, _ w: Int, _ h: Int) -> Bool {
            for r in row..<(row + h) {
                while taken.count <= r { taken.append(Array(repeating: false, count: columns)) }
                for c in column..<(column + w) where taken[r][c] { return false }
            }
            return true
        }
        var result: [Placed] = []
        for (i, widget) in widgets.enumerated() {
            let (w, h) = span(widget.size)
            var placed = false
            var row = 0
            while !placed {
                var column = 0
                while column + w <= columns && !placed {
                    if free(row, column, w, h) {
                        for r in row..<(row + h) { for c in column..<(column + w) { taken[r][c] = true } }
                        result.append(Placed(widget: widget, index: i, row: row, column: column, width: w, height: h))
                        placed = true
                    }
                    column += 1
                }
                row += 1
            }
        }
        return result
    }
}

/// Eine Kachel: oben die Beschriftung, unten Zahl und Hinweis. Die Wichtig-Kachel glüht oben rechts in Klug-Rot.
struct HomeTile: View {
    let widget: HomeWidget
    let index: Int
    let count: Int
    @ObservedObject var model: HomeModel
    let palette: Palette
    /// Hängt gerade an der Maus (Anpassen-Modus).
    var lifted = false
    @EnvironmentObject var app: AppModel
    @State private var hover = false

    var body: some View {
        let p = palette
        let empty = widget.count == 0
        let card = ZStack(alignment: .topLeading) {
            // Der Halo oben rechts wie im Leitstand, aber in Orange: taucht ab und zu auf und atmet sanft.
            if (widget.size == .large && !empty) || widget.kind == "news" {
                OrangeHalo(phase: widget.kind == "news" ? 0.5 : 0)
            }
            if widget.kind == "news" {
                NewsTile(widget: widget, palette: p, editing: model.editing)
            } else if widget.kind == "calendar" {
                CalendarTile(widget: widget, palette: p, editing: model.editing)
            } else {
                content(p, empty: empty)
            }
            if let image = tileImage {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, model.editing ? 46 : 16).padding(.trailing, model.editing ? 14 : 16)
                    .allowsHitTesting(false)
            }
            if model.editing {
                editBar(p).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(model.editing ? (lifted ? p.accent : p.surfaceStrong) : p.separator, lineWidth: lifted ? 2 : 1)
        )
        // Die angefasste Kachel leuchtet leicht.
        .shadow(color: lifted ? p.accent.opacity(0.35) : .clear, radius: 12)

        if model.editing {
            // Im Anpassen-Modus zieht man die Kachel mit der Maus (siehe HomeView.tileDrag).
            card
        } else {
            card
                .offset(y: hover && animationsEnabled ? -3 : 0)
                .animation(.easeOut(duration: 0.3), value: hover)
                .contentShape(RoundedRectangle(cornerRadius: 20))
                .onHover { hover = $0 }
                .onTapGesture {
                    if !widget.mailboxKey.isEmpty { app.navigate(widget.mailboxKey) }
                }
                .accessibilityLabel("\(widget.title): \(widget.count)")
                .accessibilityAddTraits(.isButton)
        }
    }

    private var tileImage: NSImage? {
        guard !widget.image.isEmpty, FileManager.default.fileExists(atPath: widget.image) else { return nil }
        return NSImage(contentsOfFile: widget.image)
    }

    @ViewBuilder
    private func content(_ p: Palette, empty: Bool) -> some View {
        let large = widget.size == .large
        VStack(alignment: .leading, spacing: 0) {
            Text(widget.title.uppercased())
                .font(Fonts.ui(11, .medium)).tracking(0.9).foregroundColor(p.textSecondary).lineLimit(1)
                .padding(.top, model.editing && widget.size == .small ? 30 : 0)
            Spacer(minLength: 0)
            let number = Text("\(widget.count)")
                .font(Fonts.ui(large ? 112 : widget.size == .medium ? 54 : 46, large ? .ultraLight : .light))
                // Nur leicht enger gesetzt: starke negative Laufweite schnitt die letzte Ziffer ab und
                // ließ „1.000“ zusammenlaufen (Kai, 04.12.2026).
                .tracking(large ? -2 : -0.6)
                .foregroundColor(p.textPrimary)
                .lineLimit(1)
                .fixedSize()
                .padding(.trailing, 4)
            let hint = empty ? widget.emptyText : widget.hint
            switch widget.size {
            case .large:
                number.frame(height: 112)
                Text(empty ? widget.emptyText : widget.caption)
                    .font(Fonts.ui(14)).foregroundColor(p.textPrimary).padding(.top, 6)
                if !empty && !widget.faces.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(widget.faces.enumerated()), id: \.offset) { i, face in
                            Text(face).font(Fonts.ui(9.5, .medium)).foregroundColor(p.textPrimary)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(p.surface))
                                .overlay(Circle().stroke(p.card, lineWidth: 2))
                                .padding(.leading, i == 0 ? 0 : -7)
                        }
                        Text(widget.people).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1).padding(.leading, 9)
                    }
                    .padding(.top, 14)
                } else if !empty && !widget.hint.isEmpty {
                    Text(widget.hint).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1).padding(.top, 8)
                }
            case .medium:
                HStack(alignment: .bottom, spacing: 16) {
                    number.frame(height: 56)
                    Text(hint).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(2).padding(.bottom, 7)
                    Spacer(minLength: 0)
                }
            case .small:
                number.frame(height: 48)
                if !model.editing {
                    Text(hint).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1).padding(.top, 7)
                }
            }
        }
        .padding(large ? EdgeInsets(top: 22, leading: 24, bottom: 22, trailing: 24) : EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Leiste in jeder Kachel im Anpassen-Modus: nach vorn, nach hinten, Größe, Bild, entfernen.
    private func editBar(_ p: Palette) -> some View {
        HStack(spacing: 4) {
            smallButton("chevron.left", "Nach vorn", enabled: index > 0) { Task { await model.move(index, by: -1) } }
            smallButton("chevron.right", "Nach hinten", enabled: index < count - 1) { Task { await model.move(index, by: 1) } }
            Menu {
                Button("Klein") { Task { await model.resize(index, .small) } }
                Button("Breit") { Task { await model.resize(index, .medium) } }
                Button("Groß") { Task { await model.resize(index, .large) } }
            } label: {
                Text(widget.size == .small ? "Klein" : widget.size == .medium ? "Breit" : "Groß").font(Fonts.ui(12))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
            if widget.kind == "calendar" {
                Menu {
                    ForEach([1, 3, 7], id: \.self) { n in
                        Button(n == 1 ? "1 Tag" : "\(n) Tage") { app.setHomeCalendarDays(n) }
                    }
                } label: {
                    Text(app.homeCalendarDays == 1 ? "1 Tag" : "\(app.homeCalendarDays) Tage").font(Fonts.ui(12))
                }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                .help("Wie viele Tage die Kachel zeigt")
            }
            Menu {
                Button("Bild oder Logo wählen …") { Task { await model.chooseImage(widget.kind) } }
                Button("Bild entfernen") { Task { await model.clearImage(widget.kind) } }.disabled(widget.image.isEmpty)
            } label: {
                Image(systemName: "photo").font(.system(size: 11))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 28, height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
            .help("Bild oder Logo")
            smallButton("xmark", "Entfernen") { Task { await model.remove(index) } }
        }
    }

    private func smallButton(_ icon: String, _ tip: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.surface))
                .foregroundColor(palette.textPrimary)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(tip)
        .accessibilityLabel(tip)
    }
}

/// Weicher oranger Schein oben rechts (Vorlage: das Glühen im Leitstand, wie Android). Er taucht alle paar
/// Sekunden auf, atmet kurz und verschwindet wieder. Im Modus „Seriös“ steht er still und ganz leise da.
struct OrangeHalo: View {
    var phase: Double = 0
    @EnvironmentObject var app: AppModel

    var body: some View {
        let moving = app.playful && animationsEnabled
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { time in
            Canvas { ctx, size in
                let a = moving ? Self.level(time.date.timeIntervalSinceReferenceDate + phase * 9) : 0.35
                if a <= 0.01 { return }
                let w = Double(size.width), h = Double(size.height)
                let c = CGPoint(x: w * 0.86, y: h * 0.08)
                let r: Double = min(h * 0.95, w * 0.55)
                let orange = Color(hex: "#FF8A1F")
                let colors: [Color] = [orange.opacity(0.24 * a), orange.opacity(0.08 * a), .clear]
                ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(Gradient(colors: colors), center: c, startRadius: 0, endRadius: CGFloat(r)))
            }
        }
        .allowsHitTesting(false)
    }

    /// Verlauf über 9 Sekunden: still, langsam an (bis 4,2 s), kurz halten, wieder aus (bis 8,4 s).
    static func level(_ t: Double) -> Double {
        let x = t.truncatingRemainder(dividingBy: 9)
        func ease(_ u: Double) -> Double { u * u * (3 - 2 * u) }
        switch x {
        case ..<1.2: return 0
        case ..<4.2: return ease((x - 1.2) / 3)
        case ..<5.2: return 1 - 0.2 * ((x - 4.2) / 1)
        case ..<8.4: return 0.8 * (1 - ease((x - 5.2) / 3.2))
        default: return 0
        }
    }
}

/// „Neu und wichtig“ wie im Leitstand (wie Android): oben „KONTO · NEU & WICHTIG“ mit Punkten zum Blättern je
/// Konto, darunter ein paar Zeilen mit Konto-Zeichen, Absender kräftig, Betreff und Uhrzeit. Klick öffnet die Mail.
struct NewsTile: View {
    let widget: HomeWidget
    let palette: Palette
    var editing = false
    @EnvironmentObject var app: AppModel
    @State private var page = 0

    var body: some View {
        let p = palette
        let accounts = app.sections.filter { s in s.accountId != 0 && widget.cards.contains { $0.accountId == s.accountId } }
        let pages: [SidebarSection?] = accounts.count > 1 ? [nil] + accounts.map { Optional($0) } : (accounts.isEmpty ? [nil] : accounts.map { Optional($0) })
        let current = pages.indices.contains(page) ? pages[page] : nil
        let cards = widget.cards.filter { current == nil || $0.accountId == current!.accountId }
        let label = current?.title ?? (accounts.count == 1 ? accounts[0].title : "")
        // So viele Zeilen, wie in die Kachel passen (Kai: bis unten gefüllt, nicht nur zwei).
        GeometryReader { geo in
        let rows = max(1, Int((geo.size.height - 24 - 22 - 6) / 35))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text((label.isEmpty ? "Neu & wichtig" : "\(label) · Neu & wichtig").uppercased())
                    .font(Fonts.ui(11, .medium)).tracking(0.9).foregroundColor(p.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                if pages.count > 1 && !editing {
                    ForEach(pages.indices, id: \.self) { i in
                        Button { page = i } label: {
                            Circle().fill(i == page ? p.textPrimary : p.textTertiary.opacity(0.5)).frame(width: 6, height: 6)
                                .frame(width: 16, height: 16).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 22)
            .padding(.top, editing && widget.size == .small ? 30 : 0)
            if cards.isEmpty {
                Spacer(minLength: 0)
                Text(widget.emptyText).font(Fonts.ui(13)).foregroundColor(p.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                ForEach(cards.prefix(rows), id: \.messageId) { c in
                    Rectangle().fill(p.separator).frame(height: 1)
                    Button { app.navigate("all-inboxes", select: c.messageId) } label: {
                        HStack(spacing: 10) {
                            if let s = app.sections.first(where: { $0.accountId == c.accountId }) {
                                AccountMark(title: s.title, color: s.color, logo: s.logo,
                                            email: app.accountEmails[s.accountId] ?? "", brand: app.accountBrands[s.accountId] ?? "", size: 18)
                            }
                            (Text(c.sender).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                             + Text("  ·  " + c.title).font(Fonts.ui(13)).foregroundColor(p.textSecondary))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(c.time).font(Fonts.ui(12)).foregroundColor(p.textTertiary).lineLimit(1)
                        }
                        .frame(height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// Das rote Glühen der Wichtig-Kachel: ein weicher Kreis oben rechts, der langsam atmet.
struct Glow: View {
    let color: Color
    @State private var breathe = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: 99))
            .frame(width: 300, height: 300)
            .scaleEffect(breathe ? 1.18 : 1)
            .opacity(breathe ? 0.72 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .offset(x: 90, y: -90)
            .allowsHitTesting(false)
            .onAppear {
                guard animationsEnabled else { return }
                withAnimation(.easeInOut(duration: 3.5).repeatForever(autoreverses: true)) { breathe = true }
            }
    }
}

/// Beim Öffnen steigen die Kacheln nacheinander auf.
struct RiseIn: ViewModifier {
    let delay: Double
    let token: Int
    @State private var shown = false
    @State private var seenToken = -1

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
            .onAppear { start() }
            .onChange(of: token) { _ in
                shown = false
                start()
            }
    }

    private func start() {
        guard animationsEnabled else {
            shown = true
            return
        }
        withAnimation(.easeOut(duration: 0.6).delay(delay)) { shown = true }
    }
}

/// Ruhige runde Knöpfe (oben rechts auf der Startseite).
/// Wegweiser auf der Startseite: Symbol und Wort, kein Rahmen. Ein Klick löst ihn in Pixelstaub auf
/// (knapp eine halbe Sekunde), erst danach wird gewechselt.
struct DustLink: View {
    let title: String
    let icon: String
    var strong = false
    let palette: Palette
    /// Ohne Staub wirkt der Klick sofort (für Schalter, die nirgendwohin führen).
    var dust = true
    let action: () -> Void
    @State private var hover = false
    @State private var started: Date?

    static let duration = 0.42
    /// Nur für Testbilder: hält den Staub des ersten Wegweisers auf halbem Weg an.
    static var freeze: Double?
    static let testNote = Notification.Name("mail42.test.dust")

    var body: some View {
        let p = palette
        let color = strong || hover ? p.textPrimary : p.textSecondary
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: strong ? .semibold : .regular))
            Text(title).font(Fonts.ui(13, strong ? .semibold : .regular))
        }
        .foregroundColor(color)
        .opacity(started == nil ? 1 : 0)
        .animation(.easeOut(duration: 0.16), value: started == nil)
        .padding(.horizontal, 9).frame(height: 30)
        .contentShape(Rectangle())
        .overlay {
            if let started {
                // Die Fläche für den Staub ist größer als der Wegweiser: rechts 60 und oben 30 Punkt Luft.
                GeometryReader { geo in
                TimelineView(.animation) { time in
                    Canvas { context, _ in
                        let size = geo.size
                        let t = Self.freeze ?? min(max(time.date.timeIntervalSince(started) / Self.duration, 0), 1)
                        // Immer derselbe Staub je Wegweiser: die Körner entstehen aus festen Zufallszahlen.
                        var seed = UInt64(truncatingIfNeeded: title.hashValue) | 1
                        func next() -> Double {
                            seed = seed &* 6364136223846793005 &+ 1442695040888963407
                            return Double((seed >> 33) % 10_000) / 10_000
                        }
                        let w = Double(size.width), h = Double(size.height)
                        for _ in 0..<70 {
                            let x0: Double = 9.0 + next() * (w - 18.0)
                            let y0: Double = 30.0 + h / 2.0 - 6.0 + next() * 12.0
                            let dx: Double = 10.0 + next() * 34.0
                            let rise: Double = 4.0 + next() * 22.0
                            let dy: Double = next() * 8.0 - rise
                            let delay: Double = (x0 / w) * 0.35
                            let local: Double = min(max((t - delay) / (1.0 - delay), 0.0), 1.0)
                            let side: Double = 1.4 + next() * 1.4
                            let rect = CGRect(x: x0 + dx * local, y: y0 + dy * local * local, width: side, height: side)
                            context.fill(Path(rect), with: .color(color.opacity((1 - local) * 0.9)))
                        }
                    }
                }
                .frame(width: geo.size.width + 60, height: geo.size.height + 30)
                .offset(y: -30)
                }
                .allowsHitTesting(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.testNote)) { _ in if strong { started = Date() } }
        .overlay(FirstClick(onHover: { hover = $0 }) { tap() })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
    }

    private func tap() {
            guard started == nil else { return }
            if !dust || !AppModel.shared.playful { action(); return }
            started = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) {
                action()
                // Kurz warten, bis die Seite gewechselt hat, dann steht der Wegweiser wieder da.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { started = nil }
            }
    }
}

/// Klickfläche aus AppKit, die schon den ersten Klick annimmt, auch wenn das Fenster noch nicht vorne ist.
struct FirstClick: NSViewRepresentable {
    var onHover: (Bool) -> Void = { _ in }
    let action: () -> Void

    final class ClickView: NSView {
        var action: () -> Void = {}
        var onHover: (Bool) -> Void = { _ in }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { onHover(true) }
        override func mouseExited(with event: NSEvent) { onHover(false) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }
    }

    func makeNSView(context: Context) -> ClickView {
        let v = ClickView()
        v.action = action
        v.onHover = onHover
        return v
    }

    func updateNSView(_ v: ClickView, context: Context) { v.action = action; v.onHover = onHover }
}

struct PillButtonStyle: ButtonStyle {
    let palette: Palette
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, palette: palette)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let palette: Palette
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(Fonts.ui(12))
                .foregroundColor(palette.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(hover || configuration.isPressed ? palette.surface : Color.clear))
                .overlay(Capsule().stroke(palette.separator))
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
    }
}

/// Knöpfe auf der Startseite ändern beim Überfahren nur leicht die Fläche, nicht die Schriftfarbe.
struct CalmButtonStyle: ButtonStyle {
    let palette: Palette
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        CalmBody(configuration: configuration, palette: palette, radius: radius)
    }

    private struct CalmBody: View {
        let configuration: ButtonStyleConfiguration
        let palette: Palette
        let radius: CGFloat
        @State private var hover = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: radius).fill(hover || configuration.isPressed ? palette.surface : palette.card))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(hover ? palette.surfaceStrong : palette.separator))
                .contentShape(RoundedRectangle(cornerRadius: radius))
                .onHover { hover = $0 }
        }
    }
}

/// Einfacher Zeilenumbruch für Knöpfe (wie das WrapPanel der Windows-App).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += line + spacing
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}


/// „BIG THOUGHT SCHLÄGT VOR“ über den Kacheln (wie Android): orange getönt, bis zu drei Zeilen mit
/// Titel, Detail, Knopf („Eintragen“ oder „Antworten“) und ×. Ein Klick auf die Zeile öffnet die Mail.
struct SuggestionCard: View {
    @ObservedObject var model: HomeModel
    let palette: Palette
    @EnvironmentObject var app: AppModel

    private static let orange = Color(hex: "#FF8A3D")

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                BigThoughtMark(size: 16, spin: false)
                Text("BIG THOUGHT SCHLÄGT VOR").font(Fonts.ui(11, .medium)).tracking(0.9).foregroundColor(Self.orange)
            }
            .padding(.bottom, 6)
            ForEach(model.suggestions, id: \.key) { s in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                        Text(s.detail).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { Task { await model.act(s) } } label: {
                        Text(s.actionLabel).font(Fonts.ui(12.5, .semibold)).foregroundColor(.black)
                            .padding(.horizontal, 14).frame(height: 28)
                            .background(Capsule().fill(Self.orange))
                    }
                    .buttonStyle(.plain)
                    Button { Task { await model.dismiss(s) } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundColor(p.textSecondary)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Vorschlag ausblenden")
                }
                .frame(height: 52)
                .contentShape(Rectangle())
                .onTapGesture { if s.messageId != 0 { app.navigate("all-inboxes", select: s.messageId) } }
            }
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 14))
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [Self.orange.opacity(0.10), Self.orange.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Self.orange.opacity(0.22), lineWidth: 1))
    }
}


/// Termine-Kachel: statt einer Zahl die Termine der nächsten 1, 3 oder 7 Tage (einstellbar im Anpassen-Modus),
/// sauber untereinander: Tag, darunter je Termin Zeit klein und der ganze Titel.
struct CalendarTile: View {
    let widget: HomeWidget
    let palette: Palette
    let editing: Bool
    @EnvironmentObject var app: AppModel
    @State private var days: [AgendaDay] = []

    var body: some View {
        let p = palette
        let n = app.homeCalendarDays
        let busy = days.filter { !$0.events.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            Text((widget.title + (n == 1 ? " · heute" : " · \(n) Tage")).uppercased())
                .font(Fonts.ui(11, .medium)).tracking(0.9).foregroundColor(p.textSecondary).lineLimit(1)
                .padding(.top, editing ? 30 : 0)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if busy.isEmpty {
                        Text(n == 1 ? "Heute keine Termine" : "Keine Termine in den nächsten \(n) Tagen")
                            .font(Fonts.ui(13)).foregroundColor(p.textSecondary).padding(.top, 10)
                    }
                    ForEach(busy, id: \.dateKey) { day in
                        if n > 1 {
                            Text(day.title).font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary)
                                .padding(.top, 10).padding(.bottom, 3)
                        }
                        ForEach(Array(day.events.enumerated()), id: \.offset) { _, ev in
                            HStack(alignment: .top, spacing: 9) {
                                RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: ev.color)).frame(width: 3)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ev.allDay ? "Ganztägig" : ev.timeLabel)
                                        .font(Fonts.ui(11.5)).foregroundColor(p.textSecondary).lineLimit(1)
                                    Text(ev.title).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture { if !editing { Task { await app.openEvent(ev) } } }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 14, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(app.calendarVersion)-\(n)") {
            days = (try? await AppCore.run { try $0.calendarAgenda(days: UInt32(n)) }) ?? []
        }
    }
}

extension AppModel {
    /// Wie viele Tage die Termine-Kachel zeigt (UiState `home_calendar_days`: 1, 3 oder 7; Standard 3).
    var homeCalendarDays: Int {
        let v = Int(AppCore.engine.uiState(key: "home_calendar_days")) ?? 3
        return [1, 3, 7].contains(v) ? v : 3
    }

    func setHomeCalendarDays(_ n: Int) {
        _ = try? AppCore.engine.setUiState(key: "home_calendar_days", value: String(n))
        calendarVersion += 1
    }
}


/// Kai, 19.12.2026: blau-oranger Halo-Nebel, der langsam über die Startseite wabert. Läuft nur, solange die
/// Startseite offen ist (unter den Mails wird sie nicht gezeichnet). Seriös-Modus: steht still und leise da.
struct HomeNebula: View {
    @EnvironmentObject var app: AppModel

    private static let blobs: [(hex: String, x: Double, y: Double, ax: Double, ay: Double, sx: Double, sy: Double, r: Double, a: Double)] = [
        ("#58B4FF", 0.22, 0.30, 0.16, 0.12, 0.071, 0.053, 0.55, 0.20),
        ("#FF8A1F", 0.78, 0.22, 0.14, 0.14, 0.047, 0.067, 0.50, 0.17),
        ("#3B7BFF", 0.70, 0.78, 0.18, 0.10, 0.059, 0.041, 0.60, 0.15),
        ("#FFB25C", 0.30, 0.80, 0.12, 0.16, 0.083, 0.061, 0.45, 0.12),
    ]

    var body: some View {
        let moving = app.playful && animationsEnabled
        // 20 Bilder pro Sekunde reichen für die langsame Bewegung und schonen den Rechner.
        // 12 Bilder pro Sekunde reichen für die langsame Drift (Messung 20.12.: Startseite sonst ~30 % CPU).
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !moving)) { time in
            Canvas { ctx, size in
                let t = moving ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) : 0
                let w = Double(size.width), h = Double(size.height)
                let span = max(w, h)
                let strength = moving ? 1.0 : 0.6
                for (i, b) in Self.blobs.enumerated() {
                    let ph = Double(i) * 1.7
                    let cx = w * (b.x + b.ax * Foundation.sin(t * b.sx * 2 * Double.pi / 4 + ph))
                    let cy = h * (b.y + b.ay * Foundation.cos(t * b.sy * 2 * Double.pi / 4 + ph))
                    let breathe = 0.85 + 0.15 * Foundation.sin(t * 0.21 + ph)
                    let r = span * b.r * breathe
                    let c = CGPoint(x: cx, y: cy)
                    let col = Color(hex: b.hex)
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                             with: .radialGradient(Gradient(colors: [col.opacity(b.a * strength), col.opacity(b.a * strength * 0.35), .clear]),
                                                   center: c, startRadius: 0, endRadius: CGFloat(r)))
                }
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}
