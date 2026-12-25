import Core
import Testing
@testable import MenuBar

@MainActor struct ReadingAloud {
    /// Makes no sound. Each text goes on until `finish()` or until it is stopped.
    @MainActor private final class Voice {
        var isMuted = false
        var said: [String] = []
        var stopped: [String] = []
        private var finished = 0
        func finish() { finished = said.count }
        func say(_ text: String) async {
            said.append(text)
            let number = said.count
            while finished < number, !Task.isCancelled { await Task.yield() }
            if Task.isCancelled { stopped.append(text) }
        }
    }

    private let panel = makePanel()
    private let voice = Voice()

    init() {
        panel.isMuted = { [voice] in voice.isMuted }
        panel.speak = { [voice] in await voice.say($0) }
    }

    @Test func saysRepliesButNotEveryStep() async {
        panel.status = .listening(partialText: "when does it arrive")
        panel.status = .readingScreen(appName: "Mail")
        panel.status = .thinking(modelName: "m", leavesMac: true)
        panel.status = .acting("Click “Parcel”")
        await settle()
        #expect(voice.said.isEmpty)

        panel.status = .answer("It arrives on Monday.")
        await until { voice.said == ["It arrives on Monday."] }
        #expect(panel.canStop)
        voice.finish()
        await until { !panel.canStop }
        #expect(panel.status == .answer("It arrives on Monday."))

        panel.status = .listening(partialText: "")
        panel.status = .problem("No window is open in front.")
        await until { voice.said.last == "No window is open in front." }
        #expect(voice.stopped.isEmpty)
    }

    @Test func staysQuietAboutWhatItWasToldToDo() async {
        for text in ["Clicked “Submit”", "Opened Chrome", ""] {
            panel.status = .listening(partialText: "click submit")
            panel.status = .acting("Click “Submit”")
            panel.status = .done(text)
            await settle()
        }
        #expect(voice.said.isEmpty && !panel.canStop)
        #expect(panel.showing == .status)
    }

    @Test func saysTheSameReplyEachTime() async {
        for count in 1...2 {
            panel.status = .listening(partialText: "how late is it")
            panel.status = .answer("Ten past nine")
            await until { voice.said.count == count }
        }
    }

    @Test func asksAloudUntilThereIsAnAnswer() async throws {
        panel.status = .thinking(modelName: "m", leavesMac: true)
        let first = Task { await panel.confirm(send) }
        await until { voice.said == ["Send this message?"] }
        let second = Task { await panel.ask(which) }
        await settle()
        #expect(voice.said.count == 1)

        panel.agree()
        #expect(try await result(of: first))
        await until { voice.said.last == which && voice.stopped == ["Send this message?"] }
        panel.draft = "Priya Nair"
        panel.submit()
        #expect(try await result(of: second) == "Priya Nair")
        await until { voice.stopped.last == which }
        #expect(voice.said.count == 2)
    }

    @Test func fallsSilentWhenThePersonSpeaks() async {
        panel.status = .answer("A long story")
        await until { !voice.said.isEmpty }
        panel.hush()
        await until { voice.stopped == ["A long story"] }
        // It was only the key for a shortcut, so the text is still there, and is not said again.
        #expect(panel.showing == .status && !panel.canStop)
        await settle()
        #expect(voice.said.count == 1)

        panel.status = .listening(partialText: "")
        panel.status = .answer("Another story")
        await until { voice.said.count == 2 }
        panel.status = .listening(partialText: "")
        await until { voice.stopped.count == 2 }
    }

    @Test func stopButtonSilencesIt() async {
        panel.status = .problem("A long problem")
        await until { !voice.said.isEmpty }
        panel.stop()
        await until { voice.stopped == ["A long problem"] }
        #expect(!panel.canStop)
    }

    @Test func messageStaysUntilItWasReadOut() async {
        panel.pause = { _ in }
        panel.status = .answer("A long story")
        await until { !voice.said.isEmpty }
        await settle()
        #expect(panel.status == .answer("A long story"))
        voice.finish()
        await until { panel.status == .idle }
        #expect(voice.stopped.isEmpty)
    }

    @Test func canBeTurnedOff() async {
        voice.isMuted = true
        panel.status = .answer("It arrives on Monday.")
        await settle()
        #expect(voice.said.isEmpty && !panel.canStop)
        await panel.untilQuiet()
    }
}
