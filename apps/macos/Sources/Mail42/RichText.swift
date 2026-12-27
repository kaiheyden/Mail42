import AppKit
import SwiftUI

/// Schreiben mit Formatierung wie in einer Textverarbeitung (Kai, 13.12.2026, alle Plattformen): Schrift, Größe,
/// fett, kursiv, unterstrichen, durchgestrichen, Farbe, Listen, Links, Formatierung weg.
/// Der Text liegt in einem echten macOS-Textfeld (NSTextView). Jede Änderung liefert den reinen Text (`body`)
/// und, sobald etwas formatiert ist, HTML (`bodyHtml`), das der Kern als HTML-Teil der Mail verschickt.
@MainActor
final class RichTextController: ObservableObject {
    weak var textView: NSTextView?
    @Published var bold = false
    @Published var italic = false
    @Published var underline = false
    /// Gewählte Schriftfarbe an der Schreibmarke, leer = Standard.
    @Published var color = ""
    /// Schrift und Größe an der Schreibmarke, für die Anzeige in der Leiste (Kai, 27.12.2026).
    @Published var sizeName = "11"
    @Published var fontName = "Standard"

    static let baseSize: CGFloat = 14.5
    /// Schriftgrößen der Leiste: Name, Punkt in der Mail, Größe im Fenster.
    /// Kai 27.12.2026: Größen in Punkt wie in einer Textverarbeitung. 11 pt ist der Standard (Schlüssel 0).
    static let sizes: [(String, Int, CGFloat)] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36].map { pt in
        ("\(pt)", pt == 11 ? 0 : pt, (CGFloat(pt) * baseSize / 11).rounded())
    }
    static let fonts: [(String, String)] = [
        ("Standard", ""),
        ("Arial", "Arial, Helvetica, sans-serif"),
        ("Calibri", "Calibri, Carlito, sans-serif"),
        ("Georgia", "Georgia, serif"),
        ("Times New Roman", "'Times New Roman', Times, serif"),
        ("Verdana", "Verdana, sans-serif"),
        ("Courier", "'Courier New', Courier, monospace"),
    ]
    static let colors: [(String, String)] = [
        ("Schwarz", ""), ("Grau", "#6B6B70"), ("Rot", "#D93025"), ("Orange", "#E8710A"),
        ("Grün", "#188038"), ("Blau", "#1A73E8"), ("Lila", "#8430CE"),
    ]

    // Eigene Merkmale: welche Schrift, Größe und Farbe ausdrücklich gewählt wurden (für das HTML).
    static let fontKey = NSAttributedString.Key("m42font")
    static let sizeKey = NSAttributedString.Key("m42size")
    static let colorKey = NSAttributedString.Key("m42color")

    static func baseFont(size: CGFloat = baseSize) -> NSFont {
        NSFont(name: "Inter", size: size) ?? NSFont.systemFont(ofSize: size)
    }

    func focus() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
    }

    /// Auf die Auswahl anwenden; ohne Auswahl gilt es für das, was als Nächstes getippt wird.
    private func apply(_ change: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        // Erst zurück ins Textfeld (ein Menü der Leiste kann es verlassen haben), dann ändern.
        if tv.window?.firstResponder !== tv { tv.window?.makeFirstResponder(tv) }
        let range = tv.selectedRange()
        if range.length == 0 {
            var attrs = tv.typingAttributes
            change(&attrs)
            tv.typingAttributes = attrs
        } else {
            guard tv.shouldChangeText(in: range, replacementString: nil) else { return }
            storage.beginEditing()
            storage.enumerateAttributes(in: range, options: []) { attrs, sub, _ in
                var a = attrs
                change(&a)
                storage.setAttributes(a, range: sub)
            }
            storage.endEditing()
            tv.didChangeText()
        }
        tv.window?.makeFirstResponder(tv)
        refreshState()
    }

    private var currentAttributes: [NSAttributedString.Key: Any] {
        guard let tv = textView else { return [:] }
        let r = tv.selectedRange()
        if r.length > 0, let s = tv.textStorage, r.location < s.length {
            return s.attributes(at: r.location, effectiveRange: nil)
        }
        return tv.typingAttributes
    }

    func refreshState() {
        let a = currentAttributes
        let traits = (a[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
        bold = traits.contains(.boldFontMask)
        italic = traits.contains(.italicFontMask)
        underline = (a[.underlineStyle] as? Int ?? 0) != 0
        color = a[Self.colorKey] as? String ?? ""
        let pt = a[Self.sizeKey] as? Int ?? 0
        sizeName = Self.sizes.first(where: { $0.1 == pt })?.0 ?? "11"
        let css = a[Self.fontKey] as? String ?? ""
        fontName = Self.fonts.first(where: { $0.1 == css })?.0 ?? "Standard"
    }

    func toggleBold() { toggleTrait(.boldFontMask, on: !bold) }
    func toggleItalic() { toggleTrait(.italicFontMask, on: !italic) }

    private func toggleTrait(_ trait: NSFontTraitMask, on: Bool) {
        apply { a in
            let font = a[.font] as? NSFont ?? Self.baseFont()
            a[.font] = on ? NSFontManager.shared.convert(font, toHaveTrait: trait)
                : NSFontManager.shared.convert(font, toNotHaveTrait: trait)
        }
    }

    func toggleUnderline() {
        let on = !underline
        apply { a in a[.underlineStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    func toggleStrike() {
        let on = (currentAttributes[.strikethroughStyle] as? Int ?? 0) == 0
        apply { a in a[.strikethroughStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    func setFont(_ css: String, name: String) {
        apply { a in
            let font = a[.font] as? NSFont ?? Self.baseFont()
            let traits = NSFontManager.shared.traits(of: font)
            var f: NSFont = css.isEmpty ? Self.baseFont(size: font.pointSize)
                : (NSFontManager.shared.font(withFamily: name == "Courier" ? "Courier New" : name, traits: [], weight: 5, size: font.pointSize)
                    ?? Self.baseFont(size: font.pointSize))
            if traits.contains(.boldFontMask) { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
            if traits.contains(.italicFontMask) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            a[.font] = f
            a[Self.fontKey] = css.isEmpty ? nil : css
        }
    }

    func setSize(pt: Int, display: CGFloat) {
        apply { a in
            let font = a[.font] as? NSFont ?? Self.baseFont()
            a[.font] = NSFontManager.shared.convert(font, toSize: display)
            a[Self.sizeKey] = pt == 0 ? nil : pt
        }
    }

    func setColor(_ hex: String) {
        let base = textView?.textColor ?? .textColor
        apply { a in
            a[.foregroundColor] = hex.isEmpty ? base : NSColor(hex: hex)
            a[Self.colorKey] = hex.isEmpty ? nil : hex
        }
        color = hex
    }

    /// Ausgewählte Zeilen als Liste („• “ oder „1. “); noch einmal nimmt die Zeichen wieder weg.
    func list(numbered: Bool) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let text = storage.string as NSString
        let lines = text.lineRange(for: tv.selectedRange())
        var starts: [Int] = []
        text.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { _, r, _, _ in starts.append(r.location) }
        if starts.isEmpty { starts = [lines.location] }
        let marked = starts.allSatisfy { s in
            let rest = text.substring(from: s)
            return numbered ? rest.range(of: #"^\d+\. "#, options: .regularExpression) != nil : rest.hasPrefix("• ")
        }
        guard tv.shouldChangeText(in: lines, replacementString: nil) else { return }
        storage.beginEditing()
        for (i, s) in starts.enumerated().reversed() {
            let rest = (storage.string as NSString).substring(from: s)
            if marked {
                let len = numbered ? (rest.range(of: #"^\d+\. "#, options: .regularExpression).map { rest.distance(from: rest.startIndex, to: $0.upperBound) } ?? 0) : 2
                storage.deleteCharacters(in: NSRange(location: s, length: len))
            } else {
                let attrs = s < storage.length ? storage.attributes(at: s, effectiveRange: nil) : tv.typingAttributes
                storage.insert(NSAttributedString(string: numbered ? "\(i + 1). " : "• ", attributes: attrs), at: s)
            }
        }
        storage.endEditing()
        tv.didChangeText()
        tv.window?.makeFirstResponder(tv)
    }

    func link(_ raw: String) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let u = raw.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty, u != "https://" else { return }
        let url = u.contains("://") || u.hasPrefix("mailto:") ? u : (u.contains("@") ? "mailto:" + u : "https://" + u)
        let range = tv.selectedRange()
        if range.length == 0 {
            var attrs = tv.typingAttributes
            attrs[.link] = url
            let piece = NSAttributedString(string: u, attributes: attrs)
            guard tv.shouldChangeText(in: range, replacementString: u) else { return }
            storage.insert(piece, at: range.location)
            tv.didChangeText()
            tv.setSelectedRange(NSRange(location: range.location + piece.length, length: 0))
            tv.typingAttributes.removeValue(forKey: .link)
        } else {
            guard tv.shouldChangeText(in: range, replacementString: nil) else { return }
            storage.addAttribute(.link, value: url, range: range)
            tv.didChangeText()
        }
        tv.window?.makeFirstResponder(tv)
    }

    /// Eine Korrektur der Rechtschreibprüfung übernehmen: das erste Vorkommen ersetzen, Formatierung bleibt.
    @discardableResult
    func replaceFirst(_ from: String, with to: String) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        let range = (storage.string as NSString).range(of: from)
        guard range.location != NSNotFound, tv.shouldChangeText(in: range, replacementString: to) else { return false }
        storage.replaceCharacters(in: range, with: to)
        tv.didChangeText()
        return true
    }

    func removeFormat() {
        let base = textView?.textColor ?? .textColor
        apply { a in
            let link = a[.link]
            a = [.font: Self.baseFont(), .foregroundColor: base]
            if let link { a[.link] = link }
        }
    }

    // ---------- HTML ----------

    /// HTML des formatierten Textes, leer wenn nichts formatiert ist (dann geht die Mail wie bisher raus).
    static func html(_ s: NSAttributedString) -> String {
        var formatted = false
        var out = "<div>"
        let full = NSRange(location: 0, length: s.length)
        s.enumerateAttributes(in: full, options: []) { a, range, _ in
            let raw = (s.string as NSString).substring(with: range)
            let traits = (a[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            var opening = "", closing = ""
            func wrap(_ tag: String, _ attrs: String = "") { opening += "<\(tag)\(attrs)>"; closing = "</\(tag)>" + closing }
            if let link = a[.link] {
                let href = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
                if !href.isEmpty { wrap("a", " href=\"\(escape(href))\""); formatted = true }
            }
            var style: [String] = []
            if let css = a[fontKey] as? String { style.append("font-family:\(css.replacingOccurrences(of: "\"", with: "'"))") }
            if let pt = a[sizeKey] as? Int { style.append("font-size:\(pt)pt") }
            if let hex = a[colorKey] as? String { style.append("color:\(hex)") }
            if !style.isEmpty { wrap("span", " style=\"\(style.joined(separator: ";"))\""); formatted = true }
            if traits.contains(.boldFontMask) { wrap("b"); formatted = true }
            if traits.contains(.italicFontMask) { wrap("i"); formatted = true }
            if (a[.underlineStyle] as? Int ?? 0) != 0 { wrap("u"); formatted = true }
            if (a[.strikethroughStyle] as? Int ?? 0) != 0 { wrap("s"); formatted = true }
            let parts = raw.components(separatedBy: "\n")
            for (i, part) in parts.enumerated() {
                if i > 0 { out += "</div><div>" }
                if !part.isEmpty { out += opening + escape(part) + closing }
            }
        }
        out += "</div>"
        if !formatted { return "" }
        // Leere Absätze sichtbar lassen.
        return out.replacingOccurrences(of: "<div></div>", with: "<div><br></div>")
    }

    private static func escape(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Ein gespeicherter Entwurf mit Formatierung: HTML wieder in formatierten Text verwandeln.
    static func attributed(html: String, color: NSColor) -> NSAttributedString? {
        let page = "<meta charset=\"utf-8\"><div style=\"font-family:Helvetica;font-size:11pt\">\(html)</div>"
        guard let data = page.data(using: .utf8),
              let parsed = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                          .characterEncoding: String.Encoding.utf8.rawValue],
                                                   documentAttributes: nil) else { return nil }
        let out = NSMutableAttributedString(string: parsed.string.hasSuffix("\n") ? String(parsed.string.dropLast()) : parsed.string)
        let full = NSRange(location: 0, length: out.length)
        out.setAttributes([.font: baseFont(), .foregroundColor: color], range: full)
        parsed.enumerateAttributes(in: full, options: []) { a, r, _ in
            var font = baseFont()
            if let f = a[.font] as? NSFont {
                let traits = NSFontManager.shared.traits(of: f)
                let family = f.familyName ?? ""
                if let match = fonts.first(where: { !$0.1.isEmpty && family.hasPrefix($0.0 == "Courier" ? "Courier" : $0.0) }),
                   let nf = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: baseSize) {
                    font = nf
                    out.addAttribute(fontKey, value: match.1, range: r)
                }
                // 11 pt im HTML ist der Standard; andere Größen auf die nächste Stufe der Leiste.
                let pt = Int((f.pointSize * 0.75).rounded())
                if pt != 11, let size = sizes.filter({ $0.1 != 0 }).min(by: { abs($0.1 - pt) < abs($1.1 - pt) }) {
                    font = NSFontManager.shared.convert(font, toSize: size.2)
                    out.addAttribute(sizeKey, value: size.1, range: r)
                }
                if traits.contains(.boldFontMask) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
                if traits.contains(.italicFontMask) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            }
            out.addAttribute(.font, value: font, range: r)
            if let c = (a[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
                let hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                if colors.contains(where: { $0.1 == hex }) {
                    out.addAttribute(.foregroundColor, value: c, range: r)
                    out.addAttribute(colorKey, value: hex, range: r)
                }
            }
            if let u = a[.underlineStyle] as? Int, u != 0 { out.addAttribute(.underlineStyle, value: u, range: r) }
            if let s = a[.strikethroughStyle] as? Int, s != 0 { out.addAttribute(.strikethroughStyle, value: s, range: r) }
            if let l = a[.link] { out.addAttribute(.link, value: l, range: r) }
        }
        return out
    }
}

/// Das Textfeld selbst. Es wächst mit dem Text, gescrollt wird im Fenster.
struct RichTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var html: String
    let controller: RichTextController
    let textColor: NSColor
    let linkColor: NSColor

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let tv = GrowingTextView()
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 5
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.font = RichTextController.baseFont()
        tv.textColor = textColor
        tv.linkTextAttributes = [.foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        tv.typingAttributes = [.font: RichTextController.baseFont(), .foregroundColor: textColor]
        let start = !html.isEmpty ? RichTextController.attributed(html: html, color: textColor) : nil
        tv.textStorage?.setAttributedString(start ?? NSAttributedString(string: text, attributes: tv.typingAttributes))
        tv.delegate = context.coordinator
        controller.textView = tv
        tv.controller = controller
        context.coordinator.lastText = tv.string
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        context.coordinator.parent = self
        // Text wurde von außen geändert (Textbaustein, Diktat): übernehmen, Formatierung beginnt neu.
        if text != tv.string && text != context.coordinator.lastText {
            tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [.font: RichTextController.baseFont(), .foregroundColor: textColor]))
            context.coordinator.lastText = text
            DispatchQueue.main.async { html = "" }
            tv.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: NSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 480
        guard let container = tv.textContainer, let layout = tv.layoutManager else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height + tv.textContainerInset.height * 2 + 8
        return CGSize(width: width, height: max(160, ceil(used)))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var lastText = ""
        init(_ parent: RichTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            lastText = tv.string
            parent.text = tv.string
            parent.html = RichTextController.html(tv.attributedString())
            tv.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            parent.controller.refreshState()
        }

        // Links im Text öffnen beim Schreiben nichts.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool { true }
    }
}

private final class GrowingTextView: NSTextView {
    weak var controller: RichTextController?

    /// Schlankes Rechtsklick-Menü (Kai, 13.12.2026): keine Dienste, Übersetzen oder Teilen, nur das Nötige.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Ausschneiden", action: #selector(cut(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Kopieren", action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Einfügen", action: #selector(paste(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Alles markieren", action: #selector(selectAll(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for (title, action) in [("Fett", #selector(m42Bold)), ("Kursiv", #selector(m42Italic)), ("Unterstrichen", #selector(m42Underline))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    /// Eingefügter Text übernimmt die Schrift der Mail (Kai, 27.12.2026: kam als Times an und brach nach
    /// einem Drittel der Breite um). Fett, kursiv, unterstrichen, durchgestrichen und Links bleiben,
    /// fremde Schriften, Größen, Farben, Hintergründe und Absatz-Rahmen (feste Breiten) fallen weg.
    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let hasRich = pb.availableType(from: [.rtf, .rtfd, .html]) != nil
        guard hasRich, let rich = pb.readObjects(forClasses: [NSAttributedString.self], options: nil)?.first as? NSAttributedString,
              rich.length > 0 else {
            super.paste(sender)
            return
        }
        insertText(normalized(rich), replacementRange: selectedRange())
    }

    private func normalized(_ rich: NSAttributedString) -> NSAttributedString {
        let base = (typingAttributes[.font] as? NSFont) ?? RichTextController.baseFont()
        let plainBase = NSFontManager.shared.convert(NSFontManager.shared.convert(base, toNotHaveTrait: .boldFontMask), toNotHaveTrait: .italicFontMask)
        let color = textColor ?? .textColor
        let out = NSMutableAttributedString(string: rich.string)
        let full = NSRange(location: 0, length: out.length)
        out.addAttributes([.font: plainBase, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.default], range: full)
        rich.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            if let f = attrs[.font] as? NSFont {
                let traits = NSFontManager.shared.traits(of: f)
                var g = plainBase
                if traits.contains(.boldFontMask) { g = NSFontManager.shared.convert(g, toHaveTrait: .boldFontMask) }
                if traits.contains(.italicFontMask) { g = NSFontManager.shared.convert(g, toHaveTrait: .italicFontMask) }
                out.addAttribute(.font, value: g, range: range)
            }
            if let link = attrs[.link] { out.addAttribute(.link, value: link, range: range) }
            if let u = attrs[.underlineStyle] as? Int, u != 0, attrs[.link] == nil {
                out.addAttribute(.underlineStyle, value: u, range: range)
            }
            if let st = attrs[.strikethroughStyle] as? Int, st != 0 { out.addAttribute(.strikethroughStyle, value: st, range: range) }
        }
        // Zeilenumbrüche aus Absatz-Rahmen (U+2028) und geschützte Leerzeichen glätten.
        out.mutableString.replaceOccurrences(of: "\u{2028}", with: "\n", options: [], range: NSRange(location: 0, length: out.length))
        return out
    }

    @objc private func m42Bold() { MainActor.assumeIsolated { controller?.toggleBold() } }
    @objc private func m42Italic() { MainActor.assumeIsolated { controller?.toggleItalic() } }
    @objc private func m42Underline() { MainActor.assumeIsolated { controller?.toggleUnderline() } }

    override var intrinsicContentSize: NSSize {
        guard let container = textContainer, let layout = layoutManager else { return super.intrinsicContentSize }
        layout.ensureLayout(for: container)
        return NSSize(width: NSView.noIntrinsicMetric, height: max(160, layout.usedRect(for: container).height + 12))
    }
}

/// Die Leiste über dem Text (Kai, 13.12.2026: „weniger, mehr braucht man nicht“): fett, kursiv, unterstrichen,
/// ein kleines Farbfeld in der aktuellen Schriftfarbe und das Ketten-Symbol für Links. Schrift, Größe,
/// Durchgestrichen, Listen und „Formatierung weg“ liegen hinter dem dezenten „Aa“.
struct FormatBar: View {
    @ObservedObject var controller: RichTextController
    let palette: Palette
    @State private var linkAsk = false
    @State private var url = "https://"
    @State private var more = false
    /// Diktat über den orangen Funken (Kai, 13.12.2026).
    var sparkOn = false
    var onSpark: (() -> Void)?
    /// Rechtschreibung und Zeichensetzung prüfen (Kai, 14.12.2026), links neben dem Funken.
    var checking = false
    var onCheck: (() -> Void)?

    var body: some View {
        let p = palette
        HStack(spacing: 2) {
            key("bold", "Fett (⌘B)", on: controller.bold, p) { controller.toggleBold() }
                .keyboardShortcut("b", modifiers: .command)
            key("italic", "Kursiv (⌘I)", on: controller.italic, p) { controller.toggleItalic() }
                .keyboardShortcut("i", modifiers: .command)
            key("underline", "Unterstrichen (⌘U)", on: controller.underline, p) { controller.toggleUnderline() }
                .keyboardShortcut("u", modifiers: .command)
            Menu {
                ForEach(RichTextController.colors, id: \.0) { c in
                    Button(c.0) { controller.setColor(c.1) }
                }
            } label: {
                RoundedRectangle(cornerRadius: 3)
                    .fill(controller.color.isEmpty ? p.textPrimary : Color(hex: controller.color))
                    .frame(width: 14, height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(p.separator))
                    .frame(width: 30, height: 26)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Schriftfarbe")
            key("link", "Link einfügen", on: false, p) { url = "https://"; linkAsk = true }
                .popover(isPresented: $linkAsk, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Link einfügen").font(Fonts.ui(13, .semibold))
                        Text("Markierter Text wird zum Link. Ohne Markierung steht die Adresse selbst im Text.")
                            .font(Fonts.ui(12)).foregroundColor(p.textSecondary).fixedSize(horizontal: false, vertical: true)
                        TextField("https://", text: $url).textFieldStyle(.roundedBorder).frame(width: 280)
                            .onSubmit { controller.link(url); linkAsk = false }
                        HStack {
                            Spacer()
                            Button("Abbrechen") { linkAsk = false }
                            Button("Einfügen") { controller.link(url); linkAsk = false }.keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(14).frame(width: 310)
                }
            // Kai, 27.12.2026: Schrift und Größe immer sichtbar, mit dem aktuellen Wert, in fester Breite,
            // damit nichts hin und her springt.
            divider(p)
            Menu {
                ForEach(RichTextController.fonts, id: \.0) { f in
                    Button(f.0) { controller.setFont(f.1, name: f.0) }
                }
            } label: { keyLabel(controller.fontName, width: 118, p) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Schrift")
            Menu {
                ForEach(RichTextController.sizes, id: \.0) { s in
                    Button(s.0) { controller.setSize(pt: s.1, display: s.2) }
                }
            } label: { keyLabel(controller.sizeName + " pt", width: 72, p) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Schriftgröße")
            if more {
                HStack(spacing: 2) {
                    divider(p)
                    key("strikethrough", "Durchgestrichen", on: false, p) { controller.toggleStrike() }
                    key("list.bullet", "Aufzählung", on: false, p) { controller.list(numbered: false) }
                    key("list.number", "Nummerierte Liste", on: false, p) { controller.list(numbered: true) }
                    key("textformat.slash", "Formatierung weg", on: false, p) { controller.removeFormat() }
                }
            }
            Spacer(minLength: 0)
            if let onCheck {
                Button(action: onCheck) {
                    Group {
                        if checking {
                            ProgressView().controlSize(.small).scaleEffect(0.7)
                        } else {
                            Image(systemName: "text.badge.checkmark").font(.system(size: 13))
                                .foregroundColor(p.textSecondary)
                        }
                    }
                    .frame(width: 30, height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(checking)
                .help("Rechtschreibung und Zeichensetzung prüfen")
                .accessibilityLabel("Rechtschreibung prüfen")
            }
            if let onSpark {
                Button(action: onSpark) {
                    SparkMark(moving: false, working: sparkOn).frame(width: 18, height: 18)
                        .frame(width: 30, height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(sparkOn ? Color(hex: "#FF7A1A", alpha: 0.12) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Mail sprechen: Deep Thought hört zu und macht daraus eine saubere Mail")
            }
            Button { more.toggle() } label: {
                Text("Aa").font(Fonts.ui(12.5, .medium)).foregroundColor(more ? p.textPrimary : p.textTertiary)
                    .frame(width: 30, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(more ? p.textPrimary.opacity(0.08) : Color.clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(more ? "Weniger" : "Mehr: Durchgestrichen, Listen …")
        }
        .padding(.horizontal, 16).padding(.vertical, 3)
        .frame(height: 40)
        .clipped()
        .transaction { $0.animation = nil }
    }

    private func keyLabel(_ title: String, width: CGFloat, _ p: Palette) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Fonts.ui(12.5)).lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .foregroundColor(p.textSecondary)
        .padding(.horizontal, 8).frame(width: width, height: 26)
        .background(RoundedRectangle(cornerRadius: 6).stroke(p.separator))
    }

    private func key(_ icon: String, _ tip: String, on: Bool, _ p: Palette, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12.5, weight: on ? .bold : .regular))
                .foregroundColor(on ? p.textPrimary : p.textSecondary)
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? p.textPrimary.opacity(0.1) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
        .accessibilityLabel(tip)
    }

    private func divider(_ p: Palette) -> some View {
        Rectangle().fill(p.separator).frame(width: 1, height: 16).padding(.horizontal, 4)
    }
}
