import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Lesebereich: Werkzeugleiste, Kopf mit Absender, Anhänge, Warnungen und die Mail selbst.
/// Die Werkzeugleiste gilt für die geöffnete Mail oder für alle ausgewählten.
struct ReaderView: View {
    @ObservedObject var model: ReaderModel
    let palette: Palette
    let inWindow: Bool
    let moveTargets: [SidebarItem]
    @EnvironmentObject var app: AppModel
    /// Mail, bei der die Adressen per Klick eingeblendet sind.
    @State private var addressesFor: Int64?
    /// Stufe des Mailkopfs: 0 = zu („Absender · an dich + 2“), 1 = Empfänger mit Namen, 2 = mit Adressen.
    @State private var headLevel = 0
    @State private var headFor: Int64 = 0
    /// Höhe der Mail im eingebetteten Browser. Kopf, Anhänge und Mail rollen gemeinsam (Kai, 20.12.2026:
    /// über dem Kopf ließ sich nicht rollen, bei Lesebereich unten blieb für die Mail kaum Platz).
    @State private var webHeight: CGFloat = 400

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            if model.mode != .empty {
                toolbar(p)
                Rectangle().fill(p.separator).frame(height: 1)
            }
            switch model.mode {
            case .empty:
                VStack(spacing: 10) {
                    Image(systemName: "envelope").font(.system(size: 40, weight: .light)).foregroundColor(p.textTertiary)
                    Text("Keine Nachricht ausgewählt").font(Fonts.ui(14)).foregroundColor(p.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .multi:
                VStack(spacing: 8) {
                    Image(systemName: "square.stack").font(.system(size: 40, weight: .light)).foregroundColor(p.textTertiary)
                    Text("\(model.multiCount) Mails ausgewählt").font(Fonts.ui(18, .semibold)).foregroundColor(p.textPrimary)
                    Text("Die Knöpfe oben gelten für alle ausgewählten Mails.").font(Fonts.ui(13)).foregroundColor(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .message:
                message(p)
                    .id(model.shownId)
                    .onChange(of: model.shownId) { _ in webHeight = 400 }
                    .transition(.opacity.animation(.easeOut(duration: 0.14)))
            }
        }
        .background(p.background)
    }

    // ---------- Werkzeugleiste ----------

    private func toolbar(_ p: Palette) -> some View {
        // Kai, 16.12.2026: Beim Ein- und Ausklappen der Seitenleiste ruckelten die Knöpfe, und die Beschriftungen
        // wurden abgeschnitten („A…“). Jetzt passt die Leiste entweder ganz mit Beschriftung hinein, oder sie
        // zeigt nur Symbole. Nichts wird mehr gequetscht, und die Leiste läuft nicht mit der Animation mit.
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                toolRow(p, labels: true).fixedSize()
                toolRow(p, labels: false).fixedSize()
                toolRow(p, labels: false)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .clipped()
        .transaction { $0.animation = nil }
    }

    @ViewBuilder
    private func toolRow(_ p: Palette, labels: Bool) -> some View {
            HStack(spacing: 2) {
                if model.mode == .message {
                    ToolButton(icon: "arrowshape.turn.up.left", label: "Antworten", showLabel: labels, tip: "Antworten (⌘R)", palette: p) { model.onAction?("reply") }
                    ToolButton(icon: "arrowshape.turn.up.left.2", label: "Allen antworten", showLabel: labels, tip: "Allen antworten (⇧⌘R)", palette: p) { model.onAction?("reply-all") }
                    ToolButton(icon: "arrowshape.turn.up.right", label: "Weiterleiten", showLabel: labels, tip: "Weiterleiten (⇧⌘F)", palette: p) { model.onAction?("forward") }
                    divider(p)
                }
                ToolButton(icon: "archivebox", label: "Archivieren", showLabel: labels, tip: "Archivieren (⌃⌘A)", palette: p) { model.onAction?("archive") }
                ToolButton(icon: "trash", label: "Löschen", showLabel: labels, tip: "Löschen (⌫)", palette: p) { model.onAction?("delete") }
                if !moveTargets.isEmpty {
                    Menu {
                        ForEach(moveTargets, id: \.key) { t in
                            Button(String(repeating: "    ", count: Int(t.depth)) + t.title) { model.onAction?("move:" + t.key) }
                        }
                    } label: {
                        ToolLabel(icon: "folder", label: "Verschieben", showLabel: labels, palette: p)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("In einen Ordner verschieben")
                }
                divider(p)
                ToolButton(icon: model.unread ? "envelope.open" : "envelope.badge", label: model.unread ? "Gelesen" : "Ungelesen", showLabel: labels,
                           tip: model.unread ? "Als gelesen markieren (⇧⌘U)" : "Als ungelesen markieren (⇧⌘U)", palette: p) { model.onAction?("toggle-read") }
                ToolButton(icon: model.flagged ? "flag.fill" : "flag", label: model.flagged ? "Markiert" : "Markieren", showLabel: labels,
                           tip: model.flagged ? "Markierung entfernen (⇧⌘L)" : "Markieren (⇧⌘L)", palette: p,
                           iconColor: model.flagged ? p.flag : nil) { model.onAction?("toggle-flag") }
                if model.mode == .message && !inWindow {
                    let pinned = model.row?.pinned == true
                    ToolButton(icon: pinned ? "pin.fill" : "pin", label: pinned ? "Angeheftet" : "Anheften", showLabel: labels,
                               tip: pinned ? "Lösen" : "Anheften: bleibt oben in der Liste", palette: p,
                               iconColor: pinned ? p.link : nil) { model.onAction?("toggle-pin") }
                }
                if model.mode == .message, let d = model.detail, model.chat != nil || model.tidy != nil || !d.cleanDocument.isEmpty {
                    let alt = model.chat != nil ? "Als Chat" : model.tidy != nil ? "Aufbereitet" : "Aufgeräumt"
                    ToolButton(icon: model.original ? "text.bubble" : "doc.plaintext", label: model.original ? alt : "Original", showLabel: labels,
                               tip: model.original ? "Wieder \(alt.lowercased()) anzeigen" : "Die Mail so zeigen, wie sie geschickt wurde", palette: p,
                               iconColor: model.original ? nil : Color(hex: "#E86F00")) {
                        withAnimation(.easeOut(duration: 0.15)) { model.original.toggle() }
                    }
                }
                if model.mode == .message {
                    ToolButton(icon: "calendar.badge.plus", label: "Termin", showLabel: labels,
                               tip: "Aus dieser Mail einen Termin machen (das Datum im Text wird erkannt)", palette: p) { Task { await model.eventFromMessage() } }
                    ToolButton(icon: "doc.badge.plus", label: "Auftrag", showLabel: labels,
                               tip: "Aus dieser Mail einen Auftrag machen (für den Leitstand oder ES Office)", palette: p) { Task { await model.orderFromMessage() } }
                    ToolButton(icon: "printer", label: "Drucken", showLabel: labels, tip: "Drucken (⌘P)", palette: p) { Task { await model.print() } }
                }
            }
    }

    private func divider(_ p: Palette) -> some View {
        Rectangle().fill(p.separator).frame(width: 1, height: 20).padding(.horizontal, 8)
    }

    // ---------- Die Mail ----------

    @ViewBuilder
    private func message(_ p: Palette) -> some View {
        if let d = model.detail {
            if model.chat != nil && !model.original {
                messageBody(d, p)
            } else {
                ScrollView(.vertical) {
                    messageBody(d, p).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else if let error = model.error {
            Text(error).font(Fonts.ui(13)).foregroundColor(p.danger).padding(48)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func messageBody(_ d: MessageDetail, _ p: Palette) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                // Kopf: Betreff, Absender, Empfänger, Datum
                VStack(alignment: .leading, spacing: 16) {
                    Text(d.subject).font(Fonts.ui(24, .semibold)).foregroundColor(p.textPrimary)
                        .lineSpacing(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let c = model.chat, !model.original {
                        Text(c.title.isEmpty ? "Chat" : "Chat mit \(c.title)").font(Fonts.ui(13)).foregroundColor(p.textTertiary).lineLimit(1)
                    } else {
                        head(d, p)
                    }
                    if let g = model.gist, model.tidy == nil || model.original {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "sparkles").font(.system(size: 13)).foregroundColor(p.brand).padding(.top, 1)
                            Text("Worum geht's: \(g)").font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.aiBackground))
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(EdgeInsets(top: 28, leading: 48, bottom: 14, trailing: 48))

                if !d.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(d.attachments.enumerated()), id: \.offset) { i, a in
                                AttachmentChip(attachment: a, palette: p,
                                               open: { Task { await model.openAttachment(i) } },
                                               save: { Task { await model.saveAttachment(i) } })
                            }
                            if d.attachments.count > 1 {
                                Button { Task { await model.saveAllAttachments() } } label: {
                                    Label("Alle speichern", systemImage: "square.and.arrow.down.on.square")
                                        .font(Fonts.ui(12.5)).foregroundColor(p.textPrimary)
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .overlay(Capsule().stroke(p.separator))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("Alle Anhänge in einen Ordner sichern")
                            }
                        }
                        .padding(.bottom, 4)
                    }
                    .padding(.horizontal, 48).padding(.bottom, 12)
                    FiledLine(messageId: d.id, palette: p)
                        .padding(.horizontal, 48).padding(.top, -6).padding(.bottom, 8)
                    // Bilder gleich als Vorschau; ein Klick öffnet sie groß.
                    if !model.pictures.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(model.pictures.enumerated()), id: \.offset) { n, pic in
                                    Button {
                                        AppModel.shared.imageViewer = ImageViewerState(messageId: d.id, pictures: model.pictures, current: n)
                                    } label: {
                                        Image(nsImage: pic.image).resizable().aspectRatio(contentMode: .fill)
                                            .frame(width: thumbWidth(pic.image), height: 150).clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.separator))
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(pic.name)
                                }
                            }
                            .padding(.bottom, 4)
                        }
                        .padding(.horizontal, 48).padding(.bottom, 14)
                    }
                }

