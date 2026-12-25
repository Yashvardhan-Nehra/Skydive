import Core
import Foundation

/// Judges by its label whether clicking something could send, delete, buy or agree to something.
enum RiskyLabel {
    /// The verb for the button in the question, such as "Send", or nil if the click looks harmless.
    static func verb(for element: ScreenElement) -> String? {
        // Clicking a field only places the cursor, and clicking a tab only changes the view.
        if [.textField, .passwordField, .tab, .slider].contains(element.role) { return nil }
        // A long label or plain text, such as a message in a list, only counts when it starts like a command.
        let longest = !element.role.isInteractive ? 0 : element.role == .link ? 5 : 7
        return verb(in: plainWords(element.label), longest: longest)
    }

    static func isYes(_ label: String) -> Bool {
        let words = plainWords(label)
        return words.first.map(["yes", "ok", "okay"].contains) == true || ["continue", "proceed", "im sure", "go ahead"].contains(words.joined(separator: " "))
    }

    /// What "OK" and Return would say yes to, such as "This will delete the page. Are you sure?"
    static func question(on screen: ScreenSnapshot) -> (text: String, verb: String)? {
        for element in screen.elements where element.isEnabled && !element.role.isInteractive && element.label.contains("?") {
            let sentences = element.label.split { ".!?\n".contains($0) }.map { Array(plainWords(String($0)).drop(while: questionStarts.contains)) }
            let isBig = plainWords(element.label).joined(separator: " ").contains("are you sure")
            if let verb = sentences.compactMap({ Self.verb(in: $0, longest: 0) }).first ?? (isBig ? "Yes" : nil) { return (element.label, verb) }
        }
        return nil
    }
    private static let questionStarts: Set = ["are", "you", "sure", "do", "would", "really", "want", "wish", "like", "to", "this", "it", "action", "will", "about"]

    /// From most to least telling, so "Accept and pay" is about paying.
    private static let verbs = [
        "pay", "buy", "purchase", "order", "donate", "transfer", "withdraw", "subscribe", "unsubscribe", "upgrade",
        "delete", "erase", "remove", "uninstall", "discard", "deactivate", "logout", "signout", "restart",
        "send", "resend", "invite", "publish", "post", "repost", "tweet", "retweet", "comment", "reply", "share",
        "install", "authorise", "authorize", "approve", "allow", "submit", "accept", "agree", "confirm",
    ]
    /// The same in more than one word. A word or two may stand in between, as in "Log Asha Rao out".
    private static let phrases: [(words: [String], verb: String)] = [
        ("sign out", "Sign out"), ("log out", "Log out"), ("log off", "Log off"), ("shut down", "Shut down"),
        ("dont save", "Discard"), ("without saving", "Discard"), ("empty trash", "Delete"), ("empty bin", "Delete"),
        ("clear history", "Clear"), ("clear data", "Clear"), ("close account", "Close account"),
        ("make payment", "Pay"), ("complete payment", "Pay"), ("complete booking", "Book"), ("book now", "Book"), ("free trial", "Start trial"),
        ("add to chrome", "Install"), ("add extension", "Install"), ("update now", "Update"), ("update all", "Update"), ("go live", "Go live"),
        ("grant access", "Allow"), ("grant permission", "Allow"), ("give access", "Allow"), ("give permission", "Allow"),
        ("cancel order", "Cancel order"), ("cancel subscription", "Cancel subscription"), ("cancel membership", "Cancel membership"),
        ("cancel booking", "Cancel booking"), ("cancel transfer", "Cancel transfer"),
    ].map { ($0.split(separator: " ").map(String.init), $1) }

