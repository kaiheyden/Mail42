import SwiftUI
import UIKit
import SafariServices
import UniformTypeIdentifiers

/// Hellblau für Schalter und Links, Orange nur für „Achtung“ (Kais Farbregeln).
let filedBlue = Color(hex: "#58B4FF")
private let filingWarn = Color(hex: "#FF7A1A")

/// Anhänge automatisch ablegen (Kai 13.12.2026, iPhone 29.12.2026, wie Android FilingScreen):
/// Google Drive, ein Ordner auf dem iPhone und/oder Nextcloud · HiDrive. Ein Schalter, das Ziel,
/// und nur wenn nötig eine Frage.
struct FilingView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var over: FilingOverview?
    @State private var moving: FiledItem?
    @State private var openItem: Int64 = 0
    /// Kai 28.12.2026: beim Einschalten ohne Ziel fragen „Wo sollen Anhänge hin?“
    @State private var askWhere = false
    @State private var davOpen = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title: "Anhänge ablegen", onBack: { app.back() })
            if let o = over {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) { content(o) }
                        .padding(.horizontal, 16).padding(.bottom, 40)
                }
            } else {
                Spacer()
            }
        }
        .background(p.background.ignoresSafeArea())
        .swipeBack { app.back() }
        .task(id: app.filingVersion) { over = await AppCore.quiet("Ablage", { $0.filingOverview() }) }
        .confirmationDialog("Wo sollen Anhänge hin?", isPresented: $askWhere, titleVisibility: .visible) {
            Button("Google Drive") { pickDrive() }
            Button("Ordner auf dem iPhone") { pickFolder(enable: true) }
            Button("Nextcloud oder Strato HiDrive") { davOpen = true }
            Button("Abbrechen", role: .cancel) {}
        }
        .sheet(isPresented: $davOpen) {
            DavSheet(close: { davOpen = false }, connected: { app.show("Cloud verbunden. Anhänge kommen in den Ordner „Mail42“."); app.filingChanged() })
                .environment(\.palette, p)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            if let item = moving {
                FilingMoveSheet(item: item, close: { moving = nil })
                    .environmentObject(app)
                    .environment(\.palette, p)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func hasTarget(_ s: FilingSetup) -> Bool {
        (s.driveConnected && s.driveOn) || (s.localByApp && s.localOn) || (s.davConnected && s.davOn)
    }

    private func change(enabled: Bool? = nil, drive: Bool? = nil, local: Bool? = nil, path: String? = nil) {
        guard let s = over?.setup else { return }
        let e = enabled ?? s.enabled
        let d = drive ?? s.driveOn
        let l = local ?? s.localOn
        let where_ = path ?? s.localPath
        Task {
            _ = await AppCore.quiet("Ablage", { try $0.setFiling(enabled: e, driveOn: d, localOn: l, localPath: where_) })
            app.filingChanged()
        }
    }

    private func pickDrive() {
        guard let s = over?.setup else { return }
        let l = s.localOn
        let where_ = s.localPath
        let connected = s.driveConnected
        Task {
            _ = await AppCore.quiet("Ablage", { try $0.setFiling(enabled: true, driveOn: true, localOn: l, localPath: where_) })
            app.filingChanged()
            if !connected {
                // Erst den Auswahl-Dialog ganz schließen lassen, dann die Anmeldeseite zeigen.
                try? await Task.sleep(nanoseconds: 600_000_000)
                app.connectDrive()
            }
        }
    }

    private func pickFolder(enable: Bool) {
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            FolderPicker.show { url in
                guard let url, let marker = LocalFiling.save(url) else { return }
                change(enabled: enable ? true : nil, local: true, path: marker)
            }
        }
    }

    @ViewBuilder
    private func content(_ o: FilingOverview) -> some View {
        let s = o.setup
        T("Mail42 legt Anhänge von selbst in passende Ordner, zum Beispiel Rechnungen je Projekt. Gefragt wird nur bei einem ganz neuen Ordner. Der Anhang bleibt immer auch in der Mail.",
          size: 14, color: p.text2)
        FilingCard {
            line("Automatisch ablegen", s.enabled ? (s.aiReady ? "Die KI ordnet ein" : "Ordnet nach Stichwörtern ein, mit KI genauer") : "Aus") {
                toggle(s.enabled) { on in if on && !hasTarget(s) { askWhere = true } else { change(enabled: on) } }
            }
        }
        if !o.problem.isEmpty && s.enabled {
            // Kai 28.12.2026: Der Hinweis muss sich antippen lassen, wenn er ums neu Verbinden bittet.
            HStack(spacing: 6) {
                T(o.problem, size: 13.5, color: filingWarn).frame(maxWidth: .infinity, alignment: .leading)
                if o.problem.contains("verbinden") && !app.driveWaiting {
                    small("Neu verbinden") { if o.problem.contains("Cloud") { davOpen = true } else { app.connectDrive() } }
                }
            }
            .padding(.horizontal, 4)
        }
        Caps("Wohin").padding(.leading, 4).padding(.top, 4)
        FilingCard { targets(s) }
        T("OneDrive, Dropbox und iCloud Drive gehen über „Ordner auf dem iPhone“, wenn deren App installiert ist.", size: 12.5, color: p.text3)
            .padding(.horizontal, 4)

        // Die einzige Frage: ein ganz neuer Hauptordner.
        ForEach(o.waiting, id: \.category) { w in waitingCard(w) }

        OldAttachments()

        if !o.recent.isEmpty {
            Caps("Zuletzt abgelegt" + (o.filed > 0 ? " · \(o.filed)" : "")).padding(.leading, 4).padding(.top, 4)
            FilingCard {
                ForEach(Array(o.recent.enumerated()), id: \.offset) { i, item in
                    if i > 0 { divider }
                    filedRow(item)
                }
            }
        }
        if o.queued > 0 {
            T("\(o.queued) warten auf das Hochladen, z. B. bis wieder Netz da ist.", size: 12.5, color: p.text3).padding(.horizontal, 4)
        }
        T("Ordner: " + s.categories.joined(separator: " · "), size: 12.5, color: p.text3).padding(.horizontal, 4).padding(.vertical, 8)
    }

    @ViewBuilder
    private func targets(_ s: FilingSetup) -> some View {
        line("Google Drive", driveLine(s)) {
            if s.driveConnected {
                toggle(s.driveOn) { change(drive: $0) }
            } else if app.driveWaiting {
                small("Abbrechen") { app.cancelDrive() }
            } else {
                small("Verbinden") { app.connectDrive() }
            }
        }
        if s.driveConnected {
            divider
            trailingRow {
                small("Trennen", color: p.text3) {
                    Task { _ = await AppCore.quiet("Ablage", { $0.filingDriveDisconnect() }); app.filingChanged() }
                }
            }
        }
        divider
        line("Ordner auf dem iPhone", s.localByApp ? LocalFiling.name(s.localPath) : "Zum Beispiel „Auf meinem iPhone“ › Mail42") {
            if s.localByApp {
                toggle(s.localOn) { change(local: $0) }
            } else {
                small("Ordner wählen") { pickFolder(enable: false) }
            }
        }
        if s.localByApp {
            divider
            trailingRow { small("Anderen Ordner wählen", color: p.text3) { pickFolder(enable: false) } }
        }
        divider
        line("Nextcloud · HiDrive", s.davConnected ? "Ordner „Mail42“ · " + davHost(s.davUrl) : "Eigene Cloud über WebDAV") {
            if s.davConnected {
                toggle(s.davOn) { on in
                    Task { _ = await AppCore.quiet("Ablage", { try $0.setFilingDav(on: on) }); app.filingChanged() }
                }
            } else {
                small("Verbinden") { davOpen = true }
            }
        }
        if s.davConnected {
            divider
            trailingRow {
                small("Trennen", color: p.text3) {
                    Task { _ = await AppCore.quiet("Ablage", { $0.filingDavDisconnect() }); app.filingChanged() }
                }
            }
        }
    }

    private func driveLine(_ s: FilingSetup) -> String {
        if app.driveWaiting { return "Warte auf die Anmeldung im Browser …" }
        if s.driveConnected { return "Ordner „Mail42“" + (s.driveEmail.isEmpty ? "" : " · " + s.driveEmail) }
        return "Noch nicht verbunden"
    }

    private func davHost(_ url: String) -> String { URL(string: url)?.host ?? url }

    private func waitingCard(_ w: FilingProposal) -> some View {
        FilingCard {
            VStack(alignment: .leading, spacing: 2) {
                T("Neuer Ordner „\(w.category)“?", size: 15.5, weight: .semibold)
                T((w.count == 1 ? "1 Datei wartet" : "\(w.count) Dateien warten") + ", z. B. " + w.examples.joined(separator: ", "),
                  size: 13, color: p.text2, lines: 2)
                HStack(spacing: 8) {
                    Pill(text: "Anlegen", filled: true) { answer(w.category, true) }
                    Pill(text: "Nein, Sonstiges") { answer(w.category, false) }
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private func answer(_ category: String, _ accept: Bool) {
        Task {
            _ = await AppCore.quiet("Ablage", { try $0.filingAnswer(category: category, accept: accept) })
            app.filingChanged()
        }
    }

    private func filedRow(_ it: FiledItem) -> some View {
        let open = openItem == it.id
        return VStack(alignment: .leading, spacing: 0) {
            Button { openItem = open ? 0 : it.id } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.icloud").font(.system(size: 15)).foregroundColor(it.state == "error" ? filingWarn : filedBlue)
                    VStack(alignment: .leading, spacing: 1) {
                        T(it.name, size: 14, lines: 1)
                        T(it.state == "error" ? "Ging nicht, wird nicht mehr versucht" : it.place, size: 12, color: p.text3, lines: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    T(it.dateLabel, size: 12, color: p.text3, lines: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
            if open {
                if !it.reason.isEmpty { T(it.reason, size: 12, color: p.text3).padding(.leading, 26).padding(.top, 4) }
                HStack(spacing: 2) {
                    if !it.driveLink.isEmpty, let url = URL(string: it.driveLink) { small("Öffnen") { UIApplication.shared.open(url) } }
                    small("Zur Mail") { app.go(.reader(it.messageId)) }
                    small("Verschieben") { moving = it }
                    small("Rückgängig", color: p.text2) { FilingActions.undo(app, it) }
                }
                .padding(.leading, 18).padding(.top, 2)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    // ---------- Bausteine ----------

    private var divider: some View {
        Rectangle().fill(p.separator).frame(height: 0.7).padding(.leading, 16)
    }

    private func line<Trailing: View>(_ title: String, _ summary: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                T(title, size: 15)
                if !summary.isEmpty { T(summary, size: 12.5, color: p.text3, lines: 1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    private func trailingRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack { Spacer(); content() }.padding(.horizontal, 16).padding(.vertical, 2)
    }

    private func toggle(_ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) { EmptyView() }
            .toggleStyle(SlimToggleStyle())
            .fixedSize()
    }

    private func small(_ text: String, color: Color? = nil, _ action: @escaping () -> Void) -> some View {
        FilingSmall(text: text, color: color ?? filedBlue, action: action)
    }
}

/// Kleiner Textknopf in Hellblau (oder grau).
struct FilingSmall: View {
    let text: String
    var color: Color = filedBlue
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            T(text, size: 13.5, color: color, weight: .medium, lines: 1)
                .padding(.horizontal, 8).frame(height: 36).contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
    }
}

/// Karte mit dünnem Rand, wie auf Android.
struct FilingCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.separator, lineWidth: 1))
    }
}

/// Verschieben und Rückgängig, von der Ablage-Seite und von der Marke auf der Anhang-Kachel.
@MainActor
enum FilingActions {
    static func undo(_ app: AppModel, _ item: FiledItem) {
        let id = item.id
        Task {
            do {
                try await AppCore.run { try $0.filingUndo(id: id) }
                app.show("Ablage zurückgenommen. Der Anhang bleibt in der Mail.")
            } catch {
                app.show(error.text)
            }
            app.filingChanged()
        }
    }

    static func move(_ app: AppModel, _ item: FiledItem, to folder: String) {
        let id = item.id
        Task {
            do {
                let moved = try await AppCore.run { try $0.filingMove(id: id, folder: folder) }
                app.show("Verschoben nach \(moved.folder.replacingOccurrences(of: "/", with: " › ")). Mail42 merkt sich das.")
            } catch {
                app.show(error.text)
            }
            app.filingChanged()
        }
    }
}

/// „Alte Anhänge ablegen“: Zeitraum wählen, durchsehen lassen, Vorschau, ein OK.
private struct OldAttachments: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var range = 365
    @State private var scan: FilingScan?
    @State private var plan: FilingPlan?
    @State private var running = false

    private static let ranges: [Int] = [30, 365, 0]
    private static func label(_ days: Int) -> String { days == 30 ? "1 Monat" : (days == 365 ? "1 Jahr" : "Alles") }

    var body: some View {
        Caps("Alte Anhänge ablegen").padding(.leading, 4).padding(.top, 4)
        FilingCard {
            VStack(alignment: .leading, spacing: 0) { inner }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
    }

    @ViewBuilder
    private var inner: some View {
        if running {
            T(runningText, size: 14, color: p.text2)
        } else if let pl = plan, pl.files == 0 {
            T(pl.duplicates > 0 ? "Alles schon abgelegt." : "Keine weiteren Anhänge gefunden.", size: 14, color: p.text2)
            Pill(text: "OK") { discard() }.padding(.top, 8)
        } else if let pl = plan {
            planView(pl)
        } else {
            T("Mail42 sieht das Postfach durch und zeigt vorher, was wohin kommt.", size: 13.5, color: p.text2)
            HStack(spacing: 6) {
                ForEach(Self.ranges, id: \.self) { days in rangeButton(days) }
            }
            .padding(.top, 10)
            Pill(text: "Durchsehen") { start() }.padding(.top, 10)
        }
    }

    private var runningText: String {
        if let s = scan, s.total > 0 { return "Sieht nach … \(s.done) von \(s.total) Mails" }
        return "Sieht nach …"
    }

    private func rangeButton(_ days: Int) -> some View {
        let on = range == days
        return Button { range = days } label: {
            T(Self.label(days), size: 13.5, color: on ? p.text : p.text2, weight: on ? .semibold : .regular, lines: 1)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Capsule().fill(on ? p.surface : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
    }

    @ViewBuilder
    private func planView(_ pl: FilingPlan) -> some View {
        let shown = Array(pl.groups.prefix(12))
        T("\(pl.files) Dateien in \(pl.groups.count) Ordner", size: 15.5, weight: .semibold)
        if pl.duplicates > 0 { T("\(pl.duplicates) doppelte bleiben weg", size: 12.5, color: p.text3) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, g in
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 14)).foregroundColor(p.text3)
                    T(g.folder.replacingOccurrences(of: "/", with: " › "), size: 14, lines: 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if g.newCategory { T("neu", size: 11.5, color: filedBlue) }
                    T("\(g.count)", size: 13.5, color: p.text2)
                }
            }
            if pl.groups.count > 12 { T("und \(pl.groups.count - 12) weitere", size: 12.5, color: p.text3) }
        }
        .padding(.top, 8)
        HStack(spacing: 8) {
            Pill(text: "Ablegen", filled: true) { apply() }
            Pill(text: "Verwerfen") { discard() }
        }
        .padding(.top, 12)
    }

    private func start() {
        running = true
        plan = nil
        let days = range
        Task {
            let now = Int64(Date().timeIntervalSince1970)
            let from: Int64 = days == 0 ? 0 : now - Int64(days) * 86_400
            scan = await AppCore.quiet("Ablage", { $0.filingScanStart(from: from, to: now + 60) })
            while let s = scan, !s.finished {
                do {
                    scan = try await AppCore.run { try $0.filingScanStep(limit: 10) }
                } catch {
                    app.show(error.text)
                    break
                }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            plan = await AppCore.quiet("Ablage", { $0.filingScanPlan() })
            running = false
        }
    }

    private func apply() {
        Task {
            _ = await AppCore.quiet("Ablage", { try $0.filingScanApply() })
            plan = nil
            app.show("Wird abgelegt. Das läuft im Hintergrund weiter.")
            app.filingChanged()
        }
    }

    private func discard() {
        plan = nil
        Task { await AppCore.quiet("Ablage", { $0.filingScanCancel() }) }
    }
}

/// Ordner wählen: vorhandene oder einen neuen eintippen („Auto/Werkstatt“).
struct FilingMoveSheet: View {
    let item: FiledItem
    let close: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var folders: [String] = []
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                T("„\(item.name)“ ablegen in", size: 16, weight: .semibold, lines: 2)
                Spacer()
                Button(action: close) { T("Abbrechen", size: 15, color: p.text2) }.buttonStyle(FullTap())
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
            HStack(spacing: 8) {
                TextField("Neuer Ordner, z. B. Auto/Werkstatt", text: $typed)
                    .font(Fonts.ui(15)).foregroundColor(p.text)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { pick(String(typed.trimmingCharacters(in: .whitespaces).prefix(80))) } label: {
                        T("Ablegen", size: 15, color: filedBlue, weight: .semibold)
                    }
                    .buttonStyle(FullTap())
                }
            }
            .padding(.horizontal, 18).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(folders, id: \.self) { f in folderRow(f) }
                }
                .padding(.horizontal, 18).padding(.bottom, 24)
            }
        }
        .background(p.card.ignoresSafeArea())
        .task { folders = await AppCore.quiet("Ablage", { $0.filingFolders() }) ?? [] }
    }

    private func folderRow(_ f: String) -> some View {
        let here = f == item.folder
        return Button { if !here { pick(f) } } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").font(.system(size: 16)).foregroundColor(here ? filedBlue : p.text3)
                T(f.replacingOccurrences(of: "/", with: " › "), size: 14.5, color: here ? filedBlue : p.text)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(FullTap())
    }

    private func pick(_ folder: String) {
        close()
        FilingActions.move(app, item, to: folder)
    }
}

/// Eigene Cloud verbinden: Adresse, Benutzer, (App-)Passwort. Ein Fehler steht rot im Dialog.
private struct DavSheet: View {
    let close: () -> Void
    let connected: () -> Void
    @Environment(\.palette) private var p
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var error = ""

    private var ready: Bool {
        !busy && !url.trimmingCharacters(in: .whitespaces).isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty && !pass.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                T("Nextcloud · HiDrive", size: 18, weight: .semibold)
                Spacer()
                Button { if !busy { close() } } label: { T("Abbrechen", size: 15, color: p.text2) }.buttonStyle(FullTap())
            }
            T("Bei Nextcloud reicht die Adresse, z. B. cloud.firma.de. Bei HiDrive: hidrive.strato.com. Am besten ein App-Passwort nehmen.",
              size: 13, color: p.text2)
            field("Adresse", $url, keyboard: .URL)
            field("Benutzer", $user, keyboard: .emailAddress)
            SecureField("Passwort", text: $pass)
                .font(Fonts.ui(15)).foregroundColor(p.text)
                .padding(.horizontal, 12).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
            if !error.isEmpty { T(error, size: 13, color: filingWarn) }
            HStack {
                Spacer()
                Button(action: connect) {
                    T(busy ? "Prüfe …" : "Verbinden", size: 15.5, color: ready || busy ? filedBlue : p.text3, weight: .semibold)
                        .padding(.horizontal, 10).frame(height: 40).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .disabled(!ready)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(p.card.ignoresSafeArea())
        .interactiveDismissDisabled(busy)
    }

    private func field(_ label: String, _ text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        TextField(label, text: text)
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10).stroke(p.separator, lineWidth: 1))
    }

    private func connect() {
        guard ready else { return }
        busy = true
        error = ""
        let address = url, name = user, secret = pass
        Task {
            do {
                let s = try await AppCore.run { try $0.filingDavConnect(url: address, user: name, password: secret) }
                if !s.enabled {
                    _ = await AppCore.quiet("Ablage", { try $0.setFiling(enabled: true, driveOn: s.driveOn, localOn: s.localOn, localPath: s.localPath) })
                }
                busy = false
                close()
                connected()
            } catch let problem {
                busy = false
                error = problem.text
            }
        }
    }
}

