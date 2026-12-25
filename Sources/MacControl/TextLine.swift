import Core
import CoreGraphics

/// One line of text found in a picture of the window.
struct TextLine: Equatable, Sendable {
    var text: String
    /// Where it is on the screen.
    var frame: CGRect
}

extension TextLine {
    /// `box` is a share of the picture and is measured from its bottom left corner.
    init(text: String, box: CGRect, in window: CGRect) {
        self.text = text
        frame = CGRect(x: window.minX + box.minX * window.width, y: window.minY + (1 - box.maxY) * window.height,
                       width: box.width * window.width, height: box.height * window.height)
    }
}

extension ScreenReader.Result {
    /// Adds text found in a picture, except what is known already. Returns false if there was nothing new.
    mutating func add(_ lines: [TextLine]) -> Bool {
        let new = lines.filter { line in
            let text = line.text.oneLine(limit: .max)
            return !text.isEmpty && !items.contains { item in
                item.frame.contains(CGPoint(x: line.frame.midX, y: line.frame.midY))
                    && (item.role == .passwordField || item.label.contains(text) || item.value?.contains(text) == true)
            }
        }
        guard !new.isEmpty else { return false }
        items = inReadingOrder(items + new.map { Item(role: .text, label: $0.text.oneLine(limit: .max), frame: $0.frame, view: frame) }) { $0.frame }
        return true
    }
}
