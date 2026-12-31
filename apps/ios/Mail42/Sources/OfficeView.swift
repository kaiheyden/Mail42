import SwiftUI
import WebKit

/// Word, Excel, PowerPoint, OpenDocument, RTF, CSV und Text direkt in Mail42 lesen (Kai 15.12., wie Android).
/// Der Kern macht daraus eine ruhige HTML-Seite ohne Skripte; angezeigt ohne JavaScript und ohne Netz.
struct OfficeDoc: Identifiable {
    let id = UUID()
    let name: String
    let html: String
    let file: URL
}

enum Office {
    /// Leer = keine eigene Ansicht, dann bleibt es bei der iPhone-Vorschau.
    static func kind(_ name: String, _ mime: String) async -> String {
        (await AppCore.quiet("Office") { $0.officeKind(name: name, mime: mime) }) ?? ""
    }

    static func open(messageId: Int64, index: UInt32, name: String, dark: Bool) async throws -> OfficeDoc {
        let html = try await AppCore.run { try $0.officeHtml(messageId: messageId, index: index, dark: dark) }
        let file = try await AttachmentFiles.file(messageId: messageId, index: index)
        return OfficeDoc(name: name, html: html, file: file)
    }
}

struct OfficeView: View {
    let doc: OfficeDoc
    let close: () -> Void
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40)
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Schließen")
                T(doc.name, size: 15, color: .white, weight: .semibold, lines: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ShareLink(item: doc.file) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 17)).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Öffnen mit …")
                Button { saving = true } label: {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 17)).frame(width: 40, height: 40)
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Speichern")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(hex: "#18181B").ignoresSafeArea(edges: .top))
            OfficeWeb(html: doc.html)
                .ignoresSafeArea(edges: .bottom)
        }
        .sheet(isPresented: $saving) {
            SaveToFiles(url: doc.file) { saving = false }
        }
    }
}

/// WKWebView nur zum Lesen: kein JavaScript, keine Adresse (also kein Nachladen), Zoomen mit zwei Fingern.
private struct OfficeWeb: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.minimumZoomScale = 1
        web.scrollView.maximumZoomScale = 6
        web.loadHTMLString(html, baseURL: nil)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}

/// „In Dateien sichern“: der Ordner-Dialog des iPhone, die Datei wird kopiert.
private struct SaveToFiles: UIViewControllerRepresentable {
    let url: URL
    let done: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done() }
    }
}
