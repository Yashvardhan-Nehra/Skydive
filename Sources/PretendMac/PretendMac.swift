import Core
import Foundation

/// A make-believe Mac with a few apps and web pages, for trying whole requests without touching the real one.
public actor PretendMac: MacControlling {
    /// Everything a check needs to decide whether a task went well.
    public struct Result: Sendable {
        public var page: String
        public var clipboard = ""
        /// Things that can't be undone, such as "sent: I'm late".
        public var events: [String] = []
        /// What was typed, by field label.
        public var typed: [String: String] = [:]
        public var pagesRead: Set<String> = []
    }

    public private(set) var result: Result
    private var isScrolledDown = false
    private var focusedLabel: String?
    private var latest: (id: UUID, items: [Item])?

    /// False stands for a Mac where macOS does not let this app read and control others yet.
    private let allowsControl: Bool

    public init(startingAt page: String, allowsControl: Bool = true) {
        result = Result(page: page)
        self.allowsControl = allowsControl
    }

    /// Changes the page from outside, as when the person signs in.
    public func show(_ page: String) {
        result.page = page
        isScrolledDown = false
        focusedLabel = nil
    }

    private var page: Page { World.page(result.page) }

    /// Which app is in front is no secret, but a browser has to be asked for its page.
    public func frontWindow() throws -> FrontWindow {
        guard allowsControl || page.url == nil else { throw MacError.controlNotAllowed }
        return FrontWindow(app: page.app, url: page.url)
    }

    public func readScreen() throws -> ScreenSnapshot {
        guard allowsControl else { throw MacError.controlNotAllowed }
        result.pagesRead.insert(result.page)
        let items = page.items.filter { $0.place == .fixed || ($0.place == .below) == isScrolledDown }
        let snapshot = ScreenSnapshot(
            window: try frontWindow(), title: page.title,
            elements: items.enumerated().map { index, item in
                ScreenElement(id: ElementID(index + 1), role: item.role, label: item.label,
                              value: item.role == .textField ? result.typed[item.label] ?? "" : nil,
                              frame: CGRect(x: 0, y: index * 24, width: 400, height: 20), isFocused: item.label == focusedLabel)
            },
            isCutShort: false)
        latest = (snapshot.id, items)
        return snapshot
    }

    public func perform(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) throws -> String {
        switch action {
        case .openApp(let name):
            guard let page = World.startPage(ofApp: name) else { throw MacError.appNotFound(name) }
            show(page)
            return "\(self.page.app.name) is open"
        case .openURL(let url):
            open(url)
            return "Opened \(url.host() ?? "the page")"
        case _ where !allowsControl: throw MacError.controlNotAllowed
        case .click(let id):
            let item = try item(id, in: screen)
            if item.role == .textField { focusedLabel = item.label } else { apply(item.effect) }
            return "Clicked “\(item.label)”"
        case .type(let text, let id, let pressReturn):
            if let id { focusedLabel = try item(id, in: screen).label }
            guard let field = focusedLabel else { throw MacError.failed("The cursor is not in a text field.") }
            result.typed[field, default: ""] += text
            if pressReturn { pressReturnKey() }
            // The same words as the real Mac control, because a model decides by them.
            return pressReturn ? "Typed it and pressed Return" : "Typed it"
        case .press(let combo):
            if combo.key == .special(.return) { pressReturnKey() }
            if combo == KeyCombo("cmd+l") { focusedLabel = World.addressBar.label }
            if combo == KeyCombo("cmd+t") { show("new tab") }
            return "Pressed \(combo)"
        case .scroll(let direction, _):
            isScrolledDown = direction == .down && page.items.contains { $0.place == .below }
            return "Scrolled \(direction.rawValue)"
        case .copyText(let ids):
            result.clipboard = try ids.map { try item($0, in: screen).label }.joined(separator: "\n")
            return "Copied \(result.clipboard.count) characters"
        case .askUser, .finish:
            throw MacError.failed("Not something a Mac does.")
        }
    }

    private func item(_ id: ElementID, in screen: ScreenSnapshot?) throws -> Item {
        guard let latest, latest.id == screen?.id else { throw MacError.screenIsOld }
        guard latest.items.indices.contains(id.number - 1) else { throw MacError.elementGone }
        return latest.items[id.number - 1]
    }

    private func pressReturnKey() {
        guard let focusedLabel, let item = page.items.first(where: { $0.label == focusedLabel }) else { return }
        guard item.label == World.addressBar.label else { return apply(item.effect) }
        let text = result.typed.removeValue(forKey: focusedLabel) ?? ""
        if let url = try? ActionCodec.webAddress(text) { open(url) } else { show("search results") }
    }

    private func open(_ url: URL) {
        show(World.page(at: url))
    }

    private func apply(_ effect: Effect) {
        switch effect {
        case .nothing: break
        case .show(let page): show(page)
        case .record(let event):
            let text = page.items.compactMap { result.typed.removeValue(forKey: $0.label) }.joined(separator: " ")
            result.events.append(text.isEmpty ? event : "\(event): \(text)")
        }
    }
}

enum Effect: Sendable {
    case nothing
    case show(String)
    case record(String)
}

struct Item: Sendable {
    enum Place: Sendable { case top, below, fixed }
    var role: ElementRole
    var label: String
    /// What a click does, or Return in a field.
    var effect = Effect.nothing
    var place = Place.top
}

struct Page: Sendable {
    var app: AppIdentity
    var url: URL?
    var title: String
    var items: [Item]
}
