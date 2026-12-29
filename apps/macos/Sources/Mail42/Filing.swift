import SwiftUI
import AppKit

/// Hellblau für Schalter und Links, Orange nur für „Achtung“ (Kais Farbregeln).
private let filedBlue = Color(red: 0x58 / 255, green: 0xB4 / 255, blue: 0xFF / 255)
private let achtung = Color(red: 1, green: 0x7A / 255, blue: 0x1A / 255)

/// Anhänge automatisch ablegen (Kai, 13.12.2026, wie Android FilingScreen): Google Drive, ein Ordner auf dem Mac
/// oder die eigene Cloud (Nextcloud, Strato HiDrive). Ein Schalter, das Ziel, und nur wenn nötig eine Frage.
/// Auf dem Mac schreibt der Kern in den gewählten Ordner selbst (kein Android-Speicherzugriff nötig).
struct FilingSection: View {
    @EnvironmentObject var app: AppModel
    @State private var over: FilingOverview?
    @State private var moving: FiledItem?
    @State private var openItem: Int64?
    // Kai 28.12.2026: beim Einschalten ohne Ziel fragen „Wo sollen Anhänge hin?“
    @State private var askWhere = false
    @State private var davOpen = false

    var body: some View {
        let p = app.modePalette
        VStack(alignment: .leading, spacing: 12) {
            if let o = over {
                content(o, o.setup, p)
            } else {
                Text("Lädt …").font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            }
        }
        .onAppear { reload() }
        .onChange(of: app.filingVersion) { _ in reload() }
        .sheet(isPresented: $askWhere) {
            WhereSheet(palette: p,
                       onDrive: { askWhere = false; pickDrive() },
                       onFolder: { askWhere = false; DispatchQueue.main.async { pickFolder(enable: true) } },
                       onCloud: { askWhere = false; DispatchQueue.main.async { davOpen = true } },
                       onCancel: { askWhere = false })
        }
        .sheet(isPresented: $davOpen) {
            DavSheet(palette: p, onCancel: { davOpen = false }) { url, user, pass in
                do {
                    let s = try await AppCore.run { try $0.filingDavConnect(url: url, user: user, password: pass) }
                    if !s.enabled { _ = try? await AppCore.run { try $0.setFiling(enabled: true, driveOn: s.driveOn, localOn: s.localOn, localPath: s.localPath) } }
                    davOpen = false
                    app.showToast("Cloud verbunden. Anhänge kommen in den Ordner „Mail42“.")
                    app.filingChanged()
                    return nil
                } catch {
                    return error.text.isEmpty ? "Verbinden ging nicht" : error.text
                }
            }
        }
        .sheet(item: $moving) { item in
            MoveSheet(item: item, palette: p, onCancel: { moving = nil }) { folder in
                moving = nil
                Task {
                    do {
                        let moved = try await AppCore.run { try $0.filingMove(id: item.id, folder: folder) }
                        app.showToast("Verschoben nach \(moved.folder.replacingOccurrences(of: "/", with: " › ")). Mail42 merkt sich das.")
                    } catch {
                        app.showMessage(error.text.isEmpty ? "Verschieben ging nicht" : error.text)
                    }
                    app.filingChanged()
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ o: FilingOverview, _ setup: FilingSetup, _ p: Palette) -> some View {
        Text("Mail42 legt Anhänge von selbst in passende Ordner, zum Beispiel Rechnungen je Projekt. Gefragt wird nur bei einem ganz neuen Ordner. Der Anhang bleibt immer auch in der Mail.")
            .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)

        card(p) {
            line("Automatisch ablegen",
                 setup.enabled ? (setup.aiReady ? "Die KI ordnet ein" : "Ordnet nach Stichwörtern ein, mit KI genauer") : "Aus", p) {
                Toggle("", isOn: Binding(get: { setup.enabled }, set: { on in
                    if on && !hasTarget(setup) { askWhere = true } else { change(setup, enabled: on) }
                }))
                .toggleStyle(SlimSwitchStyle()).labelsHidden()
            }
        }

        if !o.problem.isEmpty && setup.enabled {
            // Kai 28.12.2026: Der Hinweis muss sich anklicken lassen, wenn er ums neu Verbinden bittet.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(o.problem).font(Fonts.ui(12.5)).foregroundColor(achtung).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if o.problem.contains("verbinden") && !app.driveWaiting {
                    small("Neu verbinden") { if o.problem.contains("Cloud") { davOpen = true } else { app.connectDrive() } }
                }
            }
        }

        caps("Wohin", p)
        card(p) {
            line("Google Drive", app.driveWaiting ? "Warte auf die Anmeldung im Browser …"
                 : setup.driveConnected ? "Ordner „Mail42“" + (setup.driveEmail.isEmpty ? "" : " · \(setup.driveEmail)")
                 : "Noch nicht verbunden", p) {
                if setup.driveConnected {
                    Toggle("", isOn: Binding(get: { setup.driveOn }, set: { change(setup, drive: $0) }))
                        .toggleStyle(SlimSwitchStyle()).labelsHidden()
                } else if app.driveWaiting {
                    small("Abbrechen") { app.cancelDrive() }
                } else {
                    small("Verbinden") { app.connectDrive() }
                }
            }
            if setup.driveConnected {
                trailingAction("Trennen", p) {
                    Task { _ = await AppCore.quiet("Drive trennen") { $0.filingDriveDisconnect() }; app.filingChanged() }
                }
            }
            divider(p)
            let hasFolder = !setup.localPath.isEmpty
            line("Ordner auf dem Mac", hasFolder ? folderName(setup.localPath) : "Zum Beispiel Dokumente › Mail42", p) {
                if hasFolder {
                    Toggle("", isOn: Binding(get: { setup.localOn }, set: { change(setup, local: $0) }))
                        .toggleStyle(SlimSwitchStyle()).labelsHidden()
                } else {
                    small("Ordner wählen") { pickFolder(enable: false) }
                }
            }
            if hasFolder {
                trailingAction("Anderen Ordner wählen", p) { pickFolder(enable: false) }
            }
            divider(p)
            line("Nextcloud · HiDrive", setup.davConnected ? "Ordner „Mail42“ · " + davHost(setup.davUrl) : "Eigene Cloud über WebDAV", p) {
                if setup.davConnected {
                    Toggle("", isOn: Binding(get: { setup.davOn }, set: { on in
                        Task { _ = await AppCore.quiet("Cloud") { try $0.setFilingDav(on: on) }; app.filingChanged() }
                    }))
                    .toggleStyle(SlimSwitchStyle()).labelsHidden()
                } else {
                    small("Verbinden") { davOpen = true }
                }
            }
            if setup.davConnected {
                trailingAction("Trennen", p) {
                    Task { _ = await AppCore.quiet("Cloud trennen") { $0.filingDavDisconnect() }; app.filingChanged() }
                }
            }
        }
        Text("OneDrive, Dropbox und iCloud gehen am Mac über deren Ordner: einfach diesen Ordner oben wählen.")
            .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).fixedSize(horizontal: false, vertical: true)

