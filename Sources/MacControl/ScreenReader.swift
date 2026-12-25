import Core
import CoreGraphics
import Foundation

/// Reads an app's front window into a list that a person would recognise.
final class ScreenReader {
    struct Result {
        var title: String?
        var frame = CGRect.zero
        var items: [Item] = []
        /// True when there was more than fits, or something could not be read.
        var isCutShort = false
        /// The address of every web page in it. Nil for a page that does not say.
        var pages: [URL?] = []
    }

    private static let limit = 400
    private static let longestText = 1000

    private let isOutOfTime: () -> Bool
    private var result = Result()
    private var found = 0
    private var seen: Set<AnyHashable> = []
    private var wasRefused = false
    private var hasStoppedAnswering = false
    private var nesting = 0
    private var isReadingLabel = false

    /// `menus` are the places where the app has menus open.
    static func read(_ app: any UIElement, menus: [CGRect] = [], isOutOfTime: @escaping () -> Bool = { false }) throws -> Result {
        try ScreenReader(isOutOfTime: isOutOfTime).read(app, menus)
    }

    private init(isOutOfTime: @escaping () -> Bool) { self.isOutOfTime = isOutOfTime }

    // MARK: Windows

    private func read(_ app: any UIElement, _ menus: [CGRect]) throws -> Result {
        let windows = try Self.frontWindows(of: app)
        let openMenus = menus.compactMap { try? menu(at: CGPoint(x: $0.midX, y: $0.midY), in: app) }
        guard !windows.isEmpty || !openMenus.isEmpty else { throw MacError.nothingInFront }
        var items = try items(in: level(of: openMenus, in: Place(clip: .infinite)))

        var isBlocked = false
        for window in windows {
            guard let facts = try ask({ try window.read([.title, .modal, .position, .size, .children]) }) else { continue }
            if result.frame.isEmpty { result.frame = facts.frame }
            result.title = result.title ?? facts.text(.title)
            let place = Place(clip: facts.frame, parentRole: "AXWindow")
            var level = try level(of: facts.elements(.children), in: place)
            for sheet in level.nodes where sheet.role == "AXSheet" {
                items += try self.items(in: self.level(inside: sheet, place))
                isBlocked = true
            }
            level.nodes.removeAll { $0.role == "AXSheet" }
            items += try self.items(in: level).map { item in
                var item = item
                // Nothing behind a sheet or dialog works until that is closed.
                if isBlocked { item.isEnabled = false }
                return item
            }
            isBlocked = isBlocked || facts.flag(.modal) == true
        }
        result.items = Self.withoutRepeatedLabels(items.joined().map { item in
            var item = item
            item.label = item.label.oneLine(limit: Self.longestText)
            item.value = item.value?.oneLine(limit: Self.longestText)
            return item
        })
        if result.items.isEmpty, wasRefused { throw MacError.controlNotAllowed }
        return result
    }

    /// From front to back: dialogs and panels, then the window behind them.
    static func frontWindows(of app: any UIElement) throws -> [any UIElement] {
        let facts = try app.read([.focusedWindow, .mainWindow, .windows])
        let all = facts.elements(.windows)
        func isOpen(_ window: any UIElement) -> Bool { (try? window.read([.minimized]))?.flag(.minimized) != true }
        guard let focused = facts.element(.focusedWindow) ?? facts.element(.mainWindow) ?? all.first(where: isOpen) else { return [] }
        let main = facts.element(.mainWindow) ?? focused
        let panels = all.prefix { $0.key != main.key }.filter { (try? $0.read([.subrole]))?.subrole != "AXStandardWindow" }
        var keys: Set<AnyHashable> = []
        return ([focused] + panels + [main]).filter { keys.insert($0.key).inserted }
    }

    private func menu(at point: CGPoint, in app: any UIElement) throws -> (any UIElement)? {
        var element = try app.element(at: point)
        for _ in 0..<10 {
            guard let facts = try element?.read([.role, .parent]) else { return nil }
            if facts.role == "AXMenu" { return element }
            element = facts.element(.parent)
        }
        return nil
    }

    // MARK: Walking the tree

    /// What surrounds an element.
    private struct Place {
        /// Anything outside this can't be seen.
        var clip: CGRect
        var parentRole = ""
        /// See `Item.block`.
        var block: AnyHashable?
        var isWebPage: Bool { block != nil }
    }

    private struct Node {
        var element: any UIElement
        var facts: Facts
        var role: String { facts.role }
    }

    /// The inside of one box, of which some may be done.
    private struct Level {
        var place: Place
        var elements: ArraySlice<any UIElement>
        /// Read ahead, to put them in order.
        var nodes: ArraySlice<Node> = []
        /// The box itself, and how many items there were before it.
        var box: (node: Node, place: Place, start: Int)?
        /// True for a long page whose elements are known to come one below the other.
        var runsDown = false
        var hasSeenAny = false
        var below = 0
    }