                if let invite = d.invitation {
                    InvitationCard(invite: invite, model: model, palette: p)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 48).padding(.bottom, 12)
                }

                if let hint = d.eventHint {
                    EventHintBar(hint: hint, messageId: d.id, model: model, palette: p)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 48).padding(.bottom, 12)
                }

                if let contact = d.contactHint {
                    ContactHintBar(hint: contact, messageId: d.id, model: model, palette: p)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 48).padding(.bottom, 12)
                }

                notices(d, p).padding(.horizontal, 48).padding(.bottom, 10)

                if model.chat == nil && (model.tidy != nil || model.tidyBusy) {
                    // Leise Zeile über der Mail: aufbereitet oder Original, ein Klick wechselt.
                    Button {
                        withAnimation(.easeOut(duration: 0.3)) { model.original.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 11)).foregroundColor(p.brand)
                            if model.tidy == nil {
                                Text("Wird aufbereitet …").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                            } else {
                                // Kai, 14.12.2026: „Original zeigen“ übersah man leicht. Jetzt orange als kleine Pille.
                                Text(model.original ? "Original" : "Aufbereitet").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                                Text(model.original ? "Aufbereitet zeigen" : "Original zeigen")
                                    .font(Fonts.ui(12, .semibold)).foregroundColor(Color(hex: "#E86F00"))
                                    .padding(.horizontal, 9).padding(.vertical, 3)
                                    .background(Capsule().fill(Color(hex: "#FF8A1F").opacity(0.14)))
                                    .overlay(Capsule().stroke(Color(hex: "#FF8A1F").opacity(0.45), lineWidth: 0.8))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.tidy == nil)
                    .padding(.horizontal, 48).padding(.bottom, 8)
                }
                if let c = model.chat, !model.original {
                    ChatThreadView(chat: c, model: model, palette: p)
                } else if let t = model.tidy, !model.original {
                    TidyBody(tidy: t, palette: p, scrolls: false)
                    if app.settings.aiEnabled && !inWindow {
                        ReplyOptionsBar(model: model, palette: p)
                    }
                } else {
                    MailWebView(html: !model.original && !d.cleanDocument.isEmpty ? d.cleanDocument : d.htmlDocument,
                                background: NSColor(hex: p.raw.background),
                                onHeight: { h in if abs(h - webHeight) > 2 { webHeight = h } })
                        .frame(height: max(webHeight, 120))
                        .padding(.leading, 20)
                    if app.settings.aiEnabled && !inWindow {
                        ReplyOptionsBar(model: model, palette: p)
                    }
                }
            }
    }

    /// „Anna Schmidt <anna@…>“ wird zu „Anna Schmidt“. Ohne Namen bleibt nur die Adresse.
    static func nameOnly(_ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespaces)
        if let open = text.firstIndex(of: "<"), open > text.startIndex {
            let name = text[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if !name.isEmpty { return name }
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
    }

    /// Ruhiger Kopf: „Absender · an dich + 2“, Uhrzeit rechts. Klick zeigt die Empfänger mit Namen,
    /// ein zweiter Klick die Adressen.
    @ViewBuilder
    private func head(_ d: MessageDetail, _ p: Palette) -> some View {
        let level = headFor == d.id ? headLevel : 0
        let own = model.ownEmails
        let mail: (String) -> String = { a in
            let t = a.split(separator: "<").last.map(String.init) ?? a
            return t.replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespaces).lowercased()
        }
        let short: (String) -> String = { a in
            if own.contains(mail(a)) { return "dir" }
            let n = Self.nameOnly(a)
            return n.contains("@") ? String(n.split(separator: "@").first ?? "") : n
        }
        let people = d.to + d.cc
        let first = people.first(where: { own.contains(mail($0)) }) ?? people.first
        let toLine = first.map { own.contains(mail($0)) ? "an dich" : "an \(short($0))" }.map { $0 + (people.count > 1 ? " + \(people.count - 1)" : "") } ?? ""
        let addresses = level == 2
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Color(hex: d.avatarColor))
                Text(d.initials).font(Fonts.ui(14, .semibold)).foregroundColor(.white)
            }
            .frame(width: 40, height: 40)
            .overlay(alignment: .bottomTrailing) {
                // Firmenlogo (BIMI), nur bei bestätigtem Absender und mit der Pro-Einstellung.
                if let logo = app.mail.logos[d.id] {
                    Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: 40, height: 40).background(Color.white)
                        .clipShape(Circle())
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(d.sender.isEmpty ? d.senderEmail : d.sender).font(Fonts.ui(CGFloat(app.lightTheme.typography.body), .medium))
                        .foregroundColor(p.textPrimary).lineLimit(1)
                    if level == 0 && !toLine.isEmpty {
                        Text("  ·  \(toLine)").font(Fonts.ui(13)).foregroundColor(p.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if d.flagged { Image(systemName: "flag.fill").font(.system(size: 11)).foregroundColor(p.flag).padding(.trailing, 6) }
                    Text(model.row?.dateLabel ?? d.dateLong).font(Fonts.ui(12.5)).foregroundColor(p.textTertiary).lineLimit(1)
                }
                if level > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        if addresses {
                            if !d.senderEmail.isEmpty { Text(d.senderEmail) }
                            if !d.to.isEmpty { Text("An  " + d.to.joined(separator: ", ")) }
                            if !d.cc.isEmpty { Text("Cc  " + d.cc.joined(separator: ", ")) }
                        } else {
                            if !d.to.isEmpty { Text("An  " + d.to.map(short).joined(separator: ", ")).lineLimit(2) }
                            if !d.cc.isEmpty { Text("Cc  " + d.cc.map(short).joined(separator: ", ")).lineLimit(2) }
                        }
                        Text(d.dateLong).foregroundColor(p.textTertiary)
                    }
                    .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                }
            }
            .frame(minHeight: 40, alignment: .top)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.18)) {
                if headFor != d.id { headFor = d.id; headLevel = 0 }
                headLevel = (headLevel + 1) % 3
            }
        }
        .help("Klick: Empfänger zeigen, noch ein Klick: Adressen")
    }

    private func recipients(_ d: MessageDetail, addresses: Bool) -> String {
        let show: (String) -> String = addresses ? { $0 } : Self.nameOnly
        let to = d.to.isEmpty ? "" : "An: " + d.to.map(show).joined(separator: ", ")
        let cc = d.cc.isEmpty ? "" : "   Kopie: " + d.cc.map(show).joined(separator: ", ")
        return to + cc + (to.isEmpty && cc.isEmpty ? "" : " · ") + d.dateLong
    }

    /// Warnungen vor Täuschung und der Hinweis zu Bildern aus dem Internet.
    @ViewBuilder
    private func notices(_ d: MessageDetail, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Warnungen leise in einer Zeile (Klick zeigt den ganzen Satz), wie auf Android.
            ForEach(d.warnings, id: \.self) { warning in
                let mine = warning.contains("wie eines deiner Konten") && !d.senderEmail.isEmpty
                WarningLine(text: warning, action: mine ? "Das bin ich" : nil, palette: p) {
                    Task { await model.addOwnAddress() }
                }
            }
            // Bilder: gesperrt (mit Angebot zum Laden) oder geladen, weil dem Absender vertraut wird.
            let blocked = d.remoteContentBlocked
            if blocked || (d.remoteContentLoaded && d.senderTrusted) {
                HStack(spacing: 8) {
                    Image(systemName: "shield").font(.system(size: 11)).foregroundColor(p.textTertiary)
                    Text(blocked ? "Bilder aus dem Internet wurden zu deinem Schutz nicht geladen." : "Bilder dieses Absenders werden immer geladen.")
                        .font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                    if blocked {
                        LinkButton(title: "Einmal laden", palette: p) { Task { await model.load(withImages: true) } }
                            .help("Lädt die Bilder dieser Mail. Der Absender kann dadurch sehen, dass du sie geöffnet hast.")
                    }
                    LinkButton(title: blocked ? "Von diesem Absender immer laden" : "Nicht mehr automatisch laden", palette: p) {
                        Task { await model.trustImages() }
                    }
                }
            }
            // Newsletter: abbestellen mit einem Klick (nutzt nur die Angaben des Absenders in den Kopfzeilen).
            let way = d.unsubscribe
            if way != UnsubscribeWay.none {
                HStack(spacing: 8) {
                    Image(systemName: "newspaper").font(.system(size: 11)).foregroundColor(p.textTertiary)
                    Text(way == .done ? "Von diesem Newsletter hast du dich abgemeldet." : "Das ist ein Newsletter.")
                        .font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                    if way == .oneClick || way == .mail || way == .web {
                        LinkButton(title: "Abmelden", palette: p) { Task { await model.unsubscribe() } }
                            .disabled(model.unsubscribing)
                            .help(way == .oneClick ? "Meldet dich direkt beim Absender ab."
                                  : way == .mail ? "Schickt dem Absender in deinem Namen eine Abmelde-Mail."
                                  : "Öffnet die Abmeldeseite des Absenders im Browser.")
                    }
                }
            }
        }
    }
}

