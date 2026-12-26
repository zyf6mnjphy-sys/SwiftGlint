import AVFoundation
import Foundation

@MainActor
final class SpeechManager {
    private lazy var synthesizer = AVSpeechSynthesizer()
    private lazy var voice = AVSpeechSynthesisVoice(language: "en-US")
    private var pending: Task<Void, Never>?

    func speak(_ english: String) {
        cancelAutomaticSpeech()
        guard !english.isEmpty else { return }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: english)
        utterance.voice = voice
        synthesizer.speak(utterance)
    }

    func schedule(_ english: String, after delay: TimeInterval) {
        cancelAutomaticSpeech()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            self?.pending = nil
            self?.speak(english)
        }
    }

    func cancelAutomaticSpeech() {
        pending?.cancel()
        pending = nil
    }
}
