import Core
import Foundation

/// Finds what a person means by a name such as "the submit button".
public struct LabelFinder: LabelFinding {
    public init() {}

    private typealias Candidate = (element: ScreenElement, label: [String])

    public func find(_ name: String, in screen: ScreenSnapshot) -> LabelMatch {
        let name = Self.words(name)
        let (nameAlone, roles) = Self.withoutRole(name)
        let usable: [Candidate] = screen.elements.filter(\.isEnabled).map { ($0, Self.words($0.label)) }

        for group in [usable.filter(\.element.role.isInteractive), usable.filter { !$0.element.role.isInteractive }] {
            let ofRole = group.filter { roles.contains($0.element.role) }
            let found = Self.closest(to: name, in: group, .whole) ?? Self.closest(to: nameAlone, in: ofRole)
                ?? Self.closest(to: name, in: group) ?? Self.closest(to: nameAlone, in: group)
            if let found { return found.count == 1 ? .one(found[0]) : .several(found) }
        }
        return .none
    }

    // MARK: Roles

    private static let roleNames: [String: Set<ElementRole>] = [
        "button": [.button, .popUpButton, .radioButton], "link": [.link], "tab": [.tab], "field": [.textField, .passwordField],
        "box": [.textField, .passwordField, .checkbox], "checkbox": [.checkbox], "menu": [.popUpButton, .menuItem], "item": [.menuItem],
        "slider": [.slider], "heading": [.heading], "image": [.image], "picture": [.image],
    ]

    /// Splits "name text field" into "name" and the roles that a field can have.
    private static func withoutRole(_ name: [String]) -> ([String], Set<ElementRole>) {
        guard let last = name.last, let roles = roleNames[last], name.count > 1 else { return (name, []) }
        var rest = Array(name.dropLast())
        if rest.count > 1, ["text", "check", "radio", "menu"].contains(rest.last!) { rest.removeLast() }
        return (rest, roles)
    }

    // MARK: Matching

    private enum Fit: Int { case whole, start, inside }

    /// The elements whose labels fit best, or nil if none fits at least as well as `limit`.
    private static func closest(to name: [String], in candidates: [Candidate], _ limit: Fit = .inside) -> [ElementID]? {
        let fits = candidates.compactMap { candidate in fit(of: name.joined(), in: candidate.label).map { ($0.rawValue, candidate.element.id) } }
        guard let best = fits.map(\.0).min(), best <= limit.rawValue else { return nil }
        return fits.filter { $0.0 == best }.map(\.1)
    }

    /// Compares whole words but ignores the spaces between them, so "log in" finds "Login".
    private static func fit(of name: String, in label: [String]) -> Fit? {
        guard !name.isEmpty else { return nil }
        if label.joined() == name { return .whole }
        for start in label.indices {
            var run = ""
            for word in label[start...] where run.count < name.count {
                run += word
                if run == name { return start == 0 ? .start : .inside }
            }
        }
        return nil
    }

    /// The words without case, accents or punctuation. "Don’t save…" gives ["dont", "save"].
    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "&", with: " and ").filter { !"'’‘".contains($0) }
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
