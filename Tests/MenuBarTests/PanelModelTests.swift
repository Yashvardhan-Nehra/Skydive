import Core
import Testing
@testable import MenuBar

let send = Confirmation(title: "Send this message?", detail: "To Priya: “Running late”", confirmLabel: "Send")
let which = "Which Priya?"

/// Lets everything else on the main actor run until `condition` holds.
@MainActor func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<10_000 where !condition() { await Task.yield() }
    #expect(condition(), sourceLocation: sourceLocation)
}

/// Fails, instead of waiting forever, when a question is never answered.
@MainActor func result<T: Sendable>(of task: Task<T, Never>, sourceLocation: SourceLocation = #_sourceLocation) async throws -> T {
    var result: T?
    Task { result = await task.value }
    await until({ result != nil }, sourceLocation: sourceLocation)
    return try #require(result, sourceLocation: sourceLocation)
}

/// Gives anything that should not happen a fair chance to happen.
@MainActor func settle() async { for _ in 0..<200 { await Task.yield() } }

@MainActor func makePanel(run: @escaping (String) -> Void = { _ in }, stop: @escaping () -> Void = {}) -> PanelModel {
    let panel = PanelModel(run: run, stop: stop)
    panel.tooSoon = .zero
    return panel
}

@MainActor struct Questions {
    let panel = makePanel()

    @Test func showOneAtATime() async throws {
        let first = Task { await panel.confirm(send) }
        await until { panel.showing == .question(.confirm(send)) }
        let second = Task { await panel.ask(which) }
        await settle()
        #expect(panel.showing == .question(.confirm(send)))

        panel.agree()
        #expect(try await result(of: first))
        #expect(panel.showing == .question(.ask(which)))

        panel.draft = " Priya Nair\n"
        panel.submit()
        #expect(try await result(of: second) == "Priya Nair")
        #expect(panel.showing == .nothing)
    }

    @Test func sayingNo() async throws {
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing != .nothing }
        panel.decline()
        #expect(try await result(of: answer) == false)
    }

    @Test func cancelledTaskGetsTheSafeAnswer() async throws {
        let confirmation = Task { await panel.confirm(send) }
        await until { panel.showing != .nothing }
        let question = Task { await panel.ask(which) }
        await settle()

        confirmation.cancel()
        #expect(try await result(of: confirmation) == false)
        #expect(panel.showing == .question(.ask(which)))
        question.cancel()
        #expect(try await result(of: question) == nil)
        #expect(panel.showing == .nothing)
    }

    @Test func cancellingOneThatWaitsLeavesTheOneOnShow() async throws {
        let onShow = Task { await panel.ask(which) }
        await until { panel.showing != .nothing }
        let waiting = Task { await panel.confirm(send) }
        await settle()
        panel.draft = "Priya N"

        waiting.cancel()
        #expect(try await result(of: waiting) == false)
        #expect(panel.showing == .question(.ask(which)))
        #expect(panel.draft == "Priya N")
        panel.submit()
        #expect(try await result(of: onShow) == "Priya N")
    }

    @Test func taskCancelledBeforehandNeverAsks() async throws {
        var changes = 0
        panel.changed = { changes += 1 }
        let answer = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await panel.confirm(send)
        }
        #expect(try await result(of: answer) == false)
        await settle()
        #expect(changes == 0)
    }

    @Test func stopKeyAnswersAllOfThemSafely() async throws {
        let confirmation = Task { await panel.confirm(send) }
        let question = Task { await panel.ask(which) }
        await until { panel.showing != .nothing }
        await settle()
        panel.dismissAll()
        #expect(try await result(of: confirmation) == false)
        #expect(try await result(of: question) == nil)
        #expect(panel.showing == .nothing)
    }

    @Test func clickMeantForSomethingElseDoesNotAgree() async throws {
        panel.tooSoon = .seconds(60)
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing != .nothing }
        panel.agree()
        #expect(panel.showing == .question(.confirm(send)))
        panel.tooSoon = .zero
        panel.agree()
        #expect(try await result(of: answer))
    }

    @Test func emptyAnswerIsNotSent() async throws {
        let answer = Task { await panel.ask(which) }
        await until { panel.showing != .nothing }
        panel.draft = "  "
        panel.submit()
        await settle()
        #expect(panel.showing == .question(.ask(which)))
        panel.dismissAll()
        #expect(try await result(of: answer) == nil)
    }

    @Test func newTaskIsNeverHiddenByAnOlderQuestion() async throws {
        for start in [AppStatus.listening(partialText: ""), .readingScreen(appName: "Finder")] {
            panel.status = .idle
            let older = Task { await panel.confirm(send) }
            await until { panel.showing == .question(.confirm(send)) }
            panel.status = start
            #expect(panel.showing == .status)
            #expect(try await result(of: older) == false)
        }
    }

    @Test func listeningIsShownEvenWhileAQuestionWaits() async throws {
        panel.status = .acting("Send")
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing == .question(.confirm(send)) }
        panel.status = .listening(partialText: "")
        #expect(panel.showing == .status)
        panel.status = .acting("Send")
        #expect(panel.showing == .question(.confirm(send)))
        panel.decline()
        #expect(try await result(of: answer) == false)
    }
}

