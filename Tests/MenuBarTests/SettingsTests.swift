import AppKit
import Core
import Testing
@testable import MenuBar

extension MenuBarActions {
    static var nothing: MenuBarActions {
        MenuBarActions(run: { _ in }, stop: {}, speak: { _ in }, settingsChanged: { _ in }, fix: { _ in }, saveClaudeKey: { _ in nil }, removeClaudeKey: {}, quit: {})
    }
}

/// Keeps what the app would have been told.
@MainActor private final class Told {
    var settings: [AppSettings] = []
    var stops = 0
    var fixed: [SetupItem] = []
    var keys: [String] = []
    var keyProblem: String?

    var actions: MenuBarActions {
        var actions = MenuBarActions.nothing
        actions.stop = { self.stops += 1 }
        actions.settingsChanged = { self.settings.append($0) }
        actions.fix = { self.fixed.append($0) }
        actions.saveClaudeKey = { self.keys.append($0); return self.keyProblem }
        return actions
    }
}

@MainActor struct Settings {
    private let told = Told()
    private let model: SettingsModel
    init() { model = SettingsModel(settings: AppSettings(), actions: told.actions) }

    @Test(arguments: [Mode.claude, .hybrid]) func sendingDataNeedsAgreementFirst(mode: Mode) {
        model.choose(mode)
        #expect(model.modeToAgreeTo == mode)
        #expect(model.settings.mode == .localOnly && told.settings.isEmpty)
        model.keepMode()
        #expect(model.modeToAgreeTo == nil && model.settings.mode == .localOnly)

        model.choose(mode)
        model.use(mode)
        #expect(model.modeToAgreeTo == nil && told.settings.map(\.mode) == [mode])
    }

    @Test func localOnlyNeedsNoAgreement() {
        model.use(.claude)
        model.choose(.hybrid)
        model.choose(.localOnly)
        #expect(model.modeToAgreeTo == nil && told.settings.map(\.mode) == [.claude, .localOnly])
    }

    @Test func runningTaskDoesNotGoOnWithOldSettings() {
        model.use(.localOnly)
        #expect(told.stops == 0 && told.settings.isEmpty)
        model.use(.claude)
        #expect(told.stops == 1)
        model.choose(.localOnly)
        #expect(told.stops == 2)
        model.addApp("com.example.app")
        #expect(told.stops == 3)
    }

