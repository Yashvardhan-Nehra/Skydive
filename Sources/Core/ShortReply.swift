import Foundation

/// What the person hears and sees when a task is done.
public enum ClosingWords: Equatable, Sendable {
    /// Only shown, because the person can see it happen, as with scrolling.
    case quiet(String)
    case aloud(String)
}

extension RunReport {
    /// An answer in full, or a word or two on what was done. Nil unless the task is done.
    /// The short ones come from what was really pressed, never from what a model says about it.
    public var closingWords: ClosingWords? {
        guard case .done(let message) = outcome else { return nil }
        if tellsSomething { return .aloud(message) }
        let done = steps.filter { if case .worked = $0.result { true } else { false } }
        guard let last = done.last else {
            // Nothing was needed, as with "Chrome is already open", or nothing was done although it says so.
            return request.wantsProof ? .aloud("I'm not sure that worked. Please check.") : isInModelsWords ? .aloud(message) : .quiet(message)
        }
        if done.allSatisfy({ $0.action.isPlainToSee }) { return .quiet(message) }
        if let word = done.reversed().lazy.compactMap({ $0.word(for: request) }).first { return .aloud(word) }
        if request.wantsProof { return .aloud("Done, but please check.") }
        if let word = request.harmlessWord { return .aloud(word) }
        switch last.action {
        case .openApp, .openURL: return .aloud("Opened")
        case .copyText: return .aloud("Copied")
        case .type: return .aloud("Typed")
        case .click, .press, .scroll, .askUser, .finish: return .aloud("Done")
        }
    }
}

extension Action {
    /// Scrolling and keys such as "next tab" are over at once and often repeated.
    fileprivate var isPlainToSee: Bool {
        switch self {
        case .scroll, .press: true
        default: false
        }
    }
}

extension StepRecord {
    /// "Accepted" after a click on “Accept Rahul’s invitation”. Nil when the button's name does not say.
    fileprivate func word(for request: String) -> String? {
        switch action {
        case .click:
            guard let label = summary.firstMatch(of: /“(.*)”/)?.1 else { return nil }
            let words = String(label).verbWords
            guard let first = words.first(where: { !["yes", "ok", "please", "and"].contains($0) }) else {
                return words.first == "yes" && request.side == .yes ? "Accepted" : nil
            }
            if first == "no", words.count == 1 { return request.side == .no ? "Declined" : "Said no" }
            if let word = Verbs.clear[first] { return word }
            // "Order history" and "Post settings" are names of things, unless the person gave that order.
            return request.orderVerbs.contains(first) ? Verbs.unclear[first] : nil
        case .type(_, _, pressReturn: true):
            return request.verbWords.contains(where: ["send", "reply", "message", "tell", "text"].contains) ? "Sent" : nil
        case .copyText: return "Copied"
        default: return nil
        }
    }
}

private enum Verbs {
    /// On a button these can only mean one thing.
    static let clear = [
        "accept": "Accepted", "approve": "Approved", "allow": "Allowed", "agree": "Agreed", "confirm": "Confirmed", "join": "Joined",
        "decline": "Declined", "ignore": "Ignored", "reject": "Rejected", "deny": "Denied", "refuse": "Refused",
        "send": "Sent", "submit": "Submitted", "publish": "Published", "delete": "Deleted", "remove": "Removed", "discard": "Discarded",
        "archive": "Archived", "save": "Saved", "follow": "Followed", "unfollow": "Unfollowed", "subscribe": "Subscribed", "unsubscribe": "Unsubscribed",
        "mute": "Muted", "unmute": "Unmuted", "pause": "Paused", "leave": "Left", "cancel": "Cancelled", "pay": "Paid", "buy": "Bought",
    ]
    static let unclear = [
        "like": "Liked", "unlike": "Unliked", "post": "Posted", "share": "Shared", "reply": "Replied", "comment": "Commented", "order": "Ordered",
        "book": "Booked", "invite": "Invited", "connect": "Connected", "play": "Playing", "stop": "Stopped", "close": "Closed", "dismiss": "Dismissed",
        "add": "Added", "create": "Created", "update": "Updated", "start": "Started", "download": "Downloading", "upload": "Uploaded", "call": "Calling",
    ]
    /// Taken from the request alone, because nothing is lost if they are not quite right.
    static let harmless = [
        "open": "Opened", "launch": "Opened", "go": "Opened", "visit": "Opened", "show": "Opened", "bring": "Opened", "navigate": "Opened",
        "search": "Searched", "google": "Searched", "look": "Searched", "find": "Found", "type": "Typed", "write": "Written", "enter": "Typed", "fill": "Filled in",
        "add": "Added", "play": "Playing", "pause": "Paused", "close": "Closed", "switch": "Switched", "copy": "Copied", "select": "Selected",
        "choose": "Selected", "pick": "Selected", "create": "Created", "save": "Saved", "sort": "Sorted", "filter": "Filtered",
    ]
    static let yes: Set = ["accept", "approve", "allow", "agree", "confirm", "join"]
    static let no: Set = ["ignore", "decline", "reject", "refuse", "deny", "block"]
    static let needProof = yes.union(no).union(["send", "reply", "submit", "post", "publish", "share", "delete", "remove", "discard", "buy", "order", "pay", "book", "invite", "follow", "message", "tell"])
}

extension String {
    fileprivate var verbWords: [String] { lowercased().split { !$0.isLetter && !"'’".contains($0) }.map(String.init) }

    fileprivate var harmlessWord: String? { orderVerbs.last.flatMap { Verbs.harmless[$0] } }

    /// True when it matters whether it really happened, so a word from the request alone will not do.
    fileprivate var wantsProof: Bool { orderVerbs.contains(where: Verbs.needProof.contains) }

    fileprivate enum Side { case yes, no }

    /// Which answer the person wants to give. Nil when they said neither, or both.
    fileprivate var side: Side? {
        let words = Set(orderVerbs)
        return switch (words.isDisjoint(with: Verbs.yes), words.isDisjoint(with: Verbs.no)) {
        case (false, true): .yes
        case (true, false): .no
        default: nil
        }
    }

    /// True for a button that says no to what the person said yes to, or the other way round.
    public func isOpposite(ofLabel label: String) -> Bool {
        let words = label.verbWords
        guard let side, let first = words.first else { return false }
        return switch side {
        case .yes: Verbs.no.contains(first) || words == ["no"]
        case .no: Verbs.yes.contains(first) || words == ["yes"]
        }
    }

    /// "Except the invitation" is what "Accept the invitation" sounds like. Nobody starts an order with "except".
    public var withAcceptHeardRight: String {
        replacing(/(^\s*|\b(?:and|then|to|please|you|just|now|also),? )(e)xcept(?:ed|s)?\b/.ignoresCase()) { match in
            "\(match.1)\(match.2 == "E" ? "A" : "a")ccept"
        }
    }
}
