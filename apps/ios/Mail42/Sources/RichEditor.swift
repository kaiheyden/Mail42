import SwiftUI
import WebKit

/// Schreiben mit Formatierung wie in einer Textverarbeitung (Kai 13.12.2026, wie Android RichEditor.kt):
/// Schriftart, Größe, fett, kursiv, unterstrichen, durchgestrichen, Farbe, Listen, Links. Der Text liegt in
/// einem kleinen Editor (WKWebView mit contenteditable); jede Änderung liefert HTML und den reinen Text.
@MainActor
final class RichEditorState: ObservableObject {
    weak var web: WKWebView?
    @Published var bold = false
    @Published var italic = false
    @Published var underline = false
    /// Aktuelle Schriftfarbe an der Schreibmarke (für das Farbfeld in der Leiste).
    @Published var color: Color?
    /// „Link einfügen“ fragen (aus der Leiste oder dem Markier-Menü).
    @Published var askLink = false
    /// Schrift und Größe an der Schreibmarke (Kai 27.12.2026: die Leiste zeigt den aktuellen Wert).
    @Published var fontName = "Standard"
    @Published var sizeName = "11"

    private func js(_ code: String) { web?.evaluateJavaScript(code, completionHandler: nil) }

    static func quote(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let arr = String(decoding: data, as: UTF8.self)
        return String(arr.dropFirst().dropLast())
    }

    func exec(_ command: String, _ arg: String? = nil) {
        js("m42cmd(\(Self.quote(command)), \(arg.map(Self.quote) ?? "null"))")
    }

    func size(_ pt: Int) { js("m42size(\(pt))") }
    func saveSelection() { js("m42save()") }
    func link(_ url: String) { js("m42link(\(Self.quote(url)))") }
    func prepend(_ html: String) { js("m42prepend(\(Self.quote(html)))") }
    /// Kai 14.12.2026: eine Korrektur aus der Rechtschreibprüfung übernehmen (erste Stelle im Text).
    func replace(_ from: String, _ to: String) { js("m42replace(\(Self.quote(from)), \(Self.quote(to)))") }
}

/// Reiner Text als HTML für den Editor (Zeilenumbrüche bleiben).
func textToEditorHtml(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
}

private func cssColor(_ c: Color) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
    return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
}

