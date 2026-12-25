import Core
import Foundation

/// "Type hello world" types those words as they are. If they may describe the text instead, as in "type my address", it is not dictation.
enum Dictation {
    static func read(_ words: [Word], in request: String) -> InstantCommand? {
        var text = words
        let ending = words.droppingClosers()
        let press = ending.plain.firstMatch(of: /(?:^| )(?:and then|and|then) (?:press|hit) (?:the )?(?:enter|return)(?: key)?$/)
        if let press { text = Array(ending.dropLast(press.output.split(separator: " ").count)) }

        guard let first = text.first, let last = text.last, isLiteral(text) else { return nil }
        var said = request[first.range.lowerBound..<last.range.upperBound]
        // The recogniser ends a sentence with a full stop and puts a comma before "and press enter".
        if said.hasSuffix(".") && !said.hasSuffix("..") || press != nil && said.hasSuffix(",") { said.removeLast() }
        return said.isEmpty ? nil : .run(.type(String(said), into: nil, pressReturn: press != nil))
    }

    private static let vagueStarts: Set = ["in", "into", "out", "it", "this", "that", "what", "whatever", "something", "anything", "everything"]
    private static let determiners: Set = ["a", "an", "the", "my", "your", "our", "his", "her", "their", "some"]
    private static let describedThings: Set = [
        "reply", "response", "answer", "message", "comment", "email", "letter", "note", "text", "word", "words", "number", "name", "address",
        "phone", "password", "code", "username", "date", "time", "title", "subject", "link", "url", "following", "same", "thing", "sentence",
        "paragraph", "summary", "list", "caption", "question", "mark", "sign", "symbol", "emoji", "smiley", "space", "tab", "dot", "dots",
        "comma", "colon", "slash", "dash", "hyphen", "underscore", "hash", "bracket", "brackets", "quote", "quotes",
    ]
    private static let targets: Set = ["box", "field", "bar", "form", "area", "cell", "chat", "document", "line", "english", "hindi", "french", "spanish", "german"]
    private static let styles: Set = ["caps", "capitals", "letters", "uppercase", "lowercase", "bold", "italics"]
    private static let commandVerbs: Set = [
        "open", "launch", "start", "go", "visit", "scroll", "click", "tap", "press", "hit", "select", "copy", "paste", "cut", "undo", "redo",
        "save", "find", "search", "type", "enter", "send", "submit", "post", "close", "switch", "refresh", "reload", "delete", "stop", "wait",
    ]

    private static func isLiteral(_ words: [Word]) -> Bool {
        let plain = words.map(\.plain)
        // Someone who writes the request may put quotes around the text. Whether to type them is not clear.
        if vagueStarts.contains(plain[0]) || words[0].isQuoted { return false }
        // "My address", "a polite reply saying no", "question mark"
        if determiners.contains(plain[0]), plain.count < 3 || !describedThings.isDisjoint(with: plain.prefix(4)) { return false }
        if plain.count < 3, describedThings.contains(plain.last!) { return false }
        // "Hello in the search box", "good morning in Hindi", "hello into Slack", "hello to Sam", "hello all caps"
        if targets.contains(plain.last!), !Set(["in", "on"]).isDisjoint(with: plain) { return false }
        if plain.suffix(4).contains("into") || styles.contains(plain.last!) { return false }
        if plain.dropLast().last == "to", words.last!.said.first!.isUppercase { return false }
        // "Hello please" may be politeness, and "new line" and "comma" may be meant as signs.
        let signs = /\b(?:new ?line|new paragraph|comma|semicolon|full stop|question mark|exclamation (?:mark|point))\b/
        if plain.last == "please" || words.plain.hasSuffix("for me") || words.plain.contains(signs) { return false }
        // "Hello, click Send" and "hello press enter" hold a second request.
        if words.plain.contains(/\b(?:press|hit) (?:the )?(?:enter|return)\b/) { return false }
        return !zip(words, words.dropFirst()).contains { before, word in
            commandVerbs.contains(word.plain) && (before.endsPart || ["and", "then"].contains(before.plain))
        }
    }
}
