import QuickLook
import SwiftUI
import WebKit

/// Eine Mail lesen (wie Android): ruhiger Kopf, Hinweise, Anhänge als Kacheln, der Inhalt eingepasst,
/// unten eine Leiste mit Archiv, Löschen, Antworten und Weiterleiten.
struct ReaderView: View {
    let id: Int64
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var detail: MessageDetail?
    @State private var images = false
    @State private var original = false
    @State private var summary: String?
    @State private var gist: String?
    @State private var bodyHeight: CGFloat = 200
    @State private var moving = false
    @State private var team = false
    @State private var preview: URL?
    @State private var office: OfficeDoc?
    @State private var reload = 0
    @State private var tidy: AiTidy?
    @State private var tidyBusy = false
    /// Was von den Anhängen dieser Mail abgelegt ist (kleine Marke auf der Kachel).
    @State private var filed: [FiledItem] = []

    var body: some View {
        VStack(spacing: 0) {
            topBar.background(p.background).zIndex(1)
            ScrollView {
                if let d = detail {
                    VStack(alignment: .leading, spacing: 0) {
                        head(d).padding(.horizontal, 22)
                        if !d.attachments.isEmpty { attachments(d) }
                        if tidyOn && (tidy != nil || tidyBusy) { tidySwitch }
                        if let t = tidy, tidyOn, !original {
                            TidyBody(t: t)
                        } else {
                            MailBody(html: !original && !d.cleanDocument.isEmpty ? d.cleanDocument : d.htmlDocument,
                                     dark: p.dark, height: $bodyHeight)
                                .frame(height: max(bodyHeight, 120))
                                .padding(.top, 4)
                        }
                        if model.settings?.aiEnabled == true { ReplyOptionsView(id: id, auto: model.aiAuto).padding(.horizontal, 18) }
                        Spacer(minLength: 90)
                    }
                    .transition(.opacity)
                } else {
                    ProgressView().padding(.top, 80).frame(maxWidth: .infinity)
                }
            }
            .clipped()
            bottomBar
        }
        .background(p.background.ignoresSafeArea())
        .task(id: "\(id)-\(images)-\(p.dark)-\(reload)") { await load() }
        .sheet(isPresented: $moving) {
            MoveSheet(ids: [id]) { key in
                moving = false
                model.move([id], to: key)
                model.back()
            }
            .environment(\.palette, p)
        }
        .quickLookPreview($preview)
        .fullScreenCover(item: $office) { d in OfficeView(doc: d) { office = nil } }
        .sheet(isPresented: $team) { TeamSheet(ids: [id]) { team = false }.environment(\.palette, p) }
        .swipeBack { model.back() }
    }

    private func load() async {
        if (await AppCore.quiet("Entwurf") { $0.isDraft(messageId: id) }) == true {
            model.editDraft(id)
            return
        }
        let ready = images ? nil : model.preparedDetail(id, dark: p.dark)
        model.forgetPrepared(id)
        do {
            let dark = p.dark, imgs = images
            let d: MessageDetail
            if let ready { d = ready } else { d = try await AppCore.run { try $0.messageDetail(messageId: id, dark: dark, images: imgs) } }
            withAnimation(Motion.spec) { detail = d }
            if d.unread { await AppCore.quiet("Gelesen") { try $0.setRead(messageId: id, read: true) } }
            // KI-aufbereitete Fassung (Kai): ein Aufruf pro Mail, der Kern merkt sie sich. Geht es nicht, bleibt die normale Ansicht.
            if tidyOn && tidy == nil {
                tidyBusy = true
                let t = await AppCore.quiet("Aufbereiten") { try $0.aiTidy(messageId: id) }
                withAnimation(Motion.spec) { tidy = t; tidyBusy = false }
            }
            if !d.cleanDocument.isEmpty && model.aiAuto && gist == nil && tidy == nil {
                gist = (await AppCore.quiet("Worum geht's") { try $0.aiGist(messageId: id) })?.text
            }
        } catch {
            model.show(error.text)
            model.back()
        }
    }

    private var tidyOn: Bool { model.aiTidy && model.settings?.aiEnabled == true }

