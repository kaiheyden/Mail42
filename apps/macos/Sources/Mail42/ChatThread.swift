import AppKit
import SwiftUI

/// Eine Warnung, leise in einer Zeile. Ein Klick zeigt den ganzen Satz (wie auf Android).
struct WarningLine: View {
    let text: String
    let action: String?
    let palette: Palette
    let onAction: () -> Void
    @State private var full = false

    var body: some View {
        let p = palette
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundColor(p.danger.opacity(0.8))
            Text(text).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                .lineLimit(full ? 6 : 1).fixedSize(horizontal: false, vertical: full)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action: onAction) {
                    Text(action).font(Fonts.ui(12.5, .semibold)).foregroundColor(p.accent)
                        .padding(.horizontal, 6).padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Diese Adresse gehört zu dir; Mails von ihr warnen nicht mehr")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { full.toggle() } }
        .help(full ? "" : text)
    }
}

/// Antwort-Bausteine der KI unter der Mail: drei kurze Varianten, ein Klick öffnet die fertige Antwort.
/// Liest die KI nicht von selbst mit, gibt es erst einen Knopf zum Holen.
struct ReplyOptionsBar: View {
    @ObservedObject var model: ReaderModel
    let palette: Palette

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            Rectangle().fill(p.separator).frame(height: 1)
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 12)).foregroundColor(p.brand)
                Text("Antwort-Bausteine").font(Fonts.ui(12.5)).foregroundColor(p.textTertiary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let list = model.replyOptions {
                            ForEach(Array(list.enumerated()), id: \.offset) { _, o in
                                pill(o.label, p) {
                                    guard let id = model.detail?.id else { return }
                                    Task { await AppModel.shared.replyWithOption(messageId: id, text: o.text) }
                                }
                                .help(o.text)
                            }
                        } else if model.optionsBusy {
                            Text("Deep Thought überlegt …").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                        } else {
                            pill("Vorschläge holen", p) { model.loadReplyOptions() }
                        }
                    }
                }
            }
            .padding(.horizontal, 48).padding(.vertical, 10)
        }
        .background(p.background)
    }

    private func pill(_ title: String, _ p: Palette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Fonts.ui(12.5)).foregroundColor(p.textPrimary)
                .padding(.horizontal, 12).frame(height: 28)
                .overlay(Capsule().stroke(p.separator))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Mailkette als Chat: eigene Nachrichten rechts in der Akzentfarbe, andere links grau mit Namen,
/// Datumstrenner dazwischen, die neueste unten. Lange Nachrichten zeigen erst den Anfang, „mehr“ klappt
/// sie auf. Doppelklick auf eine Blase öffnet die Mail im Original. Gesendet wird eine normale Mail.
struct ChatThreadView: View {
    let chat: ChatView
    @ObservedObject var model: ReaderModel
    let palette: Palette
    @State private var text = ""
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 4) {
                        ForEach(Array(chat.bubbles.enumerated()), id: \.offset) { n, b in
                            if !b.dayLabel.isEmpty {
                                Text(b.dayLabel).font(Fonts.ui(11.5, .medium)).foregroundColor(p.textTertiary)
                                    .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 4)
                            }
                            let prev = n > 0 ? chat.bubbles[n - 1] : nil
                            let showName = !b.mine && (prev == nil || prev!.who != b.who || !b.dayLabel.isEmpty)
                            ChatBubbleView(text: b.text, full: b.full, more: b.more, mine: b.mine,
                                           name: showName ? b.who : nil, time: b.timeLabel, palette: p) {
                                open(b.messageId)
                            }
                        }
                        ForEach(Array(model.pending.enumerated()), id: \.offset) { _, t in
                            ChatBubbleView(text: t, full: t, more: false, mine: true, name: nil, time: "wird gesendet …", palette: p) {}
                        }
                        Color.clear.frame(height: 1).id("ende")
                    }
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 36).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { proxy.scrollTo("ende", anchor: .bottom) }
                .onChange(of: model.pending.count) { _ in withAnimation { proxy.scrollTo("ende", anchor: .bottom) } }
            }
            input(p)
        }
    }

    private func open(_ id: Int64) {
        guard id != 0 else { return }
        if id == model.detail?.id { model.original = true } else { AppModel.shared.navigate("everything", select: id) }
    }

    private func input(_ p: Palette) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            HStack(alignment: .center, spacing: 4) {
                TextField("Antworten …", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(Fonts.ui(14)).lineLimit(1...6)
                    .focused($focused)
                    .padding(.vertical, 10)
                    .onSubmit { send(edit: false) }
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    IconButton(icon: "arrow.up.left.and.arrow.down.right", tip: "Als Mail bearbeiten", palette: p) { send(edit: true) }
                }
                IconButton(icon: "mic", tip: "Diktieren (Diktierfunktion des Mac)", palette: p) {
                    focused = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
                    }
                }
            }
            .padding(.leading, 16).padding(.trailing, 6)
            .frame(minHeight: 40)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(p.separator))
            let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button { send(edit: false) } label: {
                Image(systemName: "paperplane.fill").font(.system(size: 14))
                    .foregroundColor(empty ? p.textTertiary : p.onAccent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(empty ? p.surface : p.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(empty || busy)
            .help("Senden: wird eine normale Mail mit Anrede, Signatur und Verlauf")
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, 36).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(p.list)
    }

    private func send(edit: Bool) {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, !busy else { return }
        busy = true
        let replyTo = chat.replyTo
        Task {
            let sent = await AppModel.shared.chatReply(replyTo: replyTo, text: said, edit: edit)
            if sent { model.pending.append(said) }
            if sent || edit { text = "" }
            busy = false
        }
    }
}

private struct ChatBubbleView: View {
    let text: String
    let full: String
    let more: Bool
    let mine: Bool
    let name: String?
    let time: String
    let palette: Palette
    let onOpen: () -> Void
    @State private var open = false

    var body: some View {
        let p = palette
        let color = mine ? p.onAccent : p.textPrimary
        VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            if let name, !name.isEmpty {
                Text(name).font(Fonts.ui(12, .semibold)).foregroundColor(p.textSecondary).padding(.leading, 12)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(open ? full : text).font(Fonts.ui(14)).foregroundColor(color).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    if more {
                        Text(open ? "weniger" : "mehr").font(Fonts.ui(12, .semibold)).foregroundColor(mine ? p.onAccent : p.accent)
                    }
                    if !time.isEmpty { Text(time).font(Fonts.ui(10.5)).foregroundColor(color.opacity(0.6)) }
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background(UnevenBubble(mine: mine).fill(mine ? p.accent : p.surface))
            .frame(maxWidth: 440, alignment: mine ? .trailing : .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onOpen() }
            .onTapGesture { if more { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } }
            .help("Doppelklick: Mail im Original öffnen")
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.top, name != nil ? 6 : 0)
    }
}

/// Sprechblase mit einer kleineren Ecke unten auf der Seite des Schreibenden.
private struct UnevenBubble: Shape {
    let mine: Bool
    func path(in r: CGRect) -> Path {
        let big: CGFloat = 18, small: CGFloat = 5
        let bl = mine ? big : small, br = mine ? small : big
        var p = Path()
        p.move(to: CGPoint(x: r.minX + big, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - big, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - big, y: r.minY + big), radius: big, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        p.addArc(center: CGPoint(x: r.maxX - br, y: r.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + bl, y: r.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + big))
        p.addArc(center: CGPoint(x: r.minX + big, y: r.minY + big), radius: big, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}
