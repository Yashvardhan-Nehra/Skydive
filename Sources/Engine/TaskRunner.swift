import Core
import Foundation

/// Carries one request from start to finish. Every action, instant or chosen by a model, passes the safety check first.
public struct TaskRunner: Sendable {
    public struct Limits: Sendable {
        public var steps = 25
        /// How many things may go wrong in a row before the model counts as stuck.
        public var setbacks = 3
        public init() {}
    }

    let commands: any InstantCommandMatching
    let labels: any LabelFinding
    let safety: any SafetyChecking
    let mac: any MacControlling
    let person: any UserInteracting
    let model: any ActionModel
    let helper: (any ActionModel)?
    let limits: Limits

    /// `helper` takes over when `model` is stuck, but only if the person agrees.
    public init(commands: any InstantCommandMatching, labels: any LabelFinding, safety: any SafetyChecking,
                mac: any MacControlling, person: any UserInteracting,
                model: any ActionModel, helper: (any ActionModel)? = nil, limits: Limits = Limits()) {
        self.commands = commands
        self.labels = labels
        self.safety = safety
        self.mac = mac
        self.person = person
        self.model = model
        self.helper = helper
        self.limits = limits
    }

    /// Call this when the person starts to speak.
    public func warmUp() async { await model.warmUp() }

    /// Cancel the surrounding task to stop. Nothing more is done on the Mac after that.
    public func run(_ request: String, onEvent: @escaping @MainActor @Sendable (RunEvent) -> Void = { _ in }) async -> RunReport {
        var job = Job(parts: self, request: request, onEvent: onEvent)
        return await job.run()
    }
}

/// What the app could see at one moment.
private struct Look {
    var window: FrontWindow?
    var screen: ScreenSnapshot?
    var hiddenBecause = "it was not read"
}

private struct GaveUp: Error { let outcome: RunOutcome }

private struct Job {
    let parts: TaskRunner
    let request: String
    let onEvent: @MainActor @Sendable (RunEvent) -> Void
    let started = ContinuousClock.now
    var model: any ActionModel
    var isHelping = false
    var setbacks = 0
    var report: RunReport

    init(parts: TaskRunner, request: String, onEvent: @escaping @MainActor @Sendable (RunEvent) -> Void) {
        self.parts = parts
        self.request = request
        self.onEvent = onEvent
        model = parts.model
        report = RunReport(request: request, outcome: .stopped)
    }

    mutating func run() async -> RunReport {
        await onEvent(.started(request))
        do {
            report.outcome = try await work()
        } catch let gaveUp as GaveUp {
            report.outcome = gaveUp.outcome
        } catch {
            if error as? MacError == .controlNotAllowed { report.lacksControl = true }
            report.outcome = error is CancellationError || Task.isCancelled ? .stopped : .failed(error.localizedDescription)
        }
        report.totalTime = ContinuousClock.now - started
        await onEvent(.finished(report))
        return report
    }

    private mutating func work() async throws -> RunOutcome {
        switch parts.commands.match(request) {
        case .stop:
            return .stopped
        case .run(let action):
            if let outcome = try await runInstantly(action) { return outcome }
            return try await runWithModel()
        case .open(let app, let site):
            if let outcome = try await runInstantly(.openApp(app)) { return outcome }
            return try await runInstantly(.openURL(site)) ?? .stopped
        case .clickNamed(let name):
            let now = try await look()
            guard let screen = now.screen else { return .failed("The screen can't be read: \(now.hiddenBecause).") }
            if case .one(let id) = parts.labels.find(name, in: screen), let outcome = try await runInstantly(.click(id), now) { return outcome }
            return try await runWithModel(startingFrom: now)
        case nil:
            return try await runWithModel()
        }
    }

    // MARK: Without a model

