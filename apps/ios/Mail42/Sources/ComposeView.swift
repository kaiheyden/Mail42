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
    @State private var attachments: [DraftAttachment] = []
    @State private var showCc = false
    @State private var focus: Field? = nil
    @State private var suggestions: [String] = []
    @State private var picking = false
    @State private var asking = false
    @State private var showHistory = false
    @State private var loaded = false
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
        d.to = to; d.cc = cc; d.bcc = bcc
        d.subject = subject; d.body = text; d.bodyHtml = html
        d.attachments = attachments
        return d
    }

    private var changed: Bool {
        let d = box.draft
        return d.to != to || d.cc != cc || d.bcc != bcc || d.subject != subject || d.body != text
            || d.bodyHtml != html
            || d.attachments.count != attachments.count
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: title, onBack: close) {
                Button { picking = true } label: {
                    Image(systemName: "paperclip").font(.system(size: 18)).foregroundColor(p.text)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Anhang")
                Button { app.send(draft) } label: {
                    Image(systemName: "paperplane.fill").font(.system(size: 17))
                        .foregroundColor(to.trimmingCharacters(in: .whitespaces).isEmpty ? p.text3 : p.link)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(to.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Senden")
            }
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
                FormatBar(state: editor)
                Rectangle().fill(p.separator).frame(height: 0.5).padding(.horizontal, 16)
                RichEditor(state: editor,
                           initialHtml: box.draft.bodyHtml.isEmpty ? textToEditorHtml(box.draft.body) : box.draft.bodyHtml,
                           textColor: p.text, linkColor: p.link) { h, t in
                    html = h
                    text = t
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !box.draft.historyText.isEmpty { history }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .background(p.page.ignoresSafeArea())
        .swipeBack(close)
        .onAppear(perform: load)
        .onChange(of: focused) { f in if let f { focus = f } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { add(urls) }
        }
        .confirmationDialog("Mail nicht gesendet", isPresented: $asking, titleVisibility: .visible) {
            Button("Als Entwurf sichern") { app.saveDraft(draft); app.closeCompose() }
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
                TextField("", text: value)
                    .font(Fonts.ui(15.5))
                    .foregroundColor(p.text)
                    .textInputAutocapitalization(f == .subject ? .sentences : .never)
                    .autocorrectionDisabled(f != .subject)
                    .keyboardType(f == .subject ? .default : .emailAddress)
                    .focused($focused, equals: f)
                    .submitLabel(.next)
                    .onChange(of: value.wrappedValue) { v in if f != .subject { suggest(v) } }
                extra()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            Rectangle().fill(p.separator).frame(height: 0.5).padding(.leading, 16)
        }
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
        to = d.to; cc = d.cc; bcc = d.bcc; subject = d.subject; text = d.body; html = d.bodyHtml
        attachments = d.attachments
        showCc = !d.cc.isEmpty || !d.bcc.isEmpty
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if d.to.isEmpty { focused = .to } else if d.subject.isEmpty { focused = .subject }
        }
    }

    private func close() {
        focused = nil
        if changed { asking = true } else { app.closeCompose() }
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
