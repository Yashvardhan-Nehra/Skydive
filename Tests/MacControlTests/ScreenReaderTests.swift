import Core
import CoreGraphics
import Foundation
@testable import MacControl
import Testing

private func read(_ children: FakeElement...) throws -> [Item] {
    let window = FakeElement("AXWindow", at(0, 0, 1000, 800), [.title: "Window"], children)
    return try ScreenReader.read(app(window: window)).items
}

// MARK: Web pages

@Test func aPageBecomesAListAPersonWouldRecognise() throws {
    let page = web(
        group(at(0, 0, 1000, 60),
              group(at(0, 0, 200, 60), FakeElement("AXLink", at(10, 10, 100, 40), [.description: "Home"], [FakeElement("AXImage", at(10, 10, 40, 40))])),
              group(at(200, 0, 0, 0), FakeElement("AXTextField", at(300, 20, 200), [.placeholder: "Search", .value: ""])),
              FakeElement("AXButton", at(900, 20, 20), [.help: "Notifications"], [FakeElement("AXImage", at(900, 20, 20))])),
        group(at(0, 100, 600, 400),
              group(at(0, 100, 600, 400), FakeElement("AXImage", at(0, 100, 600, 300), [.description: "A boat at sunset"])),
              // One caption in three pieces and on two lines.
              group(at(0, 420, 600, 40),
                    text("so today we're ", at(0, 420, 100)), text("going to look", at(100, 420, 90)),
                    text("at the old harbour", at(0, 442, 130)))),
        group(at(0, 520, 600), FakeElement("AXButton", at(0, 520, 80), [text("Save", at(5, 520, 40))])),
        group(at(0, 560, 600)))
    let items = try read(page)
    #expect(labels(items) == ["Home", "Search", "Notifications", "A boat at sunset", "so today we're going to look at the old harbour", "Save"])
    #expect(items.map(\.role) == [.link, .textField, .button, .image, .text, .button])
}

@Test func linksInASentenceAreAlsoListedOnTheirOwn() throws {
    let bold = FakeElement("AXGroup", at(100, 0, 60), [.subrole: "AXStrongStyleGroup"], [text("our", at(100, 0, 30))])
    let items = try read(web(group(at(0, 0, 500), text("You agree to ", at(0, 0, 100)), bold, link("Terms", at(136, 0, 50)), text(", as always.", at(186, 0, 90)))))
    #expect(labels(items) == ["You agree to our Terms, as always.", "Terms"])
}

@Test func aSentenceThatWrapsAroundALinkStaysWhole() throws {
    let items = try read(web(group(at(0, 0, 300, 60),
        text("A long sentence that takes up two lines and then has a ", at(0, 0, 300, 40)), link("link", at(120, 20, 40)), text("and an end", at(0, 40, 90)))))
    #expect(labels(items) == ["A long sentence that takes up two lines and then has a link and an end", "link"])
}

@Test func separateThingsStaySeparate() throws {
    let list = group(at(0, 0, 200, 60), group(at(0, 0, 200), text("Inbox", at(0, 0, 50))), group(at(0, 20, 200), text("Sent", at(0, 20, 50))))
    let cells = group(at(0, 100, 500), group(at(0, 100, 200), text("Name", at(0, 100, 50))), group(at(200, 100, 200), text("Size", at(200, 100, 50))))
    #expect(labels(try read(web(list, cells))) == ["Inbox", "Sent", "Name", "Size"])
}

@Test func aCaptionWithALineInEachBoxIsJoined() throws {
    let caption = group(at(0, 0, 300, 40), group(at(0, 0, 300), text("and this is where", at(20, 0, 200))), group(at(0, 22, 300), text("the story begins", at(40, 22, 160))))
    #expect(labels(try read(web(caption))) == ["and this is where the story begins"])
}

@Test func linesBetweenLinksAreLeftOut() throws {
    let items = try read(web(group(at(0, 0, 300), link("Help", at(0, 0, 40)), text(" | ", at(40, 0, 10)), link("Privacy", at(50, 0, 60)))))
    #expect(labels(items) == ["Help", "Privacy"])
}

