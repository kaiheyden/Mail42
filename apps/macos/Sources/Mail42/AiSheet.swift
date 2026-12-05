import AppKit
import SwiftUI

/// Zusammenfassung oder Antwortvorschlag der KI zu einer Mail, wie unter Windows. Das Fenster geht sofort auf
/// und zeigt, dass gerechnet wird. Ein Antwortvorschlag lässt sich in ein Antwortfenster übernehmen.
struct AiSheet: View {
    let messageId: Int64
    let reply: Bool
    @EnvironmentObject var app: AppModel
    @State private var answer: AiAnswer?
    @State private var error: String?

    var body: some View {
        let p = app.modePalette
        DialogFrame(title: reply ? "Antwortvorschlag" : "Zusammenfassung", width: 580,
                    primary: reply ? "In Antwort übernehmen" : "Kopieren", primaryEnabled: answer != nil, cancel: "Schließen",
                    onPrimary: take, onCancel: { app.sheet = nil }) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    if let answer {
                        Text(answer.text).font(Fonts.ui(14)).foregroundColor(p.textPrimary).lineSpacing(5)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(answer.note.isEmpty ? "Von: \(answer.source). Bitte vor dem Verwenden prüfen." : answer.note)
                            .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                    } else if let error {
                        Text(error).font(Fonts.ui(13.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Deep Thought denkt nach …").font(Fonts.ui(13.5)).foregroundColor(p.textSecondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            .frame(maxHeight: 460)
        }
        .task { await ask() }
    }

    private func ask() async {
        let id = messageId, wantReply = reply
        do {
            answer = try await AppCore.run { wantReply ? try $0.aiReply(messageId: id) : try $0.aiSummary(messageId: id) }
        } catch {
            Log.write("KI: \(error.text)")
            self.error = error.text
        }
    }

    private func take() {
        guard let text = answer?.text else { return }
        app.sheet = nil
        if reply {
            Task { await app.replyWithText(messageId: messageId, text: text) }
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            app.showMessage("Zusammenfassung kopiert")
        }
    }
}