/// Die Karte für eine Termineinladung: was, wann, wo, von wem, und die Antwort mit einem Klick.
private struct InvitationCard: View {
    let invite: Invitation
    @ObservedObject var model: ReaderModel
    let palette: Palette

    var body: some View {
        let p = palette
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "calendar").font(.system(size: 18)).foregroundColor(p.accent)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: p.raw.accent, alpha: 30.0 / 255)))
            VStack(alignment: .leading, spacing: 3) {
                Text(invite.title).font(Fonts.ui(15, .semibold)).foregroundColor(p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(invite.repeatLabel.isEmpty ? invite.whenLabel : "\(invite.whenLabel) · \(invite.repeatLabel)")
                    .font(Fonts.ui(13)).foregroundColor(p.textPrimary).fixedSize(horizontal: false, vertical: true)
                let place = [invite.location, invite.organizer.isEmpty ? "" : "Einladung von \(invite.organizer)"].filter { !$0.isEmpty }
                if !place.isEmpty {
                    Text(place.joined(separator: " · ")).font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !invite.conflicts.isEmpty {
                    Text("Zur selben Zeit: " + invite.conflicts.joined(separator: ", ")).font(Fonts.ui(12.5)).foregroundColor(p.danger)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                }
                if !invite.statusText.isEmpty {
                    Text(invite.statusText).font(Fonts.ui(12.5, .semibold)).foregroundColor(p.textPrimary).padding(.top, 4)
                }
                if invite.canAnswer || invite.canRemove || invite.eventId != 0 {
                    HStack(spacing: 8) {
                        if invite.canAnswer {
                            answer("Zusagen", .accept, chosen: invite.myStatus == "accepted", p)
                            answer("Vielleicht", .tentative, chosen: invite.myStatus == "tentative", p)
                            answer("Absagen", .decline, chosen: invite.myStatus == "declined", p)
                        }
                        if invite.canRemove { answer("Aus dem Kalender entfernen", .remove, chosen: false, p) }
                        if invite.eventId != 0 {
                            LinkButton(title: "Im Kalender zeigen", palette: p) { AppModel.shared.navigate("calendar") }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
    }

    private func answer(_ label: String, _ value: InviteAnswer, chosen: Bool, _ p: Palette) -> some View {
        Button { Task { await model.answerInvitation(value) } } label: {
            Text(label).font(Fonts.ui(13, chosen ? .semibold : .regular))
                .foregroundColor(chosen ? p.list : p.textPrimary)
                .padding(.horizontal, 14).frame(height: 30)
                .background(Capsule().fill(chosen ? p.textPrimary : p.list))
                .overlay(Capsule().stroke(chosen ? Color.clear : p.separator))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.answering)
    }
}

/// Die Mail handelt von einem Termin: eine schmale Leiste fragt, ob er in den Kalender soll (wie unter Windows).
/// Links, wann er wäre und ob da schon etwas steht; rechts „Eintragen“, „Anpassen“ und ein Kreuz.
/// Ist er eingetragen, bleibt nur ein ruhiger Hinweis mit „Öffnen“.
struct EventHintBar: View {
    let hint: EventHint
    let messageId: Int64
    @ObservedObject var model: ReaderModel
    let palette: Palette
    @State private var busy = false
    /// Mehr als ein Kalender: „In welchen Kalender?“ (Kai, 12.12.2026).
    @State private var choices: [CalendarInfo] = []

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 11) {
            // Die KI fragt direkt (Kai, 03.12.2026): „Termin gefunden. Soll ich ihn eintragen?“
            Image(systemName: hint.entered ? "checkmark" : "sparkles")
                .font(.system(size: 14))
                .foregroundColor(hint.entered ? p.textSecondary : p.accent)
            VStack(alignment: .leading, spacing: 2) {
                if hint.entered {
                    (Text(hint.headline).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                     + Text("  ·  " + hint.whenLabel).font(Fonts.ui(13)).foregroundColor(p.textSecondary))
                        .lineLimit(1).truncationMode(.tail)
                } else {
                    Text(hint.undated ? "Klingt nach einer Anfrage für einen Termin vor Ort. Soll ich einen Kalendereintrag anlegen?"
                         : "Termin gefunden. Soll ich ihn in deinen Kalender eintragen?")
                        .font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                        .lineLimit(1).truncationMode(.tail)
                    let conflict = !hint.conflict.isEmpty
                    let second = conflict ? hint.conflict : hint.undated && !hint.draft.location.isEmpty ? hint.draft.location : hint.headline
                    (Text(hint.whenLabel).foregroundColor(p.textSecondary)
                     + Text("  ·  " + second).foregroundColor(conflict ? p.danger : p.textTertiary))
                        .font(Fonts.ui(12))
                        .lineLimit(1).truncationMode(.tail)
                        .help(hint.quote.isEmpty ? "" : "„\(hint.quote)“")
                }
            }
            Spacer(minLength: 8)
            if hint.entered {
                pill("Öffnen", strong: false) { await open() }
            } else if hint.undated {
                // Ohne Datum gibt es nichts blind einzutragen: gleich den Termin-Dialog mit allem Erkannten öffnen.
                pill("Termin anlegen", strong: true) { await adjust() }
                pill("Nein", strong: false) { await dismiss() }
                    .help("Nicht eintragen und bei dieser Mail nicht mehr fragen")
            } else {
                pill("Ja, eintragen", strong: true) { await enter() }
                pill("Anpassen", strong: false) { await adjust() }
                    .help("Vor dem Eintragen Zeit, Titel oder Ort ändern")
                pill("Nein", strong: false) { await dismiss() }
                    .help("Nicht eintragen und bei dieser Mail nicht mehr fragen")
            }
        }
        if !choices.isEmpty {
            Text("In welchen Kalender?").font(Fonts.ui(12.5, .semibold)).foregroundColor(p.textSecondary)
                .padding(.leading, 25)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(choices, id: \.id) { c in
                    Button { let id = c.id; choices = []; run { await enter(in: id) } } label: {
                        HStack(spacing: 9) {
                            Circle().fill(Color(hex: c.color)).frame(width: 9, height: 9)
                            Text(c.name).font(Fonts.ui(13)).foregroundColor(p.textPrimary)
                            Text(c.source + (c.isDefault ? " · Standard" : "")).font(Fonts.ui(12)).foregroundColor(p.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                Button { choices = [] } label: {
                    Text("Abbrechen").font(Fonts.ui(12.5)).foregroundColor(p.link)
                        .padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 15)
        }
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 8))
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
    }

    private func pill(_ label: String, strong: Bool, _ work: @escaping () async -> Void) -> some View {
        let p = palette
        return Button { run(work) } label: {
            Text(label).font(Fonts.ui(12.5, strong ? .semibold : .regular))
                .foregroundColor(strong ? p.list : p.textPrimary)
                .padding(.horizontal, 13).frame(height: 28)
                .background(Capsule().fill(strong ? p.textPrimary : p.list))
                .overlay(Capsule().stroke(strong ? Color.clear : p.separator))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    /// Kein doppelter Termin durch Doppelklick: solange etwas läuft, sind die Knöpfe aus.
    private func run(_ work: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            await work()
            busy = false
        }
    }

    /// Mit mehreren beschreibbaren Kalendern erst fragen, in welchen; sonst gleich eintragen.
    private func enter() async {
        let found = (try? await AppCore.run { try $0.eventTargetCalendars() }) ?? []
        if found.count > 1 {
            choices = found
            return
        }
        await enter(in: 0)
    }

    private func enter(in calendar: Int64) async {
        let id = messageId
        do {
            _ = try await AppCore.run { try $0.enterEventHintIn(messageId: id, calendarId: calendar) }
            AppModel.shared.calendarVersion += 1
            await model.reload()
            await AppModel.shared.checkReminders()
        } catch {
            Log.write("Termin eintragen: \(error.text)")
            AppModel.shared.showMessage(error.text)
        }
    }

    private func adjust() async {
        let id = messageId
        let reader = model
        // Erst nach dem Speichern im Termin-Dialog verschwindet die Frage. Abbrechen lässt sie stehen.
        AppModel.shared.onEventSaved = {
            _ = await AppCore.quiet("Terminfrage ausblenden") { try $0.dismissEventHint(messageId: id) }
            await reader.reload()
            AppModel.shared.showToast("Termin im Kalender eingetragen")
        }
        AppModel.shared.sheet = .event(hint.draft)
    }

    private func open() async {
        await AppModel.shared.editEvent(hint.eventId)
        // Der Termin kann danach anders liegen oder gelöscht sein: beim Schließen neu nachsehen.
        let reader = model
        AppModel.shared.onEventSaved = { await reader.reload() }
    }

    private func dismiss() async {
        let id = messageId
        _ = await AppCore.quiet("Terminfrage ausblenden") { try $0.dismissEventHint(messageId: id) }
        await model.reload()
    }
}

/// Kai, 07.12.2026: Geht es um einen Termin, fragt die KI auch, ob der Absender als Kontakt soll.
/// „Ja, speichern“ legt ihn im Adressbuch von Mail42 an, „In Kontakte“ öffnet ihn als .vcf in der Kontakte-App,
/// „Als .vcf sichern“ legt die Datei ab.
struct ContactHintBar: View {
    let hint: ContactHint
    let messageId: Int64
    @ObservedObject var model: ReaderModel
    let palette: Palette
    @State private var busy = false

    var body: some View {
        let p = palette
        let saved = hint.savedId != 0
        HStack(spacing: 11) {
            Image(systemName: saved ? "checkmark" : "sparkles")
                .font(.system(size: 14))
                .foregroundColor(saved ? p.textSecondary : p.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(saved ? "Als Kontakt gespeichert" : "Soll ich den Absender als Kontakt anlegen?")
                    .font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary)
                    .lineLimit(1).truncationMode(.tail)
                let address = hint.contact.address.replacingOccurrences(of: "\n", with: ", ")
                (Text(hint.summary).foregroundColor(p.textSecondary)
                 + Text(address.isEmpty ? "" : "  ·  " + address).foregroundColor(p.textTertiary))
                    .font(Fonts.ui(12)).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if !saved {
                pill("Ja, speichern", strong: true) { await save() }
                pill("In Kontakte", strong: false) { await openInContacts() }
                    .help("Als .vcf in der Kontakte-App öffnen")
                pill("Nein", strong: false) { await dismiss() }
            } else {
                pill("In Kontakte", strong: false) { await openInContacts() }
                pill("Als .vcf sichern", strong: false) { await saveFile() }
            }
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 8))
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
    }

    private var fileName: String {
        let name = hint.summary.components(separatedBy: " · ").first ?? "Kontakt"
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "_")
        return (safe.isEmpty ? "Kontakt" : safe) + ".vcf"
    }

    private func pill(_ label: String, strong: Bool, _ work: @escaping () async -> Void) -> some View {
        let p = palette
        return Button {
            guard !busy else { return }
            busy = true
            Task { await work(); busy = false }
        } label: {
            Text(label).font(Fonts.ui(12.5, strong ? .semibold : .regular))
                .foregroundColor(strong ? p.list : p.textPrimary)
                .padding(.horizontal, 13).frame(height: 28)
                .background(Capsule().fill(strong ? p.textPrimary : p.list))
                .overlay(Capsule().stroke(strong ? Color.clear : p.separator))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func save() async {
        let id = messageId
        let contact = hint.contact
        do {
            _ = try await AppCore.run { try $0.saveContactHint(messageId: id, contact: contact) }
            await model.reload()
            AppModel.shared.showToast("Kontakt gespeichert")
        } catch {
            AppModel.shared.showMessage(error.text)
        }
    }

    private func dismiss() async {
        let id = messageId
        _ = await AppCore.quiet("Kontaktfrage ausblenden") { try $0.dismissContactHint(messageId: id) }
        await model.reload()
    }

    @MainActor private func openInContacts() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try hint.vcard.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
        } catch {
            AppModel.shared.showMessage("Die .vcf ließ sich nicht anlegen: \(error.localizedDescription)")
        }
    }

    @MainActor private func saveFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.vCard]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try hint.vcard.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            AppModel.shared.showMessage(error.localizedDescription)
        }
    }
}

