import AVFoundation
import SwiftUI

/// Die Stimme von Deep Thought: natürliche Stimme aus dem Netz (OpenAI oder ElevenLabs, MP3 aus dem Kern)
/// oder, wenn keine eingerichtet ist, die eingebaute deutsche Stimme des Mac. Wie auf Android.
@MainActor
final class Voice: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = Voice()

    /// Deep Thought liest Antworten vor (UiState „bt_voice“, „1“ = an).
    @Published var on = false
    /// Gerade spricht Deep Thought (für das Lautsprecher-Zeichen).
    @Published var speaking = false

    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func load() {
        on = AppCore.engine.uiState(key: "bt_voice") == "1"
    }

    func setOn(_ value: Bool) {
        on = value
        if !value { stop() }
        Task { await AppCore.quiet("Stimme") { try $0.setUiState(key: "bt_voice", value: value ? "1" : "0") } }
    }

    func stop() {
        player?.stop()
        player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        speaking = false
    }

    /// Vorlesen: natürliche Stimme, wenn eingerichtet, sonst die des Mac.
    func speak(_ text: String) {
        stop()
        speaking = true
        Task {
            do {
                let mp3 = try await AppCore.run { try $0.speak(text: text) }
                if !mp3.isEmpty, let p = try? AVAudioPlayer(data: mp3) {
                    player = p
                    p.delegate = self
                    p.play()
                    return
                }
            } catch {
                Log.write("Stimme: \(error.text)")
                AppModel.shared.showToast(error.text, seconds: 4)
            }
            let plain = AppCore.engine.speakableText(text: text)
            let u = AVSpeechUtterance(string: plain)
            u.voice = AVSpeechSynthesisVoice(language: "de-DE")
            synth.speak(u)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.speaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false }
    }
}
