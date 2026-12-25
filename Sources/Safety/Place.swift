import Core
import Foundation

/// Where an action would land.
struct Place {
    /// The window in front now, then the one the screen was read from. They are nearly always the same.
    let windows: [FrontWindow]
    let screen: ScreenSnapshot?

    init(window: FrontWindow?, screen: ScreenSnapshot?) {
        windows = [window, screen?.window].compactMap { $0 }
        self.screen = screen
    }

    func isIn(_ list: PlaceList) -> Bool { windows.contains(where: list.contains) }
    var isMailApp: Bool { windows.contains { PlaceList.mail.contains($0.app) } }

    /// Such as "Slack", or "Google Chrome on mail.google.com".
    var name: String {
        guard let window = windows.first, !window.app.name.isEmpty else { return "the app in front" }
        return window.url?.siteName.map { "\(window.app.name) on \($0)" } ?? window.app.name
    }

    // MARK: The cursor

    /// The element that has the cursor. A field wins, then a button or link, over the page or list around it.
    var cursor: ScreenElement? {
        let focused = screen?.elements.filter(\.isFocused) ?? []
        return focused.last(where: \.isField) ?? focused.last(where: \.role.isInteractive) ?? focused.last
    }

    /// True when there is no list of elements, or only one made from a picture.
    var isUnread: Bool { screen?.source != .accessibility }
    /// False when the cursor could be anywhere, also because it may be in a part that was left out.
    var knowsCursor: Bool { !isUnread && (cursor != nil || screen?.isCutShort == false) }
    var passwordHasCursor: Bool { screen?.elements.contains { $0.isFocused && $0.isPassword } == true }
    var hasPasswordField: Bool { screen?.elements.contains(where: \.isPassword) == true }

    /// Editors have a terminal inside, and browsers a console. Their labels start with that word.
    func isTerminal(at field: ScreenElement?) -> Bool {
        isIn(.terminals) || field.flatMap { plainWords($0.name).first }.map(["terminal", "console"].contains) == true
    }

    // MARK: Return

    /// What Return would do in this field, "Send" or "Post", or nil if it sends no message.
    func sendingVerb(at field: ScreenElement?) -> String? {
        if field?.isSearch == true { return nil }
        if let field, field.isField || !field.role.isInteractive {
            if field.isNamed(for: ScreenElement.postWords) { return "Post" }
            if field.isNamed(for: ScreenElement.messageWords) { return "Send" }
        }
        return isIn(.chat) || isIn(.mail) ? "Send" : nil
    }

    /// The button that Return may press: from a field the next one, as in a form, and otherwise the main one of a dialog.
    func button(pressedFrom cursor: ScreenElement?) -> ScreenElement? {
        let buttons = screen?.elements.filter { $0.role == .button && $0.isEnabled } ?? []
        if let cursor, cursor.isField { return buttons.first { $0.id.number > cursor.id.number && !$0.isWayOut } }
        // The main button comes right after "Cancel", or first when they are stacked.
        guard let cancel = buttons.firstIndex(where: \.isWayOut) else { return nil }
        return cancel + 1 < buttons.count ? buttons[cancel + 1] : buttons.first
    }

    /// An open menu is listed first and takes the keys, wherever the cursor is.
    var riskyMenuItem: ScreenElement? {
        guard cursor?.role != .menuItem else { return nil }
        return screen?.elements.prefix { $0.role == .menuItem }.first { $0.isEnabled && RiskyLabel.verb(for: $0) != nil }
    }

    // MARK: What is written

    /// The last paragraph of a question about sending: what the fields hold now, such as "Subject: Lunch".
    var filledIn: String {
        guard let screen, !isUnread else { return "\n\nWhat is already filled in could not be read." }
        let lines = screen.elements.compactMap { element in
            guard element.role == .textField || element.isFocused && !element.role.isInteractive, !element.isPassword, !element.isSearch,
                  let value = element.value, !value.allSatisfy(\.isWhitespace) else { return nil as String? }
            return (element.name.isEmpty ? "" : visible(element.name.oneLine(limit: 60)) + ": ") + visible(value)
        }
        return lines.isEmpty ? "" : "\n\nFilled in now:\n" + lines.joined(separator: "\n")
    }

