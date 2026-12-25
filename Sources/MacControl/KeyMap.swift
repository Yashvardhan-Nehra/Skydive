import Core

struct KeyStroke: Equatable, Sendable {
    /// Which key it is, whatever is printed on it.
    var code: UInt16
    var modifiers: Set<KeyCombo.Modifier> = []
}

/// Where each character is on the keyboard layout in use.
struct KeyMap: Sendable {
    private typealias Modifiers = Set<KeyCombo.Modifier>
    private var codes: [Modifiers: [Character: UInt16]] = [:]

    /// `typed` says what a key types while the modifiers are held.
    init(typed: (_ code: UInt16, _ modifiers: Set<KeyCombo.Modifier>) -> String?) {
        for modifiers in Self.commandLayers + Self.layers {
            // Leaves out the number pad. The last two are on Japanese keyboards only.
            for code in Array(0...0x32) + [0x5D, 0x5E] as [UInt16] {
                guard let text = typed(code, modifiers), text.count == 1 else { continue }
                if codes[modifiers]?[Character(text)] == nil { codes[modifiers, default: [:]][Character(text)] = code }
            }
        }
    }

    func stroke(for combo: KeyCombo) -> KeyStroke? {
        switch combo.key {
        case .special(let key):
            return KeyStroke(code: Self.code(of: key), modifiers: combo.modifiers)
        case .character(let character):
            let layers = combo.modifiers.contains(.command) ? Self.commandLayers + Self.layers
                : combo.modifiers.contains(.control) ? Self.layers + Self.commandLayers : Self.layers
            for layer in layers {
                if let code = codes[layer]?[character] { return KeyStroke(code: code, modifiers: combo.modifiers.union(layer.subtracting([.command]))) }
            }
            return nil
        }
    }

    private static let layers: [Modifiers] = [[], [.shift], [.option], [.option, .shift]]
    /// Command moves the letters on Dvorak – QWERTY ⌘ and brings out Latin ones on layouts such as Russian, which Control needs too.
    private static let commandLayers: [Modifiers] = [[.command], [.command, .shift]]

    private static func code(of key: KeyCombo.SpecialKey) -> UInt16 {
        switch key {
        case .return: 0x24
        case .tab: 0x30
        case .space: 0x31
        case .delete: 0x33
        case .escape: 0x35
        case .home: 0x73
        case .pageUp: 0x74
        case .forwardDelete: 0x75
        case .end: 0x77
        case .pageDown: 0x79
        case .left: 0x7B
        case .right: 0x7C
        case .down: 0x7D
        case .up: 0x7E
        }
    }
}