/// Die leise Zeile über der Mailliste, nur wenn die Ablage etwas braucht.
struct FilingHintStrip: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var p
    var body: some View {
        if !model.filingHint.isEmpty {
            Button { model.go(.filing) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.icloud").font(.system(size: 14)).foregroundColor(filedBlue)
                    T(model.filingHint, size: 13, color: p.text2, lines: 1)
                    Spacer(minLength: 4)
                    T("Ansehen", size: 13.5, color: filedBlue, weight: .semibold)
                }
                .padding(.leading, 16).padding(.trailing, 12).frame(minHeight: 40)
                .background(p.surface)
                .contentShape(Rectangle())
            }
            .buttonStyle(FullTap())
        }
    }
}

/// Abgelegt-Marke auf einer Anhang-Kachel: kleiner Haken, ein Tipp zeigt, wo die Datei liegt.
struct FiledBadge: View {
    let item: FiledItem
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var p
    @State private var moving = false

    private var status: String {
        if item.state == "done" { return "Abgelegt in \(item.place)" }
        if item.state == "wait" {
            let top = item.folder.components(separatedBy: "/").first ?? item.folder
            return "Wartet auf ein Ja zum Ordner „\(top)“"
        }
        return "Wird abgelegt in \(item.folder.replacingOccurrences(of: "/", with: " › "))"
    }