    /// Leise Zeile über der Mail: aufbereitet oder Original, ein Tipp wechselt.
    private var tidySwitch: some View {
        Button { if tidy != nil { withAnimation(Motion.spec) { original.toggle() } } } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 13)).foregroundColor(p.brand)
                T(tidy == nil ? "Wird aufbereitet …" : (original ? "Original · Aufbereitet zeigen" : "Aufbereitet · Original zeigen"),
                  size: 12.5, color: p.text3)
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(FullTap())
        .padding(.horizontal, 22)
    }

    // ---------- Kopf ----------

    private var topBar: some View {
        HStack(spacing: 0) {
            Button { model.back() } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium)).foregroundColor(p.text).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Zurück")
            Spacer()
            Menu {
                Button { model.reply(id, all: true) } label: { Label("Allen antworten", systemImage: "arrowshape.turn.up.left.2") }
                Button { model.setRead([id], false); model.back() } label: { Label("Als ungelesen markieren", systemImage: "envelope.badge") }
                let flagged = detail?.flagged == true
                Button {
                    model.setFlagged([id], !flagged)
                    detail?.flagged = !flagged
                } label: { Label(flagged ? "Markierung entfernen" : "Markieren", systemImage: "flag") }
                let pinned = model.rows.contains { $0.id == id && $0.pinned }
                Button { model.setPinned([id], !pinned) } label: { Label(pinned ? "Lösen" : "Anheften", systemImage: "pin") }
                Button { moving = true } label: { Label("Verschieben …", systemImage: "folder") }
                Button { team = true } label: { Label("Bearbeitung und Kategorie …", systemImage: "person.2") }
                Button { model.go(.rules(id)) } label: { Label("Regel erstellen …", systemImage: "line.3.horizontal.decrease.circle") }
                if detail?.cleanDocument.isEmpty == false {
                    Button { original.toggle() } label: {
                        Label(original ? "Aufgeräumt anzeigen" : "Original anzeigen", systemImage: "doc.plaintext")
                    }
                }
                if model.settings?.aiEnabled == true {
                    Button {
                        summary = "Deep Thought fasst zusammen …"
                        Task {
                            do { summary = try await AppCore.run { try $0.aiSummary(messageId: id) }.text } catch { summary = error.text }
                        }
                    } label: { Label("Kurz gesagt (KI)", systemImage: "sparkles") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18)).foregroundColor(p.text).frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 48)
    }

    @ViewBuilder
    private func head(_ d: MessageDetail) -> some View {
        Text(d.subject.isEmpty ? "(kein Betreff)" : d.subject)
            .font(Fonts.ui(19, .semibold)).foregroundColor(p.text).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4).padding(.bottom, 2)
        MailHead(id: id, d: d)
        if let row = model.rows.first(where: { $0.id == id }), !row.categories.isEmpty || !workLabel(row).isEmpty {
            HStack(spacing: 6) {
                if !workLabel(row).isEmpty { badge(workLabel(row), p.link) }
                ForEach(row.categories, id: \.name) { c in badge(c.name, Color(hex: c.color)) }
            }
            .padding(.top, 8)
        }
        if let g = gist, !g.trimmingCharacters(in: .whitespaces).isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 14)).foregroundColor(p.brand)
                T("Worum geht's: \(g)", size: 13.5)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(p.aiBackground))
            .padding(.top, 10)
        }
        ForEach(d.warnings, id: \.self) { w in
            WarningLine(text: w, action: w.contains("wie eines deiner Konten") && !d.senderEmail.isEmpty ? "Das bin ich" : nil) {
                Task {
                    do {
                        try await AppCore.run { try $0.addOwnAddress(email: d.senderEmail) }
                        model.show("Gemerkt: \(d.senderEmail) gehört zu dir")
                        reload += 1
                    } catch { model.show(error.text) }
                }
            }
        }
        if let s = summary { banner("sparkles", s, color: p.text, background: p.aiBackground) }
        if let h = d.eventHint { EventHintCard(id: id, hint: h) { detail?.eventHint = $0 } }
        if let c = d.contactHint { ContactHintCard(id: id, hint: c) { detail?.contactHint = $0 } }
        if d.remoteContentBlocked && !d.remoteContentLoaded {
            banner("photo", "Bilder aus dem Internet wurden zum Schutz nicht geladen.", color: p.text2, action: "Laden") { images = true }
        }
        if d.unsubscribe != .none && d.unsubscribe != .done {
            banner("envelope.badge.shield.half.filled", "Newsletter, den du abbestellen kannst.", color: p.text2, action: "Abmelden") {
                Task {
                    do {
                        let o = try await AppCore.run { try $0.unsubscribe(messageId: id) }
                        model.show(o.message)
                        if !o.openUrl.isEmpty, let url = URL(string: o.openUrl) { await UIApplication.shared.open(url) }
                    } catch { model.show(error.text) }
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(Fonts.ui(11.5, .medium)).foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.16)))
    }

    private func banner(_ icon: String, _ text: String, color: Color, background: Color? = nil, action: String? = nil, onAction: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundColor(p.text2)
            T(text, size: 13.5, color: color).frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action: onAction) { T(action, size: 13.5, color: p.link, weight: .semibold) }.buttonStyle(FullTap())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(background ?? p.surface))
        .padding(.top, 10)
    }

    // ---------- Anhänge ----------

    private func attachments(_ d: MessageDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(d.attachments.enumerated()), id: \.offset) { i, a in
                    Button { open(i) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            // Bilder und PDFs mit Vorschau (wie Android), sonst ein Symbol.
                            AttachmentThumb(messageId: id, index: UInt32(i), name: a.name, mimeType: a.mimeType)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            T(a.name, size: 12.5, lines: 1)
                            T(a.sizeLabel, size: 11.5, color: p.text3, lines: 1)
                        }
                        .padding(8)
                        .frame(width: 130, height: 128)
                        .background(RoundedRectangle(cornerRadius: 12).fill(p.card))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.separator, lineWidth: 1))
                    }
                    .buttonStyle(FullTap())
                    .overlay(alignment: .topTrailing) {
                        if let item = filed.first(where: { $0.index == UInt32(i) }) { FiledBadge(item: item).padding(5) }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
        .task(id: "\(id)-\(model.filingVersion)") {
            let mail = id
            filed = await AppCore.quiet("Ablage", { $0.filingForMessage(messageId: mail) }) ?? []
        }
    }

    private func icon(for a: Attachment) -> String {
        let n = a.name.lowercased()
        if a.mimeType.hasPrefix("image/") { return "photo" }
        if n.hasSuffix(".pdf") || a.mimeType == "application/pdf" { return "doc.richtext" }
        if n.hasSuffix(".zip") { return "doc.zipper" }
        return "doc"
    }

    /// Anhang in einen eigenen Ordner legen und in der Vorschau des iPhone zeigen (von dort teilen oder sichern).
    private func open(_ index: Int) {
        Task {
            do {
                // Word, Excel & Co. in der eigenen Ansicht (wie Android), alles andere in der iPhone-Vorschau.
                let all = detail?.attachments ?? []
                if all.indices.contains(index) {
                    let att = all[index]
                    let kind = await Office.kind(att.name, att.mimeType)
                    if !kind.isEmpty {
                        office = try await Office.open(messageId: id, index: UInt32(index), name: att.name, dark: p.dark)
                        return
                    }
                }
                let a = try await AppCore.run { try $0.attachment(messageId: id, index: UInt32(index)) }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Anhaenge/\(id)", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let safe = a.name.replacingOccurrences(of: "/", with: "_")
                let url = dir.appendingPathComponent(safe.isEmpty ? "anhang" : safe)
                try a.data.write(to: url)
                preview = url
            } catch { model.show(error.text) }
        }
    }

    // ---------- Unten ----------

    private var bottomBar: some View {
        HStack {
            bottomButton("archivebox", "Archivieren") { model.archive([id]); model.back() }
            Spacer()
            bottomButton("trash", "Löschen") { model.back(); model.deleteWithDust([id]) }
            Spacer()
            Button { model.reply(id, all: false) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left").font(.system(size: 15, weight: .semibold))
                    Text("Antworten").font(Fonts.ui(14.5, .semibold))
                }
                .foregroundColor(p.onAccent)
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(Capsule().fill(p.accent))
            }
            .buttonStyle(FullTap())
            Spacer()
            bottomButton("arrowshape.turn.up.right", "Weiterleiten") { model.forward(id) }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(p.list.ignoresSafeArea(edges: .bottom))
        .overlay(Rectangle().fill(p.separator).frame(height: 0.5), alignment: .top)
    }

    private func bottomButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(p.text2).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

