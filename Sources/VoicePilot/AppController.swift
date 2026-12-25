import AppKit
import ApplicationServices
import ClaudeConnection
import Commands
import Core
import Engine
import LocalModels
import MacControl
import MenuBar
import Safety
import Voice

/// Joins the parts: hold the key, speak, and the request runs.
final class AppController: NSObject, NSApplicationDelegate {
    private let mac = Mac()
    private let speaker = Speaker()
    private var settings = SettingsStore.load()
    private var listener: SpeechListener
    private var holdKey: HoldKeyMonitor?
    private var isHoldingKey = false
    private var job: Task<Void, Never>?
    private var permissionWatch: Task<Void, Never>?
    /// Kept from one request to the next, because it may hold a connection that is ready. Nil if Claude can't be used.
    private var claude: (way: ClaudeWay, modelID: String, model: any ActionModel)?

    /// Kept for the same reason. It uses no memory until it is started.
    private let gemma = GemmaModel()

    private lazy var stopKey = StopKey { [weak self] in self?.stop() }
    private lazy var ui = MenuBarUI(settings: settings, actions: MenuBarActions(
        run: { [weak self] request in self?.start { await self?.run(request) } },
        stop: { [weak self] in self?.stop() },
        speak: { [weak self] text in
            guard let self else { return }
            await speaker.say(text, language: settings.speechLanguage)
        },
        settingsChanged: { [weak self] in self?.use($0) },
        fix: { [weak self] in self?.fix($0) },
        saveClaudeKey: { [weak self] key in
            do { try ClaudeAccess.saveKey(key) } catch { return error.localizedDescription }
            self?.refreshReadiness()
            return nil
        },
        removeClaudeKey: { [weak self] in
            try? ClaudeAccess.removeKey()
            self?.refreshReadiness()
        },
        quit: { NSApplication.shared.terminate(nil) }))

    override init() {
        listener = SpeechListener(language: settings.speechLanguage)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ui.status = .idle
        watchHoldKey()
        getReady()
        Task {
            await updateReadiness()
            // Otherwise there would be nothing but a small icon to see.
            if ui.readiness != Readiness() { ui.showSettings() }
        }
    }

    /// Something may have been set up elsewhere in the meantime, such as a sign-in to Claude.
    func applicationDidBecomeActive(_ notification: Notification) { refreshReadiness() }

    /// Opening the app again leads to Settings, even if the menu bar has no room for the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        ui.showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { stop() }

    // MARK: Listening and running

    private func watchHoldKey() {
        holdKey?.stop()
        holdKey = HoldKeyMonitor(
            key: settings.holdKey,
            // This early, so that the microphone does not catch the end of it from a loudspeaker that lags behind.
            onDown: { [weak self] in self?.ui.hush() },
            onPress: { [weak self] in
                self?.isHoldingKey = true
                self?.start { await self?.listenThenRun() }
            },
            onRelease: { [weak self] in
                guard let self else { return }
                isHoldingKey = false
                Task { [listener] in await listener.finish() }
            },
            onCancel: { [weak self] in
                self?.isHoldingKey = false
                self?.stop()
            })
        holdKey?.start()
    }

