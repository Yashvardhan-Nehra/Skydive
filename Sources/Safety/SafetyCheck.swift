import Core
import Foundation

/// Stands between whatever chose an action and the person's Mac. In every case, what must not happen is ruled out before anything is asked.
public struct SafetyCheck: SafetyChecking {
    private let added: PlaceList

    /// `privateApps` are bundle IDs or app names. `privateSites` cover their subdomains.
    public init(privateApps: [String] = [], privateSites: [String] = []) {
        added = PlaceList(addedApps: privateApps, addedSites: privateSites)
    }

    public func mayRead(_ window: FrontWindow) -> SafetyDecision {
        privateName(of: window).map { .block("\($0) is private") } ?? .allow
    }

    public func review(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) -> SafetyDecision {
        // These two leave the window in front, so they are fine even when it is private.
        if case .openApp = action { return .allow }
        if case .openURL(let url) = action { return reviewOpening(url) }

        let place = Place(window: window, screen: screen)
        if let name = place.windows.compactMap(privateName).first {
            return .block("\(name) is private, so nothing was done there. Switch to another app or do this yourself.")
        }
        switch action {
        case .click(let id):
            guard let element = screen?.element(id) else { return Self.notOnScreen }
            return Self.clickQuestion(element, place) ?? .allow
        case .type(let text, let id, let pressReturn):
            let target = id.flatMap { screen?.element($0) }
            if id != nil, target == nil { return Self.notOnScreen }
            return Self.reviewTyping(text, into: target, pressReturn: pressReturn, place)
        case .press(let combo):
            return Self.reviewKeys(combo, place)
        case .copyText(let ids):
            let elements = ids.compactMap { screen?.element($0) }
            if elements.count < ids.count { return Self.notOnScreen }
            return elements.contains(where: \.isPassword) ? .block("Passwords are never copied. Copy it yourself if you need it.") : .allow
        case .scroll, .askUser, .finish, .openApp, .openURL:
            return .allow
        }
    }

    private static let notOnScreen = SafetyDecision.block("That item is not on the screen, so nothing was done. Try again.")
    private static let passwordField = SafetyDecision.block("This is a password field, so nothing was typed. Type the password yourself.")
    private static let notWeb = SafetyDecision.block("Only web pages can be opened, and this address is not one.")

    private static func ask(_ title: String, _ detail: String, _ verb: String) -> SafetyDecision {
        .ask(Confirmation(title: title, detail: detail, confirmLabel: verb))
    }

    // MARK: Private apps and sites

    private func privateName(of window: FrontWindow) -> String? {
        let appName = window.app.name.isEmpty ? "This app" : window.app.name
        if [PlaceList.passwords, .money, added].contains(where: { $0.contains(window.app) }) || Self.namesABank(window.app.name.lowercased()) { return appName }
        return ([window.url].compactMap(\.self) + window.otherPages).lazy.compactMap { privateName(of: $0, in: appName) }.first
    }

    private func privateName(of url: URL, in appName: String) -> String? {
        if [PlaceList.passwords, .money, added].contains(where: { $0.contains(url) }) || Self.namesABank(url.plainHost ?? "") { return url.siteName }
        // Browsers keep saved passwords and cards on pages of their own, such as chrome://password-manager.
        let isBrowserPage = !["http", "https"].contains(url.scheme?.lowercased() ?? "")
        let holdsSecrets = ["password", "logins", "wallet", "payment"].contains { url.absoluteString.lowercased().contains($0) }
        return isBrowserPage && holdsSecrets ? "This page in \(appName)" : nil
    }

    /// "hdfcbank.com", "netbanking.example.in" and all of ".bank.in", but not names that only sound like one.
    private static func namesABank(_ name: String) -> Bool {
        ["burbank", "fairbanks", "embankment", "banksy", "foodbank", "databank", "powerbank"]
            .reduce(name) { $0.replacingOccurrences(of: $1, with: "") }.contains("bank")
    }

    // MARK: Opening an address

    private func reviewOpening(_ url: URL) -> SafetyDecision {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let site = url.siteName else { return Self.notWeb }
        guard let concern = AddressCheck.concern(about: url.absoluteString) else { return .allow }
        return Self.ask("Open this address?", "This opens the address below, on \(site). \(concern)\n\n\(visible(url.absoluteString))", "Open")
    }

    // MARK: Clicking

    /// The verb for the question to ask before this gets clicked, and the end of a sentence about it. Nil if none is needed.
    private static func risk(of element: ScreenElement, _ place: Place) -> (verb: String, ending: String)? {
        if let verb = RiskyLabel.verb(for: element) { return (verb, ".") }
        if RiskyLabel.isYes(element.label), let asked = place.screen.flatMap(RiskyLabel.question) {
            return (asked.verb, ", which says yes to this:\n\n\(visible(asked.text))")
        }
        return place.isIn(.systemSettings) ? ("Click", ", which can change how this Mac works.") : nil
    }

