import Core
import CoreGraphics
import Foundation
@testable import MacControl
import Testing

private func browserWindow(_ address: String?, _ page: FakeElement) -> FakeElement {
    var facts: Facts = [.title: "Page", .subrole: "AXStandardWindow"]
    facts[.document] = address
    return app(window: FakeElement("AXWindow", at(0, 0, 1000, 800), facts, [group(at(0, 0, 1000, 800), page)]))
}

// MARK: The front window

@Test func theFrontWindowIsKnownWithoutReadingIt() async throws {
    let plain = FakeMachine(notes, app(text("Private", at(0, 0, 100))))
    #expect(try await Mac(machine: plain).frontWindow() == FrontWindow(app: notes.identity))
    #expect(plain.root.everything.allSatisfy { $0.asked.isEmpty })

    let page = web(text("Private", at(0, 0, 100)))
    let browser = FakeMachine(chrome, browserWindow("https://example.com/a", page))
    #expect(try await Mac(machine: browser).frontWindow().url == URL(string: "https://example.com/a"))
    #expect(page.asked.isEmpty)
}

@Test func thePageItselfIsAskedForItsAddressIfTheWindowDoesNotKnowIt() async throws {
    let page = web(text("Private", at(400, 400, 200)))
    page.facts[.url] = URL(string: "https://example.com/b")
    let machine = FakeMachine(safari, browserWindow(nil, page))
    #expect(try await Mac(machine: machine).frontWindow().url == URL(string: "https://example.com/b"))
    let asked = Set(machine.root.everything.flatMap(\.asked))
    #expect(asked.isDisjoint(with: [.title, .description, .value, .help]))
    #expect(page.children[0].asked.isEmpty)
}

@Test func missingPermissionAndMissingWindowAreToldApart() async {
    let machine = FakeMachine(chrome, app())
    machine.root.problem = .controlNotAllowed
    let mac = Mac(machine: machine)
    await #expect(throws: MacError.controlNotAllowed) { try await mac.frontWindow() }
    await #expect(throws: MacError.controlNotAllowed) { try await mac.readScreen() }

    machine.root = FakeElement("AXApplication", .zero)
    await #expect(throws: MacError.nothingInFront) { try await mac.readScreen() }
    machine.front = nil
    await #expect(throws: MacError.nothingInFront) { try await mac.frontWindow() }
}

// MARK: Reading

@Test func aSnapshotIsNumberedFromOne() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80)), text("  Two\n lines ", at(0, 40, 80))))
    let screen = try await Mac(machine: machine).readScreen()
    #expect(screen.window == FrontWindow(app: notes.identity) && screen.title == "Window" && screen.source == .accessibility)
    #expect(screen.elements.map(\.id.number) == [1, 2] && screen.elements.map(\.label) == ["New", "Two lines"])
    #expect(screen.element(ElementID(1))?.frame == at(0, 0, 80))
}

@Test func aStillScreenIsReadAtOnce() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80))))
    _ = try await Mac(machine: machine).readScreen()
    #expect(machine.passed < .milliseconds(100))
    // Looking inside is slow, so that happens once.
    #expect(machine.root.children[0].asked.filter { $0 == .children }.count == 1)
}

@Test func aMovingScreenIsReadWhenItStops() async throws {
    let panel = group(at(0, 0, 900, 700), text("Slides in", at(110, 110, 100)))
    let machine = FakeMachine(notes, app(panel))
    machine.whenWaiting = { if $0 < .seconds(1) { panel.facts[.position] = CGPoint(x: 0, y: $0 / .milliseconds(10)) } }
    _ = try await Mac(machine: machine).readScreen()
    #expect(machine.passed > .seconds(1) && machine.passed < .seconds(1.5))

    let restless = FakeMachine(notes, app(panel))
    restless.whenWaiting = { panel.facts[.position] = CGPoint(x: 0, y: $0 / .milliseconds(50)) }
    _ = try await Mac(machine: restless).readScreen()
    #expect(restless.passed >= .seconds(2) && restless.passed < .seconds(2.5))
}

@Test func aPageThatIsStillLoadingIsWaitedFor() async throws {
    let page = web(text("Menu", at(0, 0, 100)))
    page.facts[.loaded] = false
    let machine = FakeMachine(safari, browserWindow("https://example.com", page))
    machine.whenWaiting = { time in
        if time > .milliseconds(300), page.children.count == 1 {
            page.children.append(text("Story", at(400, 400, 100)))
            page.facts[.loaded] = true
        }
    }
    #expect(try await Mac(machine: machine).readScreen().elements.map(\.label) == ["Menu", "Story"])
}

