import SwiftUI
import UniformTypeIdentifiers

/// Neue Mail, Antwort, Weiterleitung (Vorbild: Android ComposeScreen).
struct ComposeView: View {
    let box: DraftBox
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p

    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var html = ""
    @StateObject private var editor = RichEditorState()
    @StateObject private var dictation = Dictation()
    @State private var polishing = false
    @State private var laterOptions: [LaterOption] = []
    @State private var attachments: [DraftAttachment] = []
    @State private var showCc = false
    @State private var focus: Field? = nil
    @State private var suggestions: [String] = []
    @State private var picking = false
    @State private var asking = false
    @State private var showHistory = false
    @State private var loaded = false
    @State private var checking = false
    @State private var markedLast: Field?
    @State private var check: TextCheck?
    @State private var openFixes: [TextFix] = []
    @FocusState private var focused: Field?

    enum Field: Hashable { case to, cc, bcc, subject, body }

    private var title: String {
        switch box.draft.kind {
        case .reply, .replyAll: return "Antworten"
        case .forward: return "Weiterleiten"
        case .edit: return "Entwurf"
        case .new: return "Neue Mail"
        }
    }

    private var draft: Draft {
        var d = box.draft
        d.to = Self.clean(to); d.cc = Self.clean(cc); d.bcc = Self.clean(bcc)
        d.subject = subject; d.body = text; d.bodyHtml = html
        d.attachments = attachments
        return d
    }

    /// Empfänger ohne angehängtes Komma (die Chips brauchen es, die Mail nicht).
    static func clean(_ v: String) -> String { splitRecipients(v).joined(separator: ", ") }
    /// Vorbelegte Empfänger sofort als Namens-Chips (Kai 15.12.2026, wie Android 1ba194e).
    static func chipped(_ v: String) -> String { let c = clean(v); return c.isEmpty ? "" : c + ", " }

