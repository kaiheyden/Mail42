import AppKit
import Foundation

/// Startoptionen für Tests und Bildschirmfotos, z. B.
/// `Mail42 --data-dir=/tmp/m42 --demo --view=message --theme=dark --no-intro --shot=/tmp/a.png`.
/// Im normalen Betrieb werden keine Optionen übergeben.
struct LaunchOptions {
    var dataDir: String?
    var demo = false
    /// home, inbox, message, selection, compose, settings, intro, sort, widgets, signature, window, pdf
    var view: String?
    var theme: String?
    var noIntro = false
    /// Nur für die automatischen Bildschirmfotos: Fensterinhalt als PNG ablegen und beenden.
    var shot: String?
    var shotDelay: Double = 6

    static let current: LaunchOptions = parse(Array(CommandLine.arguments.dropFirst()))

    static func parse(_ args: [String]) -> LaunchOptions {
        var o = LaunchOptions()
        for arg in args {
            let parts = arg.split(separator: "=", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) : nil
            switch parts[0].lowercased() {
            case "--data-dir": o.dataDir = value
            case "--demo": o.demo = true
            case "--view": o.view = value?.lowercased()
            case "--theme": o.theme = value?.lowercased()
            case "--no-intro": o.noIntro = true
            case "--shot": o.shot = value
            case "--shot-delay": o.shotDelay = Double(value ?? "") ?? 6
            default: break
            }
        }
        return o
    }
}

/// Zugriff auf den gemeinsamen Rust-Kern. Alle Aufrufe laufen im Hintergrund, damit das Fenster nie hängt.
enum AppCore {
    private(set) static var engine: MailEngine!

    static let dataDir: String = {
        if let dir = LaunchOptions.current.dataDir, !dir.isEmpty {
            return (dir as NSString).expandingTildeInPath
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Mail42").path
    }()

    static func initialize() throws {
        try FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        let opened = Date()
        engine = try MailEngine.open(dataDir: dataDir)
        let seconds = Date().timeIntervalSince(opened)
        if seconds > 1 { Log.write(String(format: "Datenbank geöffnet und aufgeräumt in %.1f s", seconds)) }
        let options = LaunchOptions.current
        if options.demo { _ = try? engine.addDemoAccount() }
        if options.theme == "light" || options.theme == "dark" {
            var s = engine.settings()
            s.themeMode = options.theme == "dark" ? .dark : .light
            try? engine.saveSettings(settings: s)
        }
    }

    /// Arbeit im Hintergrund erledigen und das Ergebnis zurück auf den Hauptfaden bringen.
    static func run<T>(_ work: @escaping (MailEngine) throws -> T) async throws -> T {
        let engine = self.engine!
        return try await Task.detached(priority: .userInitiated) { try work(engine) }.value
    }

    /// Wie `run`, aber Fehler landen nur im Protokoll.
    @discardableResult
    static func quiet<T>(_ what: String, _ work: @escaping (MailEngine) throws -> T) async -> T? {
        do {
            return try await run(work)
        } catch {
            Log.write("\(what): \(error.text)")
            return nil
        }
    }
}

enum Log {
    private static let queue = DispatchQueue(label: "mail42.log")

    static func write(_ text: String) {
        let line = "\(stamp()) \(text)\n"
        queue.async {
            let path = (AppCore.dataDir as NSString).appendingPathComponent("mail42.log")
            if let handle = FileHandle(forWritingAtPath: path) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8) ?? Data())
                try? handle.close()
            } else {
                try? line.data(using: .utf8)?.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
}

extension Error {
    /// Fehlermeldung des Kerns in einfachen Worten (ohne „Mail42Error.Connection(message:)“).
    var text: String {
        if let e = self as? Mail42Error {
            switch e {
            case let .Storage(message), let .Connection(message), let .Authentication(message),
                 let .NotFound(message), let .InvalidInput(message), let .Credentials(message):
                return message
            }
        }
        return localizedDescription
    }
}

enum Shell {
    /// Datei oder Link mit dem Standardprogramm des Mac öffnen.
    @discardableResult
    static func open(_ target: String) -> Bool {
        let url = target.contains("://") ? URL(string: target) : URL(fileURLWithPath: target)
        guard let url else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// Die Datei im Finder zeigen und markieren.
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// Animationen aus (Kai, 13.12.2026, Pro › Darstellung „Animationen aus (für ältere Geräte)“), UiState `animations_off`.
enum AnimationSwitch { static var off = false }

/// Ohne Animationen, wenn sie in Mail42 ausgeschaltet sind oder macOS „Bewegung reduzieren“ an hat.
var animationsEnabled: Bool { !AnimationSwitch.off && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
