import Core
import Foundation
import Safety

enum Kind { case allow, ask, block }

extension SafetyDecision {
    var kind: Kind {
        switch self {
        case .allow: .allow
        case .ask: .ask
        case .block: .block
        }
    }
    var question: Confirmation? { if case .ask(let question) = self { question } else { nil } }
}

func app(_ name: String, _ bundleID: String) -> FrontWindow { FrontWindow(app: AppIdentity(name: name, bundleID: bundleID)) }
func web(_ address: String) -> FrontWindow { FrontWindow(app: AppIdentity(name: "Google Chrome", bundleID: "com.google.Chrome"), url: URL(string: address)) }

let page = web("https://example.com/a")
let slack = app("Slack", "com.tinyspeck.slackmacgap")
let mail = app("Mail", "com.apple.mail")
let finder = app("Finder", "com.apple.finder")
let terminal = app("Terminal", "com.apple.Terminal")
let settings = app("System Settings", "com.apple.systempreferences")
let notes = app("Notes", "com.apple.Notes")

/// One element. `at` marks the one that has the cursor.
func item(_ role: ElementRole, _ label: String, value: String? = nil, isEnabled: Bool = true, at isFocused: Bool = false) -> ScreenElement {
    ScreenElement(id: ElementID(0), role: role, label: label, value: value, isEnabled: isEnabled, isFocused: isFocused)
}

/// A screen with these elements, numbered from 1.
func screen(_ window: FrontWindow, _ items: ScreenElement..., source: ScreenSnapshot.Source = .accessibility, isCutShort: Bool = false) -> ScreenSnapshot {
    ScreenSnapshot(window: window, elements: items.enumerated().map { index, item in
        var item = item
        item.id = ElementID(index + 1)
        return item
    }, source: source, isCutShort: isCutShort)
}

func review(_ action: Action, on screen: ScreenSnapshot, _ check: SafetyCheck = SafetyCheck()) -> SafetyDecision {
    check.review(action, window: screen.window, screen: screen)
}
func type(_ text: String, into number: Int? = nil, pressReturn: Bool = false) -> Action {
    .type(text, into: number.map { ElementID($0) }, pressReturn: pressReturn)
}
func press(_ keys: String) -> Action { .press(KeyCombo(keys)!) }
func click(_ number: Int = 1) -> Action { .click(ElementID(number)) }
