import Core
import Foundation

/// Knows the easy requests by heart. Anything vague, left over or in two parts returns nil and goes to the AI.
public struct InstantCommands: InstantCommandMatching {
    public init() {}

    public func match(_ request: String) -> InstantCommand? {
        let words = Word.split(request).droppingOpeners()
        guard let verb = words.first?.plain else { return nil }
        // Dictated text may well end in "now" or "thanks", so it keeps every word.
        if verb == "type" { return Dictation.read(Array(words.dropFirst()), in: request) }

        let command = words.droppingClosers()
        let rest = Array(command.dropFirst())
        let isPress = verb == "press" || verb == "hit"
        // "Scroll down to the" was cut off, so what it meant is not known. "Press A" is fine.
        guard !["the", "an", "to", "of", "and", "my"].contains(command.last!.plain), command.last!.plain != "a" || isPress else { return nil }

        let phrase = command.filter { !["the", "a", "an"].contains($0.plain) }.plain
        if let known = Self.phrases[phrase] ?? Self.stop(phrase) ?? Self.tab(phrase) { return known }

        switch verb {
        case "scroll": return Self.scroll(rest)
        case "go" where rest.contains { ["top", "bottom"].contains($0.plain) }: return Self.scroll(rest)
        case "go" where rest.first?.plain == "to": return Self.goTo(Array(rest.dropFirst()))
        case "visit": return Self.goTo(rest)
        case "open", "launch", "start": return Self.open(rest)
        case "google" where rest.map(\.plain) != ["chrome"]: return WebPlaces.named(command).map { .run(.openURL($0)) } ?? Self.search(rest, at: "google")
        case "search", "look": return Self.search(rest)
        case "press", "hit": return Self.press(rest)
        case "click", "tap", "select": return Self.click(rest)
        default: return nil
        }
    }

    // MARK: Fixed phrases, written without "the" and "a"

    private static let shortcuts: [(keys: String, phrases: [String])] = [
        ("cmd+t", ["new tab", "open new tab", "open tab", "open another tab", "create new tab", "make new tab"]),
        ("cmd+w", ["close tab", "close this tab", "close current tab"]),
        ("ctrl+tab", ["next tab", "go to next tab", "switch to next tab", "switch tab", "switch tabs", "change tab", "change tabs"]),
        ("ctrl+shift+tab", ["previous tab", "go to previous tab", "switch to previous tab"]),
        ("cmd+shift+t", ["reopen tab", "reopen closed tab", "reopen last tab", "reopen last closed tab", "restore closed tab", "open closed tab"]),
        ("cmd+n", ["new window", "open new window", "open another window", "create new window"]),
        ("cmd+shift+w", ["close window", "close this window", "close current window"]),
        ("cmd+`", ["next window", "switch window", "switch windows"]),
        ("cmd+m", ["minimise", "minimise this", "minimise window", "minimise this window", "minimize", "minimize this", "minimize window", "minimize this window"]),
        ("cmd+tab", ["switch app", "switch apps", "switch application", "switch applications", "next app", "previous app", "last app"]),
        ("cmd+[", ["back", "go back", "go back page", "go back one page"]),
        ("cmd+]", ["forward", "go forward", "go forward page", "go forward one page"]),
        ("cmd+r", ["refresh", "reload", "refresh page", "reload page", "refresh this page", "reload this page"]),
        ("cmd+c", ["copy", "copy this", "copy that", "copy it", "copy selection"]),
        ("cmd+v", ["paste", "paste this", "paste that", "paste it", "paste here", "paste it here"]),
        ("cmd+x", ["cut", "cut this", "cut that", "cut it", "cut selection"]),
        ("cmd+z", ["undo", "undo this", "undo that", "undo it"]),
        ("cmd+shift+z", ["redo", "redo this", "redo that", "redo it"]),
        ("cmd+a", ["select all", "select everything", "select all text"]),
        ("cmd+s", ["save", "save this", "save it", "save file", "save this file", "save document", "save this document"]),
        ("cmd+f", ["find", "find on page", "find in page", "find on this page", "find in this page"]),
    ]

    private static let phrases: [String: InstantCommand] = {
        var all: [String: InstantCommand] = ["page up": .run(.scroll(.up, .page)), "page down": .run(.scroll(.down, .page))]
        for (keys, phrases) in shortcuts {
            guard let combo = KeyCombo(keys) else { continue }
            for phrase in phrases { all[phrase] = .run(.press(combo)) }
        }
        for phrase in ["never mind", "nevermind", "forget it", "stop it", "stop that", "cancel that"] { all[phrase] = .stop }
        return all
    }()

