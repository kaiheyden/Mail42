import AVFoundation
import Speech
import SwiftUI

/// Diktat beim Schreiben (Kai 13.12.2026): statt eines Systemfensters hört Deep Thought zu, eine dezente
/// Leiste zeigt „Deep Thought hört zu …“ mit dem gehörten Text. Bei „Fertig“ macht die KI die Mail sauber.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var heard = ""

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))

    /// Fragt einmal nach Mikrofon und Spracherkennung und legt los. Gibt eine Meldung zurück, wenn es nicht geht.
    func start() async -> String? {
        let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard speech == .authorized else { return "Bitte Spracherkennung für Mail42 in den Einstellungen erlauben" }
        let mic: Bool = await withCheckedContinuation { c in
            AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
        }
        guard mic else { return "Bitte das Mikrofon für Mail42 in den Einstellungen erlauben" }
        guard let recognizer, recognizer.isAvailable else { return "Spracherkennung ist gerade nicht verfügbar" }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req
            heard = ""
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                req.append(buffer)
            }
            engine.prepare()
            try engine.start()
            task = recognizer.recognitionTask(with: req) { [weak self] result, _ in
                guard let result else { return }
                let text = result.bestTranscription.formattedString
                Task { @MainActor in self?.heard = text }
            }
            listening = true
            return nil
        } catch {
            stopEngine()
            return "Diktat ging nicht: \(error.localizedDescription)"
        }
    }

    /// Hört auf und gibt den gehörten Text zurück.
    func stop() -> String {
        stopEngine()
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        stopEngine()
        heard = ""
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Die Leiste über der Formatierung, solange Deep Thought zuhört oder die Mail sauber macht.
struct DictationStrip: View {
    @ObservedObject var dictation: Dictation
    let polishing: Bool
    let onDone: () -> Void
    let onCancel: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 12) {
            OrangeDot(active: dictation.listening || polishing)
            VStack(alignment: .leading, spacing: 2) {
                T(polishing ? "Deep Thought macht die Mail sauber …" : "Deep Thought hört zu …", size: 15, weight: .medium, lines: 1)
                T(dictation.heard.isEmpty ? "Tippen auf „Fertig“, dann macht er die Mail sauber" : dictation.heard,
                  size: 13, color: Color(hex: "#B4552A"), lines: 2)
            }
            Spacer(minLength: 4)
            if !polishing {
                Button(action: onDone) {
                    T("Fertig", size: 15, color: Color(hex: "#C2410C"), weight: .semibold).padding(.horizontal, 6).frame(height: 40)
                }
                .buttonStyle(FullTap())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: "#FFF3E8")))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: "#FFD9B8"), lineWidth: 1))
        .contentShape(Rectangle())
        .onLongPressGesture(perform: onCancel)
        .padding(.horizontal, 12).padding(.bottom, 6)
    }
}

/// Kleiner orangener Punkt, der atmet, solange etwas läuft.
private struct OrangeDot: View {
    let active: Bool
    @State private var big = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Color(hex: "#FFC27A"), Color(hex: "#FF7A1A"), Color(hex: "#C2410C")],
                                 center: UnitPoint(x: 0.35, y: 0.3), startRadius: 1, endRadius: 16))
            .frame(width: 24, height: 24)
            .scaleEffect(active && big ? 1.08 : 0.94)
            .animation(active ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: big)
            .onAppear { big = true }
    }
}