    /// Returns nil when the request needs a model after all.
    private mutating func runInstantly(_ action: Action, _ seen: Look? = nil) async throws -> RunOutcome? {
        let now: Look
        switch action {
        case _ where seen != nil: now = seen!
        case .openApp, .openURL: now = Look()
        case _ where action.dependsOnCursor: now = try await look()
        default: now = Look(window: try await parts.mac.frontWindow())
        }
        switch try await carryOut(action, now) {
        case .worked(let detail):
            // “Pressed cmd+tab” means little to someone who said “switch app”, and even less when read aloud.
            if case .press = action { return .done("") }
            return .done(detail)
        case .blocked(let reason): return .blocked(reason)
        case .declined, .answered: return .stopped
        case .failed(let reason):
            // "Open Instagram" may mean a website, so let the model work it out.
            if case .openApp = action { return nil }
            return .failed(reason)
        }
    }

    // MARK: With a model

    private mutating func runWithModel(startingFrom first: Look? = nil) async throws -> RunOutcome {
        var next = first
        var screenBeforeAction: ScreenSnapshot?
        var correction: String?
        var trail: [(action: Action, screen: ScreenSnapshot?)] = []
        var wasWarned = false

        while report.steps.count < parts.limits.steps {
            try Task.checkCancellation()
            let now: Look
            if let next { now = next } else { now = try await look() }
            next = nil

            if let before = screenBeforeAction, let last = report.steps.indices.last {
                screenBeforeAction = nil
                if let after = now.screen, after.showsTheSame(as: before) {
                    report.steps[last].result = .worked("done, but the screen looks the same as before")
                    try await countSetback(.failed("I got stuck. \(report.steps[last].summary) changed nothing."), now)
                } else {
                    setbacks = 0
                }
            }

            await onEvent(.thinking(modelName: model.name, leavesMac: model.sendsDataOffMac))
            let reply: ModelReply
            do {
                let screen = now.screen.map(ModelRequest.Screen.visible) ?? .hidden(now.hiddenBecause)
                reply = try await model.nextAction(for: ModelRequest(goal: request, steps: report.steps, screen: screen, correction: correction))
                correction = nil
            } catch ModelError.badReply(let problem, let usage) {
                report.usage += usage
                correction = problem
                let reason = report.lacksControl ? MacError.controlNotAllowed.localizedDescription : "The AI model got stuck, so I stopped."
                try await countSetback(.failed(reason), now)
                next = now
                continue
            } catch let error as ModelError {
                try await handOver(because: .failed(error.localizedDescription), now)
                next = now
                continue
            }
            report.usage += reply.usage
            try Task.checkCancellation()

            switch reply.action {
            case .finish(let message):
                report.isInModelsWords = true
                return .done(message)
            case .askUser(let question):
                // A model that can't see the screen asks the person what is on it.
                if report.lacksControl { throw cannotSee() }
                if wasAnswered(question) {
                    correction = "The person has already answered this question. Go on with that answer, or finish and say what is missing."
                    try await countSetback(.failed("I got stuck asking the same question."), now)
                    continue
                }
                await onEvent(.waitingForPerson(question))
                let answer = await parts.person.ask(question)
                try Task.checkCancellation()
                guard let answer else { return .stopped }
                report.steps.append(StepRecord(action: reply.action, summary: reply.action.summary(on: nil), result: .answered(answer)))
            default:
                if report.lacksControl, !canHelpUnseen(reply.action) { throw cannotSee() }
                if case .click(let id) = reply.action, let label = now.screen?.element(id)?.label, request.isOpposite(ofLabel: label) {
                    if !wasWarned {
                        wasWarned = true
                        correction = "“\(label.oneLine(limit: 60))” is the opposite of what the person asked for. Choose the button that does what they asked."
                        next = now
                        continue
                    }
                    let question = Confirmation(title: "Click “\(label.oneLine(limit: 60))”?", detail: "You said: \(request)\n\nThis button does the opposite.", confirmLabel: "Click it")
                    guard try await confirm(question) else { return .stopped }
                }
                trail.append((reply.action, now.screen))
                if Self.goesInCircles(trail) {
                    try await handOver(because: .failed("I was going in circles, so I stopped."), now)
                    trail = []
                    next = now
                    continue
                }
                switch try await carryOut(reply.action, now) {
                case .worked: if reply.action.changesScreen { screenBeforeAction = now.screen } else { setbacks = 0 }
                case .failed(let reason): try await countSetback(.failed(reason), now)
                case .blocked(let reason): try await countSetback(.blocked(reason), now)
                case .declined, .answered: return .stopped
                }
            }
        }
        return .failed("This took more than \(parts.limits.steps) steps, so I stopped.")
    }