/// Ruhiger Kopf: „Absender · an dich + 2“ links, Uhrzeit rechts. Ein Tipp zeigt, wer die Mail noch bekommen
/// hat (nur Namen), ein zweiter die Adressen. Mit „Adressen im Mailkopf“ startet er gleich mit Adressen.
private struct MailHead: View {
    let id: Int64
    let d: MessageDetail
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var level = 0

    var body: some View {
        let mine = Set(model.accounts.map { $0.email.lowercased() })
        let people = d.to + d.cc
        func mail(_ a: String) -> String {
            var s = a
            if let lt = s.lastIndex(of: "<") { s = String(s[s.index(after: lt)...]) }
            if let gt = s.firstIndex(of: ">") { s = String(s[..<gt]) }
            return s.trimmingCharacters(in: .whitespaces).lowercased()
        }
        func isMe(_ a: String) -> Bool { mine.contains(mail(a)) }
        func short(_ a: String) -> String {
            if isMe(a) { return "dir" }
            let n = nameOnly(a)
            return n.contains("@") ? String(n.split(separator: "@").first ?? "") : n
        }
        let first = people.first(where: isMe) ?? people.first
        var toLine = ""
        if let first { toLine = isMe(first) ? "an dich" : "an \(short(first))" }
        if people.count > 1 { toLine += " + \(people.count - 1)" }
        let time = model.rows.first { $0.id == id }?.dateLabel ?? ""
        let shown = model.showAddresses && level == 0 ? 2 : level
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                (Text(d.sender.isEmpty ? d.senderEmail : d.sender).font(Fonts.ui(14, .medium)).foregroundColor(p.text)
                    + Text(!toLine.isEmpty && shown == 0 ? "  ·  \(toLine)" : "").font(Fonts.ui(14)).foregroundColor(p.text2))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if d.flagged { Image(systemName: "flag.fill").font(.system(size: 12)).foregroundColor(p.flag) }
                T(time.isEmpty ? d.dateLong : time, size: 12.5, color: p.text3, lines: 1)
            }
            if shown > 0 {
                if shown == 2 {
                    if !d.senderEmail.isEmpty { T(d.senderEmail, size: 12.5, color: p.text2) }
                    if !d.to.isEmpty { T("An  " + d.to.joined(separator: ", "), size: 12.5, color: p.text2) }
                    if !d.cc.isEmpty { T("Cc  " + d.cc.joined(separator: ", "), size: 12.5, color: p.text2) }
                } else {
                    if !d.to.isEmpty { T("An  " + d.to.map(short).joined(separator: ", "), size: 12.5, color: p.text2, lines: 2) }
                    if !d.cc.isEmpty { T("Cc  " + d.cc.map(short).joined(separator: ", "), size: 12.5, color: p.text2, lines: 2) }
                }
                T(d.dateLong, size: 12, color: p.text3)
            }
        }
        .padding(.top, 6)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Motion.spec) { level = (level + 1) % 3 } }
    }
}