    private var changed: Bool {
        let d = box.draft
        return Self.clean(d.to) != Self.clean(to) || Self.clean(d.cc) != Self.clean(cc) || Self.clean(d.bcc) != Self.clean(bcc)
            || d.subject != subject || d.body != text
            || d.bodyHtml != html
            || d.attachments.count != attachments.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // Kai 13.12.2026: Kopf ruhig. X, leiser Titel, Büroklammer, „···“ (Später senden), runder Senden-Knopf.
            HStack(spacing: 4) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 18, weight: .medium)).foregroundColor(p.text)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Schließen")
                Text(title).font(Fonts.ui(17)).foregroundColor(p.text3).lineLimit(1)
                Spacer()
                Button { picking = true } label: {
                    Image(systemName: "paperclip").font(.system(size: 18)).foregroundColor(p.text2)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Anhang")
                Menu {
                    Section("Später senden") {
                        ForEach(laterOptions.indices, id: \.self) { i in
                            Button(laterOptions[i].label) { app.sendLater(draft, at: laterOptions[i].at) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .medium)).foregroundColor(p.text2)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .environment(\.colorScheme, .dark)
                .accessibilityLabel("Mehr")
                Button { app.send(draft) } label: {
                    Image(systemName: "paperplane").font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(to.trimmingCharacters(in: .whitespaces).isEmpty ? Color(hex: "#8A8A90") : Color(hex: "#151517")))
                        .contentShape(Circle())
                }
                .buttonStyle(FullTap())
                .disabled(to.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Senden")
                .padding(.trailing, 8)
            }
            .padding(.leading, 6)
            .frame(height: 60)
            .background(p.page)
            .zIndex(1)
            Rectangle().fill(p.separator).frame(height: 0.5)
            // Kein ScrollView um das Textfeld: das verschachtelte Scrollen schob auf dem iPhone den Text unter
            // die Knöpfe oben. Jetzt stehen die Felder fest, das Textfeld nimmt den Rest und scrollt selbst.
            VStack(spacing: 0) {
                field("An", $to, .to) {
                    if !showCc {
                        Button("Cc/Bcc") { withAnimation(Motion.spec) { showCc = true } }
                            .font(Fonts.ui(13)).foregroundColor(p.text3)
                    }
                }
                suggestionList(.to)
                if showCc {
                    VStack(spacing: 0) {
                        field("Cc", $cc, .cc) { EmptyView() }
                        suggestionList(.cc)
                        field("Bcc", $bcc, .bcc) { EmptyView() }
                        suggestionList(.bcc)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                field("Betreff", $subject, .subject) { EmptyView() }
                if !attachments.isEmpty { attachmentRow }
                // Kai 13.12.2026: Formatierung wie in einer Textverarbeitung. body bleibt der reine Text
                // (für KI, Vorschau, Textteil der Mail), bodyHtml die Formatierung.
                RichEditor(state: editor,
                           initialHtml: box.draft.bodyHtml.isEmpty ? textToEditorHtml(box.draft.body) : box.draft.bodyHtml,
                           textColor: p.text, linkColor: p.link,
                           history: box.draft.historyText, historyColor: p.text2) { h, t in
                    html = h
                    text = t
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
            // Formatierung unten über der Tastatur (Kai 13.12.2026), nicht oben unter dem Auswahlmenü.
            if dictation.listening || polishing {
                DictationStrip(dictation: dictation, polishing: polishing, onDone: finishDictation) { dictation.cancel() }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Rectangle().fill(p.separator).frame(height: 0.5)
            FormatBar(state: editor, onSpark: startDictation, onCheck: runCheck, checking: checking).background(p.page)
        }
        .background(p.page.ignoresSafeArea())
        .swipeBack(close)
        .onAppear(perform: load)
        .onChange(of: focused) { f in if let f { focus = f } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { add(urls) }
        }
        .sheet(isPresented: Binding(get: { check != nil }, set: { if !$0 { check = nil } })) {
            if let c = check {
                CheckSheet(check: c, open: openFixes,
                           take: { f in editor.replace(f.from, f.to); openFixes.removeAll { $0 == f } },
                           takeAll: { for f in openFixes { editor.replace(f.from, f.to) }; openFixes = []; check = nil },
                           close: { check = nil })
                    .environment(\.palette, p)
                    .presentationDetents([.medium, .large])
            }
        }
        .confirmationDialog("Mail schließen?", isPresented: $asking, titleVisibility: .visible) {
            Button("Als Entwurf speichern") { app.saveDraft(draft); app.closeCompose() }
            Button("Verwerfen", role: .destructive) { app.closeCompose() }
            Button("Weiter schreiben", role: .cancel) {}
        }
    }

    // ---------------------------------------------------------------- Teile

    private func field<Extra: View>(_ label: String, _ value: Binding<String>, _ f: Field,
                                    @ViewBuilder extra: () -> Extra) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label).font(Fonts.ui(14)).foregroundColor(p.text3).frame(width: 58, alignment: .leading)
                if f == .subject {
                    input(value, f)
                } else {
                    recipients(value, f)
                }
                extra()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            // Kai 17.12.2026 (wie Android f249de2): Tipp auf „An“, „Betreff“ oder irgendwo in die Zeile
            // setzt den Cursor ins Feld.
            .contentShape(Rectangle())
            .onTapGesture { focused = f }
            Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 16)
        }
    }

    /// Empfänger als dezente Namens-Chips (Kai 13.12.2026: „die komplette Adresse ausblenden, der Name reicht“).
    /// Antippen zeigt die Adresse und „Entfernen“. Getippt wird dahinter weiter; Komma oder Vorschlag macht
    /// daraus einen Chip.
    private func recipients(_ value: Binding<String>, _ f: Field) -> some View {
        let parts = splitRecipients(value.wrappedValue)
        let trimmed = value.wrappedValue.trimmingCharacters(in: .whitespaces)
        let open = !parts.isEmpty && !(trimmed.hasSuffix(",") || trimmed.hasSuffix(";"))
        let chips = open ? Array(parts.dropLast()) : parts
        let typing = open ? (parts.last ?? "") : ""
        func build(_ list: [String], _ t: String) -> String {
            list.joined(separator: ", ") + (list.isEmpty ? "" : ", ") + t
        }
        // Kai 14.12.2026: Löschtaste im leeren Feld markiert den letzten Empfänger, nochmal löschen entfernt ihn.
        // Ein unsichtbares Zeichen vorn im Feld verrät, dass im leeren Feld gelöscht wurde.
        let zw = "\u{200B}"
        let typed = Binding<String>(get: { zw + typing }, set: { new in
            if !new.hasPrefix(zw) && typing.isEmpty && new.isEmpty {
                guard !chips.isEmpty else { return }
                if markedLast == f {
                    markedLast = nil
                    withAnimation(Motion.spec) { value.wrappedValue = build(Array(chips.dropLast()), "") }
                } else {
                    markedLast = f
                }
                return
            }
            markedLast = nil
            value.wrappedValue = build(chips, new.replacingOccurrences(of: zw, with: ""))
        })
        return FlowLayout(spacing: 6) {
            ForEach(chips.indices, id: \.self) { i in
                let who = recipientParts(chips[i])
                Menu {
                    Text(who.1)
                    Button("Entfernen", role: .destructive) {
                        var rest = chips
                        rest.remove(at: i)
                        withAnimation(Motion.spec) { value.wrappedValue = build(rest, typing) }
                    }
                } label: {
                    let marked = markedLast == f && i == chips.count - 1
                    Text(who.0).font(Fonts.ui(14.5)).foregroundColor(marked ? .white : p.text).lineLimit(1)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(Capsule().fill(marked ? p.link : p.text.opacity(0.07)))
                }
            }
            input(typed, f).frame(minWidth: 90)
        }
        .padding(.vertical, 4)
    }

    private func input(_ value: Binding<String>, _ f: Field) -> some View {
                TextField("", text: value)
                    .font(Fonts.ui(15.5))
                    .foregroundColor(p.text)
                    .textInputAutocapitalization(f == .subject ? .sentences : .never)
                    .autocorrectionDisabled(f != .subject)
                    .keyboardType(f == .subject ? .default : .emailAddress)
                    .focused($focused, equals: f)
                    .submitLabel(.next)
                    .onChange(of: value.wrappedValue) { v in if f != .subject { suggest(v.replacingOccurrences(of: "\u{200B}", with: "")) } }
    }

    @ViewBuilder
    private func suggestionList(_ f: Field) -> some View {
        if focus == f && focused == f && !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions.prefix(6), id: \.self) { s in
                    Button { pick(s, for: f) } label: {
                        T(s, size: 14.5, color: p.text, lines: 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 84).padding(.vertical, 9)
                    }
                    .buttonStyle(FullTap())
                }
            }
            .background(p.surface)
        }
    }

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(attachments.enumerated()), id: \.offset) { i, a in
                    HStack(spacing: 6) {
                        Image(systemName: "doc").font(.system(size: 13)).foregroundColor(p.text2)
                        T(a.name, size: 13, lines: 1).frame(maxWidth: 160)
                        T(a.sizeLabel, size: 12, color: p.text3)
                        Button { withAnimation(Motion.spec) { _ = attachments.remove(at: i) } } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundColor(p.text3)
                        }
                        .accessibilityLabel("Anhang entfernen")
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(p.surface))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    /// Der Verlauf steht unten als schmale Zeile; Antippen zeigt ihn in einem eigenen Blatt.
    private var history: some View {
        Button { showHistory = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "text.quote").font(.system(size: 12))
                Text(box.draft.historyLabel.isEmpty ? "Verlauf anzeigen" : box.draft.historyLabel).font(Fonts.ui(13)).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(p.text3)
            .padding(.horizontal, 16).frame(height: 40)
            .background(p.surface.opacity(0.6))
        }
        .buttonStyle(FullTap())
        .sheet(isPresented: $showHistory) {
            ScrollView {
                Text(box.draft.historyText)
                    .font(Fonts.ui(14)).foregroundColor(p.text2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .background(p.card.ignoresSafeArea())
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // ---------------------------------------------------------------- Ablauf

    private func load() {
        guard !loaded else { return }
        loaded = true
        let d = box.draft
        to = Self.chipped(d.to); cc = Self.chipped(d.cc); bcc = Self.chipped(d.bcc); subject = d.subject; text = d.body; html = d.bodyHtml
        attachments = d.attachments
        showCc = !d.cc.isEmpty || !d.bcc.isEmpty
        Task { laterOptions = (await AppCore.quiet("Später") { $0.sendLaterOptions() }) ?? [] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if d.to.isEmpty { focused = .to } else if d.subject.isEmpty { focused = .subject }
        }
    }

    /// Rechtschreibung und Zeichensetzung prüfen (Kai 14.12.2026): nur der eigene Text, das Zitat bleibt außen vor.
    private func runCheck() {
        checking = true
        let body = text
        Task {
            do {
                let c = try await AppCore.run { try $0.checkText(text: body) }
                openFixes = c.fixes
                check = c
            } catch {
                app.show(error.text)
            }
            checking = false
        }
    }

    private func startDictation() {
        if dictation.listening { finishDictation(); return }
        Task {
            if let problem = await dictation.start() { app.show(problem) }
        }
    }

    /// Gehörtes an die KI, die daraus einen sauberen Text macht; der kommt oben in den Editor.
    private func finishDictation() {
        let spoken = dictation.stop()
        guard !spoken.isEmpty else { return }
        withAnimation(Motion.spec) { polishing = true }
        let original = box.draft.originalId
        Task {
            let answer = await AppCore.quiet("Diktat") { try $0.aiDictation(originalId: original, spoken: spoken) }
            let clean = (answer?.text ?? spoken).trimmingCharacters(in: .whitespacesAndNewlines)
            editor.prepend(textToEditorHtml(clean) + "<br><br>")
            if let note = answer?.note, !note.isEmpty { app.show(note) }
            withAnimation(Motion.spec) { polishing = false }
        }
    }

    private func close() {
        focused = nil
        // Kai 13.12.2026: nur fragen, wenn etwas geändert wurde und überhaupt etwas drinsteht.
        let filled = !(to + cc + bcc + subject + text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
        if changed && filled { asking = true } else { app.closeCompose() }
    }

    /// Vorschläge zum letzten (noch unfertigen) Empfänger in der Zeile.
    private func suggest(_ value: String) {
        let last = value.split(separator: ",", omittingEmptySubsequences: false).last
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard last.count >= 2 else { suggestions = []; return }
        Task {
            let found = await AppCore.quiet("Adressen") { $0.suggestContacts(query: last) } ?? []
            suggestions = found.filter { $0.caseInsensitiveCompare(last) != .orderedSame }
        }
    }

    private func pick(_ address: String, for f: Field) {
        func merge(_ v: String) -> String {
            var parts = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if !parts.isEmpty { parts.removeLast() }
            parts.append(address)
            return parts.joined(separator: ", ") + ", "
        }
        switch f {
        case .to: to = merge(to)
        case .cc: cc = merge(cc)
        case .bcc: bcc = merge(bcc)
        default: break
        }
        suggestions = []
    }

    /// Gewählte Dateien in den eigenen Bereich kopieren, damit der Kern sie später noch lesen darf.
    private func add(_ urls: [URL]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anhang-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for url in urls {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let target = dir.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: url, to: target)
                let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
                let label = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                attachments.append(DraftAttachment(name: url.lastPathComponent, path: target.path,
                                                   originalIndex: -1, sizeLabel: label))
            } catch {
                app.show("Datei ließ sich nicht anhängen")
            }
        }
    }
}


/// Empfänger aufteilen: Komma oder Semikolon, aber nicht in "…" oder <…>.
func splitRecipients(_ value: String) -> [String] {
    var out: [String] = []
    var cur = ""
    var quote = false, angle = false
    for c in value {
        switch c {
        case "\"": quote.toggle(); cur.append(c)
        case "<": angle = true; cur.append(c)
        case ">": angle = false; cur.append(c)
        default:
            if (c == "," || c == ";") && !quote && !angle {
                out.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""
            } else {
                cur.append(c)
            }
        }
    }
    out.append(cur.trimmingCharacters(in: .whitespaces))
    return out.filter { !$0.isEmpty }
}

/// „Anna Schmidt <anna@x.de>“ → („Anna Schmidt“, „anna@x.de“); ohne Namen bleibt die Adresse.
func recipientParts(_ entry: String) -> (String, String) {
    let t = entry.trimmingCharacters(in: .whitespaces)
    if let lt = t.lastIndex(of: "<"), t.hasSuffix(">") {
        let email = String(t[t.index(after: lt)..<t.index(before: t.endIndex)]).trimmingCharacters(in: .whitespaces)
        let name = String(t[..<lt]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        return (name.isEmpty ? email : name, email)
    }
    return (t, t)
}

/// Einfacher Fließumbruch: Kinder nebeneinander, bei Platzmangel in die nächste Zeile; das letzte Kind
/// (das Eingabefeld) nimmt den Rest der Zeile.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: max(height, 34))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for item in row.items {
                let w = item.width
                subviews[item.index].place(at: CGPoint(x: x, y: y + (row.height - item.height) / 2),
                                           proposal: ProposedViewSize(width: w, height: item.height))
                x += w + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Item { let index: Int; var width: CGFloat; let height: CGFloat }
    private struct Row { var items: [Item] = []; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        var x: CGFloat = 0
        for (i, sub) in subviews.enumerated() {
            let last = i == subviews.count - 1
            let size = sub.sizeThatFits(.unspecified)
            var w = min(size.width, width)
            if last { w = max(90, min(size.width, width)) }
            if x > 0 && x + w > width {
                rows.append(Row())
                x = 0
            }
            if last { w = max(w, width - x) }
            rows[rows.count - 1].items.append(Item(index: i, width: w, height: size.height))
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            x += w + spacing
        }
        return rows
    }
}

/// Ergebnis der Rechtschreibprüfung: jede Korrektur einzeln übernehmen oder alle auf einmal.
private struct CheckSheet: View {
    let check: TextCheck
    let open: [TextFix]
    let take: (TextFix) -> Void
    let takeAll: () -> Void
    let close: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                T(open.isEmpty ? "Alles in Ordnung" : "Rechtschreibung", size: 18, weight: .semibold)
                Spacer()
                if open.count > 1 {
                    Button(action: takeAll) { T("Alle übernehmen", size: 15, color: p.link, weight: .medium) }
                        .buttonStyle(FullTap()).padding(.trailing, 12)
                }
                Button(action: close) { T("Fertig", size: 15, color: p.text2) }.buttonStyle(FullTap())
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if open.isEmpty {
                        T(check.fixes.isEmpty ? "Keine Fehler gefunden." : "Alle Korrekturen sind übernommen.", size: 14.5, color: p.text2)
                            .padding(.vertical, 6)
                    }
                    ForEach(Array(open.enumerated()), id: \.offset) { _, f in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.from).font(Fonts.ui(14.5)).foregroundColor(p.danger).strikethrough().lineLimit(2)
                                T(f.to, size: 14.5, color: p.success, weight: .medium, lines: 2)
                                if !f.why.isEmpty { T(f.why, size: 12, color: p.text3, lines: 1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button { take(f) } label: {
                                T("Übernehmen", size: 13.5, color: p.link).padding(.horizontal, 8).padding(.vertical, 8)
                            }
                            .buttonStyle(FullTap())
                        }
                        .padding(.vertical, 7)
                        Rectangle().fill(p.separator).frame(height: 0.5)
                    }
                    if !check.note.isEmpty { T(check.note, size: 12, color: p.text3, lines: 4).padding(.top, 10) }
                }
                .padding(.horizontal, 18).padding(.bottom, 20)
            }
        }
        .background(p.card.ignoresSafeArea())
    }
}
