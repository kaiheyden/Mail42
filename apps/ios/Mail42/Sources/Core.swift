// Kern-Stand: Android-Zweig bis c353f45 (Antwort an anderes eigenes Konto, Aufklapp-Knöpfe, Geplant, Weiterleitungen im Original, Ablage über WebDAV, Ablage-Ordner je Konto, Kontaktfrage fremde Person, Drive-Ablage-Fix, Termintitel aus Inhalt, forward_many, WAL-Grenze, Tempo Runde 3, Office-Ansicht) + Mac 0fa83b5, df0ecad.
import Foundation
import UIKit

/// Startoptionen für Tests und Bildschirmfotos (Simulator: `xcrun simctl launch booted de.klug.mail42 --demo --view=list`).
/// Im normalen Betrieb gibt es keine.
struct LaunchOptions {
    var demo = false
    /// list, message, compose, settings, bigthought, intro, account, welcome, selection, kopf-offen, drawer …
    var view = ""
    var theme = ""
    var density = ""
    var funMode = ""
    var noIntro = false

    static let current: LaunchOptions = parse(Array(ProcessInfo.processInfo.arguments.dropFirst()))

    static func parse(_ args: [String]) -> LaunchOptions {
        var o = LaunchOptions()
        for arg in args {
            let parts = arg.split(separator: "=", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            switch parts[0].lowercased() {
            case "--demo": o.demo = true
            case "--view": o.view = value.lowercased()
            case "--theme": o.theme = value.lowercased()
            case "--density": o.density = value.lowercased()
            case "--fun-mode": o.funMode = value.lowercased()
            case "--no-intro": o.noIntro = true
            default: break
            }
        }
        return o
    }
}

/// Zugriff auf den gemeinsamen Rust-Kern. Alle Aufrufe laufen im Hintergrund, damit nichts ruckelt.
enum AppCore {
    private(set) static var engine: MailEngine!

    static let dataDir: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        var dir = base.appendingPathComponent("Mail42")
        // Postfach und Zwischenspeicher gehören nicht in die iCloud-Sicherung (groß und jederzeit neu ladbar).
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? dir.setResourceValues(values)
        return dir.path
    }()

    static func initialize() throws {
        // Kann zweimal kommen: erst ein Abruf im Hintergrund, dann der normale Start.
        if engine != nil { return }
        try FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        engine = try MailEngine.open(dataDir: dataDir)
    }

    /// Arbeit im Hintergrund erledigen und das Ergebnis zurückgeben.
    static func run<T>(_ work: @escaping (MailEngine) throws -> T) async throws -> T {
        let engine = self.engine!
        // Eigene GCD-Warteschlange statt Task.detached: Kernaufrufe blockieren (Netz, IDLE bis 25 Minuten).
        // Im kooperativen Swift-Thread-Pool legen ein paar davon alle Threads lahm, dann hängt die App.
        return try await withCheckedThrowingContinuation { cont in
            workQueue.async {
                do { cont.resume(returning: try work(engine)) } catch { cont.resume(throwing: error) }
            }
        }
    }

    private static let workQueue = DispatchQueue(label: "mail42.core", qos: .userInitiated, attributes: .concurrent)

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

    /// Die letzten Zeilen des Protokolls (für „Fehler melden“).
    static func tail(lines: Int) -> String {
        let path = (AppCore.dataDir as NSString).appendingPathComponent("mail42.log")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "(leer)" }
        return text.split(separator: "\n").suffix(lines).joined(separator: "\n")
    }

    static func write(_ text: String) {
        let line = "\(Date()) \(text)\n"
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
}

extension Error {
    /// Fehlermeldung des Kerns in einfachen Worten.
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

/// Hat jemand „Bewegung reduzieren“ eingeschaltet oder „Animationen aus“ (Kai 13.12.2026, für ältere
/// Geräte)? Dann erscheint alles sofort.
var animationsEnabled: Bool { !UIAccessibility.isReduceMotionEnabled && !AnimationSwitch.off }

enum AnimationSwitch {
    static var off = false
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}