/// „Anna Schmidt <anna@example.com>“ → „Anna Schmidt“.
func nameOnly(_ address: String) -> String {
    if let lt = address.firstIndex(of: "<") {
        let name = address[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        if !name.isEmpty { return name }
        return address[address.index(after: lt)...].trimmingCharacters(in: CharacterSet(charactersIn: "> "))
    }
    return address
}

/// Eine Warnung, leise in einer Zeile. Antippen zeigt den ganzen Satz.
private struct WarningLine: View {
    let text: String
    var action: String?
    var onAction: () -> Void = {}
    @Environment(\.palette) private var p
    @State private var full = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundColor(p.danger.opacity(0.8))
            T(text, size: 12.5, color: p.text2, lines: full ? 6 : 1).frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action: onAction) { T(action, size: 12.5, color: p.link, weight: .semibold) }.buttonStyle(FullTap())
            }
        }
        .padding(.top, 8)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Motion.spec) { full.toggle() } }
    }
}

/// Mail42 hat einen Termin erkannt: die KI fragt direkt, ob er in den Kalender soll (Kai).
/// Kontaktfrage (wie Android): neue Adresse mit Namen/Telefon in der Mail, „Speichern“ legt den Kontakt an,
/// danach öffnen/teilen als Visitenkarte (.vcf).
private struct ContactHintCard: View {
    let id: Int64
    let hint: ContactHint
    let changed: (ContactHint?) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.plus").foregroundColor(p.link)
                T(hint.savedId != 0 ? "Kontakt gespeichert" : "Als Kontakt speichern?", size: 14, weight: .semibold)
            }
            T(hint.summary, size: 13.5, color: p.text2, lines: 4)
            HStack(spacing: 10) {
                if hint.savedId == 0 {
                    Pill(text: "Speichern", filled: true) {
                        Task {
                            do {
                                let c = hint.contact
                                let h = try await AppCore.run { try $0.saveContactHint(messageId: id, contact: c) }
                                changed(h)
                                model.show("Kontakt gespeichert")
                            } catch { model.show(error.text) }
                        }
                    }
                    Pill(text: "Nein") {
                        Task {
                            await AppCore.quiet("Kontaktfrage") { try $0.dismissContactHint(messageId: id) }
                            changed(nil)
                        }
                    }
                }
                if !hint.vcard.isEmpty, let url = vcardFile() {
                    ShareLink(item: url) {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 13))
                            Text("Visitenkarte").font(Fonts.ui(13.5, .medium))
                        }
                        .foregroundColor(p.text).padding(.horizontal, 14).frame(height: 36)
                        .overlay(Capsule().stroke(p.separator, lineWidth: 1))
                    }
                }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.aiBackground))
        .padding(.top, 10)
    }

    /// Visitenkarte als Datei, damit iOS sie in „Kontakte“ öffnen oder teilen kann.
    private func vcardFile() -> URL? {
        let name = hint.contact.name.isEmpty ? "Kontakt" : hint.contact.name
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).vcf")
        do { try hint.vcard.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}