    private var mustStop: Bool { hasStoppedAnswering || found >= Self.limit || isOutOfTime() }

    private func items(in first: Level) throws -> [Item] {
        var items: [Item] = []
        // Not a function that calls itself, because a page may be nested deeper than a thread has room for.
        var levels = [first]
        while !levels.isEmpty, !mustStop {
            guard let node = try nextInView(&levels[levels.count - 1]) else {
                if let box = levels.removeLast().box, items.count == box.start { items += try itemOfEmptyBox(box.node, box.place) }
                continue
            }
            let place = levels[levels.count - 1].place
            if let role = kind(of: node, place) {
                items += try self.items(from: node, role, place)
            } else {
                // A page inside another one, such as an ad, belongs to that one.
                if node.role == "AXWebArea", !place.isWebPage { result.pages.append(try ask { try node.element.read([.url]) }?[.url] as? URL) }
                var level = try level(inside: node, place)
                level.box = (node, place, items.count)
                levels.append(level)
            }
        }
        if mustStop { result.isCutShort = true }
        return items
    }

    private func level(inside node: Node, _ place: Place) throws -> Level {
        var inside = place
        inside.parentRole = node.role
        if Self.floatingRoles.contains(node.role) {
            inside.clip = node.facts.frame
        } else if ["AXScrollArea", "AXWebArea"].contains(node.role), !node.facts.frame.isEmpty {
            inside.clip = place.clip.intersection(node.facts.frame)
        }
        // Bold and other styled words are part of the paragraph around them.
        if node.role == "AXWebArea" || place.isWebPage && !node.facts.subrole.hasSuffix("StyleGroup") { inside.block = node.element.key }
        return try level(of: children(of: node, inside), in: inside)
    }

    private func level(of elements: [any UIElement], in place: Place) throws -> Level {
        var level = Level(place: place, elements: elements[...])
        if !place.isWebPage {
            // Pages list things in reading order. Other apps list them in any order.
            var nodes: [Node] = []
            while let node = try nextInView(&level) { nodes.append(node) }
            level.nodes = inReadingOrder(nodes) { $0.facts.frame }[...]
        } else if elements.count > 60, let first = try firstInView(elements, place.clip) {
            // Most of a long page is out of view.
            level.elements = elements[first...]
            level.runsDown = true
        }
        return level
    }

    private func nextInView(_ level: inout Level) throws -> Node? {
        if let node = level.nodes.popFirst() { return node }
        while !mustStop, let element = level.elements.popFirst() {
            guard let node = try node(element, level.place) else { continue }
            if isInView(node, level.place) {
                level.hasSeenAny = true
                return node
            }
            if level.runsDown, level.hasSeenAny, node.facts.frame.minY >= level.place.clip.maxY - 1 { level.below += 1 }
            // The rest is even further down, except for dialogs and messages, which are often put at the very end.
            if level.below == 5 { level.elements = level.elements.suffix(5) }
        }
        return nil
    }

    /// Where the part in view starts. Nil if the elements do not come one below the other.
    private func firstInView(_ elements: [any UIElement], _ clip: CGRect) throws -> Int? {
        var (low, high) = (0, elements.count)
        var tops: [Int: CGFloat] = [:]
        while low < high {
            let middle = (low + high) / 2
            let frame = try ask { try elements[middle].read([.position, .size]) }?.frame ?? .zero
            tops[middle] = frame.minY
            if frame.maxY <= clip.minY + 1 { low = middle + 1 } else { high = middle }
        }
        let inOrder = tops.sorted { $0.key < $1.key }.map(\.value)
        return low < elements.count && inOrder == inOrder.sorted() ? low : nil
    }

    private func node(_ element: any UIElement, _ place: Place) throws -> Node? {
        guard seen.insert(element.key).inserted else { return nil }
        var wanted: [Attribute] = [.role, .subrole, .position, .size, .title, .description]
        // A table or list in a scroll area may have thousands of children. See `children(of:)`.
        if place.parentRole != "AXScrollArea" { wanted.append(.children) }
        return try ask { try element.read(wanted) }.map { Node(element: element, facts: $0) }
    }

    private func isInView(_ node: Node, _ place: Place) -> Bool {
        if Self.hiddenRoles.contains(node.role) { return false }
        // These may stick out of the window.
        if Self.floatingRoles.contains(node.role) { return true }
        // A box without a size may still hold things that can be seen.
        if node.facts.frame.isEmpty { return kind(of: node, place) == nil }
        // Chrome shows what is scrolled away as a thin line at the edge.
        let part = node.facts.frame.intersection(place.clip)
        return part.width > 1 && part.height > 1
    }