    /// Looks at every word of a label up to `longest` words. In a longer one the verb must come first, or last on something clickable.
    private static func verb(in words: [String], longest: Int) -> String? {
        guard let first = words.first, !["how", "why", "what", "where", "when", "who", "which"].contains(first) else { return nil }
        let start = words.firstIndex { !leadIns.contains($0) } ?? 0
        let places = words.count <= longest ? Array(words.indices) : longest == 0 ? [start] : [start, words.count - 1]

        // "Move 3 items to Trash", but not "Go to Trash".
        if words.count < 9, words.contains("move"), words.contains("trash") || words.contains("bin") { return "Delete" }
        for phrase in phrases where places.contains(where: { starts(phrase.words, at: $0, in: words) }) { return phrase.verb }
        let found = places.filter { !isNegated(at: $0, in: words) && !isNoun(at: $0, in: words) }.map { words[$0] }
        return verbs.first(where: found.contains).map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    private static let leadIns: Set = [
        "yes", "ok", "okay", "i", "we", "you", "please", "click", "tap", "press", "here", "to", "and", "now", "just", "permanently", "always",
        "by", "clicking", "have", "read", "understand", "want", "confirm",
    ]

    private static func starts(_ phrase: [String], at index: Int, in words: [String]) -> Bool {
        guard words[index] == phrase[0], !isNegated(at: index, in: words) else { return false }
        var rest = words[(index + 1)...].prefix(phrase.count + 1)
        for word in phrase.dropFirst() {
            guard let next = rest.firstIndex(of: word) else { return false }
            rest = rest[(next + 1)...]
        }
        return true
    }

    private static func isNegated(at index: Int, in words: [String]) -> Bool {
        index > 0 && ["dont", "not", "never", "undo", "cancel", "cant", "cannot"].contains(words[index - 1])
    }

    // MARK: "Order history" and "Sort order" are about orders. "Order now" places one.

    /// Words that name a thing when they come right after "order", "post" and so on.
    private static let nounAfter: [String: Set<String>] = [
        "order": ["history", "details", "detail", "status", "summary", "number", "id", "by", "total", "date", "tracking", "list", "type", "form", "confirmation"],
        "post": ["settings", "options", "details", "office", "date", "type", "title", "author", "analytics", "insights", "preview", "history", "activity", "id"],
        "share": ["price", "prices", "settings", "options", "count", "capital"],
        "reply": ["settings", "options", "count"],
        "comment": ["settings", "options", "count", "history"],
        "transfer": ["history", "status", "details", "limit", "limits", "rate", "rates", "speed", "fees", "type", "options"],
        "purchase": ["history", "details", "date", "summary", "protection"],
        "install": ["guide", "instructions", "options", "location", "history", "date", "size"],
        "pay": ["period", "stub", "stubs", "slip", "slips", "scale", "grade", "rate", "history", "day", "date"],
        "publish": ["date", "settings", "status", "history", "options"],
        "invite": ["link", "code", "settings"],
        "buy": ["guide"],
    ]
    /// Words that do the same when they come right before.
    private static let nounBefore: Set = [
        "no", "view", "see", "show", "hide", "open", "read", "sort", "sorting", "track", "find", "search", "edit", "draft", "next", "previous", "last", "latest",
        "first", "recent", "past", "new", "your", "my", "our", "this", "that", "the", "a", "in", "by", "of", "per", "blog", "job", "market", "screen", "file",
        "data", "bank", "wire", "reading", "display", "tab", "custom", "ascending", "descending", "alphabetical", "best", "copy", "save", "pin", "like",
    ]
    /// With one of these the noun is being acted on, as in "Place your order".
    private static let commits: Set = ["place", "confirm", "complete", "submit", "finish", "finalise", "finalize"]

    private static func isNoun(at index: Int, in words: [String]) -> Bool {
        guard let after = nounAfter[words[index]], commits.isDisjoint(with: words) else { return false }
        if index + 1 < words.count {
            let next = words[index + 1]
            if ["now", "today", "it", "here"].contains(next) { return false }
            // "Order 48213" and "Post 3 of 10", but not "Order 2 items".
            let isNumbered = ["order", "post"].contains(words[index]) && Int(next) != nil && (next.count > 3 || words.dropFirst(index + 2).first == "of")
            if after.contains(next) || isNumbered { return true }
        }
        // "Your order", "1 comment", "View 1 reply"
        let before = words[..<index].last { Int($0) == nil }
        return index > 0 && before.map(nounBefore.contains) != false
    }
}