struct LinkButton: View {
    let title: String
    let palette: Palette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(Fonts.ui(12)).foregroundColor(hover ? palette.textPrimary : palette.link)
                .padding(EdgeInsets(top: 1, leading: 6, bottom: 2, trailing: 6))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Anhang: Klick öffnet (PDF im eingebauten Betrachter), das Symbol daneben speichert.
struct AttachmentChip: View {
    let attachment: Attachment
    let palette: Palette
    let open: () -> Void
    let save: () -> Void
    @State private var hover = false

    var body: some View {
        let p = palette
        let pdf = ReaderModel.isPdf(attachment)
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: pdf ? "doc.richtext" : "doc").font(.system(size: 18)).foregroundColor(p.textSecondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(attachment.name).font(Fonts.ui(13, .semibold)).foregroundColor(p.textPrimary).lineLimit(1)
                            .frame(maxWidth: 260, alignment: .leading)
                        Text(attachment.sizeLabel).font(Fonts.ui(12)).foregroundColor(p.textSecondary)
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(pdf ? "Klick: ansehen" : "Klick: öffnen")
            Rectangle().fill(p.separator).frame(width: 1).padding(.vertical, 6)
            Button(action: save) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 13)).foregroundColor(p.textSecondary)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Speichern …")
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 10).fill(hover ? p.surface : p.background))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.separator))
        .onHover { hover = $0 }
        .accessibilityLabel("Anhang \(attachment.name)")
    }
}

