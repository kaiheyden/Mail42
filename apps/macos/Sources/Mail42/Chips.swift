import SwiftUI

/// Was ein Filter enthält, in einem kurzen grauen Satz.
private func chipHint(_ c: ListChip) -> String {
    var parts: [String] = []
    switch c.id {
    case "unread": parts.append("Ungelesene Mails")
    case "important": parts.append("Markiert oder wartet auf dich")
    case "werbung": parts.append("Newsletter und Werbung")
    default: break
    }
    if !c.senders.isEmpty { parts.append(c.senders.joined(separator: ", ")) }
    if !c.keywords.isEmpty && !c.builtin { parts.append("Betreff: " + c.keywords.joined(separator: ", ")) }
    if !c.excluded.isEmpty { parts.append("ohne " + c.excluded.joined(separator: ", ")) }
    return parts.joined(separator: " · ")
}

private func splitWords(_ text: String) -> [String] {
    text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// Filter oben bestimmen (wie Android): vordefinierte und eigene Filter zeigen oder ausblenden, verschieben,
/// eigene löschen und neue anlegen (Absender oder Domain, Stichwörter im Betreff). „Alle“ steht immer vorn.
/// Mit markierten Mails (`ids`) legt das Fenster gleich einen neuen Filter mit deren Absendern an.
struct ChipEditorView: View {
    @ObservedObject var model: MailListModel
    let ids: [Int64]
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var list: [ListChip] = []
    @State private var name = ""
    @State private var senders = ""
    @State private var keywords = ""
    @State private var adding = false
    @State private var tabFocus = true
    @State private var tabOther = true

    var body: some View {
        let p = app.palette
        let fromMails = Array(Set(model.items.filter { ids.contains($0.id) }.map(\.row.senderEmail))).sorted()
        VStack(alignment: .leading, spacing: 0) {
            Text(ids.isEmpty ? "Filter oben" : "Neuer Filter").font(Fonts.ui(17, .semibold)).foregroundColor(p.textPrimary)
            if ids.isEmpty {
                Text("„Alle“ steht immer vorn. Die anderen kannst du zeigen, ausblenden und verschieben.")
                    .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).padding(.top, 4)
                ScrollView {
                    VStack(spacing: 0) {
                        // Kai, 13.12.2026: auch Fokus und Sonstige lassen sich ausblenden, nur „Alle“ bleibt.
                        tabRow("Fokus", hint: "Ohne Newsletter und Werbung", on: $tabFocus, p)
                        Rectangle().fill(p.separator).frame(height: 1)
                        tabRow("Sonstige", hint: "Newsletter und Werbung", on: $tabOther, p)
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                            Rectangle().fill(p.separator).frame(height: 1)
                            row(i, c, p)
                        }
                    }
                }
                .frame(maxHeight: 300)
                .padding(.top, 10)
            }
            if !adding {
                Button { adding = true } label: {
                    Label("Eigenen Filter anlegen", systemImage: "plus").font(Fonts.ui(13)).foregroundColor(p.link)
                }
                .buttonStyle(.plain).padding(.top, 12)
            } else {
                if ids.isEmpty { Rectangle().fill(p.separator).frame(height: 1).padding(.top, 12) }
                field("Name, z. B. Amazon", $name, p)
                if !fromMails.isEmpty {
                    Text("Absender der markierten Mails kommen hinein: " + fromMails.joined(separator: ", "))
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).padding(.top, 10)
                        .fixedSize(horizontal: false, vertical: true)
                }
                field("Absender oder Domain, z. B. amazon.de", $senders, p)
                field("Stichwörter im Betreff (mit Komma)", $keywords, p)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Fertig") { finish() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(22)
        .frame(width: 460)
        .background(p.background)
        .onAppear {
            list = model.chips
            tabFocus = model.tabFocus
            tabOther = model.tabOther
            adding = !ids.isEmpty
        }
    }

    private func tabRow(_ title: String, hint: String, on: Binding<Bool>, _ p: Palette) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary).lineLimit(1)
                Text(hint).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: on).toggleStyle(SlimSwitchStyle()).labelsHidden().padding(.leading, 4)
        }
        .frame(minHeight: 44)
    }

    private func row(_ i: Int, _ c: ListChip, _ p: Palette) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary).lineLimit(1)
                let hint = chipHint(c)
                if !hint.isEmpty { Text(hint).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            small("chevron.up", enabled: i > 0, p) { list.swapAt(i, i - 1) }.help("Nach vorn")
            small("chevron.down", enabled: i < list.count - 1, p) { list.swapAt(i, i + 1) }.help("Nach hinten")
            if !c.builtin {
                small("trash", enabled: true, p) { list.removeAll { $0.id == c.id } }.help("Löschen")
            }
            Toggle("", isOn: Binding(get: { c.visible }, set: { on in
                if let k = list.firstIndex(where: { $0.id == c.id }) { list[k].visible = on }
            }))
            .toggleStyle(SlimSwitchStyle()).labelsHidden()
            .padding(.leading, 4)
        }
        .frame(minHeight: 44)
    }

    private func small(_ icon: String, enabled: Bool, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .foregroundColor(enabled ? p.textSecondary : p.textTertiary.opacity(0.3))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
    }

    private func field(_ label: String, _ value: Binding<String>, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            TextField("", text: value).textFieldStyle(.roundedBorder)
        }
        .padding(.top, 10)
    }

    private func finish() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let changed = ids.isEmpty && list != model.chips
        let newList = list
        let s = splitWords(senders), k = splitWords(keywords).map { $0.lowercased() }
        let marked = ids
        let tabs = (tabFocus, tabOther)
        let tabsChanged = ids.isEmpty && (tabFocus != model.tabFocus || tabOther != model.tabOther)
        dismiss()
        Task {
            if tabsChanged { await model.setTabs(focus: tabs.0, other: tabs.1) }
            if changed { await model.saveChips(newList) }
            if adding && !trimmed.isEmpty { await model.addChip(name: trimmed, senders: s, keywords: k, ids: marked) }
        }
    }
}
