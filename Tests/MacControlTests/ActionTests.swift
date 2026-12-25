import Core
import CoreGraphics
import Foundation
@testable import MacControl
import Testing

/// Reads the screen and gives back what is needed to act on it.
private func ready(_ machine: FakeMachine) async throws -> (mac: Mac, screen: ScreenSnapshot) {
    let mac = Mac(machine: machine)
    return (mac, try await mac.readScreen())
}

private func field(_ title: String, _ frame: CGRect, _ facts: Facts = [:]) -> FakeElement {
    FakeElement("AXTextField", frame, facts.merging([.title: title, .value: ""]) { old, _ in old })
}

/// Lets the app say where its cursor is.
private func letCursorMove(between fields: [FakeElement], in machine: FakeMachine) {
    for field in fields {
        field.whenActedOn = { [root = machine.root] in root.facts[.focusedElement] = field }
    }
}

private let one = ElementID(1), two = ElementID(2)

// MARK: Which screen, which app

@Test func onlyTheLatestSnapshotCounts() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80))))
    let (mac, old) = try await ready(machine)
    let new = try await mac.readScreen()
    for action in [Action.click(one), .scroll(.down, .page)] {
        await #expect(throws: MacError.screenIsOld) { try await mac.perform(action, window: old.window, screen: old) }
    }
    await #expect(throws: MacError.screenIsOld) { try await mac.perform(.click(one), window: nil, screen: nil) }
    #expect(machine.log.isEmpty && machine.root.everything.allSatisfy { $0.done.isEmpty })
    _ = try await mac.perform(.click(one), window: new.window, screen: new)
    await #expect(throws: MacError.elementGone) { try await mac.perform(.click(two), window: new.window, screen: new) }

    // The app was quit and opened again.
    machine.front?.pid = 99
    await #expect(throws: MacError.elementGone) { try await mac.perform(.click(one), window: new.window, screen: new) }
}

@Test func nothingIsDoneInAnotherApp() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80))))
    let (mac, screen) = try await ready(machine)
    machine.front = safari
    let actions: [Action] = [.click(one), .type("a", into: nil, pressReturn: true), .press(KeyCombo("cmd+t")!), .scroll(.down, .page), .copyText(from: [one])]
    for action in actions {
        await #expect(throws: MacError.frontAppChanged(expected: "Notes", found: "Safari")) { try await mac.perform(action, window: screen.window, screen: screen) }
    }
    #expect(machine.log.isEmpty && machine.root.everything.allSatisfy { $0.done.isEmpty })
}

@Test func nothingIsDoneWithoutPermission() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80)), text("Text", at(0, 40, 80))))
    let (mac, screen) = try await ready(machine)
    machine.isAllowed = false
    for action in [Action.click(one), .click(two), .type("a", into: nil, pressReturn: false), .press(KeyCombo("cmd+t")!), .scroll(.down, .end)] {
        await #expect(throws: MacError.controlNotAllowed) { try await mac.perform(action, window: screen.window, screen: screen) }
    }
    #expect(machine.log.isEmpty && machine.root.everything.allSatisfy { $0.done.isEmpty })
}

// MARK: Clicking

@Test func aButtonIsPressedAndTextIsClicked() async throws {
    let new = button("New", at(0, 0, 80))
    let machine = FakeMachine(notes, app(new, text("Row", at(100, 100, 80))))
    let (mac, screen) = try await ready(machine)
    _ = try await mac.perform(.click(one), window: screen.window, screen: screen)
    #expect(new.done == ["AXPress"] && machine.log.isEmpty)
    _ = try await mac.perform(.click(two), window: screen.window, screen: screen)
    #expect(machine.log == ["move 140,110", "click 140,110"])
}

@Test func whatChangedSinceItWasReadIsNotClicked() async throws {
    let cancel = button("Cancel", at(0, 0, 80))
    let machine = FakeMachine(notes, app(cancel))
    let (mac, screen) = try await ready(machine)
    func click() async throws { _ = try await mac.perform(.click(one), window: screen.window, screen: screen) }

    cancel.facts[.title] = "Send"
    await #expect(throws: MacError.screenIsOld) { try await click() }
    cancel.facts[.title] = "Cancel"
    cancel.facts[.enabled] = false
    await #expect(throws: MacError.failed("“Cancel” can't be used right now.")) { try await click() }
    cancel.problem = .elementGone
    await #expect(throws: MacError.elementGone) { try await click() }
    #expect(cancel.done.isEmpty && machine.log.isEmpty)
}

