import AppKit
import Core

nonisolated public enum AppStatus: Equatable, Sendable {
    case idle
    case listening(partialText: String)
    case readingScreen(appName: String)
    case thinking(modelName: String, leavesMac: Bool)
    case acting(String)
    /// The task is done, and the person can see that for themselves.
    case done(String)
    /// The task is done, and this is what the person wanted to know, or a word such as "Accepted". Said aloud as well.
    case answer(String)
    case problem(String)
}

/// What still needs setting up. Nil means fine; otherwise a short sentence for the person.
nonisolated public struct Readiness: Equatable, Sendable {
    public var microphone, control, speech, localModel, claude: String?
    public init(microphone: String? = nil, control: String? = nil, speech: String? = nil, localModel: String? = nil, claude: String? = nil) {
        self.microphone = microphone
        self.control = control
        self.speech = speech
        self.localModel = localModel
        self.claude = claude
    }
}

/// How Claude is reached, as shown in Settings.
nonisolated public enum ClaudeSignIn: Sendable { case none, plan, key }

nonisolated public enum SetupItem: CaseIterable, Sendable { case microphone, control, speech, localModel, claude }

public struct MenuBarActions {
    /// A typed request.
    public var run: (String) -> Void
    public var stop: () -> Void
    /// Says something aloud. Returns once it was said, or at once when the surrounding task is cancelled.
    public var speak: @MainActor (String) async -> Void
    public var settingsChanged: (AppSettings) -> Void
    /// The person clicked "Set up" next to an item.
    public var fix: (SetupItem) -> Void
    /// Returns an error to show, or nil.
    public var saveClaudeKey: (String) -> String?
    public var removeClaudeKey: () -> Void
    public var quit: () -> Void

    public init(run: @escaping (String) -> Void, stop: @escaping () -> Void, speak: @escaping @MainActor (String) async -> Void,
                settingsChanged: @escaping (AppSettings) -> Void, fix: @escaping (SetupItem) -> Void, saveClaudeKey: @escaping (String) -> String?,
                removeClaudeKey: @escaping () -> Void, quit: @escaping () -> Void) {
        self.run = run
        self.stop = stop
        self.speak = speak
        self.settingsChanged = settingsChanged
        self.fix = fix
        self.saveClaudeKey = saveClaudeKey
        self.removeClaudeKey = removeClaudeKey
        self.quit = quit
    }
}

/// Everything the person sees: the menu bar item, the floating panel with its questions, and Settings.
@MainActor public final class MenuBarUI: UserInteracting {
    private let panel: PanelModel
    private let settings: SettingsModel
    private let panelWindow: PanelWindow
    private let settingsWindow: SettingsWindow
    private let statusItem: StatusItem

    public init(settings: AppSettings, actions: MenuBarActions) {
        let panel = PanelModel(run: actions.run, stop: actions.stop)
        let settings = SettingsModel(settings: settings, actions: actions)
        let settingsWindow = SettingsWindow(model: settings)
        let panelWindow = PanelWindow(model: panel, settings: settings)
        let menu = StatusMenu(panel: panel, settings: settings, showSettings: settingsWindow.show, quit: actions.quit)
        let statusItem = StatusItem(menu: menu)
        panel.announce = { AccessibilityNotification.Announcement($0).post() }
        panel.speak = actions.speak
        // VoiceOver reads the panel out by itself.
        panel.isMuted = { !settings.settings.speaksReplies || NSWorkspace.shared.isVoiceOverEnabled }
        panel.changed = {
            panelWindow.update()
            statusItem.show(panel)
        }
        statusItem.show(panel)
        (self.panel, self.settings, self.panelWindow, self.settingsWindow, self.statusItem) = (panel, settings, panelWindow, settingsWindow, statusItem)
        if NSApplication.shared.mainMenu == nil { NSApplication.shared.mainMenu = .editing }
    }

    public var status: AppStatus {
        get { panel.status }
        set { panel.status = newValue }
    }

    public var readiness: Readiness {
        get { settings.readiness }
        set { settings.readiness = newValue }
    }

    public var claudeSignIn: ClaudeSignIn {
        get { settings.claudeSignIn }
        set { settings.claudeSignIn = newValue }
    }

    /// How loud the microphone is right now, from 0 to 1. The panel's light moves with it.
    public func hear(_ loudness: Double) { panel.hear(loudness) }

    public func showSettings() { settingsWindow.show() }

    public func openTypedRequest() { panel.openTypedRequest() }

    /// The stop key: `confirm` returns false and `ask` returns nil.
    public func dismissQuestions() { panel.dismissAll() }

    /// Stops the voice but leaves the text.
    public func hush() { panel.hush() }

    /// Returns when nothing is being said any more.
    public func untilQuiet() async { await panel.untilQuiet() }

    public func confirm(_ question: Confirmation) async -> Bool { await panel.confirm(question) }

    public func ask(_ question: String) async -> String? { await panel.ask(question) }
}
