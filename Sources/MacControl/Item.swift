import Core
import CoreGraphics

/// One line of the list, and the accessibility elements it stands for.
struct Item {
    struct Part {
        var element: any UIElement
        /// What the app itself called it when it was read.
        var name: String?
        var text = ""
        /// What goes between this part and the one before.
        var space = ""
    }

    var role: ElementRole
    var label = ""
    var value: String?
    /// The part that can be seen.
    var frame: CGRect
    /// The window or scroll area that it can be seen in.
    var view: CGRect
    var isEnabled = true
    var isFocused = false
    /// Several for a sentence that came in pieces. None for text found in a picture.
    var parts: [Part] = []
    /// The paragraph or other block of a web page that it is in. Nil outside of web pages.
    var block: AnyHashable?
}

extension [Item] {
    /// Joins the pieces of a sentence or caption that an app reports one by one.
    /// Links in a sentence are also listed on their own, right after it.
    func joined() -> [Item] {
        var result: [Item] = []
        var rest = self[...]
        while let first = rest.popFirst() {
            guard first.isRunning else { result.append(first); continue }
            var run = [first]
            while let next = rest.first, next.goesOn(from: run[run.count - 1]) { run.append(rest.removeFirst()) }
            // Dots and lines between links are not worth a line of their own.
            if run.contains(where: { $0.role == .text && $0.label.hasWords }) { result.append(sentence(from: run)) }
            result += run.filter { $0.role == .link }
        }
        return result
    }

    private func sentence(from run: [Item]) -> Item {
        var sentence = run[0]
        sentence.role = .text
        for (last, next) in zip(run, run.dropFirst()) {
            let space = next.space(after: last)
            sentence.label += space + next.label
            sentence.frame = sentence.frame.union(next.frame)
            var parts = next.parts
            if !parts.isEmpty { parts[0].space = space }
            sentence.parts += parts
        }
        return sentence
    }
}

extension Item {
    fileprivate var isRunning: Bool { role == .text || role == .link }

    /// True when this is the next piece of the same sentence, on the same line or the one below.
    fileprivate func goesOn(from last: Item) -> Bool {
        guard isRunning else { return false }
        let line = min(frame.height, last.frame.height)
        let isSameBlock = block != nil && block == last.block
        if isBeside(last) { return gap(to: last) < line * 0.4 && (isSameBlock || gap(to: last) > -line) }

        guard abs(frame.minY - last.frame.maxY) < line * 0.5 else { return false }
        // Lines in blocks of their own are often a list or a menu. A small letter shows that a sentence goes on.
        let isSameSize = max(frame.height, last.frame.height) < line * 1.3
        let startsSmall = label.first { !$0.isWhitespace }?.isLowercase == true
        return isSameBlock || block != nil && last.block != nil && isSameSize && startsSmall && gap(to: last) < 0
    }

    fileprivate func space(after last: Item) -> String {
        guard let start = label.first, let end = last.label.last, !start.isWhitespace, !end.isWhitespace else { return "" }
        // Pieces of one word touch. Within several lines of text the frames can't tell.
        let touches = isBeside(last) && abs(gap(to: last)) < min(frame.height, last.frame.height) * 0.1
        return touches || ".,;:!?)]}…".contains(start) ? "" : " "
    }

    private func isBeside(_ other: Item) -> Bool {
        let overlap = min(frame.maxY, other.frame.maxY) - max(frame.minY, other.frame.minY)
        return overlap > min(frame.height, other.frame.height) / 2
    }

    /// The space between the two from left to right. Negative if one is above the other.
    private func gap(to other: Item) -> CGFloat {
        max(frame.minX - other.frame.maxX, other.frame.minX - frame.maxX)
    }
}

extension String {
    fileprivate var hasWords: Bool { !allSatisfy { $0.isPunctuation || $0.isWhitespace || $0 == "|" } }
}

/// Rows from top to bottom, each from left to right. Columns inside a row are ordered the same way, however deep.
func inReadingOrder<Thing>(_ things: [Thing], frame: (Thing) -> CGRect) -> [Thing] {
    guard things.count > 1 else { return things }
    let rows = groups(things) { (frame($0).minY, frame($0).maxY) }
    if rows.count > 1 { return rows.flatMap { inReadingOrder($0, frame: frame) } }
    let columns = groups(things) { (frame($0).minX, frame($0).maxX) }
    if columns.count > 1 { return columns.flatMap { inReadingOrder($0, frame: frame) } }
    return things.sorted { (frame($0).minY, frame($0).minX) < (frame($1).minY, frame($1).minX) }
}

/// Puts things together whose spans overlap by more than a hair.
private func groups<Thing>(_ things: [Thing], span: (Thing) -> (start: CGFloat, end: CGFloat)) -> [[Thing]] {
    var groups: [[Thing]] = []
    var end = -CGFloat.infinity
    for thing in things.sorted(by: { span($0).start < span($1).start }) {
        if span(thing).start > end - 3 { groups.append([thing]) } else { groups[groups.count - 1].append(thing) }
        end = max(end, span(thing).end)
    }
    return groups
}
