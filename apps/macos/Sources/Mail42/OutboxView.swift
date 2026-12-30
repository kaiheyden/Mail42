import SwiftUI

/// Geplante Mails, wie unter Windows: was wann rausgeht. Jede Mail lässt sich sofort senden oder zum Ändern zurückholen.
struct OutboxView: View {
    @EnvironmentObject var app: AppModel
    @State private var entries: [OutboxEntry] = []
    @State private var loaded = false

    var body: some View {
        let p = app.palette
        VStack(alignment: .leading, spacing: 10) {
            Text("Geplant").font(Fonts.ui(22, .semibold)).foregroundColor(p.textPrimary)
            Text("Diese Mails gehen zum gewählten Zeitpunkt raus, solange Mail42 läuft. Ist Mail42 dann geschlossen, gehen sie beim nächsten Start raus.")
                .font(Fonts.ui(13)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            ZStack(alignment: .top) {
                ScrollView(.vertical) {
                    // Kai 30.12.2026 (wie Android): Geplant = „Später senden“ ohne Fehler; Gescheitertes steht
                    // getrennt darunter als Postausgang.
                    let planned = entries.filter { $0.error.isEmpty }
                    let failed = entries.filter { !$0.error.isEmpty }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(planned, id: \.id) { entry in
                            OutboxRow(entry: entry, palette: p)
                            Rectangle().fill(p.separator).frame(height: 1).opacity(0.6)
                        }
                        if !failed.isEmpty {
                            Text("POSTAUSGANG · NICHT VERSCHICKT").font(Fonts.ui(11, .semibold)).tracking(0.8)
                                .foregroundColor(p.textTertiary).padding(.top, 18).padding(.bottom, 4)
                            ForEach(failed, id: \.id) { entry in
                                OutboxRow(entry: entry, palette: p)
                                Rectangle().fill(p.separator).frame(height: 1).opacity(0.6)
                            }
                        }
                    }
                }
                if loaded && entries.isEmpty {
                    Text("Nichts geplant").font(Fonts.ui(14)).foregroundColor(p.textSecondary).padding(.top, 60)
                }
            }
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 0, trailing: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.list)
        .task(id: app.outboxVersion) {
            entries = ((try? await AppCore.run { $0.outbox() }) ?? []).filter { !$0.undo }
            loaded = true
        }
    }
}

private struct OutboxRow: View {
    let entry: OutboxEntry
    let palette: Palette
    @State private var busy = false

    var body: some View {
        let p = palette
        HStack(spacing: 14) {
            Image(systemName: "timer").font(.system(size: 20)).foregroundColor(p.textSecondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.subject).font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                Text("An: \(entry.to)  ·  \(entry.dueLabel)").font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).lineLimit(1)
                if !entry.error.isEmpty {
                    Text("Letzter Versuch gescheitert: \(entry.error)").font(Fonts.ui(12)).foregroundColor(p.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button("Jetzt senden") { run { id in
                try await AppCore.run { try $0.sendOutboxNow(id: id) }
                await AppModel.shared.sendDue()
            } }
            .buttonStyle(SoftButtonStyle(palette: p))
            Button("Zurückholen und ändern") { run { id in await AppModel.shared.reopenFromOutbox(id) } }
                .buttonStyle(SoftButtonStyle(palette: p))
        }
        .disabled(busy)
        .padding(.horizontal, 4).padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.subject), \(entry.to), \(entry.dueLabel)")
    }

    private func run(_ work: @escaping (Int64) async throws -> Void) {
        let id = entry.id
        busy = true
        Task {
            do {
                try await work(id)
            } catch {
                Log.write("Geplant: \(error.text)")
                AppModel.shared.showMessage(error.text)
            }
            busy = false
            AppModel.shared.outboxVersion += 1
        }
    }
}
