import PDFKit
import QuickLook
import SwiftUI

/// Alle Anhänge auf einen Blick (wie Android unter „Mehr“): Suche, Bilder und PDFs mit Vorschau,
/// Antippen zeigt die Datei, „Zur Mail“ öffnet die Mail dazu.
struct AttachmentsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var list: [AttachmentEntry] = []
    @State private var loading = true
    @State private var preview: URL?
    @State private var office: OfficeDoc?

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: "Anhänge", onBack: { app.back() })
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(p.text3)
                TextField("Name, Absender oder Betreff", text: $query).font(Fonts.ui(15)).foregroundColor(p.text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
            .padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !loading && list.isEmpty {
                        T(query.isEmpty ? "Noch keine Anhänge." : "Nichts gefunden.", size: 14, color: p.text3).padding(18)
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { _, a in row(a) }
                }
                .padding(.bottom, 40)
            }
        }
        .background(p.page.ignoresSafeArea())
        .quickLookPreview($preview)
        .fullScreenCover(item: $office) { d in OfficeView(doc: d) { office = nil } }
        .task(id: query) { await load() }
        .swipeBack { app.back() }
    }

    private func row(_ a: AttachmentEntry) -> some View {
        Button { open(a) } label: {
            HStack(spacing: 12) {
                AttachmentThumb(messageId: a.messageId, index: a.index, name: a.name, mimeType: a.mimeType)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    T(a.name, size: 14.5, weight: .medium, lines: 1)
                    T([a.sender, a.dateLabel, a.sizeLabel].filter { !$0.isEmpty }.joined(separator: " · "), size: 12.5, color: p.text2, lines: 1)
                    if !a.subject.isEmpty { T(a.subject, size: 12.5, color: p.text3, lines: 1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .contextMenu {
            Button { app.go(.reader(a.messageId)) } label: { Label("Zur Mail", systemImage: "envelope") }
        }
    }

    private func load() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        if Task.isCancelled { return }
        list = (await AppCore.quiet("Anhänge") { try $0.attachmentOverview(search: q.isEmpty ? nil : q) }) ?? []
        loading = false
    }

    private func open(_ a: AttachmentEntry) {
        Task {
            do {
                let kind = await Office.kind(a.name, a.mimeType)
                if !kind.isEmpty {
                    office = try await Office.open(messageId: a.messageId, index: a.index, name: a.name, dark: p.dark)
                } else {
                    preview = try await AttachmentFiles.file(messageId: a.messageId, index: a.index)
                }
            }
            catch { app.show(error.text) }
        }
    }
}

/// Anhang als Datei ablegen (für Vorschau, Teilen, Sichern). Gleiche Datei wird nur einmal geschrieben.
enum AttachmentFiles {
    static func file(messageId: Int64, index: UInt32) async throws -> URL {
        let a = try await AppCore.run { try $0.attachment(messageId: messageId, index: index) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Anhaenge/\(messageId)-\(index)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = a.name.replacingOccurrences(of: "/", with: "_")
        let url = dir.appendingPathComponent(safe.isEmpty ? "anhang" : safe)
        if !FileManager.default.fileExists(atPath: url.path) { try a.data.write(to: url) }
        return url
    }
}

/// Vorschau eines Anhangs: Bilder klein, PDFs mit der ersten Seite, sonst ein Symbol.
struct AttachmentThumb: View {
    let messageId: Int64
    let index: UInt32
    let name: String
    let mimeType: String
    @Environment(\.palette) private var p
    @State private var image: UIImage?

    private var isImage: Bool { mimeType.hasPrefix("image/") }
    private var isPdf: Bool { mimeType == "application/pdf" || name.lowercased().hasSuffix(".pdf") }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(p.surface)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: isImage ? "photo" : (isPdf ? "doc.richtext" : (name.lowercased().hasSuffix(".zip") ? "doc.zipper" : "doc")))
                    .font(.system(size: 22)).foregroundColor(p.text2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: "\(messageId)-\(index)") {
            guard isImage || isPdf, image == nil else { return }
            guard let url = try? await AttachmentFiles.file(messageId: messageId, index: index) else { return }
            let pdf = isPdf
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                if pdf {
                    guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
                    return page.thumbnail(of: CGSize(width: 360, height: 480), for: .cropBox)
                }
                guard let img = UIImage(contentsOfFile: url.path) else { return nil }
                return img.preparingThumbnail(of: CGSize(width: 360, height: 360)) ?? img
            }.value
        }
    }
}