    @Test func serverIsUsedOnceItIsComplete() throws {
        model.localKind = .server
        model.serverAddress = "localhost:1234"
        model.useServer()
        #expect(told.settings.isEmpty)
        model.serverModel = " qwen3-8b "
        model.useServer()
        let server = LocalModelChoice.server(address: try #require(URL(string: "http://localhost:1234")), model: "qwen3-8b")
        #expect(told.settings.map(\.localModel) == [server])
        model.localKind = .apple
        #expect(model.settings.localModel == .appleOnDevice)
        model.localKind = .server
        #expect(model.settings.localModel == server)
    }

    @Test func gemmaIsUsedAtOnceAndShownAgain() {
        model.localKind = .gemma
        #expect(told.settings.map(\.localModel) == [.gemma])
        #expect(SettingsModel(settings: model.settings, actions: told.actions).localKind == .gemma)
    }

    @Test func serverInUseIsShownAgain() throws {
        var settings = AppSettings()
        settings.localModel = .server(address: try #require(URL(string: "http://127.0.0.1:8080")), model: "m")
        let model = SettingsModel(settings: settings, actions: told.actions)
        #expect(model.localKind == .server && model.server == settings.localModel)
        #expect(told.settings.isEmpty)
    }

    @Test(arguments: [
        ("http://localhost:1234", true), ("localhost:11434", true), ("127.0.0.1:8080", true), ("http://[::1]:8080/v1", true),
        ("", false), ("http://192.168.1.20:1234", false), ("https://example.com", false), ("http://localhost@example.com", false),
        ("http://localhost.example.com", false), ("file://localhost/etc", false),
    ]) func onlyThisMacCountsAsLocal(address: String, isLocal: Bool) {
        #expect((SettingsModel.addressOnThisMac(address) != nil) == isLocal)
    }

    @Test func savedKeyIsClearedAtOnce() {
        model.keyDraft = "pretend"
        model.saveKey()
        #expect(told.keys == ["pretend"] && model.keyDraft.isEmpty && model.keyNote == .saved)
    }

    @Test func refusedKeyCanBeCorrected() {
        told.keyProblem = "That is not a whole key."
        model.keyDraft = "pret"
        model.saveKey()
        #expect(model.keyDraft == "pret" && model.keyNote == .problem("That is not a whole key."))
    }

    @Test func closedWindowKeepsNoSecretAndNoHalfMadeChoice() {
        model.keyDraft = "pretend"
        model.choose(.claude)
        model.windowClosed()
        #expect(model.keyDraft.isEmpty && model.modeToAgreeTo == nil && model.settings.mode == .localOnly)
    }

    @Test func privateSitesAreReducedToTheirName() {
        for text in ["https://www.Example.com/login?next=1", "example.com", " mail.example.com ", "nonsense", "two words.com"] {
            model.siteDraft = text
            model.addSite()
        }
        #expect(model.settings.privateSites == ["example.com", "mail.example.com"])
        // What could not be used stays, to be corrected.
        #expect(model.siteDraft == "two words.com")
    }

    @Test func privateAppIsAddedOnce() {
        model.addApp("com.example.app")
        model.addApp("com.example.app")
        #expect(told.settings.map(\.privateApps) == [["com.example.app"]])
    }

    @Test func settingUpClaudeBringsItsKeyIntoView() {
        model.fix(.microphone)
        #expect(model.wanted == nil)
        model.fix(.claude)
        #expect(model.wanted == .claude && told.fixed == [.microphone, .claude])
    }
}

@MainActor struct MenuBarMenu {
    private let told = Told()
    private let panel = makePanel()
    private let settings: SettingsModel
    private let menu: StatusMenu

    init() {
        settings = SettingsModel(settings: AppSettings(), actions: told.actions)
        menu = StatusMenu(panel: panel, settings: settings, showSettings: {}, quit: {})
    }

    private func item(_ start: String) -> NSMenuItem? { menu.items().first { $0.title.hasPrefix(start) } }
    private func click(_ start: String) throws {
        let item = try #require(item(start))
        guard let action = item.action else { throw CancellationError() }
        _ = item.target?.perform(action)
    }

    @Test func stopIsThereOnlyWhileBusy() {
        #expect(item("Stop") == nil && item("Type")?.action != nil)
        panel.status = .acting("Scroll down")
        #expect(item("Stop") != nil && item("Type")?.action == nil)
    }

    @Test func modesSayWhatLeavesTheMac() {
        for mode in Mode.allCases {
            #expect(item(mode.title)?.subtitle?.isEmpty == false)
            #expect(item(mode.title)?.state == (mode == .localOnly ? .on : .off))
        }
    }

    @Test func choosingClaudeAsksFirst() async throws {
        try click("Claude")
        await until { panel.showing != .nothing }
        #expect(settings.settings.mode == .localOnly)
        panel.decline()
        await settle()
        #expect(settings.settings.mode == .localOnly && told.settings.isEmpty)

        try click("Claude")
        await until { panel.showing != .nothing }
        panel.agree()
        await until { settings.settings.mode == .claude }
        try click("Local only")
        #expect(settings.settings.mode == .localOnly)
    }

    @Test func claudeCannotBeChosenWhileATaskRunsButLocalOnlyCan() throws {
        settings.use(.hybrid)
        panel.status = .thinking(modelName: "Claude Opus 5.6", leavesMac: true)
        #expect(item("Claude")?.action == nil)
        try click("Local only")
        #expect(settings.settings.mode == .localOnly)
    }

    @Test func partsThatTheModeDoesNotUseNeedNoSetup() {
        settings.readiness.claude = "Add a key."
        #expect(item("Set up") == nil)
        settings.use(.claude)
        #expect(item("Set up Claude") != nil)
    }

    @Test func missingPartsCanBeSetUp() throws {
        #expect(item("Set up") == nil)
        settings.readiness.speech = "The speech files need a download."
        #expect(item("Set up")?.subtitle == "The speech files need a download.")
        try click("Set up")
        #expect(told.fixed == [.speech])
    }

    @Test func symbolsExistAndDiffer() async throws {
        let states: [AppStatus] = [.idle, .listening(partialText: ""), .readingScreen(appName: "Finder"), .thinking(modelName: "m", leavesMac: true),
                                   .acting("Click"), .done("Done"), .problem("Oh no")]
        var symbols = states.map { status in
            panel.status = status
            return panel.menuBarSymbol
        }
        let answer = Task { await panel.confirm(send) }
        await until { panel.showing == .question(.confirm(send)) }
        symbols.append(panel.menuBarSymbol)
        panel.decline()
        _ = try await result(of: answer)
        #expect(Set(symbols).count == states.count + 1)
        #expect(symbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }
}