@MainActor struct Messages {
    let panel = makePanel()

    @Test func finishedOneFadesAway() async {
        var fades = 0
        panel.pause = { _ in }
        panel.fadeOut = { fades += 1 }
        panel.status = .done("Scrolled down")
        #expect(panel.showing == .status)
        await until { panel.status == .idle }
        #expect(fades == 1)
        #expect(panel.showing == .nothing)
    }

    @Test func longOneStaysLonger() async {
        var pauses: [Duration] = []
        panel.pause = { pauses.append($0) }
        for status in [AppStatus.done("Clicked"), .answer("Accepted"), .answer("The shop opens at nine"), .answer(String(repeating: "word ", count: 60))] {
            panel.status = status
            await until { panel.status == .idle }
        }
        #expect(pauses == [.seconds(2), .seconds(2), .seconds(4), .seconds(20)])
    }

    @Test func oldOneDoesNotTakeNewsWithIt() async {
        var endPause: CheckedContinuation<Void, Never>?
        var fades = 0
        panel.pause = { _ in await withCheckedContinuation { endPause = $0 } }
        panel.fadeOut = { fades += 1 }
        panel.status = .done("Scrolled down")
        await until { endPause != nil }
        panel.status = .listening(partialText: "open")
        endPause?.resume()
        await settle()
        #expect(panel.status == .listening(partialText: "open"))
        #expect(fades == 0)
    }

    @Test func questionIsNotFadedWithIt() async throws {
        var endPause: CheckedContinuation<Void, Never>?
        var fades = 0
        panel.pause = { _ in await withCheckedContinuation { endPause = $0 } }
        panel.fadeOut = { fades += 1 }
        panel.status = .done("Scrolled down")
        await until { endPause != nil }
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing == .question(.confirm(send)) }
        endPause?.resume()
        await until { panel.status == .idle }
        #expect(fades == 0)
        #expect(panel.showing == .question(.confirm(send)))
        panel.agree()
        #expect(try await result(of: answer))
    }

    @Test func problemStaysUntilDismissed() async {
        panel.pause = { _ in }
        panel.status = .problem("No window is open in front.")
        await settle()
        #expect(panel.showing == .status)
        panel.dismissMessage()
        #expect(panel.showing == .nothing)
    }

    @Test func requestStaysOnShowWhileItRuns() {
        panel.status = .listening(partialText: "open")
        panel.status = .listening(partialText: "open Chrome")
        for next in [AppStatus.readingScreen(appName: "Finder"), .thinking(modelName: "m", leavesMac: true), .acting("Open Chrome"), .done("Opened Chrome")] {
            panel.status = next
            #expect(panel.heard == "open Chrome")
        }
        panel.status = .idle
        #expect(panel.heard.isEmpty)
    }

    @Test func lastMessageSaysWhatWasReadAndSent() {
        panel.status = .listening(partialText: "scroll down")
        panel.status = .done("Scrolled down")
        #expect(panel.caption == nil)

        panel.status = .listening(partialText: "open the report")
        panel.status = .readingScreen(appName: "Finder")
        panel.status = .thinking(modelName: "Local", leavesMac: false)
        panel.status = .done("Opened the report")
        let staysHere = panel.caption
        #expect(staysHere != nil && staysHere?.contains("Local") == false)

        panel.status = .listening(partialText: "open the report")
        panel.status = .readingScreen(appName: "Finder")
        panel.status = .thinking(modelName: "Claude Opus 5.6", leavesMac: true)
        panel.status = .acting("Click “Report”")
        panel.status = .problem("That item is no longer on the screen.")
        #expect(panel.caption?.contains("Claude Opus 5.6") == true)
        panel.status = .listening(partialText: "scroll down")
        panel.status = .done("Scrolled down")
        #expect(panel.caption == nil)
    }

    @Test func voiceOverIsQuietWhileTheMicrophoneIsOn() {
        var spoken = 0
        panel.announce = { _ in spoken += 1 }
        panel.status = .listening(partialText: "")
        panel.status = .listening(partialText: "open")
        #expect(spoken == 0)
        panel.status = .readingScreen(appName: "Finder")
        #expect(spoken == 1)
    }
}