@Test func aRowThatNowHoldsSomethingElseIsNotClicked() async throws {
    let row = text("Groceries", at(100, 100, 80))
    let machine = FakeMachine(notes, app(row))
    let (mac, screen) = try await ready(machine)
    row.facts[.value] = "Bank details"
    await #expect(throws: MacError.screenIsOld) { try await mac.perform(.click(one), window: screen.window, screen: screen) }
    #expect(machine.log.isEmpty)
}

@Test func whatIsBehindASheetIsNotClicked() async throws {
    let machine = FakeMachine(notes, app(button("Delete", at(0, 0, 80)), FakeElement("AXSheet", at(300, 0, 300, 200), [button("OK", at(400, 100, 80))])))
    let (mac, screen) = try await ready(machine)
    #expect(screen.elements.map(\.label) == ["OK", "Delete"])
    await #expect(throws: MacError.self) { try await mac.perform(.click(two), window: screen.window, screen: screen) }
    #expect(machine.root.everything.allSatisfy { $0.done.isEmpty })
}

@Test func aClickIsHeldBackIfAnotherAppComesUpUnderThePointer() async throws {
    let machine = FakeMachine(notes, app(text("Row", at(100, 100, 80))))
    let (mac, screen) = try await ready(machine)
    machine.whenSending = { [unowned machine] in machine.front = safari }
    await #expect(throws: MacError.frontAppChanged(expected: "Notes", found: "Safari")) { try await mac.perform(.click(one), window: screen.window, screen: screen) }
    #expect(machine.log == ["move 140,110"])
}

@Test func whatWasScrolledAwayIsBroughtBackFirst() async throws {
    let row = FakeElement("AXStaticText", at(0, 100, 80), [.value: "Row"], actions: ["AXScrollToVisible"])
    let machine = FakeMachine(notes, app(row))
    let (mac, screen) = try await ready(machine)
    row.facts[.position] = CGPoint(x: 0, y: 2000)
    // It glides there.
    machine.whenWaiting = { time in
        guard !row.done.isEmpty, case let y = (row.facts[.position] as! CGPoint).y, y > 300 else { return }
        row.facts[.position] = CGPoint(x: 0, y: max(300, y - 500))
    }
    _ = try await mac.perform(.click(one), window: screen.window, screen: screen)
    #expect(row.done == ["AXScrollToVisible"] && machine.log.last == "click 40,310")

    machine.whenWaiting = { _ in }
    row.facts[.position] = CGPoint(x: 0, y: 2000)
    await #expect(throws: MacError.self) { try await mac.perform(.click(one), window: screen.window, screen: screen) }
    #expect(machine.log.count == 2)
}

@Test func aClickNeverLandsOnTheAppsOwnPanel() async throws {
    let machine = FakeMachine(notes, app(text("Row", at(400, 700, 80))))
    let (mac, screen) = try await ready(machine)
    func click() async throws -> [String] {
        machine.log = []
        _ = try await mac.perform(.click(one), window: screen.window, screen: screen)
        return machine.log
    }
    // One end sticks out.
    machine.panel = at(420, 650, 400, 100)
    #expect(try await click() == ["move 408,710", "click 408,710"])

    // The panel lies over all of it.
    machine.panel = at(300, 650, 400, 100)
    #expect(try await click() == ["panel lets clicks through", "move 440,710", "click 440,710", "panel takes clicks"])

    // The panel grows just before the click.
    machine.panel = .null
    machine.whenSending = { [unowned machine] in machine.panel = at(300, 650, 400, 100) }
    #expect(try await click() == ["move 440,710", "panel lets clicks through", "click 440,710", "panel takes clicks"])
}

