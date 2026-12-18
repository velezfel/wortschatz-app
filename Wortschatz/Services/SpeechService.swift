import AVFoundation
import Foundation
import Observation

/// Speaks German words and example sentences aloud using the system's German voice.
@MainActor
@Observable
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    var speakingText: String?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, rate: Float = 0.45) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if synthesizer.isSpeaking {
            let wasSame = speakingText == trimmed
            synthesizer.stopSpeaking(at: .immediate)
            if wasSame {
                speakingText = nil
                return
            }
        }

        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = rate
        speakingText = trimmed
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        speakingText = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = utterance.speechString
        Task { @MainActor in
            if self.speakingText == finished {
                self.speakingText = nil
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let canceled = utterance.speechString
        Task { @MainActor in
            if self.speakingText == canceled {
                self.speakingText = nil
            }
        }
    }
}
