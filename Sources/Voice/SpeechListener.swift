import AVFoundation
import Core
import Speech

/// Turns the microphone on at `start()` and gives what the person says as text.
public actor SpeechListener: SpeechListening {
    private struct Recording {
        let id: Int
        let updates: AsyncThrowingStream<SpeechUpdate, any Error>.Continuation
        /// Nil until the microphone is on.
        var audio: (any AudioSource)?
        var work: Task<Void, Never>?
        var limit: Task<Void, any Error>?
    }

    private let recogniser: any Recogniser
    private let longestRecording: Duration
    private let makeAudio: @Sendable () -> any AudioSource
    private var recording: Recording?
    private var lastID = 0

    /// `language` is a code such as "en-IN". Nil follows the Mac.
    public init(language: String?) {
        self.init(recogniser: AppleRecogniser(language: language)) { Microphone() }
    }

    init(recogniser: any Recogniser, longestRecording: Duration = .seconds(60), makeAudio: @escaping @Sendable () -> any AudioSource) {
        self.recogniser = recogniser
        self.longestRecording = longestRecording
        self.makeAudio = makeAudio
    }

    /// Loads the speech model ahead of time, so the first request is as fast as the rest. Never turns the microphone on.
    public func prepare() async {
        // A problem is reported by `start()`, when the person is there to read it.
        _ = try? await recogniser.prepare()
    }

    public func start() async throws -> AsyncThrowingStream<SpeechUpdate, any Error> {
        cancel()
        let (stream, updates) = AsyncThrowingStream<SpeechUpdate, any Error>.makeStream()
        lastID += 1
        let id = lastID
        recording = Recording(id: id, updates: updates)
        do {
            let format = try await recogniser.prepare()
            // The person may have let go or stopped in the meantime. Then the microphone stays off.
            try Task.checkCancellation()
            guard recording?.id == id else { return stream }
            let audio = makeAudio()
            let sound = try audio.start(format) { updates.yield(.loudness($0)) }
            recording?.audio = audio
            // Not on this actor, because turning the microphone off can take a moment and must not delay the text.
            recording?.work = Task.detached(priority: .userInitiated) { [recogniser] in
                do {
                    let text = try await recogniser.transcribe(sound) { updates.yield(.partial($0)) }
                    updates.yield(.final(text))
                    updates.finish()
                } catch {
                    updates.finish(throwing: error)
                }
                await self.end(id)
            }
        } catch {
            end(id)
            throw error
        }
        // The microphone must not stay on if a release is missed or nobody reads the text any more.
        recording?.limit = Task {
            try await Task.sleep(for: longestRecording)
            if recording?.id == id { await finish() }
        }
        updates.onTermination = { [weak self] reason in
            if case .cancelled = reason { Task { await self?.end(id) } }
        }
        return stream
    }

    public func finish() async {
        guard let recording else { return }
        if let work = recording.work {
            recording.audio?.stop()
            await work.value
        } else {
            recording.updates.yield(.final(""))
            end(recording.id)
        }
    }

    public func cancel() {
        if let recording { end(recording.id) }
    }

    private func end(_ id: Int) {
        guard let recording, recording.id == id else { return }
        self.recording = nil
        recording.updates.finish()
        recording.audio?.stop()
        recording.work?.cancel()
        recording.limit?.cancel()
    }
}

/// Where sound comes from: the microphone in the app, a file in checks.
protocol AudioSource {
    /// Turns the sound on. The stream ends when `stop()` is called. `loudness` is called for every piece, with 0 to 1.
    func start(_ format: AVAudioFormat, loudness: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AnalyzerInput>
    func stop()
}

protocol Recogniser: Sendable {
    /// Does the slow setup once and returns the audio format it needs.
    func prepare() async throws -> AVAudioFormat
    /// Calls `onPartial` with all the text so far, and returns the final text soon after `sound` ends.
    func transcribe(_ sound: AsyncStream<AnalyzerInput>, onPartial: @escaping @Sendable (String) -> Void) async throws -> String
}
