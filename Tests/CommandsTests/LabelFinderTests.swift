import Commands
import Core
import Foundation
import Testing

private func screen(_ items: (ElementRole, String)..., disabled: Set<Int> = []) -> ScreenSnapshot {
    ScreenSnapshot(window: FrontWindow(app: AppIdentity(name: "Example", bundleID: "com.example.app")), elements: items.enumerated().map { index, item in
        ScreenElement(id: ElementID(index + 1), role: item.0, label: item.1, isEnabled: !disabled.contains(index + 1))
    })
}
private func find(_ name: String, in screen: ScreenSnapshot) -> LabelMatch { LabelFinder().find(name, in: screen) }
private func one(_ number: Int) -> LabelMatch { .one(ElementID(number)) }
private func several(_ numbers: Int...) -> LabelMatch { .several(numbers.map { ElementID($0) }) }

@Test func bestTierDecides() {
    let page = screen((.button, "Don't save"), (.button, "Save as…"), (.button, "Save"), (.link, "Saved posts"))
    #expect(find("save", in: page) == one(3))
    #expect(find("save as", in: page) == one(2))
    #expect(find("as", in: page) == one(2))
    #expect(find("save", in: screen((.button, "Don't save"), (.button, "Save as…"))) == one(2))
    #expect(find("save", in: screen((.button, "Save as…"), (.button, "Save all"), (.button, "Don't save"))) == several(1, 2))
}

@Test func matchesWholeWordsOnly() {
    #expect(find("art", in: screen((.button, "Start"), (.link, "Party"))) == .none)
    #expect(find("send", in: screen((.textField, "Sender"))) == .none)
    #expect(find("art", in: screen((.button, "Start"), (.link, "Modern art"))) == one(2))
}

@Test(arguments: [("dont save", "Don’t Save…"), ("cafe menu", "Café: Menu"), ("log in", "Login"), ("signup", "Sign up"), ("terms and conditions", "Terms & Conditions"), ("INBOX", "Inbox (3)")])
func ignoresCaseAccentsAndPunctuation(name: String, label: String) {
    #expect(find(name, in: screen((.link, "Other"), (.button, label))) == one(2))
}

@Test func prefersThingsThatCanBeClicked() {
    #expect(find("submit", in: screen((.text, "Submit"), (.button, "Submit form"))) == one(2))
    #expect(find("submit", in: screen((.text, "Submit"), (.link, "Home"))) == one(1))
}

@Test func skipsDisabledElements() {
    let page = screen((.button, "Submit"), (.text, "Submit"), disabled: [1])
    #expect(find("submit", in: page) == one(2))
    #expect(find("submit", in: screen((.button, "Submit"), disabled: [1])) == .none)
}

@Test func roleWordsNarrowTheSearch() {
    let page = screen((.link, "Search"), (.textField, "Search"), (.button, "Search"), (.tab, "Search"), (.checkbox, "Search"))
    #expect(find("search", in: page) == several(1, 2, 3, 4, 5))
    #expect(find("search link", in: page) == one(1))
    #expect(find("search field", in: page) == one(2))
    #expect(find("search text box", in: screen((.link, "Search"), (.textField, "Search"))) == one(2))
    #expect(find("search button", in: page) == one(3))
    #expect(find("search tab", in: page) == one(4))
    #expect(find("search check box", in: screen((.link, "Search"), (.checkbox, "Search"))) == one(2))
}

@Test func roleWordsAreIgnoredWhenTheyLeaveNothing() {
    // The page draws a link that looks like a button.
    #expect(find("submit button", in: screen((.link, "Submit"), (.link, "Home"))) == one(1))
    // Here the word is part of the label.
    #expect(find("new tab", in: screen((.button, "New tab"), (.tab, "New arrivals"))) == one(1))
}

@Test func findsNothingForUnknownOrEmptyNames() {
    let page = screen((.button, "Submit"), (.button, ""))
    #expect(find("cancel", in: page) == .none)
    #expect(find("", in: page) == .none)
    #expect(find("…", in: page) == .none)
    #expect(find("button", in: page) == .none)
}
