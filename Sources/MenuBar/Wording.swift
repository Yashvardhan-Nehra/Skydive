import Core
import SwiftUI

// Words and symbols that the menu, the panel and Settings share.

let appName = "VoicePilot"

extension AppStatus {
    var isBusy: Bool {
        switch self {
        case .listening, .readingScreen, .thinking, .acting: true
        case .idle, .done, .answer, .problem: false
        }
    }

    var title: String {
        switch self {
        case .idle: "Ready"
        case .listening: "Listening"
        case .readingScreen: "Reading the screen"
        case .thinking(let model, leavesMac: true): "Asking \(model)"
        case .thinking: "Thinking"
        case .done(""): "Done"
        case .acting(let text), .done(let text), .answer(let text), .problem(let text): text
        }
    }

    var caption: String? {
        switch self {
        case .readingScreen(let app): app
        case .thinking(_, leavesMac: true): "Data is leaving this Mac"
        case .thinking(let model, leavesMac: false): "On this Mac, with \(model)"
        case .idle, .listening, .acting, .done, .answer, .problem: nil
        }
    }

    /// The microphone symbol only ever shows while the microphone is on.
    var symbol: String {
        switch self {
        case .idle: "waveform"
        case .listening: "mic.fill"
        case .readingScreen: "eye.fill"
        case .thinking(_, leavesMac: true): "cloud.fill"
        case .thinking, .acting: "ellipsis.circle.fill"
        case .done, .answer: "checkmark.circle.fill"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    /// Orange and purple are what macOS itself uses for the microphone and the screen.
    /// Blue always means that data leaves the Mac, so work that stays here has a colour of its own.
    var tint: Color {
        switch self {
        case .listening: Color(red: 1, green: 0.66, blue: 0.2)
        case .readingScreen: Color(red: 0.8, green: 0.58, blue: 1)
        case .thinking(_, leavesMac: true): Color(red: 0.42, green: 0.7, blue: 1)
        case .idle, .thinking, .acting: Color(red: 0.36, green: 0.86, blue: 0.82)
        case .done, .answer: Color(red: 0.45, green: 0.88, blue: 0.5)
        case .problem: Color(red: 1, green: 0.5, blue: 0.46)
        }
    }
}

extension Mode {
    var title: String {
        switch self {
        case .localOnly: "Local only"
        case .claude: "Claude"
        case .hybrid: "Hybrid"
        }
    }

    /// One plain line on what leaves the Mac.
    var whatLeaves: String {
        switch self {
        case .localOnly: "Your requests and screen stay on this Mac."
        case .claude: "Your requests and on-screen text go to Anthropic."
        case .hybrid: "Stays on this Mac unless you agree to ask Claude."
        }
    }

    /// What the person must agree to first. Nil when nothing leaves the Mac.
    var consent: Confirmation? {
        switch self {
        case .localOnly: nil
        case .claude:
            Confirmation(title: "Use Claude?",
                         detail: "Your requests and the text on your screen will go to Anthropic.",
                         confirmLabel: "Use Claude")
        case .hybrid:
            Confirmation(title: "Use Hybrid?",
                         detail: "The local model goes first. When it is stuck you are asked, and if you agree, your request and the text on your screen go to Anthropic.",
                         confirmLabel: "Use Hybrid")
        }
    }
}

extension SetupItem {
    var name: String {
        switch self {
        case .microphone: "Microphone"
        case .control: "Control of this Mac"
        case .speech: "Speech recognition"
        case .localModel: "Local model"
        case .claude: "Claude"
        }
    }

    func isUsed(in mode: Mode) -> Bool {
        switch self {
        case .microphone, .control, .speech: true
        case .localModel: mode != .claude
        case .claude: mode != .localOnly
        }
    }
}

extension Readiness {
    subscript(item: SetupItem) -> String? {
        switch item {
        case .microphone: microphone
        case .control: control
        case .speech: speech
        case .localModel: localModel
        case .claude: claude
        }
    }
}