@Test func chromeAndElectronAreAskedForTheirPages() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "MacControlTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let bundle = folder.appending(path: "Chat.app")
    try FileManager.default.createDirectory(at: bundle.appending(path: "Contents/Frameworks/Electron Framework.framework"), withIntermediateDirectories: true)
    let chat = RunningApp(pid: 4, name: "Chat", bundleID: "com.example.chat", url: bundle)

    for (app, pageSwitch) in [(chrome, "AXEnhancedUserInterface"), (chat, "AXManualAccessibility")] {
        let page = web()
        let machine = FakeMachine(app, browserWindow("https://example.com", page))
        machine.whenWaiting = { if $0 > .seconds(3), page.children.isEmpty { page.children = [text("Hello", at(400, 400, 100))] } }
        let mac = Mac(machine: machine)
        #expect(try await mac.readScreen().elements.map(\.label) == ["Hello"])
        _ = try await mac.readScreen()
        #expect(machine.root.done == [pageSwitch])

        // Chrome stops describing its pages when nobody has asked for a while.
        page.children = []
        #expect(try await mac.readScreen().elements.map(\.label) == ["Hello"])
        #expect(machine.root.done == [pageSwitch, pageSwitch])
    }

    let machine = FakeMachine(safari, browserWindow("https://example.com", web()))
    _ = try await Mac(machine: machine).readScreen()
    #expect(machine.root.done.isEmpty && machine.passed < .milliseconds(100))
}

@Test func anAppThatWasJustOpenedGetsTimeForItsFirstWindow() async throws {
    let machine = FakeMachine(notes, app(button("New", at(0, 0, 80))))
    let (window, none) = (machine.root, FakeElement("AXApplication", .zero))
    machine.choices = [AppChoice(names: ["Notes"], url: notes.url!)]
    machine.root = none
    machine.whenWaiting = { [unowned machine] in if $0 > .seconds(6) { machine.root = window } }
    let mac = Mac(machine: machine)
    // Without an app being opened, there is nothing to wait for.
    await #expect(throws: MacError.nothingInFront) { try await mac.readScreen() }
    #expect(machine.passed < .milliseconds(100))

    machine.front = RunningApp(pid: 9, name: "Notes", bundleID: "opened")
    _ = try await mac.perform(.openApp("notes"), window: nil, screen: nil)
    #expect(try await mac.readScreen().elements.map(\.label) == ["New"])
}

@Test func afterAnActionTheScreenGetsAMomentToChange() async throws {
    let open = button("Open", at(0, 0, 80))
    let machine = FakeMachine(notes, app(open))
    let mac = Mac(machine: machine)
    let screen = try await mac.readScreen()
    _ = try await mac.perform(.click(ElementID(1)), window: nil, screen: screen)
    let clicked = machine.passed
    machine.whenWaiting = { [root = machine.root] time in
        if time > clicked + .milliseconds(250) { root.children[0].children = [group(at(0, 0, 1000, 800), text("Opened", at(0, 0, 80)))] }
    }
    #expect(try await mac.readScreen().elements.map(\.label) == ["Opened"])
}

@Test func aPageThatChangesWhileItIsReadIsReadAgain() async throws {
    let page = web(text("Public", at(0, 0, 100)))
    let machine = FakeMachine(safari, browserWindow("https://example.com", page))
    let window = machine.root.children[0]
    let mac = Mac(machine: machine)
    _ = try await mac.readScreen()
    page.children[0].whenRead = {
        window.facts[.document] = "https://bank.example"
        page.children = [text("Balance", at(0, 0, 100))]
    }
    let screen = try await mac.readScreen()
    #expect(screen.window.url == URL(string: "https://bank.example") && screen.elements.map(\.label) == ["Balance"])
}

@Test func everyPageInAWindowIsNamed() async throws {
    func page(_ address: String?, _ label: String, _ frame: CGRect) -> FakeElement {
        let inside = FakeElement("AXWebArea", frame, [.url: URL(string: "https://ads.example")!], [])
        let page = FakeElement("AXWebArea", frame, [.loaded: true], [text(label, frame), inside])
        page.facts[.url] = address.flatMap(URL.init)
        return page
    }
    // A split view. The window only names the half that is in use.
    let both = group(at(0, 0, 1000, 800), page("https://example.com", "News", at(0, 0, 400)), page("https://bank.example", "Balance", at(600, 0, 400)))
    let split = try await Mac(machine: FakeMachine(chrome, browserWindow("https://example.com", both))).readScreen()
    #expect(split.window.url == URL(string: "https://example.com") && split.window.otherPages == [URL(string: "https://bank.example")!])

    // An app that shows a site but is not known as a browser.
    let app = try await Mac(machine: FakeMachine(notes, browserWindow(nil, page("https://bank.example", "Balance", at(0, 0, 400))))).readScreen()
    #expect(app.window.url == nil && app.window.otherPages == [URL(string: "https://bank.example")!])
}

