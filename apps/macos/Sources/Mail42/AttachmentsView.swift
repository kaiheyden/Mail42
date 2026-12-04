import SwiftUI

/// Alle Anhänge auf einen Blick, wie unter Windows: Dateiname, von wem, aus welcher Mail, wie groß und wann.
/// Ein Klick öffnet den Anhang (PDFs im eingebauten Betrachter), daneben Sichern und „Zur Mail“.
struct AttachmentsView: View {
    @EnvironmentObject var app: AppModel
    @State private var all: [AttachmentEntry] = []
    @State private var kind = "all"
    @State private var search = ""
    @State private var failure: String?
    @State private var loaded = false

    private static let kinds: [(String, String)] = [
        ("all", "Alle"), ("pdf", "PDF"), ("image", "Bilder"), ("document", "Dokumente"), ("other", "Sonstiges"),
    ]

    private var shown: [AttachmentEntry] { kind == "all" ? all : all.filter { $0.kind == kind } }

    var body: some View {
        let p = app.palette
        let rows = shown
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text("Anhänge").font(Fonts.ui(22, .semibold)).foregroundColor(p.textPrimary)
                Text(rows.count == 1 ? "1 Datei" : "\(rows.count) Dateien").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
            }
            HStack(spacing: 6) {
                ForEach(Self.kinds, id: \.0) { item in
                    let key = item.0, title = item.1
                    let active = key == kind
                    Button { kind = key } label: {
                        Text(title).font(Fonts.ui(12, active ? .semibold : .regular))
                            .foregroundColor(active ? p.textPrimary : p.textSecondary)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(Capsule().fill(active ? p.surfaceStrong : p.list))
                            .overlay(Capsule().stroke(p.separator))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                TextField("Anhänge finden, z. B. „letzte Rechnung von PayPal“", text: $search)
                    .textFieldStyle(.plain).font(Fonts.ui(13))
                    .padding(.horizontal, 12).frame(width: 320, height: 30)
                    .background(Capsule().fill(p.surface))
            }
            ZStack(alignment: .top) {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, entry in
                            AttachmentEntryRow(entry: entry, palette: p)
                            Rectangle().fill(p.separator).frame(height: 1).opacity(0.6)
                        }
                    }
                }
                if let failure {
                    Text("Die Anhänge ließen sich nicht laden: \(failure)").font(Fonts.ui(14)).foregroundColor(p.textSecondary).padding(.top, 60)
                } else if loaded && rows.isEmpty {
                    Text(search.trimmingCharacters(in: .whitespaces).isEmpty ? "Hier erscheinen die Anhänge deiner Mails." : "Keine Treffer")
                        .font(Fonts.ui(14)).foregroundColor(p.textSecondary).padding(.top, 60)
                }
            }
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 0, trailing: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.list)
        .task(id: search) {
            // Kurz warten, solange noch getippt wird.
            if !search.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            if Task.isCancelled { return }
            let text = search.trimmingCharacters(in: .whitespaces)
            do {
                // Mit Suchtext versteht der Kern Alltagssprache („Fotos von Anna“, „pdf Angebot“), wie auf Android.
                let entries = try await AppCore.run { e in
                    try (text.isEmpty ? e.attachmentOverview(search: nil) : e.findAttachments(query: text))
                }
                if Task.isCancelled { return }
                all = entries
                failure = nil
            } catch {
                Log.write("Anhang-Übersicht: \(error.text)")
                failure = error.text
            }
            loaded = true
        }
    }
}

private struct AttachmentEntryRow: View {
    let entry: AttachmentEntry
    let palette: Palette
    @State private var hover = false

    private var icon: String {
        switch entry.kind {
        case "pdf": return "doc.richtext"
        case "image": return "photo"
        case "document": return "doc.text"
        default: return "paperclip"
        }
    }

    var body: some View {
        let p = palette
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 20)).foregroundColor(p.textSecondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1).truncationMode(.middle)
                Text("\(entry.sender)  ·  \(entry.subject)").font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.dateLabel).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                Text(entry.sizeLabel).font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            }
            HStack(spacing: 2) {
                IconButton(icon: "eye", tip: entry.kind == "pdf" ? "In Mail42 ansehen" : "Öffnen", palette: p) { open() }
                IconButton(icon: "square.and.arrow.down", tip: "Sichern unter …", palette: p) {
                    Task { await ReaderModel.saveAttachment(messageId: entry.messageId, index: Int(entry.index), name: entry.name) }
                }
                IconButton(icon: "envelope", tip: "Zur Mail", palette: p) {
                    AppModel.shared.navigate("everything", select: entry.messageId)
                }
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? p.rowHover : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { open() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.name), \(entry.sender), \(entry.subject)")
    }

    private func open() {
        Task { await ReaderModel.openAttachment(messageId: entry.messageId, index: Int(entry.index), name: entry.name, mimeType: entry.mimeType) }
    }
}