    /// People say it more than once when it matters: "No, stop, stop!"
    private static func stop(_ phrase: String) -> InstantCommand? {
        let words = Set(phrase.split(separator: " "))
        return words.isSubset(of: ["stop", "cancel", "no", "wait"]) && !words.isDisjoint(with: ["stop", "cancel"]) ? .stop : nil
    }

    /// "Tab 3" and "go to the third tab". There are keys for 1 to 8 only, because cmd+9 means the last tab.
    private static func tab(_ phrase: String) -> InstantCommand? {
        guard let match = phrase.wholeMatch(of: /(?:(?:go to|switch to|open|show) )?(?:tab (?<count>\w+)|(?<place>\w+) tab)/) else { return nil }
        let index = match.count.flatMap { name in Self.counts.firstIndex { $0.contains(String(name)) } }
            ?? match.place.flatMap { name in Self.places.firstIndex { $0.contains(String(name)) } }
        return index.map { .run(.press(KeyCombo([.command], .character(Character(String($0 + 1)))))) }
    }
    private static let counts = [["1", "one"], ["2", "two"], ["3", "three"], ["4", "four"], ["5", "five"], ["6", "six"], ["7", "seven"], ["8", "eight"]]
    private static let places = [["1st", "first"], ["2nd", "second"], ["3rd", "third"], ["4th", "fourth"], ["5th", "fifth"], ["6th", "sixth"], ["7th", "seventh"], ["8th", "eighth"]]

    // MARK: Scrolling

    private static func scroll(_ words: [Word]) -> InstantCommand? {
        let sides: [String: ScrollDirection] = ["up": .up, "down": .down, "left": .left, "right": .right]
        let edges: [String: ScrollDirection] = ["top": .up, "bottom": .down, "end": .down]
        let words = words.map(\.plain)
        let directions = words.compactMap { sides[$0] ?? edges[$0] }
        guard let direction = directions.first, directions.allSatisfy({ $0 == direction }) else { return nil }
        let toEdge = words.contains { edges[$0] != nil }

        let extra = words.filter { sides[$0] == nil && edges[$0] == nil && !["the", "a", "this", "to", "of", "one", "by", "just", "very", "back"].contains($0) }
        let amount: ScrollAmount
        switch extra.filter({ $0 != "page" }).joined(separator: " ") {
        case "all way": amount = .end
        case "": amount = toEdge ? .end : .page
        case "more", "some more", "again", "further": amount = .page
        case "little", "bit", "little bit", "tiny bit", "slightly", "little more", "bit more", "little further", "bit further": amount = .little
        default: return nil
        }
        return toEdge && amount != .end ? nil : .run(.scroll(direction, amount))
    }

    // MARK: Apps and websites

    /// Words that show a request is about something inside an app, not an app.
    private static let notAppWords: Set = [
        "a", "an", "my", "your", "his", "her", "their", "our", "this", "it", "these", "those", "in", "on", "of", "from", "to", "for", "with",
        "about", "by", "at", "first", "second", "third", "last", "latest", "next", "previous", "new", "recent", "another", "over", "again",
        "link", "page", "website", "site", "file", "folder", "document", "email", "message", "tab", "tabs", "window", "menu", "post", "note",
        "photo", "picture", "image", "video", "article", "conversation", "chat", "thread", "comment", "comments", "profile", "dot",
        "spreadsheet", "sheet", "presentation", "report", "request", "ticket", "issue", "project", "event", "call", "timer", "mode", "list",
    ]
    private static let finderPlaces: Set = ["downloads", "documents", "desktop", "trash", "bin", "inbox"]

    private static func open(_ words: [Word]) -> InstantCommand? {
        var words = words
        if words.first?.plain == "up" { words.removeFirst() }
        if words.first?.plain == "the" { words.removeFirst() }
        if let url = WebPlaces.address(words) { return .run(.openURL(url)) }
        if words.count > 1, ["app", "application"].contains(words.last!.plain) { words.removeLast() }
        guard isOneName(words), words.count <= 4, notAppWords.isDisjoint(with: words.map(\.plain)), !finderPlaces.contains(words.plain),
              // "Start recording" is not an app, and "report.pdf" is a file.
              !words.contains(where: { $0.plain.hasSuffix("ing") || $0.plain.contains(".") || $0.plain.contains("/") })
        else { return nil }
        let name = words.map(\.said).joined(separator: " ")
        return WebPlaces.named(words).map { .open(app: name, site: $0) } ?? .run(.openApp(name))
    }