@Test func aPageWithoutAnAddressIsNotRead() async throws {
    let machine = FakeMachine(chrome, browserWindow(nil, web(text("Balance", at(0, 0, 100)))))
    machine.lines = [TextLine(text: "Balance", frame: at(0, 0, 100))]
    await #expect(throws: MacError.addressHidden) { try await Mac(machine: machine).readScreen() }

    // A browser that says nothing about its page. A picture would show the page all the same.
    machine.root = app(button("Back", at(0, 0, 20)))
    #expect(try await Mac(machine: machine).readScreen().elements.map(\.label) == ["Back"])
}

@Test func aBubbleDoesNotHideWhichPageIsBehindIt() async throws {
    let page = FakeElement("AXWindow", at(0, 0, 1000, 800), [.document: "https://bank.example", .subrole: "AXStandardWindow"], [web(text("Balance", at(0, 0, 100)))])
    let bubble = FakeElement("AXWindow", at(600, 0, 300, 200), [.subrole: "AXDialog", .document: "chrome-extension://abc/bubble.html"], [button("Save password", at(610, 100, 100))])
    let machine = FakeMachine(chrome, app(window: bubble, behind: [page]))
    #expect(try await Mac(machine: machine).frontWindow().url == URL(string: "https://bank.example"))
    // The page is there already, so Chrome is not asked for it.
    _ = try await Mac(machine: machine).readScreen()
    #expect(machine.root.done.isEmpty && machine.passed < .milliseconds(100))
}

// MARK: Text in a picture

@Test func anAppThatDescribesNothingIsReadFromAPicture() async throws {
    let machine = FakeMachine(notes, app(button("Close", at(0, 0, 20))))
    let mac = Mac(machine: machine)
    #expect(try await mac.readScreen().source == .accessibility)

    machine.lines = [TextLine(text: "Second line", frame: at(300, 300, 100)), TextLine(text: "First line", frame: at(300, 200, 100)), TextLine(text: "Close", frame: at(0, 0, 20))]
    let screen = try await mac.readScreen()
    #expect(screen.source == .textRecognition && screen.elements.map(\.label) == ["Close", "First line", "Second line"])
    _ = try await mac.perform(.click(ElementID(3)), window: screen.window, screen: screen)
    _ = try await mac.perform(.copyText(from: [ElementID(2), ElementID(3)]), window: screen.window, screen: screen)
    #expect(machine.log == ["move 350,310", "click 350,310", "copy First line\nSecond line"])

    machine.root.children[0].facts[.position] = CGPoint(x: 50, y: 50)
    await #expect(throws: MacError.screenIsOld) { try await mac.perform(.click(ElementID(3)), window: screen.window, screen: screen) }
}

@Test func picturesAreLeftAloneWhenTheListIsGood() async throws {
    let buttons = (0..<10).map { button("Button \($0)", at(0, CGFloat($0) * 30, 80)) }
    let machine = FakeMachine(notes, app(FakeElement("AXGroup", at(0, 0, 1000, 800), buttons)))
    machine.lines = [TextLine(text: "Extra", frame: at(300, 300, 100))]
    #expect(try await Mac(machine: machine).readScreen().elements.count == 10)
}

@Test func recognisedTextIsPlacedOnTheScreen() {
    let line = TextLine(text: "Hi", box: CGRect(x: 0.5, y: 0.75, width: 0.25, height: 0.0625), in: at(100, 200, 1000, 800))
    #expect(line.frame == at(600, 350, 250, 50))

    var result = ScreenReader.Result(frame: at(0, 0, 500, 500), items: [Item(role: .passwordField, label: "Password", frame: at(0, 0, 200), view: at(0, 0, 500, 500))])
    // A password that is shown would be in the picture as well.
    let added = result.add([TextLine(text: "hunter2", frame: at(10, 0, 60)), TextLine(text: " ", frame: at(0, 90, 60))])
    #expect(!added && result.items.count == 1)
}