@MainActor struct TypedRequests {
    @Test func runTrimmedAndStayOnShow() {
        var requests: [String] = []
        var app: PanelModel?
        // The app first clears whatever the last task left behind.
        let panel = makePanel(run: { requests.append($0); app?.status = .idle })
        app = panel
        panel.openTypedRequest()
        #expect(panel.showing == .typedRequest)
        panel.submit()
        #expect(requests.isEmpty)
        panel.draft = " open Notes "
        panel.submit()
        #expect(requests == ["open Notes"])
        #expect(panel.showing == .nothing)
        panel.status = .acting("Open Notes")
        #expect(panel.heard == "open Notes")
    }

    @Test func waitUntilNothingElseIsGoingOn() async throws {
        let panel = makePanel()
        panel.status = .acting("Click “Submit”")
        panel.openTypedRequest()
        #expect(panel.showing == .status)

        panel.status = .idle
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing != .nothing }
        panel.openTypedRequest()
        #expect(panel.showing == .question(.confirm(send)))
        panel.dismissAll()
        #expect(try await result(of: answer) == false)
        #expect(panel.showing == .nothing)
    }

    @Test func keepTheirTextWhileSomethingElseIsAsked() async throws {
        let panel = makePanel()
        panel.openTypedRequest()
        panel.draft = "open Notes"
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing == .question(.confirm(send)) }
        panel.agree()
        #expect(try await result(of: answer))
        #expect(panel.showing == .typedRequest && panel.draft == "open Notes")
    }

    @Test func makeRoomWhenThePersonSpeaksInstead() {
        let panel = makePanel()
        panel.openTypedRequest()
        panel.draft = "open"
        panel.status = .listening(partialText: "")
        panel.status = .idle
        #expect(panel.showing == .nothing)
        panel.openTypedRequest()
        #expect(panel.draft.isEmpty)
    }

    @Test func replaceAnOldMessage() {
        let panel = makePanel()
        panel.status = .problem("Something went wrong.")
        panel.openTypedRequest()
        #expect(panel.showing == .typedRequest)
        panel.closeTypedRequest()
        #expect(panel.showing == .nothing)
    }
}

@MainActor struct VoiceLight {
    private let panel = makePanel()

    @Test func movesWithTheVoiceOnlyWhileListening() {
        panel.hear(1); panel.hear(1); panel.hear(1)
        #expect(panel.voice == [0, 0, 0])
        panel.status = .listening(partialText: "")
        for loudness in [0.2, 0.9, 0.4, 0.1, 0.3, 0.2] { panel.hear(loudness) }
        #expect(panel.voice == [0.3, 0.9, 0])
        // New words must not make it jump.
        panel.status = .listening(partialText: "scroll")
        #expect(panel.voice == [0.3, 0.9, 0])
        panel.status = .acting("Scroll down")
        #expect(panel.voice == [0, 0, 0])
    }
}