    var body: some View {
        Menu {
            Text(status)
            if !item.driveLink.isEmpty, let url = URL(string: item.driveLink) {
                Button { UIApplication.shared.open(url) } label: { Label("In Drive öffnen", systemImage: "checkmark.icloud") }
            }
            Button { moving = true } label: { Label("Woanders ablegen", systemImage: "folder") }
            Button { FilingActions.undo(app, item) } label: { Label("Rückgängig", systemImage: "arrow.uturn.backward") }
        } label: {
            Image(systemName: "checkmark.icloud").font(.system(size: 12, weight: .medium))
                .foregroundColor(item.state == "done" ? filedBlue : p.text3)
                .frame(width: 24, height: 24)
                .background(Circle().fill(p.card.opacity(0.92)))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Abgelegt: \(item.place)")
        .sheet(isPresented: $moving) {
            FilingMoveSheet(item: item, close: { moving = false })
                .environmentObject(app)
                .environment(\.palette, p)
                .presentationDetents([.medium, .large])
        }
    }
}

// ---------------------------------------------------------------- Ordner auf dem iPhone

/// Der Kern darf nicht in fremde Ordner schreiben. Darum merkt sich die App die Freigabe des gewählten
/// Ordners (Lesezeichen) und schreibt selbst, was der Kern über `filingLocalJobs` meldet (wie Android).
/// Im Kern steht dafür nur eine Marke, die mit „content://“ beginnt.
enum LocalFiling {
    /// Die Freigabe liegt als kleine Datei bei den App-Daten.
    private static var store: URL { URL(fileURLWithPath: AppCore.dataDir).appendingPathComponent("ablage-ordner.bookmark") }
    private static let marker = "content://ios-ordner/"