/// Knopf der Werkzeugleiste: Symbol und Beschriftung.
struct ToolButton: View {
    let icon: String
    let label: String
    let showLabel: Bool
    let tip: String
    let palette: Palette
    var iconColor: Color?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ToolLabel(icon: icon, label: label, showLabel: showLabel, palette: palette, iconColor: iconColor)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? palette.hover : Color.clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(label)
    }
}

struct ToolLabel: View {
    let icon: String
    let label: String
    let showLabel: Bool
    let palette: Palette
    var iconColor: Color?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13)).foregroundColor(iconColor ?? palette.textSecondary)
            if showLabel {
                Text(label).font(Fonts.ui(12.5)).foregroundColor(palette.textSecondary).lineLimit(1).fixedSize()
            }
        }
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 10))
        .frame(height: 32)
        .contentShape(Rectangle())
    }
}

/// Die Mail selbst: eingebetteter Browser ohne Skripte. Links öffnen im Standardbrowser, nie im Lesebereich.
/// Das HTML kommt fertig aus dem Kern, mit Sicherheitsregeln (keine Inhalte aus dem Internet) und Dunkelmodus.
struct MailWebView: NSViewRepresentable {
    let html: String
    let background: NSColor
    /// Meldet die Höhe der Mail, damit sie mit Kopf und Anhängen in einem Stück rollt.
    var onHeight: ((CGFloat) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        // Tempo-Runde 3 (17.12.2026, wie Android MailWebPool): ein fertiges Browserfenster aus der Reserve,
        // mit gemeinsamer Einstellung statt bei jeder Mail neu aufgebaut.
        let view = MailWebPool.take()
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.underPageBackgroundColor = background
        context.coordinator.onHeight = onHeight
        let coordinator = context.coordinator
        (view as? MailWKWebView)?.onClick = { [weak view] in
            guard let view else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { coordinator.measure(view) }
        }
        return view
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        MailWebPool.giveBack(view)
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        view.underPageBackgroundColor = background
        context.coordinator.onHeight = onHeight
        if context.coordinator.html != html {
            context.coordinator.html = html
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var html = ""
        var onHeight: ((CGFloat) -> Void)?

        func measure(_ webView: WKWebView) {
            guard onHeight != nil else { return }
            webView.evaluateJavaScript(Self.heightJS,
                                       in: nil, in: .defaultClient) { [weak self] result in
                guard case .success(let value) = result else { return }
                let h = (value as? NSNumber)?.doubleValue ?? 0
                if h > 0 { self?.onHeight?(CGFloat(h) + 24) }
            }
        }

        /// Nach dem Laden (wie Android): Verlauf und lange Signatur hinter „···“ einklappen und zu breite
        /// Mails auf die Breite des Lesebereichs einpassen. Läuft im Bereich der App, nicht als Skript der Mail;
        /// Skripte aus der Mail bleiben aus.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(Self.foldJS, in: nil, in: .defaultClient) { _ in }
            webView.evaluateJavaScript(Self.fitJS, in: nil, in: .defaultClient) { _ in }
            measure(webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                webView.evaluateJavaScript(Self.fitJS, in: nil, in: .defaultClient) { _ in }
                self?.measure(webView)
            }
            // Bilder in der Mail laden etwas später und machen sie länger.
            for delay in [1.5, 4.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.measure(webView) }
            }
        }

