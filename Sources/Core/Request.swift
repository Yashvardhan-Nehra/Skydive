import Foundation

// What a request is after: something to be done, or something to be told.

extension String {
    /// True for "When does it open?" and "Open my mail and tell me what is new", but not for "Can you open it?", which is an order.
    public var asksForAnswer: Bool {
        for part in requestParts {
            if part.isQuestion { return true }
            // What follows is meant for someone else, as in "Type hello, how are you".
            if part.isForSomeoneElse { return false }
        }
        return false
    }

    /// True when the person only wants something done, so hearing that it was done tells them nothing new.
    var isPlainOrder: Bool {
        guard !asksForAnswer, let first = requestParts.first, let last = requestParts.last else { return false }
        // "Find the price" wants an answer. "Find the video and play it" does not.
        if last.starts(with: /(find|check|look)\b/), !last.contains(/\bbox\b/) { return false }
        return Self.orders.contains(String(first.prefix(while: \.isLetter))) || first.starts(with: /(find|check|look)\b/)
    }

    /// True when a message says that something is missing or went differently.
    var hasDoubt: Bool {
        // Names of things on the screen don't count.
        let text = lowercased().replacing(/“[^”]*”|"[^"]*"/, with: "").replacing("’", with: "'")
        return text.contains(/n't\b|\b(not|no|nothing|none|never|cannot|unable|failed|missing|but|however|instead|only|except|unless|already signed out)\b/)
    }

    /// True for "Opened the page", which only describes a step. "Opened the shop. The shoes cost 80 euros." says more.
    var onlyNamesAStep: Bool {
        let text = lowercased().replacing("’", with: "'").replacing(/“[^”]*”|"[^"]*"/, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        guard !text.contains(/[.!?:;]\s/), !text.contains(/\b(says|shows that|costs?)\b/) else { return false }
        return text.starts(with: /(i |i've |i have )?((now|just|successfully|already) )*(opened|looked up|clicked|pressed|scrolled|searched|copied|typed|switched|closed|started|played|paused|selected|went|navigated|moved|found|done)\b/)
            || text.contains(/\b(is|are) (now |already )?(open|on screen|on the screen|shown|showing|playing)\b/)
    }

    private var isQuestion: Bool {
        if Self.questionWords.contains(String(prefix(while: \.isLetter))) { return true }
        return starts(with: /(do|did|have|can|could|should|am|may) (i|we|they|he|she|it)\b|do you know|is there|any\b/)
            || starts(with: /(read|summar|explain|describe|translate|compare|count|list)\w*\b/)
            || contains(/\b(tell|remind|give) me\b|\blet me know\b|\bfind out\b|\bsummar|\bcheck (if|whether|what|when|where|who|how|which)\b/)
    }

    /// The request in pieces, in small letters and without polite words, so each begins with what it wants.
    private var requestParts: [String] {
        lowercased().replacing("’", with: "'").split(separator: /[,.;:!?\n]+|\b(?:and|then|also|but)\b/).compactMap { part in
            var part = part.trimmingCharacters(in: .whitespaces)
            while let polite = part.prefixMatch(of: /(please|kindly|just|now|ok|okay|hey|hi|so|well|go ahead|let's|(can|could|would|will) you|i (want|need|would like|'d like)( you)? to|i'd like( you)? to)\b\s*/) {
                part.removeSubrange(polite.range)
            }
            return part.isEmpty ? nil : part
        }
    }

    private var isForSomeoneElse: Bool { starts(with: /(type|write|send|say|reply|answer|message|text|email|post|comment|search|google|tell|ask)\b/) }

    /// True when the person has already said yes to this button, so asking "Click “Accept”?" would only repeat them.
    /// `labels` are all the buttons on the screen. With several to accept, the request must say which one.
    public func alreadyAccepts(_ label: String, among labels: [String]) -> Bool {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter }.map(String.init) }
        func isAccept(_ label: String) -> Bool { words(label).first == "accept" }
        // Terms, cookies and payments are something else than the invitation the person meant.
        let isMore = !Set(words(label)).isDisjoint(with: ["terms", "conditions", "agreement", "licence", "license", "policy", "privacy", "cookie", "cookies", "all",
                                                          "pay", "buy", "order", "purchase", "subscribe", "continue", "and"])
        guard isAccept(label), !isMore else { return false }

        var saidIt = false
        for part in requestParts {
            if part.starts(with: /((click|press|tap|hit|select|choose)( on)?( the)? )?accept\b/) { saidIt = true; break }
            if part.isForSomeoneElse { break }
        }
        guard saidIt else { return false }
        guard labels.count(where: isAccept) > 1 else { return true }
        let small: Set = ["accept", "the", "a", "an", "s", "from", "to", "of", "invitation", "invite", "request", "connect", "connection", "meeting", "your", "this", "that"]
        let said = Set(words(self))
        return !said.isDisjoint(with: Set(words(label)).subtracting(small))
            || !said.isDisjoint(with: ["all", "every", "both", "first", "second", "third", "last", "top", "latest", "any"])
    }

    /// What each piece begins with: "open" and "accept" for "Open LinkedIn and accept the invitation".
    var orderVerbs: [String] { requestParts.map { String($0.prefix(while: \.isLetter)) } }

    private static let questionWords: Set<String> = [
        "what", "when", "where", "which", "who", "whose", "why", "how", "is", "are", "does", "did", "was", "were", "has", "will",
    ]

    private static let orders: Set<String> = Set("""
        open launch start close quit exit click press tap hit choose select pick scroll go visit switch move type write enter fill \
        send reply answer post comment message text email tell ask call copy paste cut delete remove add create make new save download upload \
        play pause resume stop mute unmute turn set change increase decrease raise lower zoom search google like unlike follow unfollow \
        share book order buy log sign next previous back forward refresh reload undo redo minimise minimize maximise maximize hide show \
        bring take put drag drop run submit accept decline reject join leave expand collapse enable disable archive mark sort filter print \
        rename schedule use try tick untick uncheck focus jump navigate head get clear empty reopen restart lock dismiss skip
        """.split { $0.isWhitespace }.map(String.init))
}