@Test func aHeadingThatIsALinkIsListedOnce() throws {
    let items = try read(web(FakeElement("AXHeading", at(0, 0, 300), [.title: "News", .value: 2], [link("News", at(0, 0, 60))]),
                             FakeElement("AXHeading", at(0, 40, 300), [.value: 2], [text("Weather", at(0, 40, 60))])))
    #expect(items.map(\.role) == [.link, .heading])
    #expect(labels(items) == ["News", "Weather"])
}

@Test func aFieldsOwnLabelIsNotRepeated() throws {
    let label = FakeElement("AXGroup", at(0, 0, 60), [text("Email", at(0, 0, 60))])
    let items = try read(web(label, FakeElement("AXTextField", at(0, 24, 200), [.titleElement: label, .value: "a@example.com"]),
                             FakeElement("AXCheckBox", at(0, 60, 20), [.title: "Remember me", .value: 1]), text("Remember me", at(30, 60, 100))))
    #expect(labels(items) == ["Email", "Remember me"])
    #expect(items.map(\.value) == ["a@example.com", "on"])
}

@Test func aFieldInsideItsOwnLabelGetsTheRestOfItAsItsName() throws {
    let field = FakeElement("AXCheckBox", at(0, 0, 20), [.value: 0])
    let label = group(at(0, 0, 300), field, text("I agree to the ", at(24, 0, 100)), link("terms", at(124, 0, 40)))
    field.facts[.titleElement] = label
    let items = try read(web(label))
    #expect(items.map(\.role) == [.checkbox, .link] && labels(items) == ["I agree to the terms", "terms"])
}

// MARK: Passwords

@Test func passwordsAreNeverAskedFor() throws {
    let fields = [
        FakeElement("AXTextField", at(0, 0, 200), [.subrole: "AXSecureTextField", .title: "Secret word", .value: "hunter2"]),
        // Pages turn the field into an ordinary one to show what was typed.
        FakeElement("AXTextField", at(0, 40, 200), [.title: "Your password", .value: "hunter2"]),
        FakeElement("AXTextField", at(0, 80, 200), [.placeholder: "Password", .value: "hunter2"]),
        FakeElement("AXTextField", at(0, 120, 200), [.titleElement: text("New password", at(300, 120, 90)), .value: "hunter2"]),
    ]
    for isWebPage in [true, false] {
        let items = isWebPage ? try read(FakeElement("AXWebArea", at(0, 0, 1000, 800), fields)) : try read(FakeElement("AXGroup", at(0, 0, 1000, 800), fields))
        #expect(items.map(\.role) == Array(repeating: .passwordField, count: 4))
        #expect(items.allSatisfy { $0.value == nil && !$0.label.contains("hunter2") })
    }
    #expect(fields.allSatisfy { !$0.asked.contains(.value) })
}

// MARK: What is in view

@Test func whatIsOutOfViewIsNotEvenLookedInto() throws {
    let below = text("Below", at(0, 900, 100))
    let sliver = text("Scrolled away", at(0, 799, 100, 1))
    let inner = text("Hidden in the list", at(0, 300, 100))
    let items = try read(web(text("In view", at(0, 0, 100)), group(at(0, 900, 500, 100), below), group(at(0, 799, 500, 1), sliver)),
                         FakeElement("AXScrollArea", at(0, 0, 300, 200), [FakeElement("AXGroup", at(0, 0, 300, 400), [inner])]))
    #expect(labels(items) == ["In view"])
    #expect(below.asked.isEmpty && sliver.asked.isEmpty && !inner.asked.contains(.value))
}

@Test func aLongPageIsNotReadFromTheTop() throws {
    let rows = (0..<5000).map { row in FakeElement("AXHeading", at(0, CGFloat(row - 3000) * 25, 200), [.title: "Row \(row)"]) }
    let message = FakeElement("AXGroup", at(700, 700, 200), [text("Saved", at(700, 700, 100))])
    let items = try read(FakeElement("AXWebArea", at(0, 0, 1000, 800), rows + [message]))
    #expect(labels(items) == (3000..<3032).map { "Row \($0)" } + ["Saved"])
    #expect(rows.filter { !$0.asked.isEmpty }.count < 60)
}