        /// Höhe des Inhalts. Ist die Seite genau so hoch wie das Fenster (Mail mit „height: 100%“), zählt der
        /// Rahmen um die Mail, sonst würde sie nie kleiner.
        static let heightJS = """
        (function(){
          var d = document.documentElement, b = document.body;
          var h = Math.max(b ? b.scrollHeight : 0, d.scrollHeight);
          var w = document.querySelector('.m42-wrap');
          if (w && h <= window.innerHeight + 1) {
            var r = w.getBoundingClientRect();
            if (r.bottom > 0) h = Math.ceil(r.bottom + window.scrollY + 16);
          }
          return h;
        })()
        """

        static let fitJS = """
        (function(){
          var w = document.querySelector('.m42-wrap'); if (!w) return;
          w.style.zoom = 1;
          var avail = document.documentElement.clientWidth;
          var need = Math.max(w.scrollWidth, document.documentElement.scrollWidth);
          if (need > avail + 2) w.style.zoom = Math.max(0.35, avail / need);
        })();
        """

        static let foldJS = """
        (function(){
          if (window.__m42f) return; window.__m42f = 1;
          var w = document.querySelector('.m42-wrap'); if (!w || w.querySelector('details.m42-more')) return;
          function before(el){ var r = document.createRange(); r.setStart(w, 0); r.setEndBefore(el); return r.toString().replace(/\\s+/g,'').length; }
          // Kai 31.12.2026: Knopf mit Text statt „···“; das Aussehen kommt aus dem CSS des Kerns.
          function box(label){
            var d = document.createElement('details'); d.className = 'm42-more';
            var s = document.createElement('summary');
            s.innerHTML = '<span class="m42-c"></span><span class="m42-o">Ausblenden<span class="m42-v">▲</span></span>';
            s.firstChild.textContent = label;
            var v = document.createElement('span'); v.className = 'm42-v'; v.textContent = '▼'; s.firstChild.appendChild(v);
            d.appendChild(s); return d;
          }
          function fold(el){
            var d = box('Früheren Verlauf anzeigen');
            el.parentNode.insertBefore(d, el);
            var n = el; while (n) { var next = n.nextSibling; d.appendChild(n); n = next; }
          }
          var q = w.querySelector('.gmail_quote, blockquote[type="cite"], #divRplyFwdMsg, #appendonsend, .moz-cite-prefix, #mail-editor-reference-message-container, .yahoo_quoted, div[name="quote"], div[style*="border-top:solid #E1E1E1"], div[style*="border-top: solid #E1E1E1"], div[style*="border-top:solid #B5C4DF"], div[style*="border-top: solid #B5C4DF"]');
          if (q) {
            if (q.previousElementSibling && q.previousElementSibling.tagName == 'HR') q = q.previousElementSibling;
            if (before(q) > 0) fold(q);
          }
          var sig = w.querySelector('.gmail_signature, .moz-signature, [data-smartmail="gmail_signature"]');
          // Nur die Signatur selbst einklappen, nicht alles danach: bei Thunderbird steht eine Weiterleitung
          // unter der Signatur (Kai 30.12.2026: Inhalt und Download-Links fehlten).
          if (sig && !sig.closest('details') && sig.offsetHeight > 140 && before(sig) > 0) {
            var sd = box('Signatur anzeigen');
            sig.parentNode.insertBefore(sd, sig); sd.appendChild(sig);
          }
        })();
        """

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Nur das eigene Dokument darf hier laden. Ein Klick auf einen Link öffnet den Browser.
            if action.navigationType == .linkActivated, let url = action.request.url {
                if ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
                return
            }
            let scheme = action.request.url?.scheme?.lowercased() ?? "about"
            decisionHandler(scheme == "about" || scheme == "data" ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}


/// Breite einer Vorschau mit 150 Punkt Höhe, im Seitenverhältnis des Bildes (zwischen 90 und 300).
func thumbWidth(_ image: NSImage) -> CGFloat {
    let size = image.size
    guard size.height > 0 else { return 150 }
    return min(max(150 * size.width / size.height, 90), 300)
}


/// Die aufbereitete Mail (wie Android): ein Satz zur Einordnung, dann ruhiger Text in normaler Schrift.
struct TidyBody: View {
    let tidy: AiTidy
    let palette: Palette
    /// false: rollt mit dem Kopf der Mail im gemeinsamen Rollbereich.
    var scrolls = true

