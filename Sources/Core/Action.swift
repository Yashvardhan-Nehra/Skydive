import Foundation

/// Points at one element in one `ScreenSnapshot`. Numbers start again at 1 with every snapshot.
public struct ElementID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let number: Int
    public init(_ number: Int) { self.number = number }
    public static func < (a: ElementID, b: ElementID) -> Bool { a.number < b.number }
    public var description: String { String(number) }
}

public enum ScrollDirection: String, Sendable, CaseIterable { case up, down, left, right }

public enum ScrollAmount: String, Sendable, CaseIterable {
    case little
    case page
    /// All the way in that direction.
    case end
}

/// Everything the app can do. A model can only pick from this list.
public enum Action: Equatable, Sendable {
    case openApp(String)
    case openURL(URL)
    case click(ElementID)
    /// Types into `into`, or wherever the cursor is when `into` is nil.
    case type(String, into: ElementID?, pressReturn: Bool)
    case press(KeyCombo)
    case scroll(ScrollDirection, ScrollAmount)
    /// Copies the full text of these elements, in this order.
    case copyText(from: [ElementID])
    case askUser(String)
    case finish(String)
}

extension Action {
    /// One short line for people and for the model's history, such as: Click “Submit”
    public func summary(on screen: ScreenSnapshot?) -> String {
        func name(_ id: ElementID) -> String {
            guard let label = screen?.element(id)?.label, !label.isEmpty else { return "item \(id)" }
            return "“\(label.oneLine(limit: 60))”"
        }
        switch self {
        case .openApp(let app):
            return "Open \(app)"
        case .openURL(let url):
            return "Go to \(((url.host() ?? "") + url.path()).oneLine(limit: 80))"
        case .click(let id):
            return "Click \(name(id))"
        case .type(let text, let id, let pressReturn):
            let place = id.map { " into \(name($0))" } ?? ""
            return "Type “\(text.oneLine(limit: 80))”\(place)\(pressReturn ? " and press Return" : "")"
        case .press(let combo):
            return "Press \(combo)"
        case .scroll(let direction, let amount):
            switch amount {
            case .little: return "Scroll \(direction.rawValue) a little"
            case .page: return "Scroll \(direction.rawValue)"
            case .end: return "Scroll all the way \(direction.rawValue)"
            }
        case .copyText(let ids):
            return "Copy \(ids.map(name).joined(separator: ", ").oneLine(limit: 120))"
        case .askUser(let question):
            return "Ask: \(question.oneLine(limit: 120))"
        case .finish(let message):
            return "Finish: \(message.oneLine(limit: 120))"
        }
    }
}

extension String {
    /// The text on one line, cut to `limit` characters with an ellipsis.
    public func oneLine(limit: Int) -> String {
        let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count <= limit ? line : line.prefix(max(0, limit - 1)) + "…"
    }
}
