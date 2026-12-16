import AppKit
import CoreText
import SwiftUI

extension Color {
    /// Farben aus dem Kern: `#RRGGBB` oder `#AARRGGBB` (mit Deckkraft vorn, wie in core/src/theme.rs).
    init(hex: String) {
        self = Color(nsColor: NSColor(hex: hex))
    }

    /// Dieselbe Farbe, aber durchscheinend (0 = unsichtbar, 1 = deckend).
    init(hex: String, alpha: Double) {
        self = Color(nsColor: NSColor(hex: hex).withAlphaComponent(alpha))
    }
}

extension NSColor {
    convenience init(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        guard h.hasPrefix("#") else {
            self.init(srgbRed: 0, green: 0, blue: 0, alpha: 0)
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
            a = 0; r = 0; g = 0; b = 0
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

/// Die Design-Werte des Kerns für SwiftUI. Dieselben Werte nutzt die Windows-App (ThemeService.cs),
/// damit beide gleich aussehen.
struct Palette {
    let dark: Bool
    let raw: ThemeColors
    let page, card, background, sidebar, list, surface, surfaceHover, surfaceStrong, aiBackground: Color
    let textPrimary, textSecondary, textTertiary, separator, accent, onAccent: Color
    let brand, onBrand, brandGlow, link, selection, hover, unreadDot, flag, danger, success, successBackground: Color
    /// Zartes Blau für Mails in der Liste (wie in der Windows-App).
    let rowHover, rowSelected, rowPressed: Color

    init(_ theme: Theme) {
        let c = theme.colors
        raw = c
        dark = theme.dark
        page = Color(hex: c.page)
        card = Color(hex: c.card)
        background = Color(hex: c.background)
        sidebar = Color(hex: c.sidebar)
        list = Color(hex: c.list)
        surface = Color(hex: c.surface)
        surfaceHover = Color(hex: c.surfaceHover)
        surfaceStrong = Color(hex: c.surfaceStrong)
        aiBackground = Color(hex: c.aiBackground)
        textPrimary = Color(hex: c.textPrimary)
        textSecondary = Color(hex: c.textSecondary)
        textTertiary = Color(hex: c.textTertiary)
        separator = Color(hex: c.separator)
        accent = Color(hex: c.accent)
        onAccent = Color(hex: c.onAccent)
        brand = Color(hex: c.brand)
        onBrand = Color(hex: c.onBrand)
        brandGlow = Color(hex: c.brandGlow)
        link = Color(hex: c.link)
        selection = Color(hex: c.selection)
        hover = Color(hex: c.hover)
        unreadDot = Color(hex: c.unreadDot)
        flag = Color(hex: c.flag)
        danger = Color(hex: c.danger)
        success = Color(hex: c.success)
        successBackground = Color(hex: c.successBackground)
        if theme.dark {
            rowHover = Color(hex: "#1F6AA5FF")
            rowSelected = Color(hex: "#336AA5FF")
            rowPressed = Color(hex: "#2A6AA5FF")
        } else {
            rowHover = Color(hex: "#172F7BF6")
            rowSelected = Color(hex: "#262F7BF6")
            rowPressed = Color(hex: "#1F2F7BF6")
        }
    }
}

/// Schriften: Inter für alles (wie im Leitstand), Jost für die Wortmarke, Space Grotesk für das Intro.
/// Die Schriftdateien liegen der App bei und werden beim Start angemeldet.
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

    /// Gewählte Schrift der Einstellungen; leer bedeutet Inter.
    static var family: String = ""

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name = family.isEmpty || family.hasPrefix("Inter") ? "Inter" : family
        // Ob es die Schrift gibt, nur einmal je Familie nachsehen (Kai, 16.12.2026: Ruckeln beim Scrollen).
        // Vorher fragte jede Zeile bei jedem Aufbau mehrmals das System nach der Schrift.
        let has: Bool
        if let known = fontKnown[name] {
            has = known
        } else {
            has = NSFont(name: name, size: 13) != nil || NSFontManager.shared.availableMembers(ofFontFamily: name) != nil
            fontKnown[name] = has
        }
        return has ? .custom(name, size: size).weight(weight) : .system(size: size, weight: weight)
    }
    private static var fontKnown: [String: Bool] = [:]

    static func wordmark(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        NSFontManager.shared.availableMembers(ofFontFamily: "Jost") != nil
            ? .custom("Jost", size: size).weight(weight)
            : .system(size: size, weight: weight)
    }

    static func grotesk(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        NSFontManager.shared.availableMembers(ofFontFamily: "Space Grotesk") != nil
            ? .custom("Space Grotesk", size: size).weight(weight)
            : .system(size: size, weight: weight, design: .rounded)
    }
}

/// SF-Symbol für die Seitenleisten-Symbole des Kerns.
func symbol(_ icon: SidebarIcon) -> String {
    switch icon {
    case .home: return "house"
    case .inbox: return "envelope"
    case .flagged: return "flag"
    case .unread: return "envelope.badge"
    case .sent: return "paperplane"
    case .drafts: return "doc.text"
    case .archive: return "archivebox"
    case .trash: return "trash"
    case .junk: return "xmark.bin"
    case .account: return "person.crop.circle"
    case .waiting: return "clock"
    case .category: return "circle.fill"
    case .attachment: return "paperclip"
    case .scheduled: return "timer"
    case .calendar: return "calendar"
    case .contacts: return "person.2"
    case .folder: return "folder"
    }
}

/// Schriftfarbe einer Kategorie: im Hellen abgedunkelt, im Dunklen aufgehellt, damit sie lesbar bleibt.
func categoryText(_ hex: String, dark: Bool) -> Color {
    let c = NSColor(hex: hex).usingColorSpace(.sRGB) ?? .gray
    func mix(_ v: CGFloat) -> CGFloat { dark ? v + (1 - v) * 0.55 : v * 0.62 }
    return Color(.sRGB, red: mix(c.redComponent), green: mix(c.greenComponent), blue: mix(c.blueComponent))
}

/// Schlanker Schalter (Kai, 05.12.2026: nicht so fett, dezentes Hellblau). Schmale Bahn, kleiner Knopf,
/// an = helles Blau, aus = zartes Grau. Wie auf Android.
struct SlimSwitchStyle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        // Kai, 14.12.2026: dasselbe kräftige Blau wie die Pfeile der Auswahlfelder (Systemakzent).
        let on = Color(nsColor: .controlAccentColor)
        let off = dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
        return HStack(spacing: 8) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? on : off)
                Circle().fill(Color.white).frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                    .padding(3)
            }
            .frame(width: 36, height: 20)
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.easeOut(duration: 0.16)) { configuration.isOn.toggle() } }
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? "Ein" : "Aus")
        }
    }
}

/// Weiche Übergänge überall (Kai, 13.12.2026: „keine harten Schnitte“). Mit „Bewegung reduzieren“ ohne Animation.
enum Motion {
    /// Auf- und Zuklappen, Ein- und Ausblenden.
    static var soft: Animation? { animationsEnabled ? .spring(response: 0.42, dampingFraction: 0.9) : nil }
    /// Wechsel zwischen Seiten (Mails, Einstellungen, Kalender …).
    static var page: Animation? { animationsEnabled ? .easeInOut(duration: 0.26) : nil }
}

/// Menüs fast schwarz wie der Kopfstreifen (Kai, 13.12.2026): dunkles Popover, stark gerundete Fläche.
struct DarkMenu: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: "#151517")))
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}

extension View {
    func darkMenu() -> some View { modifier(DarkMenu()) }
}
