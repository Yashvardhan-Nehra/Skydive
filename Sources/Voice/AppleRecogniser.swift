import AVFoundation
import Core
import Speech

/// Apple's speech recognition on this Mac.
///
/// On the same recordings `SpeechTranscriber` made about half as many mistakes as `DictationTranscriber`.
actor AppleRecogniser: Recogniser {
    private struct Setup {
        var locale: Locale
        var format: AVAudioFormat
        var hints: Hints
    }

    private let language: String?
    private var setup: Task<Setup, any Error>?

    init(language: String?) {
        self.language = language
    }

    func prepare() async throws -> AVAudioFormat {
        try await ready().format
    }

    func transcribe(_ sound: AsyncStream<AnalyzerInput>, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        let setup = try await ready()
        // A new analyzer takes a few milliseconds once the model is loaded. One kept waiting fails if Apple's helper process quits.
        let (analyzer, transcriber) = Self.makeAnalyzer(setup.locale)
        do {
            async let text = Self.text(from: transcriber, hints: setup.hints, onPartial: onPartial)
            // With no sound at all the results never end, so there is nothing to wait for.
            guard let end = try await analyzer.analyzeSequence(sound) else { return "" }
            try await analyzer.finalizeAndFinish(through: end)
            return try await text
        } catch {
            // The speech files may be gone, so look again next time.
            if !Task.isCancelled { self.setup = nil }
            throw SpeechError.recognitionFailed
        }
    }

    private static func text(from transcriber: SpeechTranscriber, hints: Hints, onPartial: @Sendable (String) -> Void) async throws -> String {
        var text = ""
        for try await result in transcriber.results {
            if result.isFinal {
                text = (text + hints.best(of: result.alternatives.map(Hints.Reading.init))).withAcceptHeardRight
            } else {
                onPartial((text + String(result.text.characters)).withAcceptHeardRight)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func ready() async throws -> Setup {
        let task = setup ?? Task { [language] in try await Self.setUp(language) }
        setup = task
        do {
            return try await task.value
        } catch {
            setup = nil
            throw error
        }
    }

    private static func setUp(_ language: String?) async throws -> Setup {
        let locale = try await SpeechSetup.locale(for: language)
        let (analyzer, transcriber) = makeAnalyzer(locale)
        guard await SpeechSetup.isInstalled(locale),
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        else { throw SpeechError.languageNotDownloaded(SpeechSetup.name(of: locale)) }
        do { try await analyzer.prepareToAnalyze(in: format) } catch { throw SpeechError.recognitionFailed }
        return Setup(locale: locale, format: format, hints: Hints(appNames: Hints.installedAppNames()))
    }

    private static func makeAnalyzer(_ locale: Locale) -> (SpeechAnalyzer, SpeechTranscriber) {
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            // Without fast results, partial text comes only every four seconds.
            reportingOptions: [.volatileResults, .fastResults, .alternativeTranscriptions],
            attributeOptions: [.transcriptionConfidence])
        let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
        return (SpeechAnalyzer(modules: [transcriber], options: options), transcriber)
    }
}

extension Hints.Reading {
    init(_ text: AttributedString) {
        let confidences = text.runs.compactMap(\.transcriptionConfidence)
        self.init(text: String(text.characters),
                  confidence: confidences.isEmpty ? 0 : confidences.reduce(0, +) / Double(confidences.count))
    }
}