    /// Without control, only opening something new that the person named makes sense. The rest would be guesswork.
    private func canHelpUnseen(_ action: Action) -> Bool {
        let target: String
        switch action {
        case .openApp(let name): target = name.lowercased()
        case .openURL(let url): target = url.absoluteString.lowercased()
        default: return false
        }
        return !report.steps.contains { $0.action == action } && request.plainWords.contains { $0.count > 2 && target.contains($0) }
    }

    /// Says what did get done, because opening apps and pages works without control.
    private func cannotSee() -> GaveUp {
        let done = report.steps.compactMap { if case .worked(let detail) = $0.result { detail } else { nil } }.last
        return GaveUp(outcome: .failed((done.map { "\($0). " } ?? "") + MacError.controlNotAllowed.localizedDescription))
    }

    /// True when the last steps start the same round of two to four for the third time, on screens that look the same.
    private static func goesInCircles(_ trail: [(action: Action, screen: ScreenSnapshot?)]) -> Bool {
        (2...4).contains { round in
            guard trail.count > 2 * round else { return false }
            return trail.indices.suffix(round + 1).allSatisfy { index in
                let (now, before) = (trail[index], trail[index - round])
                guard now.action == before.action else { return false }
                guard let screen = now.screen, let earlier = before.screen else { return now.screen == nil && before.screen == nil }
                return screen.showsTheSame(as: earlier)
            }
        }
    }

    private func wasAnswered(_ question: String) -> Bool {
        report.steps.contains { step in
            guard case .askUser(let asked) = step.action, case .answered = step.result else { return false }
            return asked.plainWords == question.plainWords
        }
    }

    private mutating func countSetback(_ outcome: RunOutcome, _ now: Look) async throws {
        setbacks += 1
        if setbacks >= parts.limits.setbacks { try await handOver(because: outcome, now) }
    }

    /// Lets the helper take over for the rest of this task if there is one and the person agrees. Otherwise gives up.
    private mutating func handOver(because outcome: RunOutcome, _ now: Look) async throws {
        // A blocked action stays blocked for every model, and a hidden screen stays hidden, so more help would not change it.
        guard let helper = parts.helper, !isHelping, !report.lacksControl, case .failed = outcome else { throw GaveUp(outcome: outcome) }
        let place = now.screen.map { " in \($0.window.app.name)" } ?? ""
        let question = Confirmation(
            title: "Ask \(helper.name) for help?",
            detail: "The local model is stuck. For the rest of this task, your request, the steps so far and the text on screen\(place) would go to Anthropic.",
            confirmLabel: "Ask Claude")
        guard try await confirm(question) else { throw GaveUp(outcome: outcome) }
        model = helper
        isHelping = true
        setbacks = 0
    }

    // MARK: Shared

