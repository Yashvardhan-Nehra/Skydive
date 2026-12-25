import Foundation

/// Keys pressed together, such as cmd+shift+t.
public struct KeyCombo: Hashable, Sendable, CustomStringConvertible {
    public enum Modifier: String, Sendable, CaseIterable { case control, option, shift, command }

    public enum SpecialKey: String, Sendable, CaseIterable {
        case `return`, tab, space, escape, delete, forwardDelete
        case left, right, up, down, home, end, pageUp, pageDown
    }

    public enum Key: Hashable, Sendable {
        /// Always lowercase.
        case character(Character)
        case special(SpecialKey)
    }

    public var modifiers: Set<Modifier>
    public var key: Key

    public init(_ modifiers: Set<Modifier> = [], _ key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    /// Reads forms such as "cmd+shift+t", "ctrl+tab" and "return". Returns nil if any part is unknown.
    public init?(_ text: String) {
        var parts = text.lowercased().filter { !$0.isWhitespace }.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd++" and "+" mean the plus key.
        if parts.count >= 2, parts.suffix(2) == ["", ""] { parts.removeLast(2); parts.append("plus") }
        guard let last = parts.popLast(), let key = Self.key(named: last) else { return nil }
        var modifiers: Set<Modifier> = []
        for part in parts {
            guard let modifier = Self.modifierNames[part] else { return nil }
            modifiers.insert(modifier)
        }
        self.init(modifiers, key)
    }

    public var description: String {
        let names = Modifier.allCases.filter(modifiers.contains).map { modifier in
            switch modifier {
            case .control: "ctrl"
            case .option: "opt"
            case .shift: "shift"
            case .command: "cmd"
            }
        }
        let keyName = switch key {
        case .character("+"): "plus"
        case .character(let character): String(character)
        case .special(let special): special.rawValue.lowercased()
        }
        return (names + [keyName]).joined(separator: "+")
    }

    private static let modifierNames: [String: Modifier] = [
        "cmd": .command, "command": .command, "⌘": .command, "meta": .command,
        "ctrl": .control, "control": .control, "⌃": .control,
        "opt": .option, "option": .option, "alt": .option, "⌥": .option,
        "shift": .shift, "⇧": .shift,
    ]

    private static let otherKeyNames: [String: Key] = [
        "enter": .special(.return), "esc": .special(.escape), "backspace": .special(.delete),
        "del": .special(.forwardDelete), "pgup": .special(.pageUp), "pgdn": .special(.pageDown),
        "arrowleft": .special(.left), "arrowright": .special(.right), "arrowup": .special(.up), "arrowdown": .special(.down),
        "leftarrow": .special(.left), "rightarrow": .special(.right), "uparrow": .special(.up), "downarrow": .special(.down),
        "plus": .character("+"), "minus": .character("-"), "comma": .character(","), "period": .character("."),
    ]

    private static func key(named name: String) -> Key? {
        if let special = SpecialKey.allCases.first(where: { $0.rawValue.lowercased() == name }) { return .special(special) }
        if let other = otherKeyNames[name] { return other }
        return name.count == 1 ? name.first.map(Key.character) : nil
    }
}