    /// The last paragraph of a question about a terminal. A long text is cut at its end, which is where the command is.
    var terminalEnd: String {
        guard let shown = cursor?.value, !shown.allSatisfy(\.isWhitespace), !shown.hasSuffix("…") else { return "\n\nWhat is already typed there can't be shown here, so look at it first." }
        return "\n\nThe terminal ends with:\n" + (shown.count > 300 ? "…" : "") + visible(String(shown.suffix(300)))
    }

    /// What a search or address field holds, unless that is just the address of the page.
    func unsentText(in field: ScreenElement) -> String {
        guard let value = field.value else { return "" }
        func bare(_ address: String) -> String {
            let text = (address.removingPercentEncoding ?? address).lowercased().split(separator: "://", maxSplits: 1).last ?? ""
            return String(text.hasPrefix("www.") ? text.dropFirst(4) : text).trimmingCharacters(in: CharacterSet(charactersIn: "/ …"))
        }
        // Browsers and the screen reader may leave out the end of it.
        return windows.contains { $0.url.map { bare($0.absoluteString).hasPrefix(bare(value)) } == true } ? "" : value
    }
}

extension ScreenElement {
    fileprivate static let postWords: Set = ["post", "comment", "tweet", "caption", "happening", "mind", "discussion"]
    fileprivate static let messageWords: Set = ["message", "messages", "imessage", "reply", "chat", "respond"]
    private static let secretWords: Set = ["password", "passcode", "passphrase", "cvv", "cvc", "otp"]
    private static let searchWords: Set = ["search", "find", "filter", "address", "url"]

    /// A field without a name is labelled with the text in it, which says nothing about the field.
    fileprivate var name: String { isField && label == value ? "" : label }
    fileprivate func isNamed(for words: Set<String>) -> Bool { !words.isDisjoint(with: plainWords(name)) }

    var isField: Bool { role == .textField || role == .passwordField }
    fileprivate var isWayOut: Bool { ["cancel", "close", "back", "no"].contains(plainWords(label).joined(separator: " ")) }

    /// Search and address fields, where Return only looks something up. "Message to search-team" is not one.
    var isSearch: Bool {
        guard isField || role == .popUpButton || !role.isInteractive else { return false }
        if let first = plainWords(name).first, Self.searchWords.contains(first) { return true }
        return isNamed(for: Self.searchWords) && !isNamed(for: Self.postWords.union(Self.messageWords))
    }

    /// True for a label such as "Password". "Message to password-help" is not one.
    var isNamedSecret: Bool { isNamed(for: Self.secretWords) && !isNamed(for: Self.postWords.union(Self.messageWords)) && !isSearch }

    /// "Show password" turns a password field into an ordinary one that keeps its label.
    var isPassword: Bool { role == .passwordField || role == .textField && isNamedSecret }

    /// The label in quotes. Quotes inside it are softened so it can't look like part of our sentence.
    var quotedLabel: String {
        let text = visible(name.oneLine(limit: 80)).map { "\"“”".contains($0) ? "'" : String($0) }.joined()
        return text.isEmpty ? "a \(role.plainName) without a name" : "“\(text)”"
    }
}

/// Shows characters that could hide or reorder what the person reads, such as a right-to-left mark, as ‹U+202E›.
func visible(_ text: String) -> String {
    text.unicodeScalars.reduce(into: "") { result, scalar in
        let category = scalar.properties.generalCategory
        // Emoji and Indian scripts need the two joiners.
        let hides = category == .control && scalar != "\n" || category == .format && !["\u{200C}", "\u{200D}"].contains(scalar)
        if hides {
            result += "‹U+" + String(format: "%04X", scalar.value) + "›"
        } else {
            result.unicodeScalars.append(scalar)
        }
    }
}
