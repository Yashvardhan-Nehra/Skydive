import Foundation

/// Who does the thinking for requests that need it.
public enum Mode: String, Codable, Sendable, CaseIterable {
    /// Nothing goes to an AI provider.
    case localOnly
    case claude
    /// Local first. Claude only when the local model is stuck and the person agrees.
    case hybrid
}

/// One action in a task and what came of it.
public struct StepRecord: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case worked(String)
        case failed(String)
        case answered(String)
        case declined
        case blocked(String)
    }
    public var action: Action
    /// The action in words, written while its element numbers still meant something.
    public var summary: String
    public var result: Result
    public init(action: Action, summary: String, result: Result) {
        self.action = action
        self.summary = summary
        self.result = result
    }
}

/// What the app shows while a task runs.
public enum RunEvent: Equatable, Sendable {
    case started(String)
    case readingScreen(appName: String)
    case thinking(modelName: String, leavesMac: Bool)
    case acting(String)
    case waitingForPerson(String)
    case finished(RunReport)
}

public enum RunOutcome: Equatable, Sendable {
    case done(String)
    /// The stop key, or "stop".
    case stopped
    case blocked(String)
    case failed(String)
}

/// The facts the comparison test needs about one task.
public struct RunReport: Equatable, Sendable {
    public var request: String
    public var outcome: RunOutcome
    public var steps: [StepRecord] = []
    public var usage = ModelUsage()
    public var timeToFirstAction: Duration?
    public var totalTime: Duration = .zero
    public var confirmationsAsked = 0
    /// True if macOS did not let this app read or control the one in front at the end.
    public var lacksControl = false
    /// True if a model wrote the last message. The app's own messages only name the action.
    public var isInModelsWords = false
    public init(request: String, outcome: RunOutcome) {
        self.request = request
        self.outcome = outcome
    }

    /// True when the last message tells the person something: an answer, or that not all went as asked.
    /// False when it would only repeat what they said and can see happening.
    public var tellsSomething: Bool {
        guard case .done(let message) = outcome, isInModelsWords, !message.isEmpty else { return false }
        if message.hasDoubt || request.asksForAnswer { return true }
        return !request.isPlainOrder && !message.onlyNamesAStep
    }
}
