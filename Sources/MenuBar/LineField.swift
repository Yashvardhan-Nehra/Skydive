import SwiftUI

/// A one-line field that holds the cursor as soon as it appears. SwiftUI only moves the cursor in a window that is already key.
struct LineField: NSViewRepresentable {
    let label: String
    let placeholder: String
    @Binding var text: String
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = CursorField()
        field.delegate = context.coordinator
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        let font = NSFont.systemFont(ofSize: 17)
        field.font = font.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 0) } ?? font
        field.textColor = Look.paper
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: field.font as Any, .foregroundColor: Look.paper.withAlphaComponent(0.6),
        ])
        field.cell?.setAccessibilityLabel(label)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LineField
        init(_ parent: LineField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}

private final class CursorField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}