struct RichEditor: UIViewRepresentable {
    @ObservedObject var state: RichEditorState
    let initialHtml: String
    let textColor: Color
    let linkColor: Color
    /// Kai 15.12.2026: der ganze Verlauf steht direkt unter dem Text (nicht bearbeitbar, kein Aufklappen).
    var history: String = ""
    var historyColor: Color = .gray
    let onChange: (_ html: String, _ text: String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let proxy = WeakHandler(context.coordinator)
        config.userContentController.add(proxy, name: "changed")
        config.userContentController.add(proxy, name: "state")
        let web = EditorWebView(frame: .zero, configuration: config)
        let st = state
        web.onCommand = { [weak st] c in
            guard let st else { return }
            if c == "link" { st.saveSelection(); st.askLink = true } else { st.exec(c) }
        }
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.navigationDelegate = context.coordinator
        web.loadHTMLString(page, baseURL: nil)
        state.web = web
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "changed")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "state")
    }

    private var page: String {
        """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>
        html,body{margin:0;padding:0;background:transparent}
        #e{outline:none;min-height:\(history.isEmpty ? "100vh" : "45vh");box-sizing:border-box;padding:12px 16px 40px 16px;color:\(cssColor(textColor));
        font-family:Inter,-apple-system,sans-serif;font-size:16px;line-height:1.45;word-wrap:break-word;-webkit-user-select:text}
        #e a{color:\(cssColor(linkColor))}
        #e ul,#e ol{padding-left:22px;margin:4px 0}
        #h{margin:0 16px 40px 16px;padding-top:12px;border-top:1px solid rgba(128,128,128,0.25);color:\(cssColor(historyColor));
        font-family:Inter,-apple-system,sans-serif;font-size:14px;line-height:1.45;word-wrap:break-word;-webkit-user-select:text}
        </style></head><body><div id="e" contenteditable="true"></div>\(history.isEmpty ? "" : "<div id=\"h\">" + textToEditorHtml(history) + "</div>")
        <script>
        var e=document.getElementById('e'),saved=null;
        function send(){window.webkit.messageHandlers.changed.postMessage([e.innerHTML,e.innerText]);}
        function states(){try{window.webkit.messageHandlers.state.postMessage([document.queryCommandState('bold'),document.queryCommandState('italic'),document.queryCommandState('underline'),String(document.queryCommandValue('foreColor')||''),String(document.queryCommandValue('fontName')||''),m42pt()]);}catch(x){}}
        // Kai 27.12.2026 (wie Mac 0.9.202): Eingefügtes wird bereinigt. Fett, kursiv, unterstrichen, Links und Listen
        // bleiben; fremde Schriften, Größen, Farben und feste Breiten fallen weg.
        var keep={B:1,STRONG:1,I:1,EM:1,U:1,A:1,BR:1,P:1,DIV:1,UL:1,OL:1,LI:1},drop={STYLE:1,SCRIPT:1,META:1,TITLE:1,HEAD:1,LINK:1},block={H1:1,H2:1,H3:1,H4:1,H5:1,H6:1,TR:1,BLOCKQUOTE:1,PRE:1,TABLE:1,SECTION:1,ARTICLE:1};
        function wrap(tag,f){var x=document.createElement(tag);x.appendChild(f);return x;}
        function tidy(n){var out=document.createDocumentFragment(),cs=n.childNodes;
         for(var i=0;i<cs.length;i++){var c=cs[i];
          if(c.nodeType===3){out.appendChild(document.createTextNode(c.data));continue;}
          if(c.nodeType!==1||drop[c.tagName])continue;
          var t=c.tagName,k=tidy(c);
          if(keep[t]){var el=document.createElement(t);
           if(t==='A'){var u=c.getAttribute('href')||'';if(/^(https?:|mailto:)/i.test(u))el.setAttribute('href',u);}
           el.appendChild(k);out.appendChild(el);continue;}
          var st=c.style||{},w=k,fw=String(st.fontWeight||'');
          if(fw==='bold'||parseInt(fw,10)>=600)w=wrap('b',w);
          if(st.fontStyle==='italic')w=wrap('i',w);
          if(String(st.textDecoration||st.textDecorationLine||'').indexOf('underline')>=0)w=wrap('u',w);
          if(block[t])w=wrap('div',w);
          out.appendChild(w);}
         return out;}
        e.addEventListener('paste',function(ev){var c=ev.clipboardData;if(!c)return;var h=c.getData('text/html'),t=c.getData('text/plain');if(!h&&!t)return;
         ev.preventDefault();var box=document.createElement('div');
         if(h){box.appendChild(tidy(new DOMParser().parseFromString(h,'text/html').body));}
         else{var ls=t.split('\\n');for(var i=0;i<ls.length;i++){if(i>0)box.appendChild(document.createElement('br'));box.appendChild(document.createTextNode(ls[i]));}}
         document.execCommand('insertHTML',false,box.innerHTML);send();states();});
        // Kai 27.12.2026: Schriftgröße in Punkt wie in einer Textverarbeitung. Der Browser kennt nur die Stufen 1 bis 7,
        // darum wird Stufe 7 gesetzt und gleich in die gewünschte Punktgröße umgeschrieben (auch beim Weitertippen).
        var pend=null;
        function m42fix(){if(pend===null)return;var fs=e.querySelectorAll('font[size="7"]');
         for(var i=0;i<fs.length;i++){var f=fs[i],k=f.querySelectorAll('[style]');for(var j=0;j<k.length;j++)k[j].style.fontSize='';
          f.removeAttribute('size');f.style.fontSize=pend+'pt';}}
        function m42size(pt){restore();e.focus();pend=pt;document.execCommand('styleWithCSS',false,false);document.execCommand('fontSize',false,'7');m42fix();send();states();}
        function m42pt(){var s=window.getSelection();if(!s.rangeCount)return '';var n=s.anchorNode;if(n&&n.nodeType===3)n=n.parentNode;
         while(n&&n!==e&&e.contains(n)){var f=n.style&&n.style.fontSize;
          if(f){var v=parseFloat(f);if(v>0){if(f.indexOf('pt')>0)return String(Math.round(v));if(f.indexOf('px')>0)return String(Math.round(v*0.75));}}
          n=n.parentNode;}
         return '';}
        e.addEventListener('input',function(){m42fix();send();states();});
        document.addEventListener('selectionchange',function(){states();var s=window.getSelection();if(s.rangeCount>0&&e.contains(s.anchorNode))saved=s.getRangeAt(0).cloneRange();});
        function m42set(h){e.innerHTML=h;}
        function restore(){if(saved){var s=window.getSelection();s.removeAllRanges();s.addRange(saved);}}
        function m42cmd(c,a){restore();e.focus();document.execCommand('styleWithCSS',false,c==='foreColor');document.execCommand(c,false,a);send();states();}
        function m42save(){var s=window.getSelection();if(s.rangeCount>0&&e.contains(s.anchorNode))saved=s.getRangeAt(0).cloneRange();}
        function m42link(u){restore();e.focus();var s=window.getSelection();
         if(!s.rangeCount||s.isCollapsed){var a=document.createElement('a');a.href=u;a.textContent=u;
          if(s.rangeCount){var r=s.getRangeAt(0);r.insertNode(a);r.setStartAfter(a);s.removeAllRanges();s.addRange(r);}else e.appendChild(a);}
         else document.execCommand('createLink',false,u);send();}
        function m42prepend(h){e.insertAdjacentHTML('afterbegin',h);send();}
        function m42replace(f,t){var w=document.createTreeWalker(e,NodeFilter.SHOW_TEXT,null),n;
         while((n=w.nextNode())){var d=n.data.replace(/\\u00a0/g,' '),i=d.indexOf(f);if(i>=0){n.data=n.data.substring(0,i)+t+n.data.substring(i+f.length);send();return true;}}
         return false;}
        </script></body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: RichEditor
        init(_ parent: RichEditor) { self.parent = parent }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            web.evaluateJavaScript("m42set(\(RichEditorState.quote(parent.initialHtml)))", completionHandler: nil)
        }

        /// Links im Editor öffnen nichts, sie werden nur bearbeitet.
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }

        func received(_ message: WKScriptMessage) {
            guard let list = message.body as? [Any] else { return }
            if message.name == "changed", list.count == 2 {
                parent.onChange(list[0] as? String ?? "", list[1] as? String ?? "")
            } else if message.name == "state", list.count >= 3 {
                let s = parent.state
                s.bold = (list[0] as? Bool) ?? ((list[0] as? NSNumber)?.boolValue ?? false)
                s.italic = (list[1] as? Bool) ?? ((list[1] as? NSNumber)?.boolValue ?? false)
                s.underline = (list[2] as? Bool) ?? ((list[2] as? NSNumber)?.boolValue ?? false)
                let c = list.count > 3 ? (list[3] as? String ?? "") : ""
                let nums = c.components(separatedBy: CharacterSet(charactersIn: "0123456789").inverted).compactMap { Double($0) }
                let f = FormatBar.fontLabel(list.count > 4 ? (list[4] as? String ?? "") : "")
                let z = FormatBar.sizeLabel(list.count > 5 ? (list[5] as? String ?? "") : "")
                if s.fontName != f { s.fontName = f }
                if s.sizeName != z { s.sizeName = z }
                s.color = c.hasPrefix("rgb") && nums.count >= 3 ? Color(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255) : nil
            }
        }
    }

    /// WKUserContentController hält seine Empfänger fest; so bleibt der Coordinator frei.
    final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?
        init(_ target: Coordinator) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.received(message)
        }
    }
}

/// Markier-Menü ohne Übersetzen, Nachschlagen, Teilen und Co. (Kai 13.12.2026): nur Ausschneiden, Kopieren,
/// Einfügen, Alles markieren und dazu Fett, Kursiv, Unterstrichen, Link.
final class EditorWebView: WKWebView {
    var onCommand: ((String) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let drop: [UIMenu.Identifier] = [.lookup, .learn, .share, .speech, .replace, .spelling, .substitutions,
                                         .transformations, .format, .textStyle, .font, .writingDirection]
        for id in drop { builder.remove(menu: id) }
        let own = UIMenu(title: "", options: .displayInline, children: [
            UICommand(title: "Fett", action: #selector(m42Bold)),
            UICommand(title: "Kursiv", action: #selector(m42Italic)),
            UICommand(title: "Unterstrichen", action: #selector(m42Underline)),
            UICommand(title: "Link", action: #selector(m42Link)),
        ])
        builder.insertSibling(own, afterMenu: .standardEdit)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let name = NSStringFromSelector(action)
        let allowed: Set<String> = ["cut:", "copy:", "paste:", "select:", "selectAll:", "delete:",
                                    "m42Bold", "m42Italic", "m42Underline", "m42Link"]
        if allowed.contains(name) { return super.canPerformAction(action, withSender: sender) || name.hasPrefix("m42") }
        return false
    }

    /// Ältere Menü-Schiene: eigene Einträge auch über UIMenuController anbieten.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        UIMenuController.shared.menuItems = [
            UIMenuItem(title: "Fett", action: #selector(m42Bold)),
            UIMenuItem(title: "Kursiv", action: #selector(m42Italic)),
            UIMenuItem(title: "Unterstrichen", action: #selector(m42Underline)),
            UIMenuItem(title: "Link", action: #selector(m42Link)),
        ]
    }

    @objc func m42Bold() { onCommand?("bold") }
    @objc func m42Italic() { onCommand?("italic") }
    @objc func m42Underline() { onCommand?("underline") }
    @objc func m42Link() { onCommand?("link") }
}

/// Die Leiste über dem Text: Schrift, Größe, B/I/U/S, Farbe, Listen, Link, Formatierung weg.
struct FormatBar: View {
    @ObservedObject var state: RichEditorState
    /// Orangener Funke: Deep Thought hört zu (Diktat).
    var onSpark: (() -> Void)? = nil
    /// Rechtschreibung und Zeichensetzung prüfen (Kai 14.12.2026), links neben dem Funken.
    var onCheck: (() -> Void)? = nil
    var checking = false
    @Environment(\.palette) private var p
    @State private var url = "https://"

    private static let fonts: [(String, String)] = [
        ("Standard", "Inter, -apple-system, sans-serif"), ("Arial", "Arial, Helvetica, sans-serif"),
        ("Calibri", "Calibri, Carlito, sans-serif"), ("Georgia", "Georgia, serif"),
        ("Times New Roman", "'Times New Roman', Times, serif"), ("Verdana", "Verdana, sans-serif"),
        ("Courier", "'Courier New', Courier, monospace"),
    ]
    private static let sizes: [Int] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36]

    /// Name der Schrift an der Schreibmarke, so wie er in der Auswahl steht.
    static func fontLabel(_ css: String) -> String {
        let first = (css.components(separatedBy: ",").first ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " '\"")).lowercased()
        if first.isEmpty || first == "inter" { return "Standard" }
        for f in fonts.dropFirst() {
            let name = (f.1.components(separatedBy: ",").first ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " '\"")).lowercased()
            if name == first { return f.0 }
        }
        return "Standard"
    }

    /// Größe an der Schreibmarke in Punkt, wie der Editor sie meldet.
    static func sizeLabel(_ value: String) -> String {
        // Ohne eigene Größe gilt 11, wie in der gesendeten Mail (wie Android).
        guard let n = Int(value.trimmingCharacters(in: .whitespaces)), n > 0 else { return "11" }
        return String(n)
    }
    private static let colors: [(String, String)] = [
        ("Schwarz", "#1A1A1A"), ("Grau", "#6B6B70"), ("Rot", "#D93025"), ("Orange", "#E8710A"),
        ("Grün", "#188038"), ("Blau", "#1A73E8"), ("Lila", "#8430CE"),
    ]

    @State private var more = false

    /// Kai 13.12.2026: schmal, nur B, I, U, Größe, Farbfeld und Link; der Rest klappt hinter „Aa“ auf.
    var body: some View {
        VStack(spacing: 0) {
            if more {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        Menu {
                            ForEach(Self.fonts.indices, id: \.self) { i in
                                Button(Self.fonts[i].0) { state.exec("fontName", Self.fonts[i].1) }
                            }
                        } label: { keyLabel(Text("Schrift: \(state.fontName) ▾")) }
                        key(Text("S").strikethrough(), on: false, label: "Durchgestrichen") { state.exec("strikeThrough") }
                        key(Text("•  Liste"), on: false, label: "Aufzählung") { state.exec("insertUnorderedList") }
                        key(Text("1.  Liste"), on: false, label: "Nummerierte Liste") { state.exec("insertOrderedList") }
                        key(Text("Formatierung weg"), on: false, label: "Formatierung entfernen") { state.exec("removeFormat") }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 2)
                }
            }
            HStack(spacing: 2) {
                key(Text("B").bold(), on: state.bold, label: "Fett") { state.exec("bold") }
                key(Text("I").italic(), on: state.italic, label: "Kursiv") { state.exec("italic") }
                key(Text("U").underline(), on: state.underline, label: "Unterstrichen") { state.exec("underline") }
                // Schriftgröße in Punkt gleich hinter B/I/U, damit sie auf dem Telefon sichtbar ist (wie Android 8eca7d4).
                Menu {
                    ForEach(Self.sizes, id: \.self) { pt in
                        Button(String(pt)) { state.size(pt) }
                    }
                } label: { keyLabel(Text("\(state.sizeName) ▾")) }
                .accessibilityLabel("Schriftgröße")
                // Farbe ohne Wort: ein kleines Feld in der aktuellen Farbe, Antippen öffnet die Auswahl.
                Menu {
                    ForEach(Self.colors.indices, id: \.self) { i in
                        Button { state.exec("foreColor", Self.colors[i].1) } label: {
                            Label { Text(Self.colors[i].0) } icon: {
                                Image(systemName: "circle.fill").foregroundColor(Color(hex: Self.colors[i].1))
                            }
                        }
                    }
                } label: {
                    RoundedRectangle(cornerRadius: 5).fill(state.color ?? p.text)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.separator, lineWidth: 1))
                        .frame(width: 18, height: 18)
                        .frame(width: 36, height: 34).contentShape(Rectangle())
                }
                .accessibilityLabel("Schriftfarbe")
                Button { state.saveSelection(); url = "https://"; state.askLink = true } label: {
                    Image(systemName: "link").font(.system(size: 17, weight: .medium)).foregroundColor(p.text)
                        .frame(width: 36, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(FullTap())
                .accessibilityLabel("Link einfügen")
                Spacer(minLength: 4)
                if let onCheck {
                    Button(action: onCheck) {
                        Group {
                            if checking { ProgressView().scaleEffect(0.8) }
                            else { Image(systemName: "textformat.abc.dottedunderline").font(.system(size: 18, weight: .medium)).foregroundColor(p.text) }
                        }
                        .frame(width: 36, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .disabled(checking)
                    .accessibilityLabel("Rechtschreibung prüfen")
                }
                if let onSpark {
                    Button(action: onSpark) {
                        Image(systemName: "sparkle").font(.system(size: 19, weight: .medium)).foregroundColor(Color(hex: "#FF7A1A"))
                            .frame(width: 36, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(FullTap())
                    .accessibilityLabel("Diktieren mit Deep Thought")
                }
                // Zusatzzeile ohne Animation, sonst springt die Leiste (Kai 27.12.2026).
                key(Text("Aa"), on: more, label: "Mehr Formatierung") { more.toggle() }
            }
            .padding(.horizontal, 10).padding(.vertical, 2)
        }
        .onChange(of: state.askLink) { on in if on { url = "https://" } }
        .alert("Link einfügen", isPresented: $state.askLink) {
            TextField("Adresse", text: $url)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Einfügen") {
                let u = url.trimmingCharacters(in: .whitespaces)
                if u.count > 8 || (!u.isEmpty && !u.hasPrefix("https://")) {
                    state.link(u.contains("://") || u.hasPrefix("mailto:") ? u : (u.contains("@") ? "mailto:" + u : "https://" + u))
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Markierter Text wird zum Link. Ohne Markierung steht die Adresse selbst im Text.")
        }
    }

    private func keyLabel(_ text: Text, on: Bool = false) -> some View {
        text.font(Fonts.ui(15, .medium)).foregroundColor(p.text)
            .padding(.horizontal, 10).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? p.text.opacity(0.10) : Color.clear))
            .contentShape(Rectangle())
    }

    private func key(_ text: Text, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { keyLabel(text, on: on) }
            .buttonStyle(FullTap())
            .accessibilityLabel(label)
    }
}
