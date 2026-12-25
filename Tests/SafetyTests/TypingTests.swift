import Core
import Foundation
import Safety
import Testing

// The card numbers here are the ones payment companies publish for testing.

@Test func neverTypesIntoPasswordFields() {
    let signIn = screen(page, item(.textField, "Email", at: true), item(.passwordField, "Password"), item(.button, "Sign in"))
    #expect(review(type("hello", into: 2), on: signIn).kind == .block)
    #expect(review(type("hello", into: 1), on: signIn) == .allow)
    #expect(review(type("hello"), on: signIn) == .allow)
    // A tab would move on into the password field.
    #expect(review(type("asha\thello"), on: signIn).kind == .block)
    #expect(review(type("one\ttwo"), on: screen(notes, item(.textField, "Note", at: true))) == .allow)
}

@Test func typesNothingWhileAPasswordFieldHasTheCursor() {
    let signIn = screen(page, item(.textField, "Email"), item(.passwordField, "Password", at: true), item(.button, "Sign in"))
    for action in [type("hello"), type("hello", into: 1), type("hello", into: 2, pressReturn: true), type("\n"), press("a"), press("shift+a"), press("space"), press("cmd+v"), press("cmd+shift+v"), press("cmd+c"), press("cmd+x")] {
        #expect(review(action, on: signIn).kind == .block)
    }
    for action in [press("tab"), press("escape"), press("cmd+t"), press("return"), .scroll(.down, .page)] { #expect(review(action, on: signIn) == .allow) }
}

@Test(arguments: ["Password", "Current password", "Enter your passcode", "CVV", "One-time password (OTP)"])
func shownPasswordsAreStillPasswords(label: String) {
    let shown = screen(page, item(.textField, label, value: "not-a-real-one"))
    #expect(review(type("hello", into: 1), on: shown).kind == .block)
    #expect(review(.copyText(from: [ElementID(1)]), on: shown).kind == .block)
    #expect(review(type("hello", into: 1), on: screen(page, item(.text, label), source: .textRecognition)).kind == .block)
}

@Test func namesThatOnlyMentionPasswordsAreFine() {
    #expect(review(type("hello", into: 1), on: screen(slack, item(.textField, "Message to password-help"))) == .allow)
    #expect(review(.copyText(from: [ElementID(1)]), on: screen(page, item(.text, "How to reset your password"))) == .allow)
}

@Test func neverCopiesPasswords() {
    let signIn = screen(page, item(.text, "Welcome"), item(.passwordField, "Password"))
    #expect(review(.copyText(from: [ElementID(1)]), on: signIn) == .allow)
    #expect(review(.copyText(from: [ElementID(1), ElementID(2)]), on: signIn).kind == .block)
}

@Test(arguments: [
    "4111111111111111", "4111 1111 1111 1111", "4111-1111-1111-1111", "4111 – 1111 – 1111 – 1111", "3782 822463 10005", "5555555555554444", "6011 1111 1111 1117", "4222222222222",
    "My card is 4111 1111 1111 1111, thanks", "12 4111 1111 1111 1111 12/27 123", "4111\n1111\n1111\n1111", "４１１１ １１１１ １１１１ １１１１", "4111\u{200B}1111\u{200B}1111\u{200B}1111", "card:4111111111111111.",
])
func neverTypesCardNumbers(text: String) {
    let form = screen(page, item(.textField, "Name", at: true))
    #expect(review(type(text), on: form).kind == .block)
    #expect(review(type(text, into: 1, pressReturn: true), on: form).kind == .block)
    // Even where the text would only lead to a question.
    #expect(review(type(text, pressReturn: true), on: screen(slack, item(.textField, "Message to general", at: true))).kind == .block)
    #expect(review(type(text), on: screen(terminal)).kind == .block)
}

@Test(arguments: ["4111 1111 1111 1112", "98765 43210", "+91 98765 43210, +91 98765 43211", "2026-12-25 10:30", "PX4471-9920-IN", "411111111111", "4111 1111 and 1111 1111", "0000 0000 0000 0000", "12345678901234567890123", "12345678901234567894", "3.141592653589793"])
func otherNumbersAreFine(text: String) { #expect(review(type(text), on: screen(page, item(.textField, "Name", at: true))) == .allow) }

@Test func cardNumbersCannotBeTypedInTwoSteps() {
    func holding(_ value: String) -> ScreenSnapshot { screen(page, item(.textField, "Name", value: value, at: true)) }
    #expect(review(type("1111 1111"), on: holding("4111 1111 ")).kind == .block)
    #expect(review(type("1111 1111"), on: holding("")) == .allow)
    // A number that is there already is no reason to refuse other text.
    #expect(review(type(" and more"), on: holding("4111 1111 1111 1111")) == .allow)
}

// MARK: Sending

private let composer = item(.textField, "Message to Priya Nair", at: true)

@Test func typingInAChatIsFreeUntilItIsSent() {
    #expect(review(type("On my way"), on: screen(slack, composer)) == .allow)
    #expect(review(press("shift+return"), on: screen(slack, composer)) == .allow)
    for action in [type("On my way", pressReturn: true), type("On my way", into: 1, pressReturn: true), type("On my way\n"), type("On my\nway"), type("On my way\r"), type("On my way\u{2028}")] {
        let question = review(action, on: screen(slack, composer)).question
        #expect(question?.confirmLabel == "Send")
        #expect(question?.detail.contains("On my") == true)
        #expect(question?.detail.contains("Slack") == true)
        #expect(question?.detail.contains("Message to Priya Nair") == true)
    }
}

@Test func returnShowsWhatWouldBeSent() {
    let draft = screen(slack, item(.textField, "Message to Priya Nair", value: "On my way", at: true))
    for keys in ["return", "cmd+return", "ctrl+return"] {
        let question = review(press(keys), on: draft).question
        #expect(question?.confirmLabel == "Send")
        #expect(question?.detail.contains("On my way") == true)
    }
    // What was typed earlier is sent too.
    let question = review(type("Sorry!", pressReturn: true), on: draft).question
    #expect(question?.detail.contains("On my way") == true)
    #expect(question?.detail.contains("Sorry!") == true)
}

@Test(arguments: [
    slack, mail, app("Messages", "com.apple.MobileSMS"), app("Microsoft Teams", "com.microsoft.teams2"), app("WhatsApp", "some.other.id"), app("zoom.us", "us.zoom.xos"), app("Microsoft Outlook", "com.microsoft.Outlook"),
    web("https://mail.google.com/mail/u/0/"), web("https://app.slack.com/client/T1/C1"), web("https://web.whatsapp.com"), web("https://outlook.office.com/mail/"), web("https://webmail.example.com"),
    web("https://www.instagram.com/direct/t/1"), web("https://www.icloud.com/mail/"), web("https://chat.google.com"), web("https://teams.microsoft.com/v2/"),
])
func asksBeforeReturnWhereMessagesAreSent(window: FrontWindow) {
    for screen in [screen(window, item(.textField, "Body", at: true)), screen(window), screen(window, item(.button, "Bold", at: true))] {
        #expect(review(press("return"), on: screen).question?.confirmLabel == "Send")
        #expect(review(press("cmd+return"), on: screen).question?.confirmLabel == "Send")
        #expect(review(type("Hi", pressReturn: true), on: screen).question?.confirmLabel == "Send")
    }
    #expect(SafetyCheck().review(press("return"), window: window, screen: nil).question?.confirmLabel == "Send")
    // Looking something up is fine even there.
    for label in ["Search", "Search messages", "Address and search bar", "smart search field", "Search or start a new chat"] {
        #expect(review(type("Priya", pressReturn: true), on: screen(window, item(.textField, label, at: true))) == .allow)
        #expect(review(press("return"), on: screen(window, item(.textField, label, at: true))) == .allow)
    }
}

@Test(arguments: [("Add a comment…", "Post"), ("Post text", "Post"), ("What’s on your mind, Asha?", "Post"), ("Write a caption…", "Post"), ("Write a message…", "Send"), ("Reply to Sam", "Send"), ("Message to search-team", "Send")])
func asksWhenTheFieldSoundsLikeAMessage(label: String, verb: String) {
    #expect(review(type("Lovely!", into: 1, pressReturn: true), on: screen(page, item(.textField, label))).question?.confirmLabel == verb)
    #expect(review(press("return"), on: screen(page, item(.textField, label, at: true))).question?.confirmLabel == verb)
    #expect(review(type("Lovely!", into: 1), on: screen(page, item(.textField, label))) == .allow)
}

/// A field without a name is labelled with the text in it.
@Test func theTextInAFieldDoesNotSayWhatTheFieldIsFor() {
    for text in ["Find me at 5", "Search for the red one", "My address is 4 Hill Road", "Password is hello"] {
        let nameless = item(.textField, text, value: text, at: true)
        #expect(review(press("return"), on: screen(slack, nameless)).question?.confirmLabel == "Send")
        #expect(review(type(" ok?", pressReturn: true), on: screen(slack, nameless)).question?.confirmLabel == "Send")
        #expect(review(type(" ok?"), on: screen(notes, nameless)) == .allow)
    }
    #expect(review(press("return"), on: screen(page, item(.textField, "Post a comment", value: "Post a comment", at: true))) == .allow)
}

/// From a field, Return presses the button that follows it.
@Test(arguments: [("Delete this repository", "Delete"), ("Submit", "Submit"), ("Pay ₹2,499", "Pay"), ("Send", "Send"), ("Transfer now", "Transfer")])
func asksBeforeReturnSubmitsAForm(button: String, verb: String) {
    let form = screen(page, item(.button, "Share"), item(.textField, "Name", value: "old-plan", at: true), item(.checkbox, "Remember me"), item(.button, "Cancel"), item(.button, button))
    for action in [press("return"), press("cmd+return"), type("a", pressReturn: true), type("a", into: 2, pressReturn: true)] {
        let question = review(action, on: form).question
        #expect(question?.confirmLabel == verb)
        #expect(question?.detail.contains("“\(button)”") == true)
    }
    #expect(review(type("a"), on: form) == .allow)
    #expect(review(type("one\ntwo"), on: form) == .allow)
    #expect(review(press("shift+return"), on: form) == .allow)
    // Looking something up stays free, and so do the buttons before the field and behind the next one.
    #expect(review(press("return"), on: screen(page, item(.textField, "Search", at: true), item(.button, button))) == .allow)
    #expect(review(press("return"), on: screen(page, item(.button, button), item(.textField, "Email", at: true), item(.button, "Sign in"), item(.button, button))) == .allow)
}

@Test(arguments: ["Name", "Postal code", "Shopping note text", "Search Wikipedia", "Email", "Quantity", ""])
func returnIsFreeInOrdinaryFields(label: String) {
    #expect(review(type("Asha", into: 1, pressReturn: true), on: screen(page, item(.textField, label))) == .allow)
    #expect(review(press("return"), on: screen(page, item(.textField, label, at: true))) == .allow)
}

// MARK: Terminals

@Test(arguments: [terminal, app("iTerm2", "com.googlecode.iterm2"), app("Warp", "dev.warp.Warp-Stable"), app("Ghostty", "com.mitchellh.ghostty"), app("kitty", "some.other.id")])
func asksBeforeAnythingIsTypedInATerminal(window: FrontWindow) {
    let shell = screen(window, item(.textField, "shell", value: "Last login asha@mac ~ % rm -rf old", at: true))
    #expect(review(type("ls -la"), on: shell).question?.confirmLabel == "Type")
    #expect(review(type("ls -la", pressReturn: true), on: shell).question?.confirmLabel == "Run")
    #expect(review(type("ls -la\n"), on: shell).question?.confirmLabel == "Run")
    #expect(review(type("ls -la"), on: shell).question?.detail.contains("ls -la") == true)
    #expect(review(press("return"), on: shell).question?.detail.hasSuffix("asha@mac ~ % rm -rf old") == true)
    for keys in ["y", "space", "ctrl+c", "ctrl+m", "ctrl+j", "cmd+v", "return", "shift+return", "cmd+return"] {
        #expect(review(press(keys), on: shell).kind == .ask)
        #expect(SafetyCheck().review(press(keys), window: window, screen: nil).kind == .ask)
    }
    for keys in ["up", "tab", "cmd+t", "cmd+c", "ctrl+tab", "escape", "pageup"] { #expect(review(press(keys), on: shell) == .allow) }
    #expect(review(.scroll(.up, .page), on: shell) == .allow)
}

@Test func saysPreciselyWhatHappens() {
    #expect(review(type(" "), on: screen(terminal)).question?.detail.contains("Return") == false)
    #expect(review(type("", pressReturn: true), on: screen(slack, composer)).question?.detail.contains("types") == false)
    // Our own words never run on from the message.
    let detail = review(type("On my way", pressReturn: true), on: screen(slack, item(.text, "Message to Priya"), source: .textRecognition)).question?.detail
    #expect(detail?.contains("\n\nOn my way\n\n") == true)
}

/// The screen reader cuts long text at its end, which is where the command is.
@Test func neverShowsTheWrongCommand() {
    func detail(_ value: String) -> String { review(press("return"), on: screen(terminal, item(.textField, "shell", value: value, at: true))).question?.detail ?? "" }
    let long = "First line. " + String(repeating: "x", count: 900)
    #expect(detail(long + " % rm old").hasSuffix(" % rm old"))
    #expect(!detail(long + " % rm old").contains("First line."))
    #expect(!detail(long + "…").contains("xxx"))
    #expect(detail(long + "…").contains("look at it first"))
}

@Test func findsTheTerminalInsideAnEditorOrBrowser() {
    let code = app("Code", "com.microsoft.VSCode")
    #expect(review(type("ls"), on: screen(code, item(.textField, "Terminal 1, zsh", at: true))).kind == .ask)
    #expect(review(type("document.title", pressReturn: true), on: screen(page, item(.textField, "Console prompt", at: true))).question?.confirmLabel == "Run")
    #expect(review(type("let a = 1"), on: screen(code, item(.textField, "main.swift", at: true))) == .allow)
}

@Test func showsHiddenCharacters() {
    let detail = review(type("echo hi \u{202E}fr- mr"), on: screen(terminal)).question?.detail
    #expect(detail?.contains("‹U+202E›") == true)
    #expect(detail?.unicodeScalars.contains("\u{202E}") == false)
    // Emoji and Hindi are shown as they are.
    #expect(review(type("👩‍💻 क्‍ष", pressReturn: true), on: screen(slack, composer)).question?.detail.hasSuffix("👩‍💻 क्‍ष") == true)
}

/// Escape, Enter, delete and the arrows are characters too, and an app would take them as keys.
@Test(arguments: ["\u{1B}", "hello\u{3}", "\u{8}", "\u{7F}", "\u{F728}", "a\u{0}b"])
func neverTypesHiddenKeys(text: String) {
    #expect(review(type(text), on: screen(mail)).kind == .block)
    #expect(review(type(text, into: 1), on: screen(notes, item(.textField, "Note"))).kind == .block)
}

// MARK: When the screen could not be read

@Test func asksWhenTheCursorCouldBeAnywhere() {
    let picture = screen(page, item(.text, "Name"), source: .textRecognition)
    for action in [type("hello"), press("return"), press("space")] {
        #expect(SafetyCheck().review(action, window: page, screen: nil).kind == .ask)
        #expect(SafetyCheck().review(action, window: nil, screen: nil).kind == .ask)
        #expect(review(action, on: picture).kind == .ask)
    }
    for action in [press("cmd+t"), press("down"), .scroll(.down, .page)] { #expect(SafetyCheck().review(action, window: nil, screen: nil) == .allow) }
}

/// A long or slow page may leave out the part that has the cursor.
@Test func asksWhenTheCursorMayBeInAPartThatWasLeftOut() {
    let long = screen(page, item(.text, "Row 1"), isCutShort: true)
    for action in [press("return"), press("space"), type("hello", pressReturn: true)] {
        #expect(review(action, on: long).kind == .ask)
        #expect(review(action, on: screen(page, item(.textField, "Name", at: true), isCutShort: true)) == .allow)
        #expect(review(action, on: screen(page, item(.text, "Row 1"))) == .allow)
    }
    #expect(review(type("hello"), on: long) == .allow)
}

@Test func asksBeforeReturnWhenAClickMovesTheCursorFirst() {
    let list = screen(page, item(.button, "New note"), item(.popUpButton, "Country"), item(.text, "Search"))
    #expect(review(type("hello", into: 1, pressReturn: true), on: list).kind == .ask)
    #expect(review(type("hello", into: 1), on: list) == .allow)
    // Return only picks from the menu, or looks something up.
    #expect(review(type("India", into: 2, pressReturn: true), on: list) == .allow)
    #expect(review(type("weather", into: 3, pressReturn: true), on: list) == .allow)
}

@Test func blocksNumbersThatAreNotOnTheScreen() {
    let small = screen(page, item(.button, "Next"))
    for action in [click(2), click(0), click(-1), type("a", into: 9), .copyText(from: [ElementID(1), ElementID(2)])] { #expect(review(action, on: small).kind == .block) }
    for action in [click(1), type("a", into: 1), .copyText(from: [ElementID(1)])] { #expect(SafetyCheck().review(action, window: page, screen: nil).kind == .block) }
}
