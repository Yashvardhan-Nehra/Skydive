import Core
import CoreGraphics
import Foundation

extension Mac {
    public func perform(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) async throws -> String {
        if let screen, screen.id != latest?.id { throw MacError.screenIsOld }
        switch action {
        case .openApp(let name): return try await openApp(name)
        case .openURL(let url): return try await openPage(url)
        case .askUser, .finish: throw MacError.failed("That is not something to do on the Mac.")
        default: break
        }

        let app = try frontApp()
        if let expected = window?.app ?? screen?.window.app, app.identity != expected {
            throw MacError.frontAppChanged(expected: expected.name, found: app.name)
        }
        func item(_ id: ElementID) throws -> Item {
            guard screen != nil, let latest else { throw MacError.screenIsOld }
            guard latest.app.pid == app.pid, latest.items.indices.contains(id.number - 1) else { throw MacError.elementGone }
            return latest.items[id.number - 1]
        }
        if case .copyText(let ids) = action { return try copy(ids.map(item)) }

        defer { patience = .seconds(2) }
        switch action {
        case .click(let id):
            let item = try item(id)
            try await click(item, in: app)
            return "Clicked “\(item.label.oneLine(limit: 60))”"
        case .type(let text, let id, let pressReturn):
            try await type(text, into: id.map(item), in: app)
            if pressReturn { try await press(KeyCombo([], .special(.return)), in: app) }
            return pressReturn ? "Typed it and pressed Return" : "Typed it"
        case .press(let combo):
            try await press(combo, in: app)
            return "Pressed \(combo)"
        case .scroll(let direction, let amount):
            try scroll(direction, amount, in: app)
            return "Scrolled \(direction.rawValue)"
        case .openApp, .openURL, .copyText, .askUser, .finish:
            return ""
        }
    }

    /// Comes right before everything that has an effect.
    func checkStillFine(_ app: RunningApp) throws {
        try Task.checkCancellation()
        let front = try frontApp()
        guard front.pid == app.pid else { throw MacError.frontAppChanged(expected: app.name, found: front.name) }
        guard machine.mayControl(app) else { throw MacError.controlNotAllowed }
    }

    // MARK: Opening

    private func openApp(_ name: String) async throws -> String {
        guard let choice = AppMatcher.best(for: name, in: machine.apps()) else { throw MacError.appNotFound(name) }
        try Task.checkCancellation()
        let app = try await machine.open(choice.url)
        try await waitUntilInFront(app)
        return "\(app.name) is open"
    }

    private func openPage(_ url: URL) async throws -> String {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { throw MacError.failed("Only web pages can be opened this way.") }
        try Task.checkCancellation()
        let front = machine.frontApp()
        let browser = front?.isBrowser == true && front?.isWebApp == false ? front?.url : nil
        try await waitUntilInFront(machine.open(url, in: browser))
        return "Opened \(url.host() ?? "the page")"
    }

    private func waitUntilInFront(_ app: RunningApp) async throws {
        // The first window may come long after the app itself.
        patience = .seconds(10)
        for _ in 0..<100 {
            if let front = machine.frontApp(), front.pid == app.pid || front.identity == app.identity { return }
            try await machine.sleep(for: .milliseconds(100))
        }
        throw MacError.failed("\(app.name) did not come to the front.")
    }

    // MARK: Clicking

    private func click(_ item: Item, in app: RunningApp) async throws {
        try checkUsable(item)
        if let element = item.parts.first?.element, try element.actions().contains("AXPress") {
            try checkStillFine(app)
            if try element.perform("AXPress") { return }
        }
        try await clickWithPointer(item, in: app)
    }

    /// Between reading and now, a “Cancel” may have become a “Send”.
    private func checkUsable(_ item: Item) throws {
        guard let part = item.parts.first else { return }
        let facts = try part.element.read([.role, .title, .description, .enabled])
        guard !facts.role.isEmpty else { throw MacError.elementGone }
        let isSameText = try facts.role != "AXStaticText" || part.element.read([.value]).text(.value) == part.text
        guard facts.name == part.name, isSameText else { throw MacError.screenIsOld }
        guard item.isEnabled, facts.flag(.enabled) != false else {
            throw MacError.failed("“\(item.label.oneLine(limit: 60))” can't be used right now.")
        }
    }

