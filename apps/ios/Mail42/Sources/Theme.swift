import CoreText
import SwiftUI
import UIKit

extension UIColor {
    /// Farben aus dem Kern: `#RRGGBB` oder `#AARRGGBB` (Deckkraft vorn, wie in core/src/theme.rs).
    convenience init(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        guard h.hasPrefix("#") else {
            self.init(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            return
        }
        h.removeFirst()
        var value: UInt64 = 0
        Scanner(string: h).scanHexInt64(&value)
        let a, r, g, b: CGFloat
        if h.count == 8 {
            a = CGFloat((value >> 24) & 0xFF) / 255
            r = CGFloat((value >> 16) & 0xFF) / 255
            g = CGFloat((value >> 8) & 0xFF) / 255
            b = CGFloat(value & 0xFF) / 255
        } else if h.count == 6 {
            a = 1
            r = CGFloat((value >> 16) & 0xFF) / 255
            g = CGFloat((value >> 8) & 0xFF) / 255
            b = CGFloat(value & 0xFF) / 255
        } else {
            a = 1; r = 0.5; g = 0.5; b = 0.5
        }
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}

extension Color {
    init(hex: String) { self = Color(uiColor: UIColor(hex: hex)) }
    init(hex: String, alpha: Double) { self = Color(uiColor: UIColor(hex: hex)).opacity(alpha) }
}

/// Alle Farben einer Ansicht, aus dem Kern (core/src/theme.rs), damit alle Plattformen gleich aussehen.
struct Palette {
    let dark: Bool
    let page, card, background, list, surface, surfaceStrong, aiBackground: Color
    let text, text2, text3, separator, accent, onAccent, brand, onBrand, brandGlow, link, selection: Color
    let unread, flag, danger, success, successBackground: Color
    let radius, tileRadius: CGFloat
    let scale: CGFloat

    init(_ t: Theme, fontScale: FontScale = .medium) {
        let c = t.colors
        dark = t.dark
        page = Color(hex: c.page)
        card = Color(hex: c.card)
        background = Color(hex: c.background)
        list = Color(hex: c.list)
        surface = Color(hex: c.surface)
        surfaceStrong = Color(hex: c.surfaceStrong)
        aiBackground = Color(hex: c.aiBackground)
        text = Color(hex: c.textPrimary)
        text2 = Color(hex: c.textSecondary)
        text3 = Color(hex: c.textTertiary)
        separator = Color(hex: c.separator)
        accent = Color(hex: c.accent)
        onAccent = Color(hex: c.onAccent)
        brand = Color(hex: c.brand)
        onBrand = Color(hex: c.onBrand)
        brandGlow = Color(hex: c.brandGlow)
        link = Color(hex: c.link)
        selection = Color(hex: c.selection)
        unread = Color(hex: c.unreadDot)
        flag = Color(hex: c.flag)
        danger = Color(hex: c.danger)
        success = Color(hex: c.success)
        successBackground = Color(hex: c.successBackground)
        radius = CGFloat(t.metrics.cornerRadius)
        tileRadius = CGFloat(t.metrics.tileRadius)
        switch fontScale {
        case .small: scale = 0.93
        case .medium: scale = 1
        case .large: scale = 1.1
        }
    }

    /// Ersatz, solange der Kern noch nicht offen ist.
    static let fallback = Palette(dark: false)

    private init(dark: Bool) {
        self.dark = dark
        page = .white; card = .white; background = Color(white: 0.97); list = .white; surface = Color(white: 0.95)
        surfaceStrong = Color(white: 0.9); aiBackground = Color(white: 0.96)
        text = .black; text2 = .gray; text3 = Color(white: 0.6); separator = Color(white: 0.9)
        accent = .black; onAccent = .white; brand = .orange; onBrand = .white; brandGlow = .orange; link = .blue
        selection = Color(white: 0.93); unread = .orange; flag = .orange; danger = .red; success = .green
        successBackground = Color(white: 0.95); radius = 10; tileRadius = 16; scale = 1
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.fallback
}

private struct PlayfulKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }

    /// Panik-Modus (true, Standard) oder Seriöser Modus (false): ohne Pixelstaub, Spiel und 42-Witze.
    var playful: Bool {
        get { self[PlayfulKey.self] }
        set { self[PlayfulKey.self] = newValue }
    }
}

/// Schriften: Inter für alles (wie im Leitstand), Jost für die Wortmarke, Space Grotesk für die 42 und das Spiel.
enum Fonts {
    static func register() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files where ["ttf", "otf"].contains(file.pathExtension.lowercased()) {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(file as CFURL, .process, &error) {
                Log.write("Schrift \(file.lastPathComponent): \(error?.takeRetainedValue().localizedDescription ?? "?")")
            }
        }
    }

    static var scale: CGFloat = 1

    /// Ob eine Schrift da ist, nur einmal nachsehen: die Abfrage lief sonst bei jedem Text jeder Zeile
    /// (Scrollen der Mailliste, Kai 19.12.2026).
    private static var known: [String: Bool] = [:]
    private static func has(_ family: String) -> Bool {
        if let k = known[family] { return k }
        let k = !UIFont.fontNames(forFamilyName: family).isEmpty
        known[family] = k
        return k
    }

    /// Wie im Leitstand nur drei Textgrößen: klein (Zeit, Hinweise), normal, betont (Namen).
    static func snap(_ size: CGFloat) -> CGFloat {
        if size < 12 || size >= 17 { return size }
        if size < 13 { return 12.5 }
        if size < 15 { return 14 }
        return 15.5
    }

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular, exact: Bool = false) -> Font {
        let s = (exact ? size : snap(size)) * scale
        return has("Inter") ? .custom("Inter", fixedSize: s).weight(weight) : .system(size: s, weight: weight)
    }

    static func wordmark(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        has("Jost") ? .custom("Jost", fixedSize: size).weight(weight) : .system(size: size, weight: weight)
    }

    static func grotesk(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        has("Space Grotesk") ? .custom("Space Grotesk", fixedSize: size).weight(weight) : .system(size: size, weight: weight, design: .rounded)
    }
}

/// Eine Bewegung für alle Übergänge: gleich lang, gleich weich (Kai, 2026-12-05).
enum Motion {
    static let duration = 0.3
    static var spec: Animation { .timingCurve(0.4, 0, 0.2, 1, duration: animationsEnabled ? duration : 0) }
}

/// SF-Symbol für die Ordner-Symbole des Kerns.
func symbol(_ icon: SidebarIcon) -> String {
    switch icon {
    case .home: return "house"
    case .inbox: return "tray"
    case .flagged: return "flag"
    case .unread: return "envelope.badge"
    case .sent: return "paperplane"
    case .drafts: return "doc.text"
    case .archive: return "archivebox"
    case .trash: return "trash"
    case .junk: return "xmark.bin"
    case .account: return "tray"
    case .waiting: return "hourglass"
    case .category: return "circle.fill"
    case .attachment: return "paperclip"
    case .scheduled: return "clock"
    case .calendar: return "calendar"
    case .contacts: return "person.2"
    case .folder: return "folder"
    }
}