    var body: some View {
        if scrolls {
            ScrollView(.vertical) { content }
        } else {
            content
        }
    }

    private var content: some View {
        let p = palette
        return VStack(alignment: .leading, spacing: 14) {
                if !tidy.gist.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(tidy.gist).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.aiBackground))
                }
                Text(tidy.text).font(Fonts.ui(14.5)).foregroundColor(p.textPrimary).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !tidy.note.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(tidy.note).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(EdgeInsets(top: 4, leading: 48, bottom: 32, trailing: 48))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}


/// Reserve für die Mailanzeige: eine gemeinsame Einstellung (ohne Skripte der Mail, nichts wird gespeichert)
/// und ein vorgewärmtes Browserfenster, damit die nächste Mail nicht auf den Start des Browsers wartet.
@MainActor
enum MailWebPool {
    static let config: WKWebViewConfiguration = {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.websiteDataStore = .nonPersistent()
        return c
    }()
    private static var spare: WKWebView?

    private static func make() -> WKWebView {
        let view = MailWKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = true
        return view
    }

    static func take() -> WKWebView {
        let view = spare ?? make()
        spare = nil
        DispatchQueue.main.async { warm() }
        return view
    }

    /// Eine Reserve anlegen und einmal laden, damit der Browser-Prozess schon läuft.
    static func warm() {
        guard spare == nil else { return }
        let view = make()
        view.loadHTMLString("<html><body></body></html>", baseURL: nil)
        spare = view
    }

    static func giveBack(_ view: WKWebView) {
        view.stopLoading()
        (view as? MailWKWebView)?.onClick = nil
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.magnification = 1
        view.loadHTMLString("<html><body></body></html>", baseURL: nil)
        if spare == nil { spare = view }
    }
}


/// Browser für die Mail: Mausrad und Trackpad rollen den ganzen Lesebereich (Kopf, Anhänge, Mail),
/// nicht nur das Innere der Mail. Die Mail ist so hoch wie ihr Inhalt und rollt selbst nicht.
final class MailWKWebView: WKWebView {
    var onClick: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        if let outer = enclosingScrollView {
            outer.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        // Ein Klick auf „···“ klappt Verlauf oder Signatur auf: danach Höhe neu messen.
        onClick?()
    }
}
