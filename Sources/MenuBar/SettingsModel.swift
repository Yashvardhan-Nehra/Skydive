import Core
import Foundation
import Observation

/// What the Settings window shows and changes.
@Observable
final class SettingsModel {
    enum KeyNote: Equatable { case saved, removed, problem(String) }

    /// Every change takes effect at once, except a mode that must be agreed to first.
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            // A running task would go on with the old settings, and in the old mode data could still leave the Mac.
            actions.stop()
            actions.settingsChanged(settings)
        }
    }
    var readiness = Readiness()

    @ObservationIgnored private let actions: MenuBarActions

    init(settings: AppSettings, actions: MenuBarActions) {
        self.settings = settings
        self.actions = actions
        switch settings.localModel {
        case .appleOnDevice: localKind = .apple
        case .gemma: localKind = .gemma
        case .server(let address, let model):
            localKind = .server
            serverAddress = address.absoluteString
            serverModel = model
        }
    }

    /// The part of the window to bring into view.
    var wanted: SetupItem?

    func fix(_ item: SetupItem) {
        if item == .localModel || item == .claude { wanted = item }
        actions.fix(item)
    }

    // MARK: Mode

    /// Chosen in the window but not agreed to yet, so not in effect.
    private(set) var modeToAgreeTo: Mode?

    func choose(_ mode: Mode) {
        if mode == settings.mode || mode.consent == nil { use(mode) } else { modeToAgreeTo = mode }
    }

    /// Only call this once the person has agreed to what leaves the Mac.
    func use(_ mode: Mode) {
        modeToAgreeTo = nil
        settings.mode = mode
    }

    func keepMode() { modeToAgreeTo = nil }

    // MARK: Local model

    enum LocalKind { case apple, gemma, server }

    var localKind = LocalKind.apple {
        didSet {
            switch localKind {
            case .apple: settings.localModel = .appleOnDevice
            case .gemma: settings.localModel = .gemma
            case .server: useServer()
            }
        }
    }
    var serverAddress = ""
    var serverModel = ""

    /// Nil until both the address and the model name are usable.
    var server: LocalModelChoice? {
        let model = serverModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let address = Self.addressOnThisMac(serverAddress), !model.isEmpty else { return nil }
        return .server(address: address, model: model)
    }

    func useServer() { if let server { settings.localModel = server } }

    /// Nil for any other computer, so that "Local only" stays true.
    static func addressOnThisMac(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains("://") ? text : "http://" + text),
              ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host()?.lowercased(), ["localhost", "127.0.0.1", "::1"].contains(host)
        else { return nil }
        return url
    }

    // MARK: Claude

    var claudeSignIn = ClaudeSignIn.none
    var keyDraft = ""
    private(set) var keyNote: KeyNote?

    func saveKey() {
        guard !keyDraft.isEmpty else { return }
        let problem = actions.saveClaudeKey(keyDraft)
        if problem == nil { keyDraft = "" }
        keyNote = problem.map(KeyNote.problem) ?? .saved
    }

    func removeKey() {
        actions.removeClaudeKey()
        keyNote = .removed
    }

    // MARK: Private apps and sites

    var siteDraft = ""

    func addApp(_ bundleID: String) {
        if !settings.privateApps.contains(bundleID) { settings.privateApps.append(bundleID) }
    }

    /// Does nothing until the draft is a site name.
    func addSite() {
        guard let site = Self.siteName(siteDraft) else { return }
        siteDraft = ""
        if !settings.privateSites.contains(site) { settings.privateSites.append(site) }
    }

    /// Reads "example.com" from that or from a whole address.
    static func siteName(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let host = URL(string: text.contains("://") ? text : "https://" + text)?.host(), host.contains(".") else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Nothing unfinished or secret stays behind in a closed window.
    func windowClosed() {
        modeToAgreeTo = nil
        keyDraft = ""
        keyNote = nil
    }
}
