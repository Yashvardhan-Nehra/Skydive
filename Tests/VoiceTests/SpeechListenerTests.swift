import AVFoundation
import Core
import Speech
import Synchronization
import Testing
@testable import Voice

struct SpeechListenerTests {
    private let microphone = PretendMicrophone()
    private let recogniser = PretendRecogniser()

    private func makeListener(longestRecording: Duration = .seconds(60)) -> SpeechListener {
        SpeechListener(recogniser: recogniser, longestRecording: longestRecording) { [microphone] in microphone.makeSource() }
    }

    @Test func givesPartialTextThenOneFinal() async throws {
        let listener = makeListener()
        let updates = try await listener.start()
        #expect(microphone.isOn)
        await listener.finish()
        #expect(!microphone.isOn)
        #expect(try await all(updates) == [.partial("scroll"), .final("scroll down")])
    }

    @Test func saysHowLoudItIs() async throws {
        let listener = makeListener()
        microphone.hear([0.2, 0.8])
        let updates = try await listener.start()
        await listener.finish()
        #expect(try await all(updates) == [.loudness(0.2), .loudness(0.8), .partial("scroll"), .final("scroll down")])
    }

    @Test(arguments: [AVAudioCommonFormat.pcmFormatInt16, .pcmFormatFloat32]) func loudnessFollowsTheVoice(format: AVAudioCommonFormat) throws {
        func loudness(_ height: Double) throws -> Double {
            let format = try #require(AVAudioFormat(commonFormat: format, sampleRate: 16_000, channels: 1, interleaved: true))
            let piece = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320))
            piece.frameLength = 320
            for i in 0..<320 {
                let sample = height * sin(Double(i) * 0.2)
                piece.int16ChannelData?[0][i] = Int16(sample * 32_767)
                piece.floatChannelData?[0][i] = Float(sample)
            }
            return piece.loudness
        }
        #expect(try loudness(0) == 0)
        #expect(try loudness(0.002) == 0)
        let (quiet, normal, loud) = try (loudness(0.02), loudness(0.1), loudness(0.8))
        #expect(0 < quiet && quiet < 0.4 && 0.4 < normal && normal < 0.9 && loud > 0.95)
    }

    @Test func gettingReadyLeavesTheMicrophoneOff() async {
        await makeListener().prepare()
        #expect(microphone.timesOn == 0)
    }

    @Test func cancelEndsTheTextAtOnce() async throws {
        let listener = makeListener()
        let updates = try await listener.start()
        await listener.cancel()
        #expect(!microphone.isOn)
        #expect(try await !all(updates).contains(.final("scroll down")))
    }

    @Test func canStartStraightAfterCancel() async throws {
        let listener = makeListener()
        for _ in 1...20 {
            let cancelled = try await listener.start()
            await listener.cancel()
            let updates = try await listener.start()
            #expect(microphone.isOn)
            await listener.finish()
            #expect(try await all(updates).last == .final("scroll down"))
            #expect(try await !all(cancelled).contains(.final("scroll down")))
        }
        #expect(!microphone.isOn)
    }

    @Test func aSecondStartReplacesTheFirst() async throws {
        let listener = makeListener()
        let first = try await listener.start()
        let second = try await listener.start()
        #expect(microphone.isOn)
        await listener.finish()
        #expect(try await !all(first).contains(.final("scroll down")))
        #expect(try await all(second).last == .final("scroll down"))
        #expect(!microphone.isOn)
    }

    @Test func lettingGoBeforeTheMicrophoneIsOnLeavesItOff() async throws {
        let listener = makeListener()
        await recogniser.hold()
        async let updates = listener.start()
        try await recogniser.waitUntilAsked()
        await listener.finish()
        await recogniser.letGo()
        #expect(try await all(updates) == [.final("")])
        #expect(microphone.timesOn == 0)
    }

    @Test func stoppingBeforeTheMicrophoneIsOnLeavesItOff() async throws {
        let listener = makeListener()
        await recogniser.hold()
        let job = Task { try await listener.start() }
        try await recogniser.waitUntilAsked()
        job.cancel()
        await recogniser.letGo()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(microphone.timesOn == 0)
    }

    @Test(arguments: [SpeechError.microphoneNotAllowed, .noMicrophone])
    func saysWhatIsWrongWithTheMicrophone(problem: SpeechError) async throws {
        let listener = makeListener()
        microphone.problem = problem
        await #expect(throws: problem) { try await listener.start() }
        microphone.problem = nil
        let updates = try await listener.start()
        await listener.finish()
        #expect(try await all(updates).last == .final("scroll down"))
    }

    @Test func saysWhenALanguageIsNotSupported() async {
        let listener = SpeechListener(language: "tlh") // Klingon
        await #expect { try await listener.start() } throws: {
            if case SpeechError.languageNotSupported = $0 { true } else { false }
        }
    }

    @Test func theMicrophoneGoesOffWhenNobodyReadsTheText() async throws {
        let listener = makeListener()
        let reader = Task {
            for try await _ in try await listener.start() {}
        }
        try await waitUntil { microphone.isOn }
        reader.cancel()
        try await waitUntil { !microphone.isOn }
    }

    @Test func aForgottenRecordingFinishesByItself() async throws {
        let updates = try await makeListener(longestRecording: .milliseconds(50)).start()
        #expect(try await all(updates).last == .final("scroll down"))
        #expect(!microphone.isOn)
    }

    @Test func theMicrophoneGoesOffWhenRecognitionFails() async throws {
        let listener = makeListener()
        await recogniser.failNextTime()
        let updates = try await listener.start()
        await #expect(throws: SpeechError.recognitionFailed) { try await all(updates) }
        try await waitUntil { !microphone.isOn }
    }

    private func all(_ updates: AsyncThrowingStream<SpeechUpdate, any Error>) async throws -> [SpeechUpdate] {
        try await updates.reduce(into: []) { $0.append($1) }
    }
}