@Test func aLongPageInNoOrderIsReadWhole() throws {
    let places = (0..<200).map { $0 * 77 % 200 }
    let boxes = places.map { place in FakeElement("AXHeading", at(0, CGFloat(place) * 25, 200), [.title: "Box \(place)"]) }
    #expect(Set(labels(try read(FakeElement("AXWebArea", at(0, 0, 1000, 800), boxes)))) == Set((0..<32).map { "Box \($0)" }))
}

@Test func deepPagesAreFine() throws {
    // A thread has room for about a hundred calls inside each other, and web pages may nest further than that.
    for role in ["AXGroup", "AXButton"] {
        var deep = text("Deep", at(0, 0, 100))
        for _ in 0..<5000 { deep = FakeElement(role, at(0, 0, 900, 700), [deep]) }
        #expect(try ScreenReader.read(app(web(deep))).items.count == (role == "AXGroup" ? 1 : 0))
        while let child = deep.children.popLast() { deep = child }
    }
}

@Test func aLongListGivesItsVisibleRows() throws {
    let rows = (0..<5000).map { row in FakeElement("AXRow", at(0, CGFloat(row) * 25, 200), [text("Row \(row)", at(0, CGFloat(row) * 25, 200))]) }
    let header = FakeElement("AXGroup", at(0, 0, 200), [button("Name", at(0, 0, 200))])
    let table = FakeElement("AXTable", at(0, 0, 200, 125_000), [.header: header, .visibleRows: Array(rows[1...3]) as [any UIElement]], rows)
    #expect(labels(try read(FakeElement("AXScrollArea", at(0, 0, 200, 100), [table]))) == ["Name", "Row 1", "Row 2", "Row 3"])
    #expect(!table.asked.contains(.children))
}

@Test func tooMuchIsCutShort() throws {
    let many = FakeElement("AXWebArea", at(0, 0, 1000, 800), (0..<900).map { link("Link \($0)", at(CGFloat($0 % 30) * 33, CGFloat($0 / 30) * 25, 20)) })
    let result = try ScreenReader.read(app(many))
    #expect(result.items.count == 400 && result.isCutShort)

    var questions = 0
    let slow = try ScreenReader.read(app(many)) { questions += 1; return questions > 100 }
    #expect(!slow.items.isEmpty && slow.items.count < 100 && slow.isCutShort)
    #expect(try !ScreenReader.read(app(web(text("Short", at(0, 0, 100))))).isCutShort)
}

// MARK: Other apps

@Test func columnsAreReadOneAfterTheOther() throws {
    let content = group(at(200, 0, 800, 800), text("Second", at(210, 300, 80)), button("First", at(400, 10, 80)))
    let sidebar = group(at(0, 0, 200, 800), text("Sidebar below", at(30, 60, 80)), text("Sidebar top", at(10, 5, 80)))
    #expect(labels(try read(content, sidebar)) == ["Sidebar top", "Sidebar below", "First", "Second"])
}

@Test func controlsSayWhatTheyHold() throws {
    let tabs = FakeElement("AXTabGroup", at(0, 0, 300), [FakeElement("AXRadioButton", at(0, 0, 90), [.title: "General", .value: 1]), FakeElement("AXRadioButton", at(100, 0, 90), [.title: "Sound", .value: 0])])
    let items = try read(
        tabs, FakeElement("AXCheckBox", at(0, 40, 20), [.title: "Wrap lines", .value: 0]),
        FakeElement("AXSlider", at(0, 80, 90), [.description: "Volume", .value: 0.5]),
        FakeElement("AXPopUpButton", at(0, 120, 90), [.title: "Large", .value: "Large", .titleElement: text("Size", at(-90, 120, 50))]),
        FakeElement("AXCheckBox", at(0, 160, 20), [.subrole: "AXToggle", .description: "Bold", .value: 1, .enabled: false]))
    #expect(items.map(\.role) == [.tab, .tab, .checkbox, .slider, .popUpButton, .button])
    #expect(labels(items) == ["General", "Sound", "Wrap lines", "Volume", "Size", "Bold"])
    #expect(items.map { $0.value ?? "" } == ["selected", "", "off", (0.5).formatted(), "Large", "on"])
    #expect(items.map(\.isEnabled) == [true, true, true, true, true, false])
}

