import AVFoundation
import SafariServices
import SwiftUI

/// Deep Thought spricht (wie Android/Mac): Gerätestimme (Deutsch) oder OpenAI/ElevenLabs über den Kern.
/// Ein/aus merkt sich der Kern in `bt_voice`; der Lautsprecher-Knopf in Deep Thought schaltet um.
@MainActor
final class Voice: NSObject, ObservableObject {
    static let shared = Voice()

    @Published var on = false
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?

    func load() {
        on = AppCore.engine?.uiState(key: "bt_voice") == "1"
    }

    func toggle() {
        on.toggle()
        let v = on
        if !v { stop() }
        Task { await AppCore.quiet("Stimme") { try $0.setUiState(key: "bt_voice", value: v ? "1" : "0") } }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        player?.stop()
    }

    /// Text vorlesen. Mit eigener Stimme (OpenAI/ElevenLabs) holt der Kern die Tonspur, sonst spricht das iPhone.
    func speak(_ text: String) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        Task {
            let setup = await AppCore.quiet("Stimme") { $0.voiceSetup() }
            if let setup, !setup.provider.isEmpty,
               let data = await AppCore.quiet("Stimme", { try $0.speak(text: text) }), !data.isEmpty,
               let p = try? AVAudioPlayer(data: data) {
                player = p
                p.play()
                return
            }
            let clean = (await AppCore.quiet("Stimme") { $0.speakableText(text: text) }) ?? text
            let u = AVSpeechUtterance(string: clean)
            u.voice = AVSpeechSynthesisVoice(language: "de-DE")
            u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
            synth.speak(u)
        }
    }
}