        // Die einzige Frage: ein ganz neuer Hauptordner.
        ForEach(o.waiting, id: \.category) { w in
            card(p) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Neuer Ordner „\(w.category)“?").font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary)
                    Text((w.count == 1 ? "1 Datei wartet" : "\(w.count) Dateien warten") + ", z. B. " + w.examples.joined(separator: ", "))
                        .font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(2)
                    HStack(spacing: 8) {
                        Button("Anlegen") { answer(w.category, true) }.buttonStyle(AccentButtonStyle(palette: p))
                        Button("Nein, Sonstiges") { answer(w.category, false) }.buttonStyle(SoftButtonStyle(palette: p))
                    }
                    .padding(.top, 6)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        OldAttachmentsCard(palette: p, onDone: { reload() })

        if !o.recent.isEmpty {
            caps("Zuletzt abgelegt" + (o.filed > 0 ? " · \(o.filed)" : ""), p)
            card(p) {
                ForEach(Array(o.recent.enumerated()), id: \.element.id) { i, it in
                    if i > 0 { divider(p) }
                    FiledRow(item: it, open: openItem == it.id, palette: p,
                             onToggle: { withAnimation(Motion.soft) { openItem = openItem == it.id ? nil : it.id } },
                             onMove: { moving = it })
                }
            }
        }
        Group {
        if o.queued > 0 {
            Text("\(o.queued) warten auf das Hochladen, z. B. bis wieder Netz da ist.")
                .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
        }
        if !setup.categories.isEmpty {
            Text("Ordner: " + setup.categories.joined(separator: " · "))
                .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).fixedSize(horizontal: false, vertical: true)
        }
        }
    }

    // ---------- Handlungen ----------

    private func reload() {
        Task { over = try? await AppCore.run { $0.filingOverview() } }
    }

    private func hasTarget(_ s: FilingSetup) -> Bool {
        (s.driveConnected && s.driveOn) || (s.localOn && !s.localPath.isEmpty) || (s.davConnected && s.davOn)
    }

    private func change(_ s: FilingSetup, enabled: Bool? = nil, drive: Bool? = nil, local: Bool? = nil, path: String? = nil) {
        let e = enabled ?? s.enabled, d = drive ?? s.driveOn, l = local ?? s.localOn, pa = path ?? s.localPath
        Task {
            _ = await AppCore.quiet("Ablage") { try $0.setFiling(enabled: e, driveOn: d, localOn: l, localPath: pa) }
            app.filingChanged()
        }
    }

    private func pickDrive() {
        guard let s = over?.setup else { return }
        Task {
            _ = await AppCore.quiet("Ablage") { try $0.setFiling(enabled: true, driveOn: true, localOn: s.localOn, localPath: s.localPath) }
            app.filingChanged()
            if !s.driveConnected { app.connectDrive() }
        }
    }

    private func pickFolder(enable: Bool) {
        guard let s = over?.setup else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Diesen Ordner nehmen"
        panel.message = "Wo sollen die Anhänge hin? Mail42 legt darin je Konto einen Ordner an."
        if !s.localPath.isEmpty { panel.directoryURL = URL(fileURLWithPath: s.localPath) }
        else { panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        change(s, enabled: enable ? true : nil, local: true, path: url.path)
    }

    private func answer(_ category: String, _ accept: Bool) {
        Task {
            if let o = await AppCore.quiet("Ablage-Frage", { try $0.filingAnswer(category: category, accept: accept) }) { over = o }
            app.filingChanged()
        }
    }

    // ---------- Bausteine ----------

    private func card<C: View>(_ p: Palette, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) { c() }
            .frame(maxWidth: 620, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(p.separator))
    }

    private func line<T: View>(_ title: String, _ summary: String, _ p: Palette, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Fonts.ui(13.5)).foregroundColor(p.textPrimary)
                if !summary.isEmpty { Text(summary).font(Fonts.ui(12)).foregroundColor(p.textTertiary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14).frame(minHeight: 50)
    }

    private func trailingAction(_ title: String, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        HStack { Spacer(); FilingLink(title: title, color: p.textTertiary, action: action) }
            .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func divider(_ p: Palette) -> some View {
        Rectangle().fill(p.separator).frame(height: 1).padding(.leading, 14)
    }

    private func caps(_ text: String, _ p: Palette) -> some View {
        Text(text.uppercased()).font(Fonts.ui(11, .semibold)).tracking(0.8).foregroundColor(p.textTertiary).padding(.top, 4)
    }

    private func small(_ title: String, _ action: @escaping () -> Void) -> some View {
        FilingLink(title: title, color: filedBlue, action: action)
    }

    private func folderName(_ path: String) -> String {
        let home = NSHomeDirectory()
        let short = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        let parts = short.split(separator: "/").map(String.init)
        return parts.isEmpty ? path : parts.joined(separator: " › ")
    }

    private func davHost(_ url: String) -> String { URL(string: url)?.host ?? url }
}