    /// Merkt sich die Freigabe und liefert die Marke für den Kern.
    static func save(_ url: URL) -> String? {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesAndRelativeTo: nil, relativeTo: nil) else { return nil }
        guard (try? data.write(to: store)) != nil else { return nil }
        return marker + url.lastPathComponent
    }

    static func name(_ path: String) -> String {
        let n = path.hasPrefix(marker) ? String(path.dropFirst(marker.count)) : ""
        return n.isEmpty ? "Gewählter Ordner" : n
    }

    private static func folder() -> URL? {
        guard let data = try? Data(contentsOf: store) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    /// Schreibt, was ansteht. Liefert, wie viele Dateien neu im Ordner liegen.
    static func writeJobs() async -> Int {
        guard let setup = await AppCore.quiet("Ablage", { $0.filingSetup() }), setup.localOn, setup.localByApp else { return 0 }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async { cont.resume(returning: work()) }
        }
    }

    private static func work() -> Int {
        guard let engine = AppCore.engine, let root = folder() else { return 0 }
        let ok = root.startAccessingSecurityScopedResource()
        defer { if ok { root.stopAccessingSecurityScopedResource() } }
        var written = 0
        for _ in 0..<10 {
            let jobs = engine.filingLocalJobs(limit: 10)
            if jobs.isEmpty { break }
            for job in jobs {
                do {
                    let path = try run(root, job)
                    engine.filingLocalDone(id: job.id, ok: true, path: path, error: "")
                    if job.op == "write" { written += 1 }
                } catch {
                    engine.filingLocalDone(id: job.id, ok: false, path: "", error: error.localizedDescription)
                }
            }
        }
        return written
    }