/// Einstellungen › KI: Stimme von Deep Thought und Postfach für Deep Thought (Firmen-MCP).
struct AiExtraSettings: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var voiceModel = Voice.shared
    @Environment(\.palette) private var p
    @State private var vsetup: VoiceSetup?
    @State private var provider = ""
    @State private var voice = ""
    @State private var key = ""
    @State private var voices: [VoiceChoice] = []
    @State private var loadingVoices = false
    @State private var mcp: McpSetup?
    @State private var url = ""
    @State private var token = ""
    @State private var status = ""
    @State private var signingIn = false
    @State private var withKey = false

    var body: some View {
        if app.settings?.aiEnabled == true {
            SettingsGroup(title: "Stimme von Deep Thought") {
                SettingsToggle(title: "Deep Thought spricht", note: "Antworten laut vorlesen", isOn: voiceModel.on) { _ in voiceModel.toggle() }
                SettingsChoice(title: "Stimme", options: [("Gerät", ""), ("OpenAI", "openai"), ("ElevenLabs", "elevenlabs")], value: provider) { v in
                    provider = v; key = ""; voice = ""; voices = []
                }
                VStack(alignment: .leading, spacing: 8) {
                    if !provider.isEmpty { voiceKeyRows }
                    HStack(spacing: 18) {
                        Button("Speichern") { saveVoice(v: voice) }.font(Fonts.ui(15, .semibold)).foregroundColor(p.link)
                        Button("Probehören") { Voice.shared.speak("Hallo, ich bin Deep Thought. Was kann ich für dich tun?") }
                            .font(Fonts.ui(15, .semibold)).foregroundColor(p.link)
                    }
                    if let h = vsetup?.hint, !h.isEmpty { T(h, size: 12.5, color: p.text3) }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            SettingsGroup(title: "Postfach für Deep Thought") { mcpRows }
                .task {
                    let v = await AppCore.quiet("Stimme") { $0.voiceSetup() }
                    vsetup = v; provider = v?.provider ?? ""; voice = v?.voice ?? ""
                    let m = await AppCore.quiet("Postfach") { $0.mcpSetup() }
                    mcp = m; url = m?.url ?? ""; withKey = m?.hasToken ?? false
                    voiceModel.load()
                }
                .onDisappear { if signingIn { AppCore.engine.mcpSignInCancel() } }
        }
    }

    @ViewBuilder
    private var voiceKeyRows: some View {
        let has = provider == "openai" ? vsetup?.hasOpenaiKey == true : vsetup?.hasElevenKey == true
        let name = provider == "openai" ? "OpenAI" : "ElevenLabs"
        secret(has ? "\(name)-Schlüssel (gespeichert, neu eintragen zum Ändern)" : "\(name)-Schlüssel", $key)
        if provider == "openai" {
            input("Stimme (leer = onyx; z. B. alloy, nova, shimmer)", $voice)
            T("Den Schlüssel gibt es auf platform.openai.com unter „API keys“.", size: 12.5, color: p.text3)
        } else {
            if voices.isEmpty {
                Button(loadingVoices ? "Stimmen werden geladen …" : "Stimmen aus meinem Konto laden") { loadVoices() }
                    .font(Fonts.ui(15, .semibold)).foregroundColor(p.link).disabled(loadingVoices)
            } else {
                T("Stimme wählen (Antippen spielt eine Probe)", size: 12.5, color: p.text3)
                ForEach(voices, id: \.id) { v in
                    let chosen = v.id == voice || (voice.isEmpty && v.id == "JBFqnCBsd6RMkjVDRZzb")
                    Button {
                        voice = v.id
                        saveVoice(v: v.id, sample: true)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                T(v.name, size: 15, lines: 1)
                                if !v.description.isEmpty { T(v.description, size: 12, color: p.text3, lines: 1) }
                            }
                            Spacer()
                            if chosen { Image(systemName: "checkmark").foregroundColor(p.link) }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            T("Den Schlüssel gibt es auf elevenlabs.io unter Developers, API Keys (Rechte: Text to Speech und Voices lesen).", size: 12.5, color: p.text3)
        }
    }

    @ViewBuilder
    private var mcpRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            T("Deep Thought sucht und liest Mails über euren Server (MCP). Senden und Löschen nur nach Rückfrage.", size: 12.5, color: p.text3)
            input("Adresse des Postfach-Servers (https://…)", $url, keyboard: .URL)
            let signedIn = mcp?.signedIn == true && mcp?.url == url
            if signedIn { T("Angemeldet. Deep Thought kann ins Postfach schauen.", size: 13, color: p.text2) }
            HStack(spacing: 18) {
                if signedIn {
                    Button("Abmelden") {
                        Task { mcp = await AppCore.quiet("Postfach") { $0.mcpSignOut() }; status = "Abgemeldet." }
                    }
                    .font(Fonts.ui(15, .semibold)).foregroundColor(p.link)
                } else if !signingIn {
                    Button("Anmelden") { mcpSignIn() }.font(Fonts.ui(15, .semibold)).foregroundColor(p.link)
                } else {
                    Button("Abbrechen") { AppCore.engine.mcpSignInCancel() }.font(Fonts.ui(15)).foregroundColor(p.link)
                }
                Button("Verbindung prüfen") { mcpCheck() }.font(Fonts.ui(15)).foregroundColor(p.link)
            }
            if !status.isEmpty { T(status, size: 12.5, color: p.text3) }
            Button(withKey ? "Fester Zugangsschlüssel" : "Stattdessen festen Zugangsschlüssel verwenden") { withKey.toggle() }
                .font(Fonts.ui(13.5)).foregroundColor(withKey ? p.text : p.link).padding(.top, 6)
            if mcp?.hasToken == true {
                Button("Gespeicherten Schlüssel löschen") {
                    let u = url
                    Task {
                        if let m = await AppCore.quiet("Postfach", { try $0.setMcpSetup(url: u, token: "-") }) {
                            mcp = m; token = ""; status = "Fester Schlüssel gelöscht. Jetzt „Anmelden“ tippen."
                        }
                    }
                }
                .font(Fonts.ui(13.5)).foregroundColor(p.danger)
            }
            if withKey {
                secret(mcp?.hasToken == true ? "Zugangsschlüssel (gespeichert, neu eintragen zum Ändern)" : "Zugangsschlüssel", $token)
                Button("Speichern") {
                    let u = url, t = token
                    Task {
                        do {
                            let m = try await AppCore.run { try $0.setMcpSetup(url: u, token: t) }
                            mcp = m; token = ""; status = m.url.isEmpty ? "Postfach-Zugriff ist aus." : "Gespeichert."
                        } catch { status = error.text }
                    }
                }
                .font(Fonts.ui(15, .semibold)).foregroundColor(p.link)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func input(_ label: String, _ text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(label, text: text)
            .keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
    }

    private func secret(_ label: String, _ text: Binding<String>) -> some View {
        SecureField(label, text: text)
            .font(Fonts.ui(15)).foregroundColor(p.text)
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
    }

    private func loadVoices() {
        loadingVoices = true
        let k = key
        Task {
            do {
                voices = try await AppCore.run { try $0.elevenVoices(key: k) }
                if voices.isEmpty { app.show("Im Konto sind noch keine Stimmen") }
            } catch { app.show(error.text.isEmpty ? "Stimmen ließen sich nicht laden" : error.text) }
            loadingVoices = false
        }
    }

    private func saveVoice(v: String, sample: Bool = false) {
        let pr = provider, k = key
        Task {
            do {
                vsetup = try await AppCore.run { try $0.setVoiceSetup(provider: pr, voice: v, openaiKey: pr == "openai" ? k : "", elevenKey: pr == "elevenlabs" ? k : "") }
                key = ""
                if sample { Voice.shared.speak("Hallo, ich bin Deep Thought. So klinge ich.") } else { app.show("Stimme gespeichert") }
            } catch { app.show(error.text.isEmpty ? "Ließ sich nicht speichern" : error.text) }
        }
    }

    private func mcpCheck() {
        status = "Prüfe …"
        let u = url
        Task {
            if u != mcp?.url, let m = await AppCore.quiet("Postfach", { try $0.setMcpSetup(url: u, token: "") }) { mcp = m }
            do { status = try await AppCore.run { try $0.mcpCheck() } } catch { status = error.text.isEmpty ? "Keine Verbindung" : error.text }
        }
    }

    /// Anmelden im Browser: Adresse eintragen, tippen, im Browser anmelden, fertig.
    private func mcpSignIn() {
        status = "Frage den Server …"
        let u = url
        Task {
            do {
                let page = try await AppCore.run { try $0.mcpSignInBegin(url: u) }
                signingIn = true
                status = "Bitte im Browser anmelden. Danach geht es hier von selbst weiter."
                // Im App-Browser anmelden (wie beim Konto): so bleibt Mail42 im Vordergrund und hört die Antwort.
                var safari: SFSafariViewController?
                if let link = URL(string: page), let host = RootHost.current {
                    let vc = SFSafariViewController(url: link)
                    safari = vc
                    host.present(vc, animated: true)
                }
                do {
                    mcp = try await AppCore.run { try $0.mcpSignInFinish() }
                    token = ""; withKey = false; status = "Angemeldet. Deep Thought ist verbunden."
                } catch { status = error.text.isEmpty ? "Anmeldung nicht abgeschlossen" : error.text }
                safari?.dismiss(animated: true)
                signingIn = false
            } catch { status = error.text.isEmpty ? "Anmeldung kann nicht starten" : error.text }
        }
    }
}
