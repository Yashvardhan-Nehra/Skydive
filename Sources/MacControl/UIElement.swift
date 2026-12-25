import CoreGraphics
import Foundation

/// One element of an app's window: a button, a piece of text, or a box that holds others.
///
/// Every call is a question to that app and takes time, so ask for everything at once.
/// Throws `controlNotAllowed`, `elementGone`, or `failed` when the app does not answer.
protocol UIElement {
    /// The same for every copy of one element.
    var key: AnyHashable { get }
    func read(_ attributes: [Attribute]) throws -> Facts
    func text(in range: NSRange) throws -> String?
    func element(at point: CGPoint) throws -> (any UIElement)?
    func actions() throws -> [String]
    /// Returns false if the element would not do it.
    func perform(_ action: String) throws -> Bool
    /// Some apps say yes and do nothing, so read it again if it matters.
    func set(_ attribute: Attribute, to value: Any) throws
}

enum Attribute: String {
    case role = "AXRole"
    case subrole = "AXSubrole"
    case roleDescription = "AXRoleDescription"
    case title = "AXTitle"
    case description = "AXDescription"
    case titleElement = "AXTitleUIElement"
    case placeholder = "AXPlaceholderValue"
    case help = "AXHelp"
    case value = "AXValue"
    case visibleRange = "AXVisibleCharacterRange"
    case selectedRange = "AXSelectedTextRange"
    case selectedText = "AXSelectedText"
    case position = "AXPosition"
    case size = "AXSize"
    case enabled = "AXEnabled"
    case focused = "AXFocused"
    case selected = "AXSelected"
    case parent = "AXParent"
    case children = "AXChildren"
    case visibleChildren = "AXVisibleChildren"
    case visibleRows = "AXVisibleRows"
    case header = "AXHeader"
    // Windows and web pages
    case windows = "AXWindows"
    case focusedWindow = "AXFocusedWindow"
    case mainWindow = "AXMainWindow"
    case focusedElement = "AXFocusedUIElement"
    case modal = "AXModal"
    case minimized = "AXMinimized"
    case document = "AXDocument"
    case url = "AXURL"
    case loaded = "AXLoaded"
    case busy = "AXElementBusy"
    // Menus
    case menuBar = "AXMenuBar"
    case shortcutCharacter = "AXMenuItemCmdChar"
    case shortcutKey = "AXMenuItemCmdVirtualKey"
    case shortcutModifiers = "AXMenuItemCmdModifiers"
    // Asking for a page's elements
    case enhancedInterface = "AXEnhancedUserInterface"
    case manualAccessibility = "AXManualAccessibility"
}

/// What an element answered. Questions without an answer are left out.
typealias Facts = [Attribute: Any]

extension Facts {
    var role: String { self[.role] as? String ?? "" }
    var subrole: String { self[.subrole] as? String ?? "" }
    var frame: CGRect { CGRect(origin: self[.position] as? CGPoint ?? .zero, size: self[.size] as? CGSize ?? .zero) }
    /// What the app itself calls the element.
    var name: String? { text(.title) ?? text(.description) }

    /// Nil if there is nothing to see.
    func text(_ attribute: Attribute) -> String? {
        let text = switch self[attribute] {
        case let text as String: text
        case let number as NSNumber: number.doubleValue.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        case let date as Date: date.formatted(date: .abbreviated, time: .shortened)
        default: ""
        }
        return text.allSatisfy(\.isWhitespace) ? nil : text
    }

    func number(_ attribute: Attribute) -> Int? { (self[attribute] as? NSNumber)?.intValue }
    func flag(_ attribute: Attribute) -> Bool? { number(attribute).map { $0 != 0 } }
    func element(_ attribute: Attribute) -> (any UIElement)? { self[attribute] as? any UIElement }
    func elements(_ attribute: Attribute) -> [any UIElement] { self[attribute] as? [any UIElement] ?? [] }
}
