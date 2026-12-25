import Core
import Foundation
import Observation

/// What the floating panel shows. Questions wait in line here, so the person sees one at a time.
@Observable
final class PanelModel {
    enum Question: Equatable { case confirm(Confirmation), ask(String) }
    enum Showing: Equatable { case nothing, status, question(Question), typedRequest }

    private struct Waiting {
        let id: UUID
        let question: Question
        let reply: CheckedContinuation<String?, Never>
    }

    var status = AppStatus.idle { didSet { statusChanged(from: oldValue) } }
    /// What the person said or typed for the current task.
    private(set) var heard = ""
    /// How loud the last moments were, from 0 to 1, newest first. Only for the moving light.
    private(set) var voice = [0.0, 0, 0]
    @ObservationIgnored private var newSounds: [Double] = []
    private var hasReadScreen = false
    private var sentDataTo: String?
    /// The text in the field, for a typed request or an answer.
    var draft = ""
    /// False when typing would go to another app.
    var hasKeyboard = false
    private var isTypingRequest = false
    private var waiting: [Waiting] = []

    /// Runs at once after every change, so the window gives the keyboard back before a task goes on.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    /// Says something aloud. Returns once it was said, or at once when the surrounding task is cancelled.
    @ObservationIgnored var speak: @MainActor (String) async -> Void = { _ in }
    @ObservationIgnored var isMuted: () -> Bool = { true }
    private var speech: Task<Void, Never>?
    @ObservationIgnored private var lastWords: String?
    @ObservationIgnored var fadeOut: () async -> Void = {}
    @ObservationIgnored var pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// A click this soon after a question appears was meant for something else.
    @ObservationIgnored var tooSoon = Duration.milliseconds(600)
    @ObservationIgnored private var questionShown = ContinuousClock.now
    @ObservationIgnored private var goodbye: Task<Void, Never>?
    @ObservationIgnored private let run: (String) -> Void
    @ObservationIgnored private let stopTask: () -> Void

    init(run: @escaping (String) -> Void, stop: @escaping () -> Void) {
        self.run = run
        stopTask = stop
    }

    var showing: Showing {
        // Listening comes first: the person must always see that the microphone is on.
        if case .listening = status { return .status }
        if let question = waiting.first?.question { return .question(question) }
        if isTypingRequest { return .typedRequest }
        return status == .idle ? .nothing : .status
    }

    var needsKeyboard: Bool {
        switch showing {
        case .typedRequest, .question(.ask): true
        case .nothing, .status, .question(.confirm): false
        }
    }

    var caption: String? {
        switch status {
        // Reading and sending can be over in a blink, so the last message says whether they happened.
        case .done, .answer, .problem: sentDataTo.map { "Data went to \($0)" } ?? (hasReadScreen ? "The screen was read on this Mac only" : nil)
        case .idle, .listening, .readingScreen, .thinking, .acting: status.caption
        }
    }

    // MARK: Status

    private func statusChanged(from old: AppStatus) {
        goodbye?.cancel()
        if case .listening = status {} else { (voice, newSounds) = ([0, 0, 0], []) }
        switch status {
        case .idle: startOver(with: "")
        case .listening(let text): startOver(with: text)
        case .readingScreen: hasReadScreen = true
        case .thinking(let model, leavesMac: true): sentDataTo = model
        // A glance is enough for what the person can see for themselves.
        case .done(let text): goodbye = Task { await sayGoodbye(after: text, atLeast: 2) }
        case .answer(let text): goodbye = Task { await sayGoodbye(after: text, atLeast: text.count < 16 ? 2 : 4) }
        case .thinking, .acting, .problem: break
        }
        // A question from before a task began is not part of it, and would hide what the task is doing.
        if status.isBusy, !old.isBusy { dismissAll() } else { update() }
        switch status {
        case .idle, .listening: break  // The microphone would hear VoiceOver say it.
        default: announce([status.title, caption].compactMap(\.self).joined(separator: ". "))
        }
    }

    /// Fifty of these come in every second, which is more than an eye can follow.
    func hear(_ loudness: Double) {
        guard case .listening = status else { return }
        newSounds.append(loudness)
        guard newSounds.count == 3, let loudest = newSounds.max() else { return }
        newSounds = []
        voice = [loudest] + voice.dropLast()
    }

