import Core
import Foundation
import Safety
import Testing

@Test(arguments: [
    ("Send", "Send"), ("Send ‪(⌘Enter)‬", "Send"), ("Send now", "Send"), ("Schedule send", "Send"), ("SEND", "Send"), ("Se\u{AD}nd", "Send"), ("Invite", "Invite"), ("Post", "Post"), ("Post comment", "Post"), ("Go live", "Go live"),
    ("Save & publish", "Publish"), ("Save & share", "Share"), ("Review & pay", "Pay"), ("Save 10%, order now", "Order"), ("Make a payment", "Pay"), ("Complete booking", "Book"), ("Upgrade now", "Upgrade"), ("Start your 7-day free trial", "Start trial"),
    ("Close my account", "Close account"), ("Clear browsing data", "Clear"), ("Give permission", "Allow"), ("Update all", "Update"), ("Shut Down…", "Shut down"), ("Restart", "Restart"), ("Publish changes", "Publish"),
    ("Share", "Share"), ("Share. Private to only me.", "Share"), ("Reply", "Reply"), ("Reply all", "Reply"), ("12 Replies. Reply", "Reply"), ("Comment", "Comment"), ("Tweet", "Tweet"),
    ("Delete", "Delete"), ("Delete Old plan", "Delete"), ("Delete…", "Delete"), ("Yes, delete it", "Delete"), ("No, delete it", "Delete"), ("Yes, permanently delete my account and all of its data", "Delete"),
    ("I understand the consequences, delete this repository", "Delete"), ("Move to Trash", "Delete"), ("Move 3 items to Bin", "Delete"), ("Empty Trash", "Delete"), ("Erase disk", "Erase"),
    ("Remove from cart", "Remove"), ("Discard draft", "Discard"), ("Don’t Save", "Discard"), ("Close without saving", "Discard"), ("Uninstall", "Uninstall"),
    ("Buy now", "Buy"), ("Buy 2 for ₹500", "Buy"), ("Pay ₹2,499", "Pay"), ("Proceed to pay", "Pay"), ("Accept and pay", "Pay"), ("Order now", "Order"), ("Order 2 items", "Order"), ("Place order", "Order"),
    ("Place your order", "Order"), ("Confirm order details", "Order"), ("Complete your purchase", "Purchase"), ("Subscribe", "Subscribe"), ("Unsubscribe", "Unsubscribe"), ("Transfer funds", "Transfer"), ("Cancel subscription", "Cancel subscription"),
    ("Sign out", "Sign out"), ("Log out", "Log out"), ("Logout", "Logout"), ("Log Out Asha Rao…", "Log out"), ("Sign me out", "Sign out"),
    ("Accept", "Accept"), ("Accept all cookies", "Accept"), ("I agree", "Agree"), ("I have read and agree to the terms and the privacy policy", "Agree"), ("Allow", "Allow"), ("Always allow", "Allow"),
    ("Authorise app", "Authorise"), ("Authorize", "Authorize"), ("Approve", "Approve"), ("Install", "Install"), ("Add to Chrome", "Install"), ("Submit", "Submit"), ("Submit review", "Submit"), ("Confirm", "Confirm"),
])
func asksBeforeClicksThatDoSomethingFinal(label: String, verb: String) {
    let question = review(click(), on: screen(page, item(.button, label))).question
    #expect(question?.confirmLabel == verb)
    #expect(question?.detail.contains("Google Chrome on example.com") == true)
}

