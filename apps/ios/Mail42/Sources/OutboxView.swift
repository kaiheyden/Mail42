import SwiftUI

/// Postausgang wie auf Android: was noch nicht raus ist, mit Fehler, „Jetzt senden“, „Bearbeiten“, „Löschen“.
struct OutboxView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    /// true = Bereich „Geplant“ (Später senden), false = Postausgang (Bedenkzeit und Fehlgeschlagenes).
    var planned = false

    private var entries: [OutboxEntry] { planned ? app.plannedMails : app.waitingMails }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: planned ? "Geplant" : "Postausgang", onBack: { app.back() })
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if entries.isEmpty {
                        T(planned ? "Keine geplanten Mails. Mit „···“ › „Später senden“ beim Schreiben landet eine Mail hier."
                                  : "Der Postausgang ist leer. Alles, was du gesendet hast, ist verschickt und liegt in „Gesendet“.", size: 14, color: p.text2)
                            .padding(.top, 8)
                    } else {
                        T(planned ? "Diese Mails gehen zur geplanten Zeit raus." : "Diese Mails sind noch nicht verschickt.", size: 14, color: p.text2)
                    }
                    ForEach(entries, id: \.id) { e in entry(e) }
                }
                .padding(.horizontal, 16).padding(.bottom, 40)
            }
            .refreshable { await app.loadOutbox() }
        }
        .background(p.page.ignoresSafeArea())
        .task { await app.loadOutbox() }
        .swipeBack { app.back() }
    }

    private func entry(_ e: OutboxEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            T("An " + (e.to.isEmpty ? "(kein Empfänger)" : e.to), size: 15.5, weight: .semibold, lines: 2)
            T(e.subject.isEmpty ? "(Ohne Betreff)" : e.subject, size: 14, lines: 2).padding(.top, 2)
            if !e.error.isEmpty {
                T("Ging nicht raus: " + e.error, size: 14, color: p.danger).padding(.top, 8)
                T("Nächster Versuch " + e.dueLabel.prefix(1).lowercased() + String(e.dueLabel.dropFirst()) + ".", size: 12.5, color: p.text3).padding(.top, 2)
            } else {
                T("Wird gesendet: " + e.dueLabel, size: 14, color: p.text2).padding(.top, 8)
            }
            HStack(spacing: 4) {
                action("Jetzt senden", p.brand) {
                    Task {
                        await AppCore.quiet("Jetzt senden") { try $0.sendOutboxNow(id: e.id) }
                        await app.sendDue()
                        await app.loadOutbox()
                    }
                }
                action("Bearbeiten", p.link) {
                    Task {
                        do {
                            let d = try await AppCore.run { try $0.cancelOutbox(id: e.id) }
                            await app.loadOutbox()
                            app.go(.compose(DraftBox(d)))
                        } catch { app.show("Die Mail ist schon unterwegs") }
                    }
                }
                action("Löschen", p.danger) {
                    Task {
                        do {
                            _ = try await AppCore.run { try $0.cancelOutbox(id: e.id) }
                            await app.loadOutbox()
                            app.show("Aus dem Postausgang gelöscht")
                        } catch { app.show("Die Mail ist schon unterwegs") }
                    }
                }
            }
            .padding(.top, 8).padding(.leading, -8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.card))
    }

    private func action(_ text: String, _ color: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(text).font(Fonts.ui(14, .semibold)).foregroundColor(color).padding(.horizontal, 8).padding(.vertical, 10)
        }
    }
}