extension FiledItem: Identifiable {}

/// Kleiner Text-Knopf in Hellblau (oder grau).
struct FilingLink: View {
    let title: String
    let color: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(Fonts.ui(12.5, .medium)).foregroundColor(color)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? color.opacity(0.10) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Eine abgelegte Datei: ein Klick klappt Grund und Handlungen auf.
private struct FiledRow: View {
    let item: FiledItem
    let open: Bool
    let palette: Palette
    let onToggle: () -> Void
    let onMove: () -> Void
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = palette
        let failed = item.state == "error"
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: failed ? "exclamationmark.icloud" : "checkmark.icloud")
                        .font(.system(size: 13)).foregroundColor(failed ? achtung : filedBlue).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(Fonts.ui(13)).foregroundColor(p.textPrimary).lineLimit(1)
                        Text(failed ? "Ging nicht, wird nicht mehr versucht" : item.place)
                            .font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(item.dateLabel).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if !item.reason.isEmpty {
                    Text(item.reason).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).padding(.leading, 28)
                }
                HStack(spacing: 2) {
                    if !item.driveLink.isEmpty, let url = URL(string: item.driveLink) {
                        FilingLink(title: "Öffnen", color: filedBlue) { NSWorkspace.shared.open(url) }
                    } else if !item.localPath.isEmpty {
                        FilingLink(title: "Im Finder zeigen", color: filedBlue) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.localPath)])
                        }
                    }
                    FilingLink(title: "Verschieben", color: filedBlue, action: onMove)
                    FilingLink(title: "Rückgängig", color: p.textSecondary) {
                        Task {
                            do {
                                try await AppCore.run { try $0.filingUndo(id: item.id) }
                                app.showToast("Ablage zurückgenommen. Der Anhang bleibt in der Mail.")
                            } catch { app.showMessage(error.text.isEmpty ? "Ging nicht" : error.text) }
                            app.filingChanged()
                        }
                    }
                }
                .padding(.leading, 20)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

