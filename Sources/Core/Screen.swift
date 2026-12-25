import CoreGraphics
import Foundation

public struct AppIdentity: Hashable, Sendable {
    public var name: String
    public var bundleID: String
    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }
}

/// The app in front and, for a browser, its page address. Nothing else is read from the window to get this.
public struct FrontWindow: Equatable, Sendable {
    public var app: AppIdentity
    public var url: URL?
    /// Other web pages in this window, such as the second half of a split view. Known only after the screen was read.
    public var otherPages: [URL]
    public init(app: AppIdentity, url: URL? = nil, otherPages: [URL] = []) {
        self.app = app
        self.url = url
        self.otherPages = otherPages
    }
}

public enum ElementRole: String, Sendable, CaseIterable {
    case button, link, textField, passwordField, checkbox, radioButton, popUpButton, menuItem, tab, slider
    case heading, text, image, other

    public var isInteractive: Bool {
        switch self {
        case .heading, .text, .image, .other: false
        default: true
        }
    }

    /// The role in plain words, such as "text field".
    public var plainName: String {
        rawValue.reduce(into: "") { $0 += $1.isUppercase ? " " + $1.lowercased() : String($1) }
    }
}

public struct ScreenElement: Equatable, Sendable, Identifiable {
    public var id: ElementID
    public var role: ElementRole
    /// What a person would call it: its title, or the text itself.
    public var label: String
    /// What a field, checkbox or slider holds now. Always nil for a password field.
    public var value: String?
    /// Position on screen in points, measured from the top left of the main display.
    public var frame: CGRect
    public var isEnabled: Bool
    public var isFocused: Bool

    public init(id: ElementID, role: ElementRole, label: String, value: String? = nil,
                frame: CGRect = .zero, isEnabled: Bool = true, isFocused: Bool = false) {
        self.id = id
        self.role = role
        self.label = label
        self.value = value
        self.frame = frame
        self.isEnabled = isEnabled
        self.isFocused = isFocused
    }
}

/// What is visible in the front window at one moment.
public struct ScreenSnapshot: Equatable, Sendable, Identifiable {
    public enum Source: Sendable { case accessibility, textRecognition }

    public let id: UUID
    public var window: FrontWindow
    public var title: String?
    /// In reading order, numbered from 1.
    public var elements: [ScreenElement]
    public var source: Source
    /// True when the window held more than this list does.
    public var isCutShort: Bool

    public init(id: UUID = UUID(), window: FrontWindow, title: String? = nil, elements: [ScreenElement],
                source: Source = .accessibility, isCutShort: Bool = false) {
        self.id = id
        self.window = window
        self.title = title
        self.elements = elements
        self.source = source
        self.isCutShort = isCutShort
    }

    public func element(_ id: ElementID) -> ScreenElement? {
        elements.first { $0.id == id }
    }
}