@Test func thePanelTakesClicksAgainWhenAClickIsStopped() async throws {
    let row = text("Row", at(400, 700, 80))
    let machine = FakeMachine(notes, app(row))
    let (mac, screen) = try await ready(machine)
    machine.panel = at(300, 650, 400, 100)
    // Another app comes to the front while the pointer is on its way.
    machine.whenWaiting = { [unowned machine] _ in machine.front = RunningApp(pid: 77, name: "Other", bundleID: "other") }
    await #expect(throws: MacError.self) { try await mac.perform(.click(one), window: screen.window, screen: screen) }
    #expect(machine.log == ["panel lets clicks through", "move 440,710", "panel takes clicks"])
}

// MARK: Typing

@Test func typingPutsTheCursorInTheField() async throws {
    let search = field("Search", at(0, 0, 200))
    let machine = FakeMachine(notes, app(search))
    letCursorMove(between: [search], in: machine)
    let (mac, screen) = try await ready(machine)
    let long = "A sentence with an emoji 👩‍👩‍👧‍👦 that needs more than one key event.\nThe end"
    _ = try await mac.perform(.type(long, into: one, pressReturn: true), window: screen.window, screen: screen)
    #expect(search.done == ["AXFocused"])
    // Return in a field with one line would send it off.
    #expect(machine.typed == long.replacingOccurrences(of: "\n", with: " "))
    #expect(machine.log.last == "press 36" && machine.log.filter { $0.hasPrefix("press") }.count == 1)
    #expect(machine.log.allSatisfy { $0.utf16.count <= 25 })
}

@Test func aFieldThatIgnoresTheRequestIsClicked() async throws {
    let search = field("Search", at(0, 0, 200))
    let machine = FakeMachine(notes, app(search))
    let (mac, screen) = try await ready(machine)
    search.whenActedOn = { search.facts[.focused] = false }
    machine.whenSending = { [root = machine.root] in (search.facts[.focused], root.facts[.focusedElement]) = (true, search) }
    _ = try await mac.perform(.type("hi", into: one, pressReturn: false), window: screen.window, screen: screen)
    #expect(machine.log == ["move 100,10", "click 100,10", "type hi"])

    search.facts[.focused] = false
    machine.whenSending = {}
    await #expect(throws: MacError.self) { try await mac.perform(.type("hi", into: one, pressReturn: false), window: screen.window, screen: screen) }
    #expect(machine.typed == "hi")
}

@Test func lineBreaksInADocumentDoNotSendAnything() async throws {
    let message = FakeElement("AXTextArea", at(0, 0, 200, 100), [.title: "Message", .focused: true])
    let machine = FakeMachine(notes, app(message))
    machine.root.facts[.focusedElement] = message
    let (mac, screen) = try await ready(machine)
    _ = try await mac.perform(.type("Hi\n\tThere\u{3}", into: nil, pressReturn: false), window: screen.window, screen: screen)
    #expect(machine.log == ["type Hi", "press shift+36", "type  There "])
}

@Test func passwordsAreLeftToThePerson() async throws {
    let name = field("Name", at(0, 0, 200)), secret = field("Secret word", at(0, 40, 200), [.subrole: "AXSecureTextField"])
    // This one can only be told apart by its label.
    let shown = field("", at(0, 80, 200), [.titleElement: text("Password", at(300, 80, 80))])
    let machine = FakeMachine(notes, app(name, secret, shown))
    letCursorMove(between: [name, secret, shown], in: machine)
    let (mac, screen) = try await ready(machine)
    func type(into id: ElementID?) async throws { _ = try await mac.perform(.type("0123456789 0123456789 0123456789", into: id, pressReturn: true), window: screen.window, screen: screen) }

    await #expect(throws: MacError.self) { try await type(into: two) }
    await #expect(throws: MacError.self) { try await type(into: ElementID(3)) }
    // The last one came up after the screen was read.
    for field in [secret, shown, field("New", .zero, [.subrole: "AXSecureTextField"]), field("Your password", .zero)] {
        machine.root.facts[.focusedElement] = field
        await #expect(throws: MacError.self) { try await type(into: nil) }
        await #expect(throws: MacError.self) { try await mac.perform(.press(KeyCombo("a")!), window: screen.window, screen: screen) }
    }
    machine.root.facts[.focusedElement] = nil
    machine.board.isGuarded = true
    await #expect(throws: MacError.self) { try await type(into: nil) }
    #expect(machine.log.isEmpty)

    // The page moves the cursor on after the first piece.
    machine.board.isGuarded = false
    machine.whenSending = { [root = machine.root] in root.facts[.focusedElement] = secret }
    await #expect(throws: MacError.self) { try await type(into: one) }
    #expect(machine.log == ["type 0123456789 012345678"])
}