    private static let sendingVerbs: Set = ["Send", "Resend", "Invite", "Publish", "Post", "Repost", "Tweet", "Retweet", "Comment", "Reply", "Share", "Submit", "Confirm"]

    private static func clickQuestion(_ element: ScreenElement, _ place: Place) -> SafetyDecision? {
        guard let (verb, ending) = risk(of: element, place) else { return nil }
        let filledIn = sendingVerbs.contains(verb) ? place.filledIn : ""
        return ask("Click \(element.quotedLabel)?", "This clicks \(element.quotedLabel) in \(place.name)\(ending)\(filledIn)", verb)
    }

    // MARK: Typing

    private static func reviewTyping(_ text: String, into target: ScreenElement?, pressReturn: Bool, _ place: Place) -> SafetyDecision {
        let field = target ?? place.cursor
        // On a page read as a picture a password field is only a word, and a tab would move on into the next field.
        let isSecret = target.map { $0.isPassword || !$0.role.isInteractive && $0.isNamedSecret } ?? false
        if isSecret || place.passwordHasCursor || text.contains("\t") && place.hasPasswordField { return passwordField }
        if text.unicodeScalars.contains(where: isKey) { return .block("This text has hidden characters in it, so nothing was typed. Type it yourself.") }
        // The number may have been started in an earlier step.
        let before = field?.isField == true ? String((field?.value ?? "").suffix(24)) : ""
        if holdsCardNumber(text) || !holdsCardNumber(before) && holdsCardNumber(before + text) {
            return .block("This text has a card number in it, so nothing was typed. Enter card numbers yourself.")
        }
        if field?.isSearch == true, AddressCheck.opensSomethingElse(text) { return notWeb }

        // A line break acts like Return.
        let pressesReturn = pressReturn || text.contains(where: \.isNewline)
        let spot = (field.map { "\($0.quotedLabel) in " } ?? "") + place.name
        func question(_ title: String, _ ending: String, _ verb: String, last: String = pressesReturn ? place.filledIn : "") -> SafetyDecision {
            let isOnlyReturn = pressesReturn && text.allSatisfy(\.isWhitespace)
            let what = isOnlyReturn ? "This presses Return at \(spot)" : "This types the text below into \(spot)" + (pressesReturn ? " and presses Return" : "")
            return ask(title, what + ending + (isOnlyReturn ? "" : "\n\n" + visible(text)) + last, verb)
        }

        if place.isTerminal(at: field) {
            return pressesReturn ? question("Run this in \(place.name)?", ", which runs it.", "Run", last: place.terminalEnd)
                : question("Type this in \(place.name)?", ".", "Type")
        }
        // A space or Return also picks from an open menu, and presses the button that has the cursor. Typing into a button clicks it first.
        let pressesSpace = text.contains(" ")
        if pressesReturn || pressesSpace, let item = place.riskyMenuItem, let (verb, ending) = risk(of: item, place) {
            return question("Type this with a menu open?", ", which may choose \(item.quotedLabel) in the menu\(ending)", verb)
        }
        if let field, !field.isField, target != nil || pressesReturn || pressesSpace, let click = clickQuestion(field, place) { return click }

        if pressesReturn, let verb = place.sendingVerb(at: field) {
            return verb == "Post" ? question("Post this?", ", which posts it.", verb) : question("Send this message?", ", which sends it.", verb)
        }
        let isLookup = pressesReturn && field?.isSearch == true
        if let concern = AddressCheck.concern(inside: text) {
            return question(isLookup ? "Open this address?" : "Type this address?", ". \(concern)", isLookup ? "Open" : "Type")
        }
        if isLookup, let field {
            return AddressCheck.isLong(place.unsentText(in: field) + text) ? question("Send all of this text?", ", which sends it to a website.", "Send") : .allow
        }
        // A line break alone never submits a form.
        if pressReturn, let button = place.button(pressedFrom: field), let (verb, ending) = risk(of: button, place) {
            return question("Type this and press Return?", ", which may click \(button.quotedLabel)\(ending)", verb)
        }
        if pressReturn, place.isIn(.systemSettings) { return question("Type this and press Return?", ", which can change how this Mac works.", "Type") }
        // After clicking anything but a field, the cursor may be somewhere new.
        let isLost = pressesReturn ? target.map { !$0.isField && $0.role != .popUpButton } ?? !place.knowsCursor : target == nil && place.isUnread
        return isLost ? question("Type this?", unclear, "Type") : .allow
    }

    /// Escape and the arrows are characters too, and would act as keys.
    private static func isKey(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .privateUse || scalar.properties.generalCategory == .control && !scalar.properties.isWhitespace
    }

    // MARK: Pressing keys

