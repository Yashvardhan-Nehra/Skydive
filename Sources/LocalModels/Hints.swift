import Core
import Foundation

// Plain facts about a request and its screen that a small model tends to miss.

extension ModelRequest {
    var visibleScreen: ScreenSnapshot? {
        if case .visible(let screen) = screen { screen } else { nil }
    }

    var isQuestion: Bool { goal.asksForAnswer }

    /// The words that say what the request is about. "This page" means what is open now, not something to look for.
    fileprivate var wanted: Set<String> { goal.replacing(/\bthis \w+/.ignoresCase(), with: "").keywords }

    /// The items on the screen that share the most words with the request. Empty when so many do that it means nothing.
    var likelyItems: [ScreenElement] {
        guard let screen = visibleScreen else { return [] }
        // The open tab carries the name of the page, and clicking it does nothing.
        let shared = screen.elements.filter { $0.isUsable && !($0.role == .tab && $0.label == screen.title) }.map { ($0, $0.label.keywords.intersection(wanted).count) }
        guard let most = shared.map(\.1).max(), most > 0 else { return [] }
        let best = shared.filter { $0.1 == most }.map(\.0)
        return best.count <= 5 ? best : []
    }

    /// False when a question would only bother the person. Signing in is something only they can do.
    var mayAsk: Bool {
        if visibleScreen?.asksToSignIn == true { return true }
        let answers = steps.filter { if case .answered = $0.result { true } else { false } }
        return correction != Self.justDoIt && answers.count < 2
    }

    /// The app that the last step could not find.
    var missingApp: String? {
        guard let last = steps.last, !last.worked, case .openApp(let name) = last.action else { return nil }
        return name
    }

    var hasJustTyped: Bool {
        guard let last = steps.last, last.worked, case .type = last.action else { return false }
        return true
    }

    /// The numbers the model could have seen.
    private var known: Set<String> {
        let onScreen = visibleScreen.map { [$0.title ?? ""] + $0.elements.flatMap { [$0.label, $0.value ?? ""] } } ?? []
        let before = steps.map { step in
            switch step.result {
            case .worked(let text), .answered(let text), .failed(let text), .blocked(let text): "\(step.summary) \(text)"
            case .declined: step.summary
            }
        }
        return ([goal] + onScreen + before).reduce(into: []) { $0.formUnion($1.numbers) }
    }

    /// True for "my last post", which a small model would take from the feed.
    var isAboutOwnPosts: Bool { goal.lowercased().contains(/\bmy (\w+ ){0,2}(post|posts|photo|photos|video|videos|reel|reels|story|tweet|tweets|profile)\b/) }

    /// Nil once it was used, because most sites keep showing it.
    var ownProfileLink: ScreenElement? {
        let link = visibleScreen?.elements.first { $0.isUsable && ["profile", "my profile", "your profile"].contains($0.label.lowercased()) }
        return link.flatMap { link in steps.contains { $0.worked && $0.summary == Action.click(link.id).summary(on: visibleScreen) } ? nil : link }
    }

    /// True until something has been copied.
    var stillHasToCopy: Bool {
        goal.lowercased().split { !$0.isLetter }.contains("copy") && !steps.contains { if case .copyText = $0.action { $0.worked } else { false } }
    }

    /// True when the last step typed something that the person wants sent.
    var stillHasToSend: Bool {
        guard case .type(_, _, pressReturn: false) = steps.last?.action else { return false }
        return goal.lowercased().contains(/\b(send|post|submit|tell(?! me\b))\b/)
    }

    var sendButton: ScreenElement? {
        visibleScreen?.elements.first { $0.role == .button && $0.isEnabled && ["send", "post", "submit"].contains($0.label.lowercased().prefix(while: \.isLetter)) }
    }

    /// After this correction the model gets no way to ask again.
    static let justDoIt = "The person has already asked for this, so do it. If it is not on the screen, scroll down."

