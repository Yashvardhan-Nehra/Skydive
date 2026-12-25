@preconcurrency import ApplicationServices
import Core
import Foundation

/// An element of another app, reached through the Accessibility API.
struct AXElement: UIElement {
    let ref: AXUIElement

    var key: AnyHashable { ref }

    func read(_ attributes: [Attribute]) throws -> Facts {
        var answers: CFArray?
        try check(AXUIElementCopyMultipleAttributeValues(ref, attributes.map(\.rawValue) as CFArray, [], &answers))
        var facts = Facts()
        for (attribute, answer) in zip(attributes, answers as? [AnyObject] ?? []) { facts[attribute] = try plain(answer) }
        return facts
    }

    func text(in range: NSRange) throws -> String? {
        var range = CFRange(location: range.location, length: range.length)
        guard let wanted = AXValueCreate(.cfRange, &range) else { return nil }
        var text: CFTypeRef?
        try check(AXUIElementCopyParameterizedAttributeValue(ref, kAXStringForRangeParameterizedAttribute as CFString, wanted, &text))
        return text as? String
    }

    func element(at point: CGPoint) throws -> (any UIElement)? {
        var element: AXUIElement?
        try check(AXUIElementCopyElementAtPosition(ref, Float(point.x), Float(point.y), &element))
        return element.map(AXElement.init)
    }

    func actions() throws -> [String] {
        var names: CFArray?
        try check(AXUIElementCopyActionNames(ref, &names))
        return names as? [String] ?? []
    }

    func perform(_ action: String) throws -> Bool {
        let result = AXUIElementPerformAction(ref, action as CFString)
        // An app that opens a dialog in response answers too late, but it did act.
        if result == .cannotComplete { return true }
        try check(result)
        return result == .success
    }

    func set(_ attribute: Attribute, to value: Any) throws {
        // Electron says that it does not know the switch for its pages, but turns them on all the same.
        try check(AXUIElementSetAttributeValue(ref, attribute.rawValue as CFString, value as CFTypeRef))
    }

    /// Everything else only means that this element lacks the attribute or action.
    private func check(_ result: AXError) throws {
        switch result {
        case .apiDisabled: throw MacError.controlNotAllowed
        case .invalidUIElement: throw MacError.elementGone
        case .cannotComplete: throw MacError.failed("The app in front is not answering. Try again in a moment.")
        default: break
        }
    }

    private func plain(_ value: AnyObject) throws -> Any? {
        switch CFGetTypeID(value) {
        case AXUIElementGetTypeID():
            return AXElement(ref: value as! AXUIElement)
        case CFArrayGetTypeID():
            return (value as? [AnyObject])?.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? AXElement(ref: $0 as! AXUIElement) : nil } as [any UIElement]?
        case CFAttributedStringGetTypeID():
            return (value as? NSAttributedString)?.string
        case AXValueGetTypeID():
            return try unpack(value as! AXValue)
        case CFNullGetTypeID():
            return nil
        default:
            return value
        }
    }

    private func unpack(_ value: AXValue) throws -> Any? {
        switch AXValueGetType(value) {
        case .cgPoint:
            var point = CGPoint.zero
            return AXValueGetValue(value, .cgPoint, &point) ? point : nil
        case .cgSize:
            var size = CGSize.zero
            return AXValueGetValue(value, .cgSize, &size) ? size : nil
        case .cfRange:
            var range = CFRange()
            return AXValueGetValue(value, .cfRange, &range) ? NSRange(location: range.location, length: range.length) : nil
        case .axError:
            var error = AXError.success
            AXValueGetValue(value, .axError, &error)
            if error == .apiDisabled { try check(error) }
            return nil
        default:
            return nil
        }
    }
}