    private static func goTo(_ words: [Word]) -> InstantCommand? {
        var words = words
        if words.first?.plain == "the" { words.removeFirst() }
        if words.count > 1, ["website", "site"].contains(words.last!.plain) { words.removeLast() }
        return (WebPlaces.address(words) ?? WebPlaces.named(words)).map { .run(.openURL($0)) }
    }

    /// "Google for lamps", "search the web for lamps" and "look up lamps on YouTube".
    /// A plain "search for lamps" may be about the app in front, so the AI decides.
    private static func search(_ words: [Word], at place: String? = nil) -> InstantCommand? {
        func plain(_ words: some Collection<Word>) -> String { words.map(\.plain).filter { !["on", "in", "the"].contains($0) }.joined(separator: " ") }
        var query = words
        var place = place
        if query.first?.plain == "up" { query.removeFirst() }
        if place == nil {
            if let split = query.firstIndex(where: { $0.plain == "for" }), split > 0 {
                place = plain(query[..<split])
                query.removeFirst(split)
            } else if query.last?.plain == "online" {
                place = "online"
                query.removeLast()
            } else if let split = query.lastIndex(where: { ["on", "in"].contains($0.plain) }) {
                place = plain(query[split...])
                query.removeSubrange(split...)
            }
        }
        if query.first?.plain == "for" { query.removeFirst() }
        guard let place, isOneName(query) else { return nil }
        return WebPlaces.search(place, for: query.map(\.said).joined(separator: " ")).map { .run(.openURL($0)) }
    }

    // MARK: Keys and buttons

    private static func press(_ words: [Word]) -> InstantCommand? {
        let names = keyNames(words)
        guard let combo = KeyCombo(names.joined(separator: "+")) else {
            let isKey = modifierNames.contains(names.first ?? "") || names.last?.wholeMatch(of: /f\d{1,2}/) != nil
            return isKey ? nil : click(words)
        }
        // "Press option 2" is more likely a choice on the screen than ⌥2.
        if combo.modifiers == [.option], case .character = combo.key { return nil }
        return .run(.press(combo))
    }

    private static let modifierNames: Set = ["command", "cmd", "control", "ctrl", "option", "opt", "alt", "shift"]

    /// Turns "command shift left arrow" and "Command-Shift-Left Arrow" into ["command", "shift", "leftarrow"].
    private static func keyNames(_ words: [Word]) -> [String] {
        var names = words.map(\.plain).filter { $0 != "the" }
            .flatMap { $0.count > 1 ? $0.split { "+-".contains($0) }.map(String.init) : [$0] }
        if names.count > 1, ["key", "keys"].contains(names.last!) { names.removeLast() }
        names = names.dropLast().filter { !["+", "-", "plus", "and", "letter", "number"].contains($0) } + names.suffix(1)
        let modifiers = names.prefix { modifierNames.contains($0) }
        let key = names.dropFirst(modifiers.count).joined()
        return Array(modifiers) + [otherKeyNames[key] ?? key]
    }
    private static let otherKeyNames = [
        "spacebar": "space", "slash": "/", "dash": "-", "hyphen": "-", "equals": "=", "zero": "0", "one": "1", "two": "2", "three": "3",
        "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
    ]

    /// Names that only make sense when you can see the screen.
    private static let vagueStarts: Set = [
        "it", "this", "that", "them", "these", "those", "me", "here", "there", "outside", "somewhere", "anywhere", "to",
        "a", "an", "any", "some", "something", "anything", "everything",
        "first", "second", "third", "fourth", "fifth", "last", "1st", "2nd", "3rd", "4th", "5th",
    ]

    private static func click(_ words: [Word]) -> InstantCommand? {
        var words = words
        if words.first?.plain == "on" { words.removeFirst() }
        if words.first?.plain == "the" { words.removeFirst() }
        guard isOneName(words), !["one", "ones"].contains(words.last!.plain), !["button", "link", "tab", "field", "box", "icon", "text"].contains(words.plain),
              // "First name" and "Last name" are real labels.
              !vagueStarts.contains(words[0].plain) || words.count > 1 && words[1].plain == "name"
        else { return nil }
        return .clickNamed(words.map(\.said).joined(separator: " "))
    }

    /// False when the words hold a second request or describe the thing instead of naming it.
    private static func isOneName(_ words: [Word]) -> Bool {
        let joiners: Set = ["and", "then", "after", "before", "until", "while", "if", "when", "or", "but", "that", "which", "called", "named", "says", "saying", "twice", "times"]
        return !words.isEmpty && !words.dropLast().contains(where: \.endsPart) && joiners.isDisjoint(with: words.map(\.plain))
    }
}
