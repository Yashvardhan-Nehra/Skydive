import Testing
@testable import Voice

/// Makes no sound. It goes on until `end` is called or it is stopped.
@MainActor private final class SilentSynthesizer: Synthesizer {
    var said: [String] = []
    var isSpeaking = false
    private var onEnd: @Sendable () -> Void = {}

    func start(_ text: String, language: String?, onEnd: @escaping @Sendable () -> Void) {
        said.append(text)
        isSpeaking = true
        self.onEnd = onEnd
    }
    func stop() { end() }
    func end() {
        isSpeaking = false
        onEnd()
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct SpeakerTests {
    private let voice = SilentSynthesizer()

    private func until(_ isTrue: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !isTrue() {
            try #require(ContinuousClock.now < end, "Waited too long")
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test func returnsOnceItWasSaid() async throws {
        let speaker = Speaker(voice) { _ in .seconds(60) }
        var isBack = false
        let talk = Task { await speaker.say("Monday", language: nil); isBack = true }
        try await until { voice.isSpeaking }
        #expect(!isBack && voice.said == ["Monday"])
        voice.end()
        await talk.value
    }

    @Test func stopsWhenCancelled() async throws {
        let speaker = Speaker(voice) { _ in .seconds(60) }
        let talk = Task { await speaker.say("A long story", language: nil) }
        try await until { voice.isSpeaking }
        talk.cancel()
        await talk.value
        #expect(!voice.isSpeaking)

        let tooLate = Task { await speaker.say("Never said", language: nil) }
        tooLate.cancel()
        await tooLate.value
        #expect(voice.said == ["A long story"])
    }

    @Test func theNextOneIsNotCutOffByTheLast() async throws {
        let speaker = Speaker(voice) { _ in .seconds(60) }
        let first = Task { await speaker.say("First", language: nil) }
        try await until { voice.said.count == 1 }
        let second = Task { await speaker.say("Second", language: nil) }
        try await until { voice.said.count == 2 }
        first.cancel()
        await first.value
        #expect(voice.isSpeaking)
        voice.end()
        await second.value
    }

    @Test func givesUpIfTheEndIsNeverReported() async {
        let speaker = Speaker(voice) { _ in .milliseconds(20) }
        await speaker.say("Monday", language: nil)
        #expect(!voice.isSpeaking)
    }

    @Test func usesAVoiceForTheLanguage() throws {
        // Every Mac has one for American English.
        #expect(try #require(AppleSynthesizer.voice(for: "en-US")).language == "en-US")
        #expect(AppleSynthesizer.voice(for: nil) != nil)
    }
}