    /// Reads the front window if it may be read.
    private mutating func look() async throws -> Look {
        var now = Look()
        report.lacksControl = false
        do {
            let window = try await parts.mac.frontWindow()
            now.window = window
            guard try await mayRead(window, &now) else { return now }
            await onEvent(.readingScreen(appName: window.app.name))
            let screen = try await parts.mac.readScreen()
            // Another window may have come to the front in the meantime. If it is private, drop what was read.
            now.window = screen.window
            if screen.window != window, !(try await mayRead(screen.window, &now)) { return now }
            now.screen = screen
        } catch MacError.nothingInFront {
            now.hiddenBecause = "no window is open"
        } catch MacError.addressHidden {
            now.hiddenBecause = "the browser does not say which page this is, so it may be private"
        } catch MacError.controlNotAllowed {
            report.lacksControl = true
            now.hiddenBecause = "macOS has not allowed reading \(now.window?.app.name ?? "this app") yet, which is turned on in \(MacError.controlSetting)"
        }
        return now
    }

    private mutating func mayRead(_ window: FrontWindow, _ now: inout Look) async throws -> Bool {
        switch parts.safety.mayRead(window) {
        case .allow:
            return true
        case .block(let reason):
            now.hiddenBecause = reason
            return false
        case .ask(let question):
            now.hiddenBecause = "the person said no"
            return try await confirm(question)
        }
    }

    private mutating func carryOut(_ action: Action, _ now: Look) async throws -> StepRecord.Result {
        // Asking “Press Return?” first would be for nothing.
        if report.lacksControl, !action.needsNoControl { throw MacError.controlNotAllowed }
        let summary = action.summary(on: now.screen)
        func record(_ result: StepRecord.Result, in report: inout RunReport) -> StepRecord.Result {
            report.steps.append(StepRecord(action: action, summary: summary, result: result))
            return result
        }
        switch parts.safety.review(action, window: now.window, screen: now.screen) {
        case .allow: break
        case .ask(let question):
            // The verb is checked as well, so a click that is risky for another reason still needs a yes.
            var isAgreed = false
            if case .click(let id) = action, question.confirmLabel == "Accept", let screen = now.screen, let label = screen.element(id)?.label {
                isAgreed = request.alreadyAccepts(label, among: screen.elements.filter { $0.role.isInteractive && $0.isEnabled }.map(\.label))
            }
            if !isAgreed { guard try await confirm(question) else { return record(.declined, in: &report) } }
        case .block(let reason): return record(.blocked(reason), in: &report)
        }
        try Task.checkCancellation()
        await onEvent(.acting(summary))
        if report.timeToFirstAction == nil { report.timeToFirstAction = ContinuousClock.now - started }
        do {
            return record(.worked(try await parts.mac.perform(action, window: now.window, screen: now.screen)), in: &report)
        } catch let error where error is CancellationError || error as? MacError == .controlNotAllowed {
            throw error
        } catch {
            return record(.failed(error.localizedDescription), in: &report)
        }
    }

    private mutating func confirm(_ question: Confirmation) async throws -> Bool {
        report.confirmationsAsked += 1
        await onEvent(.waitingForPerson(question.title))
        let answer = await parts.person.confirm(question)
        try Task.checkCancellation()
        return answer
    }
}

extension Action {
    /// What these do depends on where the cursor is, so the safety check needs to see the screen.
    fileprivate var dependsOnCursor: Bool {
        switch self {
        case .type: true
        case .press(let combo):
            switch combo.key {
            case .special(let key): [.return, .space, .delete, .forwardDelete].contains(key)
            case .character(let key): combo.modifiers.isDisjoint(with: [.command, .control]) || combo.modifiers == [.command] && key == "v"
            }
        default: false
        }
    }

    /// macOS lets every app open others.
    fileprivate var needsNoControl: Bool {
        switch self {
        case .openApp, .openURL: true
        default: false
        }
    }

    fileprivate var changesScreen: Bool {
        if case .copyText = self { false } else { true }
    }
}

extension String {
    fileprivate var plainWords: [Substring] { lowercased().split { !$0.isLetter && !$0.isNumber } }
}

extension ScreenSnapshot {
    fileprivate func showsTheSame(as other: ScreenSnapshot) -> Bool {
        window == other.window && title == other.title && elements == other.elements
    }
}