    private func children(of node: Node, _ place: Place) throws -> [any UIElement] {
        if !place.isWebPage, let inView: [Attribute] = Self.childrenInView[node.role] {
            let facts = try ask { try node.element.read(inView) } ?? [:]
            let children = inView.flatMap { attribute in facts.element(attribute).map { [$0] } ?? facts.elements(attribute) }
            if children.count > 1 { return children }
        }
        if node.facts[.children] != nil { return node.facts.elements(.children) }
        return try ask { try node.element.read([.children]) }?.elements(.children) ?? []
    }

    /// Nil if the element is gone or off limits. An app that stops answering ends the list, but what was read stays.
    private func ask<Answer>(_ question: () throws -> Answer) throws -> Answer? {
        try Task.checkCancellation()
        do {
            return try question()
        } catch MacError.elementGone {
            return nil
        } catch MacError.controlNotAllowed {
            wasRefused = true
        } catch MacError.failed {
            hasStoppedAnswering = true
        }
        result.isCutShort = true
        return nil
    }

    // MARK: From element to item

    private func items(from node: Node, _ role: ElementRole, _ place: Place) throws -> [Item] {
        // A field may stand inside its own label.
        if isReadingLabel, role.isInteractive, role != .link { return [] }
        var item = item(role, node, place)
        var inside: [Item] = []
        switch role {
        case .text:
            guard let text = try ask({ try node.element.read([.value]) })?.text(.value) ?? node.facts.name else { return [] }
            item.label = text
        case .heading:
            let contents = try contents(of: node, place)
            inside = contents.filter(\.role.isInteractive)
            // A heading that is only a link would show twice.
            guard inside.isEmpty || inside.count < contents.count else { return inside }
            guard let name = node.facts.name ?? Self.plainText(contents) else { return inside }
            item.label = name
        case .image:
            guard let name = node.facts.name else { return [] }
            item.label = name
        case .textField, .passwordField:
            try readField(node, into: &item)
        default:
            guard try readControl(node, place, into: &item) else { return [] }
        }
        return [listed(item)] + inside
    }

    /// A box with nothing inside is worth listing if it has a name.
    private func itemOfEmptyBox(_ node: Node, _ place: Place) throws -> [Item] {
        guard node.role != "AXWebArea", !node.facts.frame.isEmpty else { return [] }
        var item = item(.other, node, place)
        // Some spreadsheets and older lists keep the text in the cell itself.
        if node.role == "AXCell", let text = try ask({ try node.element.read([.value]) })?.text(.value) {
            (item.role, item.label) = (.text, text)
        } else if let name = node.facts.name {
            item.label = name
        } else {
            return []
        }
        return [listed(item)]
    }

    private func item(_ role: ElementRole, _ node: Node, _ place: Place) -> Item {
        Item(role: role, frame: node.facts.frame.intersection(place.clip), view: place.clip,
             parts: [Item.Part(element: node.element, name: node.facts.name)], block: place.block)
    }

    private func listed(_ item: Item) -> Item {
        found += 1
        var item = item
        item.parts[0].text = item.label
        return item
    }

    private func readField(_ node: Node, into item: inout Item) throws {
        let facts = try ask { try node.element.read([.enabled, .focused, .titleElement, .placeholder, .help, .roleDescription]) } ?? [:]
        (item.isEnabled, item.isFocused) = (facts.flag(.enabled) ?? true, facts.flag(.focused) ?? false)
        let name = try node.facts.name ?? facts.element(.titleElement).flatMap(text) ?? facts.text(.placeholder) ?? facts.text(.help)
        // The name decides before the content is read, because a password that is shown looks like any other text.
        if item.role == .passwordField || name.map(Self.isPasswordName) == true {
            item.role = .passwordField
            item.label = name ?? "Password"
            return
        }
        let content = try fieldText(node)
        item.value = content ?? ""
        item.label = name ?? content ?? facts.text(.roleDescription) ?? "Text field"
    }

    /// What is in a field. A long document gives only the part in view.
    private func fieldText(_ node: Node) throws -> String? {
        if node.role == "AXTextArea",
           let range = try ask({ try node.element.read([.visibleRange]) })?[.visibleRange] as? NSRange, range.length > 0,
           let text = try ask({ try node.element.text(in: range) }) ?? nil {
            return text
        }
        return try ask { try node.element.read([.value]) }?.text(.value)
    }