@Test func typingStopsWhenAnotherAppComesToTheFront() async throws {
    let machine = FakeMachine(notes, app(field("Search", at(0, 0, 200))))
    let (mac, screen) = try await ready(machine)
    machine.whenSending = { [unowned machine] in if machine.log.count == 1 { machine.front = safari } }
    let long = String(repeating: "abcdefghij", count: 10)
    await #expect(throws: MacError.frontAppChanged(expected: "Notes", found: "Safari")) {
        try await mac.perform(.type(long, into: nil, pressReturn: true), window: screen.window, screen: screen)
    }
    #expect(machine.log.count == 2)
}

@Test func stoppingStopsInTheMiddleOfTyping() async throws {
    let machine = FakeMachine(notes, app(field("Search", at(0, 0, 200))))
    let (mac, screen) = try await ready(machine)
    let typing = Task {
        try await mac.perform(.type(String(repeating: "abcdefghij", count: 10), into: nil, pressReturn: true), window: screen.window, screen: screen)
    }
    machine.whenSending = { [unowned machine] in if machine.log.count == 1 { typing.cancel() } }
    await #expect(throws: CancellationError.self) { try await typing.value }
    #expect(machine.log.count == 2)
    await #expect(throws: CancellationError.self) {
        try await Task { withUnsafeCurrentTask { $0?.cancel() }; return try await mac.perform(.scroll(.down, .page), window: nil, screen: nil) }.value
    }
    #expect(machine.log.count == 2)
}

@Test func keysWaitUntilThePanelLetsGoOfTheKeyboard() async throws {
    let machine = FakeMachine(notes, app())
    let mac = Mac(machine: machine)
    machine.board.belongsToPanel = true
    machine.whenWaiting = { [unowned machine] in if $0 > .milliseconds(200) { machine.board.belongsToPanel = false } }
    _ = try await mac.perform(.press(KeyCombo("cmd+c")!), window: nil, screen: nil)
    #expect(machine.log == ["press command+8"] && machine.passed > .milliseconds(200))

    machine.board.belongsToPanel = true
    machine.whenWaiting = { _ in }
    await #expect(throws: MacError.self) { try await mac.perform(.press(KeyCombo("cmd+c")!), window: nil, screen: nil) }
    #expect(machine.log.count == 1)
}

@Test func aKeyThatDoesNotExistIsReported() async {
    let machine = FakeMachine(notes, app())
    await #expect(throws: MacError.self) { try await Mac(machine: machine).perform(.press(KeyCombo("cmd+ß")!), window: nil, screen: nil) }
    #expect(machine.log.isEmpty)
}

// MARK: Scrolling

@Test func scrollingHappensInTheMainAreaAndPutsThePointerBack() async throws {
    let list = FakeElement("AXScrollArea", at(200, 100, 800, 600), [text("Row", at(200, 100, 100))])
    let machine = FakeMachine(notes, app(group(at(0, 0, 200, 800)), list))
    let mac = Mac(machine: machine)
    _ = try await mac.perform(.scroll(.down, .page), window: nil, screen: nil)
    #expect(machine.log == ["move 600,400", "scroll -510,0", "move 7,7"])

    func steps(_ direction: ScrollDirection, _ amount: ScrollAmount) async throws -> [String] {
        machine.log = []
        _ = try await mac.perform(.scroll(direction, amount), window: nil, screen: nil)
        return machine.log.filter { $0.hasPrefix("scroll") }
    }
    #expect(try await steps(.up, .little) == ["scroll 120,0"])
    #expect(try await steps(.right, .page) == ["scroll 0,-680"])
    #expect(try await steps(.left, .little) == ["scroll 0,120"])
    #expect(try await steps(.down, .end).count > 1)

    machine.panel = at(300, 100, 600, 350)
    #expect(try await steps(.down, .page).count == 1)
    #expect(machine.log.first == "move 600,580")
    machine.panel = at(0, 0, 1000, 800)
    await #expect(throws: MacError.self) { try await steps(.down, .page) }
    #expect(machine.log.isEmpty)
}