    private func clickWithPointer(_ item: Item, in app: RunningApp) async throws {
        guard machine.maySendEvents else { return try await clickByRequest(item, in: app) }
        let part = try await visiblePart(of: item, in: app)
        guard !part.isEmpty else { throw MacError.failed("“\(item.label.oneLine(limit: 60))” is out of view. Scroll to it first.") }

        // The middle, or else an end that sticks out from under this app's own panel.
        let points = [0.5, 0.1, 0.9].map { CGPoint(x: part.minX + part.width * $0, y: part.midY) }
        let point = points.first { !machine.isCovered($0, in: app) } ?? points[0]
        // Only when needed, because the person's own click on Stop would go through as well.
        var goesThroughPanel = machine.isCovered(point, in: app)
        if goesThroughPanel { await machine.letClicksThroughPanel(true) }
        do {
            try checkStillFine(app)
            try machine.movePointer(to: point)
            // Some pages show or enable a button only once the pointer is on it.
            try await machine.sleep(for: .milliseconds(30))
            // The panel may have grown in the meantime.
            if !goesThroughPanel, machine.isCovered(point, in: app) {
                goesThroughPanel = true
                await machine.letClicksThroughPanel(true)
            }
            try checkStillFine(app)
            try machine.click(at: point)
            if goesThroughPanel { try await machine.sleep(for: .milliseconds(60)) }
        } catch {
            if goesThroughPanel { await machine.letClicksThroughPanel(false) }
            throw error
        }
        if goesThroughPanel { await machine.letClicksThroughPanel(false) }
    }

    /// Where the item is now. Brings it back into view if it was scrolled away.
    private func visiblePart(of item: Item, in app: RunningApp) async throws -> CGRect {
        guard let element = item.parts.first?.element else {
            // Text from a picture can't be found again, so its window must not have moved.
            let window = try ScreenReader.frontWindows(of: machine.element(for: app)).first
            guard try window?.read([.position, .size]).frame == latest?.frame else { throw MacError.screenIsOld }
            return item.frame
        }
        func visiblePart() throws -> CGRect {
            let part = try element.read([.position, .size]).frame.intersection(item.view)
            return part.width > 1 && part.height > 1 ? part : .zero
        }
        var part = try visiblePart()
        guard part.isEmpty, try element.actions().contains("AXScrollToVisible") else { return part }
        try checkStillFine(app)
        _ = try element.perform("AXScrollToVisible")
        // Some pages glide there.
        for _ in 0..<10 {
            let last = part
            try await machine.sleep(for: .milliseconds(100))
            part = try visiblePart()
            if !part.isEmpty, part == last { break }
        }
        return part
    }

    // MARK: Typing

    private func type(_ text: String, into item: Item?, in app: RunningApp) async throws {
        if let item { try await putCursor(in: item, of: app) }
        guard machine.maySendEvents else { return try await insert(text, in: app) }
        let keyboard = try await freeKeyboard(for: app)
        let isOneLine = try fieldWithCursor(in: app, keyboard)?.role != "AXTextArea"
        for piece in Self.pieces(of: text, isOneLine: isOneLine) {
            // A page may move the cursor on by itself, even into a password field.
            _ = try fieldWithCursor(in: app, keyboard)
            try checkStillFine(app)
            if piece == "\n", let stroke = keyboard.map.stroke(for: KeyCombo([.shift], .special(.return))) {
                // In a chat, Return alone would send the message.
                try machine.press(stroke, in: app)
            } else {
                try machine.type(piece)
            }
            try await machine.sleep(for: .milliseconds(8))
        }
    }

    private func putCursor(in item: Item, of app: RunningApp) async throws {
        guard item.role != .passwordField else { throw Self.isPasswordField }
        guard item.role == .textField, let field = item.parts.first?.element else {
            try await click(item, in: app)
            return try await machine.sleep(for: .milliseconds(100))
        }
        try checkUsable(item)
        if try field.read([.focused]).flag(.focused) == true { return }
        try checkStillFine(app)
        try field.set(.focused, to: true)
        if try await comesTrue(.focused, of: field) { return }
        try await clickWithPointer(item, in: app)
        guard try await comesTrue(.focused, of: field) else { throw MacError.failed("The cursor would not go into “\(item.label.oneLine(limit: 60))”.") }
    }

    func comesTrue(_ attribute: Attribute, of element: any UIElement) async throws -> Bool {
        for _ in 0..<5 {
            if try element.read([attribute]).flag(attribute) == true { return true }
            try await machine.sleep(for: .milliseconds(40))
        }
        return false
    }

    /// Refuses a password field, and a cursor that can't be found while macOS says that it is in one.
    func fieldWithCursor(in app: RunningApp, _ keyboard: Keyboard) throws -> (element: any UIElement, role: String)? {
        guard let field = try machine.element(for: app).read([.focusedElement]).element(.focusedElement) else {
            if keyboard.isGuarded { throw Self.isPasswordField }
            return nil
        }
        let facts = try field.read([.role, .subrole, .title, .description, .placeholder])
        let isKnown = latest?.items.contains { $0.role == .passwordField && $0.parts.first?.element.key == field.key } == true
        if isKnown || ScreenReader.isPassword(facts) { throw Self.isPasswordField }
        return (field, facts.role)
    }

