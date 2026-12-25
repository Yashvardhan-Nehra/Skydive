import Foundation

/// One spoken word, without the punctuation the recogniser put around it.
struct Word {
    /// As dictated, such as "Chrome".
    let said: String
    /// In lowercase.
    let plain: String
    /// Where it sits in the request, punctuation included.
    let range: Range<String.Index>
    /// True when punctuation follows, so the next word may start something new.
    let endsPart: Bool
    let isQuoted: Bool

    static func split(_ request: String) -> [Word] {
        request.split(whereSeparator: \.isWhitespace).compactMap { token in
            var said = token.drop { "\"“‘'(".contains($0) }
            while let last = said.last, ".,!?;:…\"”’')".contains(last) { said.removeLast() }
            guard !said.isEmpty else { return nil }
            return Word(said: String(said), plain: said.lowercased().replacingOccurrences(of: "’", with: "'"),
                        range: token.startIndex..<token.endIndex, endsPart: token[said.endIndex...].contains { ".,!?;:…".contains($0) },
                        isQuoted: token.first.map { "\"“‘'".contains($0) } ?? false)
        }
    }
}

extension [Word] {
    private static let openers = ["please", "can you", "could you", "would you", "will you", "hey", "um", "uh", "ok", "okay", "so", "now", "just"]
    private static let closers = ["please", "for me", "right now", "now", "thanks", "thank you"]
    /// Buttons say "Buy now", "Not now" and "No thanks", so after these words the ending is part of the name.
    private static let labelStarts: Set = [
        "no", "not", "buy", "shop", "order", "book", "pay", "apply", "join", "watch", "play", "start", "try", "install",
        "update", "restart", "register", "download", "donate", "subscribe", "call", "chat",
    ]

    /// All words in lowercase, with one space between them.
    var plain: String { map(\.plain).joined(separator: " ") }

    func droppingOpeners() -> [Word] {
        var words = self
        while let opener = Self.openers.first(where: { words.plain.hasPrefix($0 + " ") }) {
            words.removeFirst(opener.split(separator: " ").count)
        }
        return words
    }

    func droppingClosers() -> [Word] {
        var words = self
        while let closer = Self.closers.first(where: { words.plain.hasSuffix(" " + $0) }) {
            let rest = Array(words.dropLast(closer.split(separator: " ").count))
            let mayBeLabel = closer == "now" || closer.hasPrefix("thank")
            if mayBeLabel, let last = rest.last, Self.labelStarts.contains(last.plain) { break }
            words = rest
        }
        return words
    }
}