    private static func dir(_ root: URL, _ path: String) -> URL {
        var url = root
        for part in path.components(separatedBy: "/") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
            url.appendPathComponent(part, isDirectory: true)
        }
        return url
    }

    private static func run(_ root: URL, _ job: FilingLocalJob) throws -> String {
        let fm = FileManager.default
        if job.op == "delete" {
            try? fm.removeItem(at: dir(root, job.folder).appendingPathComponent(job.name))
            return ""
        }
        let target = dir(root, job.folder)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let file = target.appendingPathComponent(job.name)
        let same = (try? Data(contentsOf: file)) == job.data
        if !same { try job.data.write(to: file) }
        if !job.oldName.isEmpty && (job.oldFolder != job.folder || job.oldName != job.name) {
            try? fm.removeItem(at: dir(root, job.oldFolder).appendingPathComponent(job.oldName))
        }
        return job.folder + "/" + job.name
    }
}

/// Ordner auswählen über die Dateien-App.
@MainActor
final class FolderPicker: NSObject, UIDocumentPickerDelegate {
    private static var keep: FolderPicker?
    private let done: (URL?) -> Void

    private init(done: @escaping (URL?) -> Void) { self.done = done }

    static func show(_ done: @escaping (URL?) -> Void) {
        guard let host = RootHost.current else { done(nil); return }
        let me = FolderPicker(done: done)
        keep = me
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder])
        picker.delegate = me
        (host.presentedViewController ?? host).present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        done(urls.first)
        Self.keep = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        done(nil)
        Self.keep = nil
    }
}