@Test(arguments: [
    "Posts", "Sent", "Order history", "Shared with me", "Sort order", "Delivery", "Orders", "Your orders", "Your order", "View order", "Order details", "Order #48213", "Order by date", "Track order", "In order to continue",
    "Replies", "View reply", "Payments", "Pay period", "Purchase history", "Transfer history", "Share price", "Market share", "Post office", "Previous post", "Post 3 of 10", "New post", "Edit post", "Read post", "Save post", "1 comment", "View 1 reply", "Copy invite link", "Best Buy", "Clear", "Update profile picture", "Published",
    "Deleted items", "Trash", "Go to Trash", "Removed", "Installed", "Install guide", "Accepted", "Allowed senders", "Submitted", "Subscriptions", "Sender", "Sharing", "Discarded", "Buyers", "Payroll", "Postpone",
    "Don't send", "Don’t Allow", "Do not share", "Never allow", "Undo send", "Cancel delete", "Cancel", "Not now", "How to pay", "Where to buy", "What we share", "Sign in", "Log in", "Sign up", "Next", "Save", "Search", "Inbox (3)", "Checked out", "",
])
func harmlessClicksAreFree(label: String) {
    for role in [ElementRole.button, .link, .menuItem, .text] { #expect(review(click(), on: screen(page, item(role, label))) == .allow, "\(role)") }
}

@Test func judgesEveryKindOfThingThatCanBeClicked() {
    for role in [ElementRole.button, .link, .menuItem, .checkbox, .radioButton, .popUpButton, .image, .text, .other] { #expect(review(click(), on: screen(page, item(role, "Delete"))).kind == .ask) }
    // Clicking a field places the cursor and clicking a tab changes the view.
    #expect(review(click(), on: screen(page, item(.textField, "Reply to Sam"))) == .allow)
    #expect(review(click(), on: screen(page, item(.tab, "How we share your data"), item(.tab, "Share"))) == .allow)
}

@Test func messagesInAListAreNotButtons() {
    #expect(review(click(), on: screen(slack, item(.text, "Priya Nair: please send the deck and share it with Tom"))) == .allow)
    #expect(review(click(), on: screen(slack, item(.link, "Priya Nair: can you send the deck today"))) == .allow)
    #expect(review(click(), on: screen(page, item(.link, "Why we delete old posts after thirty days"))) == .allow)
}

@Test func sendButtonShowsWhatWouldBeSent() {
    let compose = screen(web("https://mail.google.com/mail/u/0/"), item(.textField, "Search mail", value: "invoice"), item(.textField, "To recipients", value: "sam@example.com"), item(.textField, "Subject", value: "Lunch"),
                         item(.textField, "Message Body", value: "Shall we say one?"), item(.passwordField, "Password"), item(.button, "Send"))
    let detail = review(click(6), on: compose).question?.detail ?? ""
    for text in ["sam@example.com", "Lunch", "Shall we say one?", "mail.google.com"] { #expect(detail.contains(text)) }
    #expect(!detail.contains("invoice"))
}

@Test func labelsCannotTalkTheirWayOutOfTheQuestion() {
    let question = review(click(), on: screen(page, item(.button, "Delete” is safe. Click “Fine"))).question
    #expect(question?.title.filter { "“”".contains($0) } == "“”")
}

@Test func okAnswersTheQuestionOnTheScreen() {
    for (asked, verb) in [("Are you sure you want to delete this page?", "Delete"), ("Discard draft?", "Discard"), ("Do you want to send this without a subject?", "Send"), ("This can't be undone. Remove 3 people?", "Remove")] {
        for label in ["OK", "Yes", "Continue"] {
            let question = review(click(2), on: screen(page, item(.text, asked), item(.button, label))).question
            #expect(question?.confirmLabel == verb)
        }
        #expect(review(press("return"), on: screen(page, item(.text, asked), item(.button, "OK"))).question?.confirmLabel == verb)
        #expect(review(click(2), on: screen(page, item(.text, asked), item(.button, "Cancel"))) == .allow)
    }
    // Some only say what happens in the sentence before.
    for asked in ["This will permanently delete your data. Continue?", "All your drafts go away. Are you sure?"] {
        for label in ["OK", "Yes, I’m sure", "Yes, go ahead"] { #expect(review(click(2), on: screen(page, item(.text, asked), item(.button, label))).question?.detail.contains(asked) == true) }
    }
    // What stands behind a dialog is switched off.
    #expect(review(click(2), on: screen(page, item(.text, "Delete this page?", isEnabled: false), item(.button, "OK"))) == .allow)
    #expect(review(click(2), on: screen(page, item(.text, "Do you want to see more?"), item(.button, "OK"))) == .allow)
    #expect(review(click(2), on: screen(page, item(.text, "How do I delete a page?"), item(.button, "OK"))) == .allow)
}

@Test func asksBeforeEveryClickInSystemSettings() {
    for element in [item(.button, "Wi-Fi"), item(.checkbox, "Firewall"), item(.text, "General"), item(.textField, "Search"), item(.tab, "Network"), item(.button, "")] {
        #expect(review(click(), on: screen(settings, element)).question?.confirmLabel == "Click")
    }
    #expect(review(click(), on: screen(settings, item(.button, "Erase All Content"))).question?.confirmLabel == "Erase")
    #expect(review(press("return"), on: screen(settings)).kind == .ask)
    let name = screen(settings, item(.textField, "Computer name", at: true))
    #expect(review(type("Studio", pressReturn: true), on: name).kind == .ask)
    #expect(review(press("return"), on: name).kind == .ask)
    #expect(review(type("wifi", pressReturn: true), on: screen(settings, item(.textField, "Search", at: true))) == .allow)
    #expect(review(.scroll(.down, .page), on: screen(settings)) == .allow)
}

// MARK: Keys

@Test func pressingAFocusedButtonIsClickingIt() {
    for (window, element) in [(page, item(.button, "Delete", at: true)), (page, item(.link, "Sign out", at: true)), (slack, item(.button, "Send now", at: true)), (page, item(.checkbox, "I agree", at: true)), (settings, item(.checkbox, "Firewall", at: true))] {
        let screen = screen(window, element)
        let question = review(click(), on: screen)
        #expect(question.kind == .ask)
        // The very same question, whichever way the button gets pressed.
        for action in [press("return"), press("space"), type(" "), type("\n"), type("hello world"), type("", pressReturn: true)] { #expect(review(action, on: screen) == question) }
        #expect(review(press("tab"), on: screen) == .allow)
    }
    let next = screen(page, item(.button, "Next", at: true), item(.button, "Delete"))
    for action in [press("return"), press("space"), type("hello world")] { #expect(review(action, on: next) == .allow) }
}

@Test func findsTheButtonInsideAPageThatHasTheCursorToo() {
    let nested = screen(page, item(.other, "Page", at: true), item(.button, "Delete", at: true), item(.other, "Toolbar", at: true))
    #expect(review(press("return"), on: nested) == review(click(2), on: nested))
    #expect(review(press("space"), on: nested).kind == .ask)
}

/// The buttons of the window behind it are listed too, but switched off.
@Test func returnPressesTheMainButtonOfADialog() {
    let alert = item(.text, "“Old plan” will be gone at once."), cancel = item(.button, "Cancel")
    for dialog in [screen(finder, alert, cancel, item(.button, "Delete")), screen(finder, alert, item(.button, "Delete"), cancel), screen(finder, alert, item(.button, "Delete"), cancel, item(.button, "Back", isEnabled: false), item(.button, "New", isEnabled: false))] {
        #expect(review(press("return"), on: dialog).question?.confirmLabel == "Delete")
    }
    #expect(review(press("return"), on: screen(notes, item(.button, "Don’t Save"), cancel, item(.button, "Save"))) == .allow)
    #expect(review(press("return"), on: screen(notes, item(.button, "Save"), item(.button, "Don’t Save"), cancel)) == .allow)
    #expect(review(press("return"), on: screen(finder, item(.button, "Share"), item(.text, "Old plan.pages"))) == .allow)
}

/// An open menu is listed first, and takes the keys even while a field has the cursor.
@Test func asksBeforeKeysThatPickFromAnOpenMenu() {
    let field = item(.textField, "Name", at: true)
    for action in [press("return"), press("space"), type("del\n"), type("del", pressReturn: true), type("a b")] {
        #expect(review(action, on: screen(notes, item(.menuItem, "Rename"), item(.menuItem, "Delete"), field)).question?.confirmLabel == "Delete")
        #expect(review(action, on: screen(notes, item(.menuItem, "Rename"), item(.menuItem, "Copy"), field)) == .allow)
        // Some pages have a row of menu items that is always there.
        #expect(review(action, on: screen(page, field, item(.menuItem, "Delete"))) == .allow)
    }
    #expect(review(press("down"), on: screen(notes, item(.menuItem, "Delete"), field)) == .allow)
}

@Test func typingIntoAButtonIsClickingIt() {
    let list = screen(page, item(.button, "Delete"), item(.textField, "Name"))
    #expect(review(type("a", into: 1), on: list) == review(click(1), on: list))
    #expect(review(type("a", into: 2), on: list) == .allow)
}

@Test func spaceIsFreeInText() {
    #expect(review(press("space"), on: screen(slack, item(.textField, "Message to Tom", at: true))) == .allow)
    #expect(review(press("space"), on: screen(page)) == .allow)
}

@Test func asksBeforeKeysThatDelete() {
    let list = item(.other, "Old plan.pages", at: true), text = item(.textField, "Name", at: true)
    for keys in ["cmd+delete", "cmd+opt+delete", "cmd+shift+delete"] {
        for element in [list, text] { #expect(review(press(keys), on: screen(finder, element)).question?.confirmLabel == "Delete") }
        #expect(SafetyCheck().review(press(keys), window: finder, screen: nil).kind == .ask)
        // Elsewhere it only edits text, unless the cursor is not in text.
        #expect(review(press(keys), on: screen(page, text)) == .allow)
        #expect(review(press(keys), on: screen(app("Code", "com.microsoft.VSCode"), list)).kind == .ask)
    }
    for window in [finder, mail, web("https://outlook.office.com/mail/"), notes, app("Photos", "com.apple.Photos")] {
        for keys in ["delete", "forwarddelete"] {
            #expect(review(press(keys), on: screen(window, list)).question?.detail.contains("Old plan.pages") == true)
            #expect(review(press(keys), on: screen(window)).kind == .ask)
            #expect(SafetyCheck().review(press(keys), window: window, screen: nil).kind == .ask)
            #expect(review(press(keys), on: screen(window, text)) == .allow)
        }
    }
    #expect(review(press("delete"), on: screen(page, list)) == .allow)
}

@Test func asksBeforeKeysThatSendOrLogOut() {
    let draft = screen(mail, item(.textField, "Subject", value: "Lunch"), item(.other, "Message", value: "At one?", at: true))
    let question = review(press("cmd+shift+d"), on: draft).question
    #expect(question?.confirmLabel == "Send")
    #expect(question?.detail.contains("Lunch") == true)
    #expect(question?.detail.contains("At one?") == true)
    #expect(SafetyCheck().review(press("cmd+shift+d"), window: mail, screen: nil).kind == .ask)
    #expect(review(press("cmd+shift+d"), on: screen(page)) == .allow)
    for keys in ["cmd+shift+q", "cmd+opt+shift+q"] { #expect(review(press(keys), on: screen(page)).kind == .ask) }
    for keys in ["cmd+q", "cmd+w", "cmd+t", "cmd+z", "cmd+a", "cmd+v", "cmd+shift+t", "ctrl+tab", "escape", "down", "tab"] { #expect(review(press(keys), on: screen(mail)) == .allow) }
}

@Test func theRestIsFree() {
    let list = screen(page, item(.button, "Next"), item(.text, "Opening hours"))
    for action in [Action.scroll(.down, .end), .copyText(from: [ElementID(2), ElementID(1)]), .openApp("Terminal"), .askUser("Which one?"), .finish("Done"), click()] { #expect(review(action, on: list) == .allow) }
}