    /// Returns false for something nobody would miss, such as the line between two menu items.
    private func readControl(_ node: Node, _ place: Place, into item: inout Item) throws -> Bool {
        let facts = try ask { try node.element.read([.enabled, .focused, .value, .titleElement, .help, .roleDescription]) } ?? [:]
        (item.isEnabled, item.isFocused) = (facts.flag(.enabled) ?? true, facts.flag(.focused) ?? false)
        item.value = switch item.role {
        case .checkbox: facts.number(.value).map { ["off", "on", "mixed"][min(max($0, 0), 2)] }
        case .button where node.facts.subrole == "AXToggle": facts.number(.value).map { $0 == 0 ? "off" : "on" }
        case .radioButton, .tab: facts.flag(.value) == true ? "selected" : nil
        case .popUpButton, .slider, .other: facts.text(.value)
        default: nil
        }
        var name = node.facts.name
        // Some pop-up buttons give their current choice as their title.
        if name == nil || name == item.value { name = try facts.element(.titleElement).flatMap(text) ?? name }
        if name == nil { name = Self.plainText(try contents(of: node, place)) }
        if name == nil, item.role == .menuItem { return false }
        guard let name = name ?? facts.text(.help) ?? facts.text(.roleDescription) else { return false }
        item.label = name
        return true
    }

    /// What is inside a heading, link or button. It does not count towards the limit.
    private func contents(of node: Node, _ place: Place) throws -> [Item] {
        // Nested any deeper, it is a mistake.
        guard nesting < 5 else { return [] }
        let before = found
        nesting += 1
        defer { (nesting, found) = (nesting - 1, before) }
        return try items(in: level(inside: node, place))
    }

    /// The text of a label that stands beside a field. Reading it here does not keep it out of the list.
    private func text(of label: any UIElement) throws -> String? {
        let before = (seen, found, isReadingLabel)
        (seen, isReadingLabel) = ([], true)
        defer { (seen, found, isReadingLabel) = before }
        return Self.plainText(try items(in: level(of: [label], in: Place(clip: .infinite, block: label.key))))
    }

    private static func plainText(_ items: [Item]) -> String? {
        let texts = items.joined().filter { !$0.role.isInteractive }.map(\.label)
        return texts.isEmpty ? nil : texts.joined(separator: " ")
    }

    /// A field's or checkbox's own label often stands right beside it as text.
    private static func withoutRepeatedLabels(_ items: [Item]) -> [Item] {
        func isRepeated(_ index: Int) -> Bool {
            items[index].role == .text && [index - 1, index + 1].contains { other in
                items.indices.contains(other) && labelledRoles.contains(items[other].role) && items[other].label == items[index].label
            }
        }
        return items.indices.filter { !isRepeated($0) }.map { items[$0] }
    }

    // MARK: What things are

    private static let labelledRoles: Set<ElementRole> = [.textField, .passwordField, .checkbox, .radioButton, .popUpButton, .slider]
    private static let hiddenRoles: Set = ["AXScrollBar", "AXSplitter", "AXGrowArea", "AXRuler", "AXColumn", "AXMenuBar"]
    private static let floatingRoles: Set = ["AXSheet", "AXPopover", "AXMenu"]
    private static let childrenInView: [String: [Attribute]] = [
        "AXTable": [.header, .visibleRows], "AXOutline": [.header, .visibleRows],
        "AXList": [.visibleChildren], "AXGrid": [.visibleChildren],
    ]

    static func isPassword(_ facts: Facts) -> Bool {
        let isField = ["AXTextField", "AXTextArea", "AXComboBox"].contains(facts.role)
        return facts.subrole == "AXSecureTextField" || isField && (facts.name ?? facts.text(.placeholder)).map(isPasswordName) == true
    }

    private static func isPasswordName(_ name: String) -> Bool {
        ["password", "passcode", "passphrase"].contains { name.localizedCaseInsensitiveContains($0) }
    }

    /// Nil for a box that only holds other things.
    private func kind(of node: Node, _ place: Place) -> ElementRole? {
        switch node.role {
        case _ where node.facts.subrole == "AXSecureTextField": .passwordField
        case "AXTextField", "AXTextArea", "AXComboBox", "AXDateField", "AXTimeField": .textField
        // On a web page this is a field for a number. Elsewhere it is a box with two small arrows.
        case "AXIncrementor" where place.isWebPage: .textField
        case "AXButton", "AXDisclosureTriangle", "AXColorWell": .button
        case "AXCheckBox": node.facts.subrole == "AXToggle" ? .button : .checkbox
        case "AXRadioButton": node.facts.subrole == "AXTabButton" || place.parentRole == "AXTabGroup" ? .tab : .radioButton
        case "AXPopUpButton", "AXMenuButton": .popUpButton
        case "AXMenuItem": .menuItem
        case "AXSlider": .slider
        case "AXLink": .link
        case "AXHeading": .heading
        case "AXStaticText": .text
        case "AXImage": .image
        case "AXProgressIndicator", "AXBusyIndicator", "AXLevelIndicator": .other
        default: nil
        }
    }
}
