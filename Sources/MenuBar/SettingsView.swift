import AppKit
import Core
import SwiftUI

struct SettingsView: View {
    @Bindable var model: SettingsModel
    /// Lets the person choose an app and returns its bundle ID.
    let pickApp: () async -> String?

    @FocusState private var isInKeyField: Bool

    var body: some View {
        ScrollViewReader { page in
            Form {
                Section("Setup") { ForEach(SetupItem.allCases, id: \.self, content: setupRow) }
                Section("Mode") { mode }
                Section("Local model") { localModel }
                Section("Claude") { claude }
                Section("Speaking") { speaking }
                Section {
                    privateApps
                    privateSites
                } header: {
                    Text("Private apps and sites")
                    Text("The screen is not read while one of these is in front. They add to the built-in list.")
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .onChange(of: model.wanted, initial: true) {
                guard let item = model.wanted else { return }
                page.scrollTo(item.name, anchor: .center)
                isInKeyField = item == .claude
                model.wanted = nil
            }
        }
    }

    // MARK: Setup

    private func setupRow(_ item: SetupItem) -> some View {
        LabeledContent {
            if !item.isUsed(in: model.settings.mode) {
                Text("Not used in this mode")
            } else if model.readiness[item] != nil {
                Button("Set up") { model.fix(item) }.accessibilityLabel("Set up \(item.name)")
            } else {
                HStack(spacing: 4) {
                    Text("Ready")
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
            }
        } label: {
            Text(item.name)
            if item.isUsed(in: model.settings.mode), let problem = model.readiness[item] { Text(problem) }
        }
    }

    // MARK: Mode

    @ViewBuilder private var mode: some View {
        Picker("Mode", selection: Binding(get: { model.modeToAgreeTo ?? model.settings.mode }, set: model.choose)) {
            ForEach(Mode.allCases, id: \.self) { mode in
                VStack(alignment: .leading) {
                    Text(mode.title)
                    Text(mode.whatLeaves).font(.caption).foregroundStyle(.secondary)
                }
                .tag(mode)
            }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        if let mode = model.modeToAgreeTo, let consent = mode.consent {
            VStack(alignment: .leading, spacing: 8) {
                Label(consent.title, systemImage: "cloud.fill").font(.headline)
                Text(consent.detail)
                HStack {
                    Spacer()
                    // The way out is on the right, as in the panel.
                    Button(consent.confirmLabel) { model.use(mode) }
                    Button("Don’t", action: model.keepMode)
                }
            }
        }
    }

    // MARK: Models

    @ViewBuilder private var localModel: some View {
        Picker("Model", selection: $model.localKind) {
            Text("Gemma 4 12B, more capable").tag(SettingsModel.LocalKind.gemma)
            Text("Apple’s built-in model, lighter").tag(SettingsModel.LocalKind.apple)
            Text("Another server on this Mac").tag(SettingsModel.LocalKind.server)
        }
        .id(SetupItem.localModel.name)
        if model.localKind == .gemma {
            Text("Starts when you speak and stops after two minutes without use. While it runs, it takes about 10 GB of memory.").foregroundStyle(.secondary)
        }
        if model.localKind == .server {
            TextField("Address", text: $model.serverAddress, prompt: Text(verbatim: "http://localhost:1234")).onSubmit(model.useServer)
            TextField("Model name", text: $model.serverModel, prompt: Text("The name the server uses")).onSubmit(model.useServer)
            LabeledContent {
                if model.server == model.settings.localModel {
                    Text("In use")
                } else {
                    Button("Use this server", action: model.useServer).disabled(model.server == nil)
                }
            } label: {
                if !model.serverAddress.isEmpty, SettingsModel.addressOnThisMac(model.serverAddress) == nil {
                    Text(verbatim: "Use an address on this Mac, such as http://localhost:1234.").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var claude: some View {
        Picker("Model", selection: $model.settings.claudeModelID) {
            Text("Claude Opus 5.6").tag("claude-opus-5-6")
            Text("Claude Haiku 5.5, faster").tag("claude-haiku-5-5")
            // For accounts that keep no data, which Opus 5.6 does not allow.
            Text("Claude Opus 5.5").tag("claude-opus-5-5")
        }
        if SetupItem.claude.isUsed(in: model.settings.mode) {
            LabeledContent {
                switch model.claudeSignIn {
                case .none: Text("None yet")
                case .plan: Text("Your Claude plan")
                case .key: Text("API key")
                }
            } label: {
                Text("Sign-in")
                if model.claudeSignIn == .none { Text("To use your Claude plan, install Claude Code and run “claude auth login” in Terminal. Or add an API key here.") }
            }
        }
        SecureField("API key", text: $model.keyDraft, prompt: Text("Paste a key from platform.claude.com"))
            .focused($isInKeyField)
            .onSubmit(model.saveKey)
            .id(SetupItem.claude.name)
        LabeledContent {
            Button("Remove saved key", action: model.removeKey)
            Button("Save", action: model.saveKey).disabled(model.keyDraft.isEmpty)
        } label: {
            switch model.keyNote {
            case .saved: Text("Saved in your Keychain.")
            case .removed: Text("Removed.")
            case .problem(let text): Text(text).foregroundStyle(.red)
            case nil: Text("Kept in your Keychain and never shown again.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Speaking

    @ViewBuilder private var speaking: some View {
        Picker("Hold to speak", selection: $model.settings.holdKey) {
            ForEach(HoldKey.allCases, id: \.self) { Text($0.plainName.prefix(1).uppercased() + $0.plainName.dropFirst()) }
        }
        Picker("Language", selection: $model.settings.speechLanguage) {
            Text("Same as this Mac").tag(String?.none)
            ForEach(Self.languages, id: \.self) { code in
                Text(Locale(identifier: "en").localizedString(forIdentifier: code) ?? code).tag(String?.some(code))
            }
        }
        Toggle(isOn: $model.settings.speaksReplies) {
            Text("Speak replies")
            Text("Answers, questions and problems. When it only does what you asked, it says a word such as “Opened”. Esc stops the voice.")
        }
    }

    /// The kinds of English that macOS can turn into text without a network.
    private static let languages = ["en-AU", "en-CA", "en-GB", "en-IN", "en-IE", "en-NZ", "en-SG", "en-ZA", "en-US"]

    // MARK: Private apps and sites

    @ViewBuilder private var privateApps: some View {
        ForEach(model.settings.privateApps, id: \.self) { bundleID in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
            removableRow(name, icon: url.map { Image(nsImage: NSWorkspace.shared.icon(forFile: $0.path)) } ?? Image(systemName: "app")) {
                model.settings.privateApps.removeAll { $0 == bundleID }
            }
        }
        Button("Add an app…") { Task { if let app = await pickApp() { model.addApp(app) } } }
    }

    @ViewBuilder private var privateSites: some View {
        ForEach(model.settings.privateSites, id: \.self) { site in
            removableRow(site, icon: Image(systemName: "globe")) { model.settings.privateSites.removeAll { $0 == site } }
        }
        HStack {
            TextField("Add a site", text: $model.siteDraft, prompt: Text("Such as example.com")).onSubmit(model.addSite)
            Button("Add", action: model.addSite).disabled(SettingsModel.siteName(model.siteDraft) == nil)
        }
    }

    private func removableRow(_ name: String, icon: Image, remove: @escaping () -> Void) -> some View {
        LabeledContent {
            Button("Remove", action: remove).accessibilityLabel("Remove \(name)")
        } label: {
            Label { Text(name) } icon: { icon.resizable().scaledToFit().frame(width: 18, height: 18) }
        }
    }
}