    private func startOver(with request: String) {
        heard = request
        hasReadScreen = false
        sentDataTo = nil
    }

    private func sayGoodbye(after text: String, atLeast seconds: Double) async {
        // About the pace of subtitles.
        let readingTime = Duration.seconds(max(seconds, Double(text.count) / 15))
        guard (try? await pause(readingTime)) != nil else { return }
        await untilQuiet()
        guard !Task.isCancelled else { return }
        if showing == .status { await fadeOut() }
        if !Task.isCancelled { status = .idle }
    }

    func dismissMessage() { status = .idle }

    var canStop: Bool { status.isBusy || speech != nil }

    func stop() {
        hush()
        stopTask()
        dismissAll()
    }

    // MARK: Voice

    /// What the person should hear now: answers, questions, problems, and a word such as "Accepted". Nothing while the microphone is on, because it would hear it too.
    private var words: String? {
        switch showing {
        // The details are for reading. They can be long, and the buttons are next to them.
        case .question(.confirm(let question)): return question.title
        case .question(.ask(let question)): return question
        case .status:
            switch status {
            case .answer, .problem: return status.title
            case .idle, .listening, .readingScreen, .thinking, .acting, .done: return nil
            }
        case .nothing, .typedRequest: return nil
        }
    }

    /// Runs after every change, so the voice never goes on about something that is no longer on show.
    private func update() {
        let words = words
        if words != lastWords {
            lastWords = words
            speech?.cancel()
            speech = words.flatMap(startSaying)
        }
        changed()
    }

    private func startSaying(_ words: String) -> Task<Void, Never>? {
        guard !isMuted() else { return nil }
        return Task {
            await speak(words)
            guard !Task.isCancelled else { return }
            speech = nil
            changed()
        }
    }

    /// Stops the voice but leaves the text.
    func hush() {
        guard let speech else { return }
        speech.cancel()
        self.speech = nil
        changed()
    }

    /// Returns when nothing is being said any more.
    func untilQuiet() async { await speech?.value }

    // MARK: Typed requests

    /// No task is running and nothing is being asked.
    var isFree: Bool { !status.isBusy && waiting.isEmpty }

    /// Not while a task runs, because the keys that the task presses would land in the field.
    func openTypedRequest() {
        guard isFree else { return }
        // Opening it again keeps the text and brings the keyboard back.
        if isTypingRequest { closeTypedRequest() } else { draft = "" }
        isTypingRequest = true
        status = .idle
    }

    func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch showing {
        case .question(.ask): answer(text)
        case .typedRequest:
            closeTypedRequest()
            run(text)
            heard = text
            update()
        case .nothing, .status, .question(.confirm): break
        }
    }

    func closeTypedRequest() {
        isTypingRequest = false
        update()
    }

    // MARK: Questions

    func confirm(_ question: Confirmation) async -> Bool { await put(.confirm(question)) != nil }

    func ask(_ question: String) async -> String? { await put(.ask(question)) }

    /// The person clicked the button that lets it happen.
    func agree() {
        if questionShown.duration(to: .now) >= tooSoon { answer("yes") }
    }

    func decline() { answer(nil) }

    func dismissAll() {
        isTypingRequest = false
        let all = waiting
        waiting = []
        update()
        for item in all { item.reply.resume(returning: nil) }
    }

    /// Nil is always the safe answer.
    private func put(_ question: Question) async -> String? {
        let id = UUID()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            return await withCheckedContinuation { reply in
                waiting.append(Waiting(id: id, question: question, reply: reply))
                if waiting.count == 1 { firstQuestionChanged() }
            }
        } onCancel: {
            Task { @MainActor in self.remove(id, answering: nil) }
        }
    }

    private func answer(_ text: String?) {
        if let first = waiting.first { remove(first.id, answering: text) }
    }

    private func remove(_ id: UUID, answering text: String?) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        let reply = waiting.remove(at: index).reply
        if index == 0 { firstQuestionChanged() }
        reply.resume(returning: text)
    }

    private func firstQuestionChanged() {
        if case .ask = waiting.first?.question { draft = "" }
        questionShown = .now
        update()
        switch waiting.first?.question {
        case .confirm(let question): announce("\(question.title) \(question.detail)")
        case .ask(let question): announce(question)
        case nil: break
        }
    }
}