struct SpeechSetupTests {
    @Test func anUnknownLanguageIsNeverDownloaded() async {
        #expect(await SpeechSetup.status(language: "tlh") == .notSupported)
        await #expect(throws: SpeechError.self) { try await SpeechSetup.download(language: "tlh") }
    }
}

/// Always hears "scroll down".
private actor PretendRecogniser: Recogniser {
    private var isAsked = false
    private var isHeld = false
    private var fails = false

    func hold() { isHeld = true }
    func letGo() { isHeld = false }
    func failNextTime() { fails = true }
    func waitUntilAsked() async throws { try await waitUntil { isAsked } }

    func prepare() async throws -> AVAudioFormat {
        isAsked = true
        while isHeld { await Task.yield() }
        return AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    }

    func transcribe(_ sound: AsyncStream<AnalyzerInput>, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        if fails { throw SpeechError.recognitionFailed }
        onPartial("scroll")
        for await _ in sound {}
        return "scroll down"
    }
}

private final class PretendMicrophone: Sendable {
    private struct State {
        var sourcesOn = 0
        var timesOn = 0
        var problem: SpeechError?
        var loudness: [Double] = []
    }
    private let state = Mutex(State())

    var isOn: Bool { state.withLock { $0.sourcesOn == 1 } }
    var timesOn: Int { state.withLock { $0.timesOn } }
    var problem: SpeechError? {
        get { state.withLock { $0.problem } }
        set { state.withLock { $0.problem = newValue } }
    }

    func hear(_ loudness: [Double]) { state.withLock { $0.loudness = loudness } }

    func makeSource() -> any AudioSource { Source(microphone: self) }

    private final class Source: AudioSource {
        let microphone: PretendMicrophone
        var sound: AsyncStream<AnalyzerInput>.Continuation?
        init(microphone: PretendMicrophone) { self.microphone = microphone }

        func start(_ format: AVAudioFormat, loudness: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AnalyzerInput> {
            if let problem = microphone.problem { throw problem }
            microphone.state.withLock { $0.loudness }.forEach(loudness)
            microphone.state.withLock { ($0.sourcesOn, $0.timesOn) = ($0.sourcesOn + 1, $0.timesOn + 1) }
            let (stream, sound) = AsyncStream<AnalyzerInput>.makeStream()
            self.sound = sound
            return stream
        }

        func stop() {
            guard let sound else { return }
            sound.finish()
            self.sound = nil
            microphone.state.withLock { $0.sourcesOn -= 1 }
        }
    }
}

private func waitUntil(isolation: isolated (any Actor)? = #isolation, _ isTrue: () -> Bool) async throws {
    let start = ContinuousClock.now
    while !isTrue() {
        try #require(ContinuousClock.now - start < .seconds(10), "Waited too long")
        try await Task.sleep(for: .milliseconds(5))
    }
}
