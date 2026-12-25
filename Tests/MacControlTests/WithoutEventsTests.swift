import Core
import CoreGraphics
import Foundation
@testable import MacControl
import Testing

// The person allowed only some apps, so macOS drops every key and click. The made-up Mac refuses to send any.

private func ready(_ root: FakeElement) async throws -> (machine: FakeMachine, act: (Action) async throws -> Void) {
    let machine = FakeMachine(notes, root)
    machine.maySendEvents = false
    let mac = Mac(machine: machine)
    let screen = try await mac.readScreen()
    return (machine, { _ = try await mac.perform($0, window: screen.window, screen: screen) })
}

private func field(_ role: String = "AXTextField", _ value: String = "", _ facts: Facts = [:]) -> FakeElement {
    FakeElement(role, at(0, 0, 200), facts.merging([.title: "Field", .value: value]) { old, _ in old })
}

@Test func whatCanNotBeClickedIsSelected() async throws {
    let row = FakeElement("AXRow", at(0, 0, 200), [FakeElement("AXCell", at(0, 0, 200), [text("Groceries", at(0, 0, 100))])])
    let (_, act) = try await ready(app(row, text("Loose", at(0, 100, 100)), button("New", at(0, 200, 100))))
    try await act(.click(ElementID(1)))
    #expect(row.done == ["AXSelected"])
    try await act(.click(ElementID(3)))
    await #expect(throws: MacError.controlNotAllowed) { try await act(.click(ElementID(2))) }

    row.facts[.selected] = false
    row.ignored = [.selected]
    await #expect(throws: MacError.controlNotAllowed) { try await act(.click(ElementID(1))) }
}

@Test func textIsPutInByTheAppItself() async throws {
    let search = field()
    let (machine, act) = try await ready(app(search))
    machine.root.facts[.focusedElement] = search
    try await act(.type("two\nlines", into: ElementID(1), pressReturn: false))
    #expect(search.facts[.value] as? String == "two lines" && search.done == ["AXFocused", "AXSelectedText"])

    // The next best way replaces what is selected and keeps the rest.
    search.ignored = [.selectedText]
    search.facts[.selectedRange] = NSRange(location: 0, length: 3)
    try await act(.type("three", into: nil, pressReturn: false))
    #expect(search.facts[.value] as? String == "three lines")

    // Saying yes is not enough.
    search.ignored = [.selectedText, .value]
    await #expect(throws: MacError.controlNotAllowed) { try await act(.type("more", into: nil, pressReturn: false)) }
    machine.root.facts[.focusedElement] = nil
    await #expect(throws: MacError.controlNotAllowed) { try await act(.type("more", into: nil, pressReturn: false)) }
}

@Test func aDocumentIsNeverReplaced() async throws {
    let document = field("AXTextArea", "Dear all")
    let (machine, act) = try await ready(app(document))
    machine.root.facts[.focusedElement] = document
    document.ignored = [.selectedText]
    await #expect(throws: MacError.controlNotAllowed) { try await act(.type("Hi", into: nil, pressReturn: false)) }
    #expect(document.done == ["AXSelectedText"] && document.facts[.value] as? String == "Dear all")
}

@Test func passwordsStayWithThePersonHereToo() async throws {
    let secret = field("AXTextField", "hunter2", [.subrole: "AXSecureTextField"])
    let (machine, act) = try await ready(app(secret))
    machine.root.facts[.focusedElement] = secret
    for id in [ElementID(1), nil] {
        await #expect(throws: MacError.self) { try await act(.type("a", into: id, pressReturn: false)) }
    }
    #expect(secret.done.isEmpty && !secret.asked.contains(.value))
}

@Test func shortcutsArePickedFromTheMenus() async throws {
    func item(_ character: String, _ modifiers: Int, _ facts: Facts = [:]) -> FakeElement {
        FakeElement("AXMenuItem", .zero, facts.merging([.shortcutCharacter: character, .shortcutModifiers: modifiers]) { $1 }, actions: ["AXPress"])
    }
    let (new, reopen, copy) = (item("T", 0), item("T", 1), item("C", 0, [.enabled: false]))
    let back = FakeElement("AXMenuItem", .zero, [.shortcutKey: 0x7B, .shortcutModifiers: 0], actions: ["AXPress"])
    let more = FakeElement("AXMenuItem", .zero, [FakeElement("AXMenu", .zero, [reopen, back])])
    let search = field()
    let (machine, act) = try await ready(app(search))
    machine.root.facts[.menuBar] = FakeElement("AXMenuBar", .zero, [FakeElement("AXMenuBarItem", .zero, [FakeElement("AXMenu", .zero, [more, copy, new])])])

    for (combo, picked) in [("cmd+t", new), ("cmd+shift+t", reopen), ("cmd+left", back)] {
        try await act(.press(KeyCombo(combo)!))
        #expect(picked.done == ["AXPress"])
    }
    await #expect(throws: MacError.failed("“cmd+c” does nothing in Notes right now.")) { try await act(.press(KeyCombo("cmd+c")!)) }
    for combo in ["cmd+a", "t", "return"] {
        await #expect(throws: MacError.controlNotAllowed) { try await act(.press(KeyCombo(combo)!)) }
    }
    #expect(copy.done.isEmpty && new.done.count == 1)

    machine.root.facts[.focusedElement] = search
    search.possibleActions = ["AXConfirm"]
    try await act(.type("a", into: nil, pressReturn: true))
    #expect(search.done == ["AXSelectedText", "AXConfirm"])
}

@Test func pagesAreTurnedByTheAppItself() async throws {
    let list = FakeElement("AXScrollArea", at(0, 0, 1000, 800), [text("Row", at(0, 0, 100))])
    let (_, act) = try await ready(app(list))
    await #expect(throws: MacError.controlNotAllowed) { try await act(.scroll(.down, .page)) }
    list.possibleActions = ["AXScrollDownByPage", "AXScrollUpByPage"]
    try await act(.scroll(.down, .page))
    #expect(list.done == ["AXScrollDownByPage"])
    try await act(.scroll(.up, .end))
    #expect(list.done.count > 10 && list.done.last == "AXScrollUpByPage")
}
