import Core
import CoreGraphics
import Foundation

/// If the person allows only some apps, macOS drops the keys and clicks that this app sends, without a word.
/// These ask the app itself for the same thing, look whether it happened, and throw `controlNotAllowed` if there is no such way.
extension Mac {
    /// Puts the cursor in a field, or selects the row of a list. What can be pressed was pressed already.
    func clickByRequest(_ item: Item, in app: RunningApp) async throws {
        var next = item.parts.first?.element
        for _ in 0..<5 {
            guard let element = next else { break }
            let facts = try element.read([.role, .parent])
            if item.role == .textField || facts.role == "AXRow" {
                let state = item.role == .textField ? Attribute.focused : .selected
                try checkStillFine(app)
                try element.set(state, to: true)
                if try await comesTrue(state, of: element) { return }
                break
            }
            next = facts.element(.parent)
        }
        throw MacError.controlNotAllowed
    }

    /// Puts text in where the cursor is.
    func insert(_ text: String, in app: RunningApp) async throws {
        guard let field = try fieldWithCursor(in: app, await machine.keyboard()),
              ["AXTextField", "AXTextArea", "AXComboBox"].contains(field.role) else { throw MacError.controlNotAllowed }
        let isOneLine = field.role != "AXTextArea"
        let text = Self.pieces(of: text, isOneLine: isOneLine).joined()
        let facts = try field.element.read([.value, .selectedRange])
        let old = facts[.value] as? String ?? ""
        let range = facts[.selectedRange] as? NSRange ?? NSRange(location: old.utf16.count, length: 0)
        let new = NSMaxRange(range) <= old.utf16.count ? (old as NSString).replacingCharacters(in: range, with: text) : old + text

        var ways = [(Attribute.selectedText, text)]
        // This replaces everything, so a document would lose its styles.
        if isOneLine || old.isEmpty { ways.append((.value, new)) }
        for (attribute, text) in ways {
            try checkStillFine(app)
            try field.element.set(attribute, to: text)
            for _ in 0..<10 {
                let now = try field.element.read([.value])[.value] as? String ?? ""
                if now != old || now == new { return }
                try await machine.sleep(for: .milliseconds(50))
            }
        }
        throw MacError.controlNotAllowed
    }

    /// Picks the menu item with this shortcut, which works without opening the menu. Return and Escape go to what has the cursor.
    func pressByRequest(_ combo: KeyCombo, in app: RunningApp) async throws {
        let root = machine.element(for: app)
        let forCursor = [KeyCombo([], .special(.return)): "AXConfirm", KeyCombo([], .special(.escape)): "AXCancel"][combo]
        let action = forCursor ?? "AXPress"
        let element = forCursor == nil ? try await menuItem(for: combo, in: root) : try root.read([.focusedElement]).element(.focusedElement)
        guard let element, try element.actions().contains(action) else { throw MacError.controlNotAllowed }
        guard try element.read([.enabled]).flag(.enabled) != false else { throw MacError.failed("“\(combo)” does nothing in \(app.name) right now.") }
        try checkStillFine(app)
        guard try element.perform(action) else { throw MacError.controlNotAllowed }
    }

    private func menuItem(for combo: KeyCombo, in app: any UIElement) async throws -> (any UIElement)? {
        // As in AXMenuItemModifiers. Command is the normal case and has no number.
        let modifiers = combo.modifiers.reduce(combo.modifiers.contains(.command) ? 0 : 8) { sum, modifier in
            switch modifier {
            case .shift: sum + 1
            case .option: sum + 2
            case .control: sum + 4
            case .command: sum
            }
        }
        let code = await machine.keyboard().map.stroke(for: combo).map { Int($0.code) }
        var queue = [try app.read([.menuBar]).element(.menuBar)].compactMap(\.self)[...]
        let end = machine.now + .seconds(1)
        while machine.now < end, let element = queue.popFirst() {
            guard let facts = try? element.read([.children, .shortcutCharacter, .shortcutKey, .shortcutModifiers]) else { continue }
            let hasKey = switch combo.key {
            case .character(let character): facts.text(.shortcutCharacter)?.lowercased() == String(character)
            case .special: facts.number(.shortcutKey) == code
            }
            if hasKey, facts.number(.shortcutModifiers) == modifiers { return element }
            queue += facts.elements(.children)
        }
        return nil
    }

    /// Apps offer to move by a page and nothing else.
    func scrollByRequest(_ area: (any UIElement)?, _ direction: ScrollDirection, _ amount: ScrollAmount, in app: RunningApp) throws {
        let action = "AXScroll\(direction.rawValue.capitalized)ByPage"
        guard let area, try area.actions().contains(action) else { throw MacError.controlNotAllowed }
        for _ in 0..<(amount == .end ? 100 : 1) {
            try checkStillFine(app)
            guard try area.perform(action) else { throw MacError.controlNotAllowed }
        }
    }
}