// MARK: Copying

@Test func copyingTakesTheWholeText() async throws {
    let long = String(repeating: "word ", count: 500) + "end"
    let machine = FakeMachine(safari, app(web(
        group(at(0, 0, 500), text("Read ", at(0, 0, 40)), FakeElement("AXLink", at(40, 0, 60), [text("the terms", at(40, 0, 60))]), text(" first.", at(100, 0, 50))),
        group(at(0, 100, 500), text(long, at(0, 100, 500, 40))),
        FakeElement("AXTextField", at(0, 200, 200), [.subrole: "AXSecureTextField", .title: "Password", .value: "hunter2"]),
        FakeElement("AXTextField", at(0, 240, 200), [.titleElement: text("Password", at(300, 240, 80)), .value: "hunter2"]))))
    machine.root.children[0].facts[.document] = "https://example.com"
    let (mac, screen) = try await ready(machine)
    #expect(screen.elements.map(\.role) == [.text, .link, .text, .passwordField, .passwordField])
    #expect(screen.elements[2].label.count < long.count)
    _ = try await mac.perform(.copyText(from: [one, two, ElementID(3)]), window: screen.window, screen: screen)
    #expect(machine.log == ["copy Read the terms first.\nthe terms\n" + long])

    for id in [4, 5] {
        await #expect(throws: MacError.self) { try await mac.perform(.copyText(from: [ElementID(id)]), window: screen.window, screen: screen) }
    }
    machine.root.everything.first { $0.facts[.value] as? String == long }?.problem = .elementGone
    await #expect(throws: MacError.elementGone) { try await mac.perform(.copyText(from: [ElementID(3)]), window: screen.window, screen: screen) }
    #expect(machine.log.count == 1)
    #expect(machine.root.everything.suffix(2).allSatisfy { !$0.asked.contains(.value) })
}

// MARK: Opening

@Test func anAppIsOpenOnceItIsInFront() async throws {
    let machine = FakeMachine(notes, app())
    machine.choices = [AppChoice(names: ["Google Chrome"], url: URL(filePath: "/Applications/Google Chrome.app"))]
    machine.whenWaiting = { [unowned machine] in if $0 > .seconds(1) { machine.front = RunningApp(pid: 9, name: "Google Chrome", bundleID: "opened") } }
    let mac = Mac(machine: machine)
    // Moving away from the window that was in front is the point, so that is not an error.
    #expect(try await mac.perform(.openApp("chrome"), window: FrontWindow(app: safari.identity), screen: nil) == "Google Chrome is open")
    #expect(machine.log == ["open Google Chrome.app"] && machine.passed > .seconds(1))
    await #expect(throws: MacError.appNotFound("Instagram")) { try await mac.perform(.openApp("Instagram"), window: nil, screen: nil) }

    machine.whenWaiting = { _ in }
    machine.front = notes
    await #expect(throws: MacError.self) { try await mac.perform(.openApp("chrome"), window: nil, screen: nil) }
    #expect(machine.passed < .seconds(13))
}

@Test func pagesOpenInTheBrowserInFront() async throws {
    let machine = FakeMachine(safari, app())
    let mac = Mac(machine: machine)
    let page = Action.openURL(URL(string: "https://example.com/a")!)
    #expect(try await mac.perform(page, window: nil, screen: nil) == "Opened example.com")
    machine.front = notes
    _ = try await mac.perform(page, window: nil, screen: nil)
    machine.front = RunningApp(pid: 5, name: "Mail site", bundleID: "com.google.Chrome.app.abc", url: URL(filePath: "/nowhere/Mail site.app"))
    _ = try await mac.perform(page, window: nil, screen: nil)
    #expect(machine.log == ["open https://example.com/a in Safari.app", "open https://example.com/a in default browser", "open https://example.com/a in default browser"])
    await #expect(throws: MacError.self) { try await mac.perform(.openURL(URL(string: "file:///etc/passwd")!), window: nil, screen: nil) }
    #expect(machine.log.count == 3)
}