    /// Why this action would get nowhere, in words for the model. Nil when it is worth a try.
    func objection(to action: Action) -> String? {
        if case .askUser(let question) = action {
            if question.localizedCaseInsensitiveContains("password") { return "Never ask for a password. If you can't go on without it, finish and say why." }
            // Asks back what the person asked for, or whether to do it. Someone with a question wants an answer from the screen.
            let isRepeated = !wanted.isEmpty && wanted.intersection(question.keywords).count * 2 >= wanted.count
            if question.asksPermission { return Self.justDoIt }
            if isRepeated || isQuestion && visibleScreen != nil, steps.allSatisfy(\.worked) { return Self.justDoIt }
        }
        if case .type(let text, let id, _) = action, steps.contains(where: { if case .type = $0.action { $0.worked } else { false } }),
           let field = visibleScreen?.elements.first(where: { id == nil ? $0.isFocused : $0.id == id }),
           field.value?.localizedCaseInsensitiveContains(text) == true {
            return "That text is already in this field. Choose the next action, or finish if nothing is left."
        }
        // Everything else only once. If the model insists, it may be right.
        guard correction == nil else { return nil }
        let window = visibleScreen?.window
        switch action {
        case .openApp(let name) where name.caseInsensitiveCompare(window?.app.name ?? "") == .orderedSame:
            return "\(name) is already open in front. Use what is on its screen, or scroll."
        case .openURL(let url) where url.site == window?.url?.site && (url.page == window?.url?.page || !goal.lowercased().contains(url.site)):
            return "This site is already open. Use its links or its search field, or scroll."
        case .finish where stillHasToSend:
            return "The typed text has not been sent yet."
        case .finish(let answer) where isQuestion && visibleScreen != nil && !known.isSuperset(of: answer.numbers):
            return "That answer has a number that is not on the screen. Never make up an answer. Scroll down to look for it, or finish and say it is not there."
        case .finish where !isQuestion && !steps.contains(where: { $0.worked && $0.action.changesSomething }):
            return "Nothing has been opened, pressed, typed or copied yet. Do what was asked first."
        default: break
        }
        let summary = action.summary(on: visibleScreen)
        if steps.contains(where: { $0.summary == summary && !$0.worked }) {
            return "“\(summary)” was already tried and did not work. Choose a different action."
        }
        switch action {
        // Scrolling or pressing a key twice is often meant.
        case .openApp, .openURL, .click, .type, .copyText:
            guard steps.last?.summary == summary else { return nil }
            return "“\(summary)” was just done. Choose the next action, or finish if nothing is left."
        default: return nil
        }
    }
}

extension Action {
    fileprivate var changesSomething: Bool {
        switch self {
        case .scroll, .askUser, .finish: false
        default: true
        }
    }
}

extension StepRecord {
    var worked: Bool {
        switch result {
        case .worked, .answered: true
        case .failed, .declined, .blocked: false
        }
    }
}

extension URL {
    /// The address without the parts that make no difference to where it leads.
    fileprivate var page: String { absoluteString.lowercased().replacing(/^https?:\/\/(www\.)?/, with: "").trimmingCharacters(in: ["/"]) }
    fileprivate var site: String { (host() ?? "").lowercased().replacing(/^www\./, with: "") }
}

extension ScreenElement {
    /// False for a browser's address bar too. The way to another page is open_url.
    var isUsable: Bool { isEnabled && !["address and search", "smart search", "enter address"].contains(where: label.lowercased().contains) }
}

extension ScreenSnapshot {
    var asksToSignIn: Bool {
        func isSignIn(_ name: String?) -> Bool { ["sign in", "log in"].contains(where: (name ?? "").lowercased().hasPrefix) }
        return isSignIn(title) || elements.contains { $0.role == .passwordField && $0.isEnabled }
            || elements.contains { $0.role == .textField } && elements.contains { $0.role == .heading && isSignIn($0.label) }
    }
}

extension String {
    /// True for "Do you want to open it?" but not for "Do you want the first or the second one?"
    fileprivate var asksPermission: Bool {
        let text = lowercased()
        return ["do you want", "would you like", "should i", "shall i"].contains(where: text.hasPrefix) && !text.contains(" or ")
    }

    fileprivate var numbers: Set<String> { Set(split { !$0.isNumber }.map(String.init)) }

    /// The words that say what a text is about, without a plural s.
    fileprivate var keywords: Set<String> {
        Set(lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 && !Self.smallWords.contains($0) }
            .map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
    }

    private static let smallWords: Set<String> = [
        "the", "and", "for", "from", "with", "this", "that", "into", "about", "open", "show", "make", "take", "please", "can", "you", "its", "their", "them",
        "what", "who", "how", "where", "when", "which", "why", "does", "did", "are", "was", "were", "has", "many", "much", "tell",
        "all", "our", "your", "mine", "called", "named", "want", "page", "website", "site", "app",
    ]
}