    private static func reviewKeys(_ combo: KeyCombo, _ place: Place) -> SafetyDecision {
        let cursor = place.cursor
        let isCharacter = if case .character = combo.key { true } else { combo.key == .special(.space) }
        let typesText = isCharacter && combo.modifiers.isDisjoint(with: [.command, .control])
        let isClipboard = combo.modifiers.contains(.command) && [.character("c"), .character("v"), .character("x")].contains(combo.key)
        if place.passwordHasCursor, typesText || isClipboard { return passwordField }
        if place.isTerminal(at: cursor) { return reviewTerminalKeys(combo, isCharacter: isCharacter, place) }

        let pressing = "This presses \(combo) in \(place.name)"
        switch combo.key {
        case .special(.return),
             .special(.space) where combo.modifiers.isSubset(of: [.shift]):
            if let item = place.riskyMenuItem, let (verb, ending) = risk(of: item, place) {
                return ask("Press \(combo)?", "\(pressing), which may choose \(item.quotedLabel) in the open menu\(ending)", verb)
            }
            // With the cursor on a button or link this is a click.
            if let cursor, !cursor.isField, let click = clickQuestion(cursor, place) { return click }
            if combo.key == .special(.return) { return reviewReturn(combo, place) }
            return place.knowsCursor ? .allow : ask("Press space?", pressing + unclear, "Press")

        case .special(.delete), .special(.forwardDelete):
            let isInText = cursor?.isField == true
            let removesItems = combo.modifiers.contains(.command)
                ? !isInText || place.isIn(.fileManagers)
                : !isInText && (place.isIn(.fileManagers) || place.isIn(.mail) || place.isIn(.itemApps))
            guard removesItems else { return .allow }
            let item = cursor.map { " The cursor is on \($0.quotedLabel)." } ?? ""
            return ask("Delete what is selected?", pressing + ", which can delete whatever is selected there." + item, "Delete")

        case .character("d") where combo.modifiers == [.command, .shift] && place.isMailApp:
            return ask("Send this email?", pressing + ", which sends the email being written." + place.filledIn, "Send")

        case .character("q") where combo.modifiers.isSuperset(of: [.command, .shift]):
            return ask("Log out of this Mac?", pressing + ", which closes your apps and logs you out.", "Log out")

        default:
            return .allow
        }
    }

    private static func reviewReturn(_ combo: KeyCombo, _ place: Place) -> SafetyDecision {
        // With Shift or Option, Return starts a new line.
        if !combo.modifiers.isEmpty, combo.modifiers.isSubset(of: [.shift, .option]) { return .allow }
        let cursor = place.cursor
        let pressing = "This presses \(combo) in \(place.name)"

        if let verb = place.sendingVerb(at: cursor) {
            return verb == "Post" ? ask("Post this?", pressing + ", which posts what is written there." + place.filledIn, verb)
                : ask("Send this message?", pressing + ", which sends what is written there." + place.filledIn, verb)
        }
        if let cursor, cursor.isSearch {
            let text = place.unsentText(in: cursor)
            if AddressCheck.opensSomethingElse(text) { return notWeb }
            if let concern = AddressCheck.concern(inside: text) { return ask("Open this address?", "\(pressing), which opens the address below. \(concern)\n\n\(visible(text))", "Open") }
            return AddressCheck.isLong(text) ? ask("Send all of this text?", "\(pressing), which sends the text below to a website.\n\n\(visible(text))", "Send") : .allow
        }
        if let button = place.button(pressedFrom: cursor), let (verb, ending) = risk(of: button, place) {
            return ask("Press Return?", "\(pressing), which may click \(button.quotedLabel)\(ending)\(sendingVerbs.contains(verb) ? place.filledIn : "")", verb)
        }
        if cursor?.isField != true, let asked = place.screen.flatMap(RiskyLabel.question) {
            return ask("Press Return?", "\(pressing), which may say yes to this:\n\n\(visible(asked.text))", asked.verb)
        }
        if place.isIn(.systemSettings) { return ask("Press Return?", pressing + ", which can change how this Mac works.", "Press") }
        return place.knowsCursor ? .allow : ask("Press Return?", pressing + unclear, "Press")
    }

    /// Asks before anything is typed, pasted or run in a terminal. Arrows, tabs and app shortcuts are fine.
    private static func reviewTerminalKeys(_ combo: KeyCombo, isCharacter: Bool, _ place: Place) -> SafetyDecision {
        if combo.key == .special(.return) {
            return ask("Run what is typed in \(place.name)?", "This presses \(combo) in \(place.name), which runs whatever is typed there.\(place.terminalEnd)", "Run")
        }
        if combo.modifiers.contains(.command) {
            guard combo.key == .character("v") else { return .allow }
            return ask("Paste into \(place.name)?", "This pastes what was last copied into \(place.name), where it can run as a command.", "Paste")
        }
        // Control with a letter can run or stop a command too.
        return isCharacter ? ask("Press \(combo) in \(place.name)?", "This presses \(combo) in \(place.name), where it can change or run a command.", "Press") : .allow
    }

    private static let unclear = ". The cursor could not be found, so it is not clear what that does."
}
