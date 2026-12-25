import Foundation

// The parts of the app and what each one promises. Parts know only these, never each other.

// MARK: Instant commands

/// Turns an easy request into something to do at once, with no AI.
public protocol InstantCommandMatching: Sendable {
    /// Returns nil unless the whole request is one simple command that is fully understood.
    func match(_ request: String) -> InstantCommand?
}

public enum InstantCommand: Equatable, Sendable {
    case run(Action)
    /// "Open YouTube" means the app if this Mac has one, and the website if not.
    case open(app: String, site: URL)
    /// "Click Submit" needs one look at the screen to find the element.
    case clickNamed(String)
    case stop
}

/// Finds an element by the name a person used for it.
public protocol LabelFinding: Sendable {
    func find(_ name: String, in screen: ScreenSnapshot) -> LabelMatch
}

public enum LabelMatch: Equatable, Sendable {
    case one(ElementID)
    case several([ElementID])
    case none
}

// MARK: Safety check

public protocol SafetyChecking: Sendable {
    /// Asked before the screen is read. `.block` keeps that app or site private.
    func mayRead(_ window: FrontWindow) -> SafetyDecision
    /// Asked before every action, whoever chose it.
    func review(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) -> SafetyDecision
}

public enum SafetyDecision: Equatable, Sendable {
    case allow
    case ask(Confirmation)
    /// The text says why, in words for the person.
    case block(String)
}

/// A yes-or-no question for the person.
public struct Confirmation: Equatable, Sendable {
    /// Such as: Send this message?
    public var title: String
    /// Exactly what will happen.
    public var detail: String
    /// The verb on the button, such as: Send
    public var confirmLabel: String
    public init(title: String, detail: String, confirmLabel: String) {
        self.title = title
        self.detail = detail
        self.confirmLabel = confirmLabel
    }
}

// MARK: Screen reading and Mac controls

public protocol MacControlling: Sendable {
    /// Reads only which app is in front and, for a browser, its page address.
    func frontWindow() async throws -> FrontWindow
    /// Waits briefly for the screen to settle, then lists what is visible in the front window.
    func readScreen() async throws -> ScreenSnapshot
    /// Does one action and returns a short line on what happened.
    /// `screen` must be the latest snapshot. If `window` is given and that app is no longer in front,
    /// nothing is done and `MacError.frontAppChanged` is thrown (except for `openApp` and `openURL`).
    /// `askUser` and `finish` never come here.
    func perform(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) async throws -> String
}

public enum MacError: Error, Equatable, Sendable, LocalizedError {
    case controlNotAllowed
    case appNotFound(String)
    case nothingInFront
    case frontAppChanged(expected: String, found: String)
    case elementGone
    case screenIsOld
    /// The browser does not say which page it shows, so nobody can tell whether that page is private.
    case addressHidden
    case failed(String)

    /// Where a person allows an app to read and control others.
    public static var controlSetting: String {
        let name = if #available(macOS 27.3, *) { "System & App Protection Override" } else { "Accessibility" }
        return "System Settings > Privacy & Security > \(name)"
    }

    public var errorDescription: String? {
        switch self {
        case .controlNotAllowed: "I can't see or control other apps yet, because macOS has not allowed it. Turn it on in \(Self.controlSetting)."
        case .appNotFound(let name): "There is no app called “\(name)” on this Mac."
        case .nothingInFront: "No window is open in front."
        case .frontAppChanged(let expected, let found): "\(found) came to the front instead of \(expected), so nothing was done."
        case .elementGone: "That item is no longer on the screen."
        case .screenIsOld: "The screen changed since it was last read."
        case .addressHidden: "The browser does not say which page this is. It may be private, so it was not read."
        case .failed(let reason): reason
        }
    }
}

// MARK: The AI model

/// The slot that Claude and the local models fit.
public protocol ActionModel: Sendable {
    /// Shown to the person, such as: Claude Opus 5.6
    var name: String { get }
    /// True when requests leave this Mac.
    var sendsDataOffMac: Bool { get }
    /// Throws `ModelError.badReply` when the reply can't be used. The caller decides whether to try again.
    func nextAction(for request: ModelRequest) async throws -> ModelReply
    /// Gets ready while the person is still speaking. Sends nothing about them.
    func warmUp() async
}

extension ActionModel {
    public func warmUp() async {}
}

public struct ModelRequest: Equatable, Sendable {
    public enum Screen: Equatable, Sendable {
        case visible(ScreenSnapshot)
        /// The screen was not read. The text says why, such as: 1Password is private
        case hidden(String)
    }
    /// What the person asked for.
    public var goal: String
    public var steps: [StepRecord]
    public var screen: Screen
    /// Set when the last reply could not be used, to say what was wrong with it.
    public var correction: String?
    public init(goal: String, steps: [StepRecord], screen: Screen, correction: String? = nil) {
        self.goal = goal
        self.steps = steps
        self.screen = screen
        self.correction = correction
    }
}

public struct ModelReply: Equatable, Sendable {
    public var action: Action
    /// Why, in a few words.
    public var note: String
    public var usage: ModelUsage
    public init(action: Action, note: String = "", usage: ModelUsage = ModelUsage()) {
        self.action = action
        self.note = note
        self.usage = usage
    }
}

public struct ModelUsage: Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    /// Characters of request, history and screen text that left this Mac.
    public var charactersSentOffMac: Int
    public init(inputTokens: Int = 0, outputTokens: Int = 0, charactersSentOffMac: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.charactersSentOffMac = charactersSentOffMac
    }
    public static func += (a: inout ModelUsage, b: ModelUsage) {
        a.inputTokens += b.inputTokens
        a.outputTokens += b.outputTokens
        a.charactersSentOffMac += b.charactersSentOffMac
    }
}

public enum ModelError: Error, Equatable, Sendable, LocalizedError {
    /// Something must be set up first. The text says what.
    case notReady(String)
    case unreachable(String)
    /// The text tells the model what was wrong with its reply. A reply that can't be used counts as well.
    case badReply(String, usage: ModelUsage = ModelUsage())
    case refused(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notReady(let text), .unreachable(let text), .refused(let text), .failed(let text): text
        case .badReply(let text, _): "The model's reply could not be used. \(text)"
        }
    }
}

// MARK: The person

public protocol UserInteracting: Sendable {
    /// Returns false if the person says no, closes the question or stops the task.
    func confirm(_ question: Confirmation) async -> Bool
    /// Returns nil if the person gives no answer.
    func ask(_ question: String) async -> String?
}

// MARK: Speech

public protocol SpeechListening: Sendable {
    /// Turns the microphone on. The stream gives partial text while the person speaks,
    /// and ends after `finish()` with one `.final`, or at once after `cancel()`.
    func start() async throws -> AsyncThrowingStream<SpeechUpdate, any Error>
    /// The person let go of the key: turn the microphone off and deliver the final text.
    func finish() async
    func cancel() async
}

public enum SpeechUpdate: Equatable, Sendable {
    /// How loud it is right now, from 0 to 1.
    case loudness(Double)
    case partial(String)
    case final(String)
}