    /// Stops whatever is going on, then starts `work`. Two jobs never act on the Mac at the same time.
    private func start(_ work: @escaping () async -> Void) {
        let previous = job
        stop()
        stopKey.turnOn()
        job = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
            // Esc also silences the reply, so it stays with the app until that was read out.
            await ui.untilQuiet()
            if !Task.isCancelled { stopKey.turnOff() }
        }
    }

    private func stop() {
        guard let job, !job.isCancelled else { return }
        job.cancel()
        ui.dismissQuestions()
        stopKey.turnOff()
        ui.status = .idle
    }

    private func listenThenRun() async {
        if SpeechSetup.microphone == .notAsked {
            // The key is up by the time macOS has its answer, so the next hold is the first that listens.
            _ = await SpeechSetup.requestMicrophone()
            refreshReadiness()
            return show(.idle)
        }
        Task { await (try? makeRunner())?.warmUp() }
        let listener = listener
        var request = ""
        do {
            let updates = try await listener.start()
            // A quick press may be over before there was anything to finish.
            if !isHoldingKey { await listener.finish() }
            show(.listening(partialText: ""))
            for try await update in updates {
                switch update {
                case .loudness(let loudness): ui.hear(loudness)
                case .partial(let text), .final(let text): show(.listening(partialText: text))
                }
                if case .final(let text) = update { request = text }
            }
            try Task.checkCancellation()
        } catch {
            await listener.cancel()
            show(.problem(error.localizedDescription))
            return
        }
        if request.isEmpty { show(.idle) } else { await run(request) }
    }

    private func run(_ request: String) async {
        do {
            let report = try await makeRunner().run(request) { [weak self] in self?.follow($0) }
            if report.lacksControl, report.outcome != .stopped { askForControl() }
        } catch {
            show(.problem(error.localizedDescription))
        }
    }

    /// macOS can allow control app by app, so the question comes when an app is first needed.
    /// Some things, such as scrolling in Chrome, work only when all apps are allowed.
    private func askForControl() {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        ControlPermission.request(for: ControlPermission.isAllowed(for: app) ? nil : app)
    }

    private func makeRunner() throws -> TaskRunner {
        func local() throws -> any ActionModel {
            switch settings.localModel {
            case .appleOnDevice: AppleOnDeviceModel()
            case .gemma: gemma
            case .server(let address, let model): try LocalServerModel(address: address, model: model)
            }
        }
        // Without a sign-in, this one says what to do.
        let claude = claude?.model ?? ClaudeModel(modelID: settings.claudeModelID, credential: ClaudeAccess.credential)
        return TaskRunner(
            commands: InstantCommands(), labels: LabelFinder(),
            // Its own windows are off limits too, so no model can change the settings.
            safety: SafetyCheck(privateApps: settings.privateApps + [Bundle.main.bundleIdentifier ?? "VoicePilot"], privateSites: settings.privateSites),
            mac: mac, person: ui,
            model: settings.mode == .claude ? claude : try local(),
            helper: settings.mode == .hybrid ? claude : nil)
    }

    private func follow(_ event: RunEvent) {
        switch event {
        case .readingScreen(let app): show(.readingScreen(appName: app))
        case .thinking(let model, let leavesMac): show(.thinking(modelName: model, leavesMac: leavesMac))
        case .acting(let text): show(.acting(text))
        case .started, .waitingForPerson: break  // The panel already shows the request and the question.
        case .finished(let report):
            switch report.outcome {
            case .done:
                switch report.closingWords {
                case .aloud(let text): show(.answer(text))
                case .quiet(let text): show(.done(text))
                case nil: show(.idle)
                }
            case .stopped: show(.idle)
            case .blocked(let reason), .failed(let reason): show(.problem(reason))
            }
        }
    }

    /// A stopped job may still deliver its last news, which should no longer be shown.
    private func show(_ status: AppStatus) {
        if !Task.isCancelled { ui.status = status }
    }

    // MARK: Settings and setup

    private func use(_ new: AppSettings) {
        let old = settings
        settings = new
        SettingsStore.save(new)
        reachClaude(claude?.way)
        if new.localModel != .gemma || new.mode == .claude { Task { await gemma.stop() } }
        if new.holdKey != old.holdKey { watchHoldKey() }
        if new.speechLanguage != old.speechLanguage {
            stop()
            listener = SpeechListener(language: new.speechLanguage)
        }
        getReady()
    }

    private func getReady() {
        refreshReadiness()
        Task {
            await listener.prepare()
            if settings.mode != .claude, settings.localModel == .appleOnDevice { await AppleOnDeviceModel().warmUp() }
        }
    }

    private func refreshReadiness() { Task { await updateReadiness() } }

    private func updateReadiness() async {
        var readiness = Readiness()
        readiness.speech = switch await SpeechSetup.status(language: settings.speechLanguage) {
        case .ready: nil
        case .needsDownload: "The speech files for this language need a download."
        case .notSupported: "This language is not supported. Choose another in Settings."
        }
        if settings.mode != .claude {
            readiness.localModel = switch settings.localModel {
            case .appleOnDevice: AppleOnDeviceModel.problem
            case .gemma: GemmaModel.problem
            case .server: nil
            }
        }
        if settings.mode != .localOnly {
            reachClaude(await ClaudeAccess.way())
            if claude == nil { readiness.claude = "Sign in with your Claude plan, or add an API key." }
        }
        ui.claudeSignIn = switch claude?.way {
        case .key: .key
        case .plan: .plan
        case nil: .none
        }
        (readiness.microphone, readiness.control) = (microphoneProblem, controlProblem)
        ui.readiness = readiness
        watchPermissions()
    }

    /// In "Local only", nothing of Claude is started or kept.
    private func reachClaude(_ way: ClaudeWay?) {
        let modelID = settings.claudeModelID
        guard let way, settings.mode != .localOnly else { return claude = nil }
        if claude?.way != way || claude?.modelID != modelID { claude = (way, modelID, way.model(modelID)) }
    }

    private var microphoneProblem: String? {
        switch SpeechSetup.microphone {
        case .allowed: nil
        case .notAsked: "Needed to hear you while you hold the key."
        case .denied: "Turned off in System Settings."
        }
    }

    /// True for "all apps" as well as "only some apps". Whether one app may be controlled shows when it is needed.
    private var controlProblem: String? { AXIsProcessTrusted() ? nil : "Needed to read the screen and click." }

    /// macOS does not say when a permission changes, so keep looking while one is missing.
    private func watchPermissions() {
        permissionWatch?.cancel()
        permissionWatch = Task {
            while !Task.isCancelled, ui.readiness.microphone != nil || ui.readiness.control != nil {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                (ui.readiness.microphone, ui.readiness.control) = (microphoneProblem, controlProblem)
            }
        }
    }

    private func fix(_ item: SetupItem) {
        Task {
            switch item {
            case .microphone:
                if SpeechSetup.microphone == .notAsked { _ = await SpeechSetup.requestMicrophone() } else { openSystemSettings("com.apple.preference.security?Privacy_Microphone") }
            case .control:
                ControlPermission.request(for: nil)
            case .speech:
                do { try await SpeechSetup.download(language: settings.speechLanguage) } catch { ui.status = .problem(error.localizedDescription) }
            case .localModel:
                if settings.localModel == .appleOnDevice { openSystemSettings("com.apple.Siri-Settings.extension") } else { ui.showSettings() }
            case .claude:
                ui.showSettings()
            }
            refreshReadiness()
        }
    }

    private func openSystemSettings(_ page: String) {
        guard let url = URL(string: "x-apple.systempreferences:\(page)") else { return }
        NSWorkspace.shared.open(url)
    }
}