private struct EventHintCard: View {
    let id: Int64
    let hint: EventHint
    let changed: (EventHint?) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    /// Kai 12.12.2026 (wie Android c6c798f): bei mehreren Kalendern erst fragen, in welchen.
    @State private var choices: [CalendarInfo] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.plus").foregroundColor(p.brand)
                T(hint.headline, size: 14, weight: .semibold)
            }
            T(hint.whenLabel, size: 13.5, color: p.text2)
            if !hint.conflict.isEmpty { T(hint.conflict, size: 12.5, color: p.danger) }
            if hint.entered {
                T("Im Kalender eingetragen", size: 13, color: p.success, weight: .medium)
            } else {
                HStack(spacing: 10) {
                    Pill(text: hint.undated ? "Termin anlegen" : "Ja, eintragen", filled: true) {
                        // Ohne Datum (z. B. Begehung vor Ort): gleich den Termin zum Ausfüllen öffnen.
                        if hint.undated { model.eventFromMessage(id, draft: hint.draft); return }
                        Task {
                            let list = (await AppCore.quiet("Kalender") { try $0.eventTargetCalendars() }) ?? []
                            if list.count > 1 { withAnimation(Motion.spec) { choices = list } } else { await enter(0) }
                        }
                    }
                    if !hint.undated { Pill(text: "Anpassen") { model.eventFromMessage(id, draft: hint.draft) } }
                    Pill(text: "Nein") {
                        Task {
                            await AppCore.quiet("Terminfrage") { try $0.dismissEventHint(messageId: id) }
                            changed(nil)
                        }
                    }
                }
                .padding(.top, 4)
                if !choices.isEmpty {
                    T("In welchen Kalender?", size: 13, color: p.text2, weight: .medium).padding(.top, 8)
                    ForEach(choices, id: \.id) { c in
                        Button { Task { await enter(c.id) } } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Color(hex: c.color.isEmpty ? "#58B4FF" : c.color)).frame(width: 10, height: 10)
                                T(c.name, size: 14.5, weight: .medium, lines: 1)
                                T((c.source.isEmpty ? "" : c.source) + (c.isDefault ? " · Standard" : ""), size: 12.5, color: p.text3, lines: 1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FullTap())
                    }
                    Button("Abbrechen") { withAnimation(Motion.spec) { choices = [] } }
                        .font(Fonts.ui(14, .medium)).foregroundColor(p.link)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.aiBackground))
        .padding(.top, 10)
    }
}

