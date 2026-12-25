import Core

extension ModelRequest {
    /// The facts that matter, in plain words at the end of the message, where a small model notices them.
    var reminder: String {
        // Text from the screen stays short and inside its quotes.
        func name(_ item: ScreenElement) -> String {
            "[\(item.id)] \(item.role.plainName) \"\(item.label.oneLine(limit: 80).replacingOccurrences(of: "\"", with: "'"))\""
        }
        var lines: [String] = []
        if let screen = visibleScreen {
            let items = likelyItems
            if !items.isEmpty {
                lines.append("Items that share words with the request: "
                    + items.map(name).joined(separator: ", "))
            }
            if screen.asksToSignIn { lines.append("This page asks the person to sign in, so use ask_user.") }
            if stillHasToCopy { lines.append("The request says to copy. Once that text is on the screen, use copy_text, not click.") }
            if isAboutOwnPosts {
                lines.append("What the person posted is on their own profile page. A home page or feed shows posts by others, and names there are other people."
                    + (ownProfileLink.map { " The way to their own profile is \(name($0))." } ?? ""))
            }
            if isQuestion { lines.append("The request asks a question. If the screen has the answer, finish with that answer.") }
        }
        let done = steps.filter(\.worked).map { step in
            if case .answered(let answer) = step.result { "\(step.summary) (the person said “\(answer)”)" } else { step.summary }
        }
        let failed = steps.filter { !$0.worked }.map(\.summary)
        lines.append(done.isEmpty ? "Nothing has been done yet." : "Already done: " + done.joined(separator: ", then ") + ".")
        if stillHasToSend { lines.append("The typed text has not been sent yet. \(sendButton.map(name) ?? "Pressing return") sends it.") }
        if let app = missingApp { lines.append("\(app) is not an app on this Mac. It may be a website, so use open_url with its address.") }
        if !failed.isEmpty { lines.append("Did not work, so find another way: " + failed.joined(separator: ", ") + ".") }
        lines.append("The request was: \(goal)")
        return lines.joined(separator: "\n")
    }
}