@Test func thingsWithoutANameGetTheNextBest() throws {
    let items = try read(
        FakeElement("AXButton", at(0, 0, 20), [.subrole: "AXCloseButton", .roleDescription: "close button"]),
        FakeElement("AXImage", at(30, 0, 20)),
        // Finder shows file names as fields.
        FakeElement("AXTextField", at(0, 40, 200), [.value: "Report.pdf"]),
        FakeElement("AXGroup", at(0, 80, 200), [.description: "Map"]),
        FakeElement("AXCell", at(0, 120, 200), [.value: "42"]))
    #expect(labels(items) == ["close button", "Report.pdf", "Map", "42"])
    #expect(items.map(\.role) == [.button, .textField, .other, .text])
}

@Test func onlyTheVisiblePartOfADocumentIsRead() throws {
    let document = FakeElement("AXTextArea", at(0, 0, 900, 700), [.title: "Notes", .value: "Hidden. Shown. Hidden.", .visibleRange: NSRange(location: 8, length: 6), .focused: true])
    let item = try #require(try read(document).first)
    #expect(item.value == "Shown." && item.isFocused)
    #expect(!document.asked.contains(.value))
}

// MARK: In front of the window

@Test func aSheetComesFirstAndBlocksTheRest() throws {
    let sheet = FakeElement("AXSheet", at(300, 0, 400, 200), [button("Delete", at(320, 100, 80))])
    let items = try read(button("New", at(0, 0, 80)), sheet)
    #expect(labels(items) == ["Delete", "New"])
    #expect(items.map(\.isEnabled) == [true, false])
}

@Test func aDialogComesBeforeTheWindowBehindIt() throws {
    let window = FakeElement("AXWindow", at(0, 0, 1000, 800), [.title: "Letter", .subrole: "AXStandardWindow"], [button("New", at(0, 0, 80))])
    for isModal in [true, false] {
        let dialog = FakeElement("AXWindow", at(300, 200, 400, 200), [.subrole: "AXDialog", .modal: isModal], [button("Replace", at(320, 300, 80))])
        let result = try ScreenReader.read(app(window: dialog, behind: [window]))
        #expect(labels(result.items) == ["Replace", "New"] && result.title == "Letter")
        #expect(result.items.map(\.isEnabled) == [true, !isModal])
    }
}

@Test func anOpenMenuComesFirst() throws {
    let menu = FakeElement("AXMenu", at(0, 0, 200, 100), [
        FakeElement("AXMenuItem", at(0, 0, 200), [.title: "Copy", .enabled: false]), FakeElement("AXMenuItem", at(0, 22, 200, 10), [.roleDescription: "menu item"]),
        FakeElement("AXMenuItem", at(0, 32, 200), [.title: "Paste"])])
    let root = app(button("New", at(500, 500, 80)))
    root.children.append(menu)
    let items = try ScreenReader.read(root, menus: [at(0, 0, 200, 100)]).items
    #expect(labels(items) == ["Copy", "Paste", "New"])
    #expect(items.map(\.role) == [.menuItem, .menuItem, .button] && !items[0].isEnabled)
}

// MARK: Trouble

@Test func troubleWithOneElementDoesNotLoseTheRest() throws {
    let (gone, refused, silent) = (text("Gone", at(0, 20, 90)), text("Refused", at(0, 40, 90)), text("Silent", at(0, 80, 90)))
    (gone.problem, refused.problem, silent.problem) = (.elementGone, .controlNotAllowed, .failed("Busy"))
    let rest = text("Rest", at(0, 100, 90))
    let result = try ScreenReader.read(app(web(text("One", at(0, 0, 90)), gone, refused, text("Two", at(0, 60, 90)), silent, rest)))
    #expect(labels(result.items) == ["One", "Two"] && result.isCutShort)
    // An app that does not answer would take as long over every other question.
    #expect(rest.asked.isEmpty)
}

@Test func aRefusalIsNotMistakenForAnEmptyWindow() {
    let page = web(text("Text", at(0, 0, 90)))
    page.problem = .controlNotAllowed
    #expect(throws: MacError.controlNotAllowed) { try ScreenReader.read(app(page)) }
    #expect(throws: MacError.nothingInFront) { try ScreenReader.read(FakeElement("AXApplication", .zero)) }
}
