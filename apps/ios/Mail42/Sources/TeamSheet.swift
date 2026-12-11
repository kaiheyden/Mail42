import SwiftUI

/// Bearbeitung und Kategorie für eine oder mehrere Mails (Sammelpostfächer wie info@, wie Android).
/// Beides liegt am Server als Schlüsselwort, alle im Team sehen dasselbe.
struct TeamSheet: View {
    let ids: [Int64]
    let done: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var names: [String] = []
    @State private var fresh = ""

    var body: some View {
        let rows = app.rows.filter { ids.contains($0.id) }
        let states = Set(rows.map { "\($0.workState)" })
        let current = states.count == 1 ? rows.first?.workState : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                T("Bearbeitung und Kategorie", size: 19, weight: .semibold)
                Spacer()
                Button("Schließen", action: done).font(Fonts.ui(14)).foregroundColor(p.text)
            }
            .padding(.top, 20).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Caps("Bearbeitung").padding(.leading, 8).padding(.bottom, 4)
                    choice("Ich übernehme", "In Arbeit, mit deinem Namen", "hand.raised", current == .inProgress) { pick(.inProgress) }
                    choice("Erledigt", "Für alle als fertig markiert", "checkmark.circle", current == .done) { pick(.done) }
                    choice("Wieder offen", "Stand und Namen entfernen", "circle", current == .open) { pick(.open) }
                    Caps("Kategorie").padding(.leading, 8).padding(.top, 16).padding(.bottom, 4)
                    ForEach(names, id: \.self) { name in
                        let has = !rows.isEmpty && rows.allSatisfy { r in r.categories.contains { $0.name == name } }
                        let color = rows.flatMap(\.categories).first { $0.name == name }?.color
                        Button { setCategory(name, !has) } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(has ? p.accent : Color.clear)
                                    Circle().stroke(has ? p.accent : p.text3, lineWidth: 1.5)
                                    if has { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(p.onAccent) }
                                }
                                .frame(width: 22, height: 22)
                                if let color { Circle().fill(Color(hex: color)).frame(width: 10, height: 10) }
                                T(name, size: 15)
                                Spacer()
                            }
                            .padding(.horizontal, 8).padding(.vertical, 11)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Neue Kategorie, z. B. Angebot", text: $fresh)
                            .font(Fonts.ui(15)).foregroundColor(p.text)
                            .padding(.horizontal, 12).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
                            .onChange(of: fresh) { v in if v.count > 40 { fresh = String(v.prefix(40)) } }
                        let name = fresh.trimmingCharacters(in: .whitespaces)
                        Button { setCategory(name, true) } label: {
                            Image(systemName: "plus").foregroundColor(name.isEmpty ? p.text3 : p.onAccent)
                                .frame(width: 44, height: 44).background(Circle().fill(name.isEmpty ? p.surface : p.accent))
                        }
                        .disabled(name.isEmpty)
                        .accessibilityLabel("Anlegen")
                    }
                    .padding(.top, 6)
                }
                .padding(.bottom, 30)
            }
        }
        .padding(.horizontal, 18)
        .background(p.card.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .task { names = (await AppCore.quiet("Kategorien") { try $0.categoryNames() }) ?? [] }
    }

    private func choice(_ title: String, _ hint: String, _ icon: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 19)).foregroundColor(on ? p.brand : p.text2).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    T(title, size: 15, weight: on ? .semibold : .regular)
                    T(hint, size: 12.5, color: p.text3)
                }
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? p.selection : Color.clear))
        }
    }

    private func pick(_ state: WorkState) {
        done()
        let ids = ids
        Task {
            do {
                let msg = try await AppCore.run { try $0.setWorkState(messageIds: ids, state: state) }
                if !msg.isEmpty { app.show(msg) }
            } catch { app.show(error.text.isEmpty ? "Bearbeitungsstand ging nicht" : error.text) }
            app.endSelection()
            await app.refreshNow()
        }
    }

    private func setCategory(_ name: String, _ on: Bool) {
        done()
        let ids = ids
        Task {
            do { try await AppCore.run { try $0.setCategory(messageIds: ids, name: name, on: on) } }
            catch { app.show(error.text.isEmpty ? "Kategorie ging nicht" : error.text) }
            await app.refreshNow()
        }
    }
}

/// Einstellungen › Konten: Name im Team (erscheint bei „In Arbeit · Name“ für die Kollegen).
struct TeamNameSettings: View {
    @Environment(\.palette) private var p
    @State private var name = ""
    @State private var loaded = ""

    var body: some View {
        SettingsGroup(title: "Sammelpostfächer") {
            VStack(alignment: .leading, spacing: 8) {
                T("Dein Name im Team", size: 15)
                TextField("z. B. Kai", text: $name)
                    .font(Fonts.ui(15)).foregroundColor(p.text)
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
                    .submitLabel(.done)
                    .onSubmit { save() }
                T("Steht bei Mails, die du übernimmst („In Arbeit · Name“). Alle mit Zugriff auf das Postfach sehen es.", size: 12.5, color: p.text3)
            }
            .padding(16)
        }
        .task {
            name = (await AppCore.quiet("Name im Team") { $0.teamName() }) ?? ""
            loaded = name
        }
        .onDisappear { save() }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n == loaded { return }
        loaded = n
        Task { await AppCore.quiet("Name im Team") { try $0.setTeamName(name: n) } }
    }
}