extension EventHintCard {
    fileprivate func enter(_ calendarId: Int64) async {
        do {
            let h = try await AppCore.run { try $0.enterEventHintIn(messageId: id, calendarId: calendarId) }
            choices = []
            changed(h)
            model.show("Im Kalender eingetragen")
        } catch { model.show(error.text) }
    }
}

/// Antwort-Bausteine der KI unter der Mail: kurze Varianten, Antippen öffnet die fertige Antwort.
private struct ReplyOptionsView: View {
    let id: Int64
    let auto: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    @State private var options: [ReplyOption]?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 13)).foregroundColor(p.brand)
                T("Antwort-Bausteine", size: 12.5, color: p.text3)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let options {
                        ForEach(options, id: \.label) { o in Pill(text: o.label) { model.replyWith(id, o.text) } }
                    } else {
                        Pill(text: busy ? "Deep Thought überlegt …" : "Vorschläge holen") { load() }
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .task(id: id) { if auto && options == nil { load() } }
    }

    private func load() {
        if busy { return }
        busy = true
        Task {
            do { options = try await AppCore.run { try $0.aiReplyOptions(messageId: id) } } catch { Log.write("Antwortbausteine: \(error.text)") } // still, wie Android
            busy = false
        }
    }
}

/// Der Inhalt der Mail. Der Kern liefert ein fertiges HTML-Dokument mit Sicherheitsregel (keine Skripte aus
/// der Mail, Bilder aus dem Internet nur nach Freigabe). Mail42 passt breite Mails ein und klappt den
/// zitierten Verlauf ein. Links öffnen im Browser.
struct MailBody: UIViewRepresentable {
    let html: String
    let dark: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = [.link, .phoneNumber]
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        web.alpha = 0
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if context.coordinator.loaded != html {
            context.coordinator.loaded = html
            web.alpha = 0
            web.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded = ""
        let height: Binding<CGFloat>
        init(height: Binding<CGFloat>) { self.height = height }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            web.evaluateJavaScript(MailBody.foldJS + MailBody.fitJS, completionHandler: nil)
            measure(web)
            UIView.animate(withDuration: 0.2) { web.alpha = 1 }
            // Bilder laden nach: noch einmal einpassen und messen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                web.evaluateJavaScript(MailBody.fitJS, completionHandler: nil)
                self.measure(web)
            }
        }

        func measure(_ web: WKWebView) {
            web.evaluateJavaScript("Math.ceil(document.documentElement.getBoundingClientRect().height)") { result, _ in
                if let h = result as? CGFloat, h > 0 { DispatchQueue.main.async { self.height.wrappedValue = h + 12 } }
                else if let h = result as? Double, h > 0 { DispatchQueue.main.async { self.height.wrappedValue = CGFloat(h) + 12 } }
            }
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }

    /// Breite Mails (feste Tabellenbreiten, Signaturen) als Ganzes verkleinern, bis sie passen.
    static let fitJS = """
    (function(){
      var w = document.querySelector('.m42-wrap'); if (!w) return;
      w.style.zoom = 1;
      var avail = document.documentElement.clientWidth;
      var need = Math.max(w.scrollWidth, document.documentElement.scrollWidth);
      if (need > avail + 2) w.style.zoom = Math.max(0.35, avail / need);
    })();
    """

    /// Zitierten Verlauf und lange Signaturen hinter einem Knopf mit Text einklappen (wie Android).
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
      document.querySelectorAll('details.m42-more').forEach(function(d){
        d.addEventListener('toggle', function(){ window.webkit && window.webkit.messageHandlers && 0; });
      });
    })();
    """
}

/// Die aufbereitete Mail: ein Satz zur Einordnung, dann ruhiger Text in normaler Schrift.
struct TidyBody: View {
    let t: AiTidy
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !t.gist.trimmingCharacters(in: .whitespaces).isEmpty {
                T(t.gist, size: 14)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(p.aiBackground))
            }
            Text(t.text).font(Fonts.ui(15.5)).foregroundColor(p.text).lineSpacing(5)
                .textSelection(.enabled).padding(.top, 14)
            if !t.note.isEmpty { T(t.note, size: 12, color: p.text3).padding(.top, 10) }
        }
        .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 32)
    }
}