    private static let isPasswordField = MacError.failed("That is a password field. Please fill it in yourself.")

    /// Keys go to this app's own panel for as long as it has a field to type in.
    private func freeKeyboard(for app: RunningApp) async throws -> Keyboard {
        for _ in 0..<20 {
            let keyboard = await machine.keyboard()
            if !keyboard.belongsToPanel { return keyboard }
            try await machine.sleep(for: .milliseconds(50))
        }
        throw MacError.failed("Click in \(app.name) first, so that the keys go there.")
    }

    /// Cuts text into pieces that fit into one key event each. A line break is a piece of its own.
    static func pieces(of text: String, isOneLine: Bool = false) -> [String] {
        var pieces: [String] = []
        for character in text {
            if character.isNewline, !isOneLine { pieces.append("\n"); continue }
            // Tab, Escape and the like are keys, not text, and could do anything.
            let isKey = character.isNewline || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
            let typed = isKey ? " " : String(character)
            if let last = pieces.last, last != "\n", last.utf16.count + typed.utf16.count <= 20 {
                pieces[pieces.count - 1] += typed
            } else {
                pieces.append(typed)
            }
        }
        return pieces
    }

    private func press(_ combo: KeyCombo, in app: RunningApp) async throws {
        guard machine.maySendEvents else { return try await pressByRequest(combo, in: app) }
        let keyboard = try await freeKeyboard(for: app)
        guard let stroke = keyboard.map.stroke(for: combo) else { throw MacError.failed("This keyboard has no key for “\(combo)”.") }
        // One letter at a time is typing too.
        if case .character = combo.key, combo.modifiers.isDisjoint(with: [.command, .control]) { _ = try fieldWithCursor(in: app, keyboard) }
        try checkStillFine(app)
        try machine.press(stroke, in: app)
    }

    // MARK: Scrolling and copying

    private func scroll(_ direction: ScrollDirection, _ amount: ScrollAmount, in app: RunningApp) throws {
        guard let window = try ScreenReader.frontWindows(of: machine.element(for: app)).first else { throw MacError.nothingInFront }
        var area = try window.read([.position, .size]).frame
        let inner = try find(["AXScrollArea", "AXWebArea"], in: window)
        guard machine.maySendEvents else { return try scrollByRequest(inner, direction, amount, in: app) }
        if let part = try inner?.read([.position, .size]).frame.intersection(area), !part.isEmpty { area = part }

        let isVertical = direction == .up || direction == .down
        let distance = switch amount {
        case .little: 120
        case .page: Int((isVertical ? area.height : area.width) * 0.85)
        case .end: 30_000
        }
        let steps = direction == .up || direction == .left ? distance : -distance
        let spots = [0.5, 0.8, 0.95].map { CGPoint(x: area.midX, y: area.minY + area.height * $0) }
        guard let spot = spots.first(where: { !machine.isCovered($0, in: app) }) else {
            throw MacError.failed("\(app.name) is under the floating panel. Move its window down first.")
        }

        try checkStillFine(app)
        // What scrolls is what the pointer is over.
        let pointer = machine.pointer
        try machine.movePointer(to: spot)
        for _ in 0..<(amount == .end ? 20 : 1) { try machine.scroll(at: spot, up: isVertical ? steps : 0, left: isVertical ? 0 : steps) }
        try machine.movePointer(to: pointer)
    }

    private func copy(_ items: [Item]) throws -> String {
        let lines = try items.map { item in
            guard item.role != .passwordField else { throw MacError.failed("A password can't be copied.") }
            let text = item.parts.isEmpty ? item.label : try item.parts.map { try $0.space + fullText(of: $0) }.joined()
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let text = lines.joined(separator: "\n")
        guard !text.allSatisfy(\.isWhitespace) else { throw MacError.failed("There is no text to copy there.") }
        try Task.checkCancellation()
        machine.copy(text)
        return "Copied \(text.count) characters"
    }

    /// The list may hold only the beginning of a long text.
    private func fullText(of part: Item.Part) throws -> String {
        let facts = try part.element.read([.role, .subrole, .title, .description, .placeholder])
        guard !facts.role.isEmpty else { throw MacError.elementGone }
        guard !ScreenReader.isPassword(facts) else { throw MacError.failed("A password can't be copied.") }
        let keepsTextInValue = ["AXStaticText", "AXTextField", "AXTextArea", "AXComboBox", "AXCell"].contains(facts.role)
        return (keepsTextInValue ? try part.element.read([.value]).text(.value) : nil) ?? facts.name ?? part.text
    }
}