// ---------------------------------------------------------------- Ablauf im Hintergrund

extension AppModel {
    /// Neue Anhänge einordnen und hochladen bzw. in den Ordner auf dem iPhone schreiben.
    /// Läuft nach jedem Abholen; ist die Ablage aus, kostet es nichts.
    func runFiling() {
        if filingRunning { return }
        filingRunning = true
        Task {
            var filed = 0
            for _ in 0..<40 {
                guard let step = await AppCore.quiet("Ablage", { $0.filingStep(limit: 5) }) else { break }
                filed += Int(step.filed)
                filed += await LocalFiling.writeJobs()
                if !step.more { break }
            }
            let hint = await AppCore.quiet("Ablage", { $0.filingHint() }) ?? ""
            if filingHint != hint { filingHint = hint }
            if filed > 0 { filingVersion += 1 }
            filingRunning = false
        }
    }

    func filingChanged() {
        filingVersion += 1
        Task {
            let hint = await AppCore.quiet("Ablage", { $0.filingHint() }) ?? ""
            if filingHint != hint { filingHint = hint }
        }
        runFiling()
    }

    /// Google Drive verbinden: Anmeldung im Browser in der App, danach legt Mail42 seinen Ordner „Mail42“ an.
    func connectDrive() {
        if driveWaiting { return }
        driveWaiting = true
        Task {
            var safari: SFSafariViewController?
            do {
                let link = try await AppCore.run { try $0.filingDriveBegin() }
                guard let url = URL(string: link), let host = RootHost.current else {
                    AppCore.engine.filingDriveCancel()
                    driveWaiting = false
                    show("Die Anmeldeseite ließ sich nicht öffnen.")
                    return
                }
                let vc = SFSafariViewController(url: url)
                safari = vc
                host.present(vc, animated: true)
                let setup = try await AppCore.run { try $0.filingDriveFinish() }
                vc.dismiss(animated: true)
                driveWaiting = false
                show(setup.driveEmail.isEmpty ? "Google Drive verbunden" : "Google Drive verbunden (\(setup.driveEmail))")
                filingChanged()
            } catch {
                safari?.dismiss(animated: true)
                driveWaiting = false
                show(error.text)
            }
        }
    }

    func cancelDrive() {
        AppCore.engine.filingDriveCancel()
        driveWaiting = false
    }
}
