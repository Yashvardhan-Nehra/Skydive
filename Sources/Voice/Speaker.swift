import AVFoundation

/// Reads text aloud with a voice that is on this Mac, so the text stays here.
@MainActor
public final class Speaker {
    private let synthesizer: any Synthesizer
    private let longest: (String) -> Duration
    private var lastID = 0

    public convenience init() {
        // Speech runs at 6 to 16 letters a second, so this is only reached if macOS never reports the end.
        self.init(AppleSynthesizer()) { .seconds(10 + $0.count / 2) }
    }

    init(_ synthesizer: any Synthesizer, longest: @escaping (String) -> Duration) {
        self.synthesizer = synthesizer
        self.longest = longest
    }

    /// Returns once all of it was said. If the surrounding task is cancelled, the voice stops and this returns at once.
    /// `language` is a code such as "en-IN". Nil follows the Mac.
    public func say(_ text: String, language: String?) async {
        guard !Task.isCancelled else { return }
        lastID += 1
        let id = lastID
        let (ended, end) = AsyncStream<Void>.makeStream()
        synthesizer.stop()
        synthesizer.start(text, language: language) { end.finish() }
        let limit = Task { [longest] in
            try await Task.sleep(for: longest(text))
            end.finish()
        }
        // Cancelling ends this loop too.
        for await _ in ended {}
        limit.cancel()
        // By now someone else may be speaking.
        if id == lastID { synthesizer.stop() }
    }
}

/// What makes the sound: Apple's voices in the app, a silent stand-in in checks.
@MainActor
protocol Synthesizer {
    func start(_ text: String, language: String?, onEnd: @escaping @Sendable () -> Void)
    /// Does nothing if nobody is speaking.
    func stop()
}

@MainActor
final class AppleSynthesizer: NSObject, Synthesizer, AVSpeechSynthesizerDelegate {
    private final class Utterance: AVSpeechUtterance, @unchecked Sendable {
        var onEnd: @Sendable () -> Void = {}
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let volume: Float

    /// Volume 0 goes through everything but can't be heard.
    init(volume: Float = 1) {
        self.volume = volume
        super.init()
        synthesizer.delegate = self
    }

    func start(_ text: String, language: String?, onEnd: @escaping @Sendable () -> Void) {
        let utterance = Utterance(string: text)
        utterance.voice = Self.voice(for: language)
        utterance.volume = volume
        utterance.onEnd = onEnd
        synthesizer.speak(utterance)
    }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { (utterance as? Utterance)?.onEnd() }
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { (utterance as? Utterance)?.onEnd() }

    /// The Mac's usual voice for the language, unless the person has downloaded a more natural one for it.
    static func voice(for language: String?) -> AVSpeechSynthesisVoice? {
        guard let usual = AVSpeechSynthesisVoice(language: language ?? AVSpeechSynthesisVoice.currentLanguageCode()) else { return nil }
        let better = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == usual.language && $0.quality.rawValue > usual.quality.rawValue }
        return better.max { $0.quality.rawValue < $1.quality.rawValue } ?? usual
    }
}