/// „Alte Anhänge ablegen“: Zeitraum wählen, durchsehen lassen, Vorschau, ein OK.
private struct OldAttachmentsCard: View {
    let palette: Palette
    let onDone: () -> Void
    @EnvironmentObject var app: AppModel
    @State private var range = 365
    @State private var scan: FilingScan?
    @State private var plan: FilingPlan?
    @State private var running = false

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 8) {
            Text("ALTE ANHÄNGE ABLEGEN").font(Fonts.ui(11, .semibold)).tracking(0.8).foregroundColor(p.textTertiary).padding(.top, 4)
            VStack(alignment: .leading, spacing: 8) { inner(p) }
                .padding(14)
                .frame(maxWidth: 620, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(p.separator))
        }
    }

    @ViewBuilder
    private func inner(_ p: Palette) -> some View {
        if running {
            let s = scan
            Text(s == nil || s!.total == 0 ? "Sieht nach …" : "Sieht nach … \(s!.done) von \(s!.total) Mails")
                .font(Fonts.ui(13)).foregroundColor(p.textSecondary)
        } else if let pl = plan, pl.files == 0 {
            Text(pl.duplicates > 0 ? "Alles schon abgelegt." : "Keine weiteren Anhänge gefunden.")
                .font(Fonts.ui(13)).foregroundColor(p.textSecondary)
            Button("OK") { discard() }.buttonStyle(SoftButtonStyle(palette: p))
        } else if let pl = plan {
            Text("\(pl.files) Dateien in \(pl.groups.count) Ordner").font(Fonts.ui(14, .semibold)).foregroundColor(p.textPrimary)
            if pl.duplicates > 0 {
                Text("\(pl.duplicates) doppelte bleiben weg").font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(pl.groups.prefix(12).enumerated()), id: \.offset) { _, g in
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 12)).foregroundColor(p.textTertiary)
                        Text(g.folder.replacingOccurrences(of: "/", with: " › ")).font(Fonts.ui(13)).foregroundColor(p.textPrimary).lineLimit(1)
                        Spacer(minLength: 6)
                        if g.newCategory { Text("neu").font(Fonts.ui(11)).foregroundColor(filedBlue) }
                        Text("\(g.count)").font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
                    }
                }
                if pl.groups.count > 12 {
                    Text("und \(pl.groups.count - 12) weitere").font(Fonts.ui(11.5)).foregroundColor(p.textTertiary)
                }
            }
            HStack(spacing: 8) {
                Button("Ablegen") {
                    Task {
                        _ = await AppCore.quiet("Alte Anhänge") { try $0.filingScanApply() }
                        plan = nil
                        app.showToast("Wird abgelegt. Das läuft im Hintergrund weiter.")
                        app.filingChanged()
                        onDone()
                    }
                }
                .buttonStyle(AccentButtonStyle(palette: p))
                Button("Verwerfen") { discard() }.buttonStyle(SoftButtonStyle(palette: p))
            }
            .padding(.top, 4)
        } else {
            Text("Mail42 sieht das Postfach durch und zeigt vorher, was wohin kommt.")
                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary)
            HStack(spacing: 6) {
                ForEach([(30, "1 Monat"), (365, "1 Jahr"), (0, "Alles")], id: \.0) { item in
                    let days = item.0, label = item.1
                    let on = range == days
                    Button { range = days } label: {
                        Text(label).font(Fonts.ui(12.5, on ? .semibold : .regular))
                            .foregroundColor(on ? p.textPrimary : p.textSecondary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(on ? p.surface : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Durchsehen") { start() }.buttonStyle(SoftButtonStyle(palette: p))
        }
    }

    private func discard() {
        plan = nil
        Task { _ = await AppCore.quiet("Alte Anhänge") { $0.filingScanCancel() } }
    }

    private func start() {
        running = true
        plan = nil
        let days = range
        Task {
            let now = Int64(Date().timeIntervalSince1970)
            let from: Int64 = days == 0 ? 0 : now - Int64(days) * 86_400
            scan = try? await AppCore.run { $0.filingScanStart(from: from, to: now + 60) }
            while scan?.finished == false {
                do {
                    scan = try await AppCore.run { try $0.filingScanStep(limit: 10) }
                } catch {
                    app.showMessage(error.text.isEmpty ? "Durchsehen ging nicht" : error.text)
                    break
                }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            plan = try? await AppCore.run { $0.filingScanPlan() }
            running = false
        }
    }
}

/// „Wo sollen Anhänge hin?“ – drei Wege, ohne Fachwörter.
private struct WhereSheet: View {
    let palette: Palette
    let onDrive: () -> Void
    let onFolder: () -> Void
    let onCloud: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 8) {
            Text("Wo sollen Anhänge hin?").font(Fonts.ui(18, .semibold)).foregroundColor(p.textPrimary).padding(.bottom, 6)
            choice("Google Drive", "Anmelden mit Google", p, onDrive)
            choice("Ordner auf dem Mac", "Zum Beispiel Dokumente › Mail42, auch iCloud, OneDrive oder Dropbox", p, onFolder)
            choice("Nextcloud oder Strato HiDrive", "Nur Adresse, Benutzer und Passwort", p, onCloud)
            HStack {
                Spacer()
                Button("Abbrechen", action: onCancel).buttonStyle(SoftButtonStyle(palette: p)).keyboardShortcut(.cancelAction)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 420)
        .background(p.card)
    }

    private func choice(_ title: String, _ line: String, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Fonts.ui(14, .medium)).foregroundColor(p.textPrimary)
                Text(line).font(Fonts.ui(12)).foregroundColor(p.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.separator))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Eigene Cloud verbinden: Adresse, Benutzer, (App-)Passwort.
private struct DavSheet: View {
    let palette: Palette
    let onCancel: () -> Void
    /// Liefert nil bei Erfolg, sonst den Fehlertext.
    let onConnect: @MainActor (String, String, String) async -> String?
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        let p = palette
        let ready = !busy && !url.trimmingCharacters(in: .whitespaces).isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty && !pass.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            Text("Nextcloud · HiDrive").font(Fonts.ui(18, .semibold)).foregroundColor(p.textPrimary)
            Text("Bei Nextcloud reicht die Adresse, z. B. cloud.firma.de. Bei HiDrive: hidrive.strato.com. Am besten ein App-Passwort nehmen.")
                .font(Fonts.ui(12.5)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
            TextField("Adresse", text: $url).textFieldStyle(.roundedBorder).onChange(of: url) { _ in error = "" }
            TextField("Benutzer", text: $user).textFieldStyle(.roundedBorder).onChange(of: user) { _ in error = "" }
            SecureField("Passwort", text: $pass).textFieldStyle(.roundedBorder).onChange(of: pass) { _ in error = "" }
            if !error.isEmpty {
                Text(error).font(Fonts.ui(12.5)).foregroundColor(p.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Abbrechen", action: onCancel).buttonStyle(SoftButtonStyle(palette: p)).disabled(busy).keyboardShortcut(.cancelAction)
                Button(busy ? "Prüfe …" : "Verbinden") {
                    busy = true
                    Task {
                        let e = await onConnect(url, user, pass)
                        busy = false
                        if let e { error = e }
                    }
                }
                .buttonStyle(AccentButtonStyle(palette: p)).disabled(!ready).opacity(ready ? 1 : 0.5)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 440)
        .background(p.card)
    }
}

/// Ordner wählen: vorhandene oder einen neuen eintippen („Auto/Werkstatt“).
private struct MoveSheet: View {
    let item: FiledItem
    let palette: Palette
    let onCancel: () -> Void
    let onPick: (String) -> Void
    @State private var folders: [String] = []
    @State private var typed = ""

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 10) {
            Text("„\(item.name)“ ablegen in").font(Fonts.ui(16, .semibold)).foregroundColor(p.textPrimary).lineLimit(2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(folders, id: \.self) { f in
                        let here = f == item.folder
                        Button { onPick(f) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder").font(.system(size: 13)).foregroundColor(here ? filedBlue : p.textTertiary)
                                Text(f.replacingOccurrences(of: "/", with: " › ")).font(Fonts.ui(13.5)).foregroundColor(here ? filedBlue : p.textPrimary)
                                Spacer()
                            }
                            .padding(.vertical, 7).padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(here)
                    }
                }
            }
            .frame(maxHeight: 320)
            TextField("Neuer Ordner, z. B. Auto/Werkstatt", text: $typed).textFieldStyle(.roundedBorder)
                .onChange(of: typed) { v in if v.count > 80 { typed = String(v.prefix(80)) } }
            HStack(spacing: 8) {
                Spacer()
                Button("Abbrechen", action: onCancel).buttonStyle(SoftButtonStyle(palette: p)).keyboardShortcut(.cancelAction)
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Ablegen") { onPick(typed.trimmingCharacters(in: .whitespaces)) }
                        .buttonStyle(AccentButtonStyle(palette: p)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(p.card)
        .task { folders = (try? await AppCore.run { $0.filingFolders() }) ?? [] }
    }
}

/// Die leise Zeile über der Mailliste, nur wenn die Ablage etwas braucht.
struct FilingHintStrip: View {
    let hint: String
    let palette: Palette
    @EnvironmentObject var app: AppModel

    var body: some View {
        let p = palette
        Button { app.openSettings(section: "Anhänge ablegen") } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.icloud").font(.system(size: 11)).foregroundColor(filedBlue)
                Text(hint).font(Fonts.ui(12)).foregroundColor(p.textSecondary).lineLimit(1)
                Spacer(minLength: 4)
                Text("Ansehen").font(Fonts.ui(12, .semibold)).foregroundColor(filedBlue)
            }
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(p.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Im Lesefenster unter den Anhängen: wo die Dateien dieser Mail abgelegt sind.
struct FiledLine: View {
    let messageId: Int64
    let palette: Palette
    @EnvironmentObject var app: AppModel
    @State private var items: [FiledItem] = []

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 3) {
            ForEach(items) { it in
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.icloud").font(.system(size: 11))
                        .foregroundColor(it.state == "done" ? filedBlue : p.textTertiary)
                    Text(label(it)).font(Fonts.ui(11.5)).foregroundColor(p.textTertiary).lineLimit(1)
                    if it.state == "done", !it.driveLink.isEmpty, let url = URL(string: it.driveLink) {
                        FilingLink(title: "Öffnen", color: filedBlue) { NSWorkspace.shared.open(url) }
                    } else if it.state == "done", !it.localPath.isEmpty {
                        FilingLink(title: "Im Finder zeigen", color: filedBlue) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: it.localPath)])
                        }
                    }
                }
            }
        }
        .task(id: "\(messageId)-\(app.filingVersion)") {
            let id = messageId
            items = ((try? await AppCore.run { $0.filingForMessage(messageId: id) }) ?? []).filter { $0.state != "undone" }
        }
    }

    private func label(_ it: FiledItem) -> String {
        switch it.state {
        case "done": return "\(it.name): abgelegt in \(it.place)"
        case "wait": return "\(it.name): wartet auf ein Ja zum Ordner „\(it.folder.split(separator: "/").first.map(String.init) ?? it.folder)“"
        case "error": return "\(it.name): Ablage ging nicht"
        default: return "\(it.name): wird abgelegt in \(it.folder.replacingOccurrences(of: "/", with: " › "))"
        }
    }
}
