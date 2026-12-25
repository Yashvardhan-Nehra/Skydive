import AppKit
import SwiftUI

/// Keeps the floating panel just under the menu bar of the active screen while there is something to show.
final class PanelWindow {
    private let model: PanelModel
    private let window: FloatingPanel
    private let content: NSHostingView<PanelView>
    private let secondsSinceKeyPress: () -> Double
    private let moves: Bool
    /// Where the panel is, or where it is on its way to.
    private var place = NSRect.zero

    init(model: PanelModel, settings: SettingsModel, window: FloatingPanel = FloatingPanel(), moves: Bool = true,
         secondsSinceKeyPress: @escaping () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) }) {
        self.model = model
        self.window = window
        self.moves = moves
        self.secondsSinceKeyPress = secondsSinceKeyPress
        content = ClickableHostingView(rootView: PanelView(model: model, settings: settings))
        window.hold(content)
        window.keyboardChanged = { model.hasKeyboard = $0 }
        model.fadeOut = { [weak self] in await self?.fadeOut() }
    }

    func update() {
        let hadField = window.mayTakeKeyboard
        window.mayTakeKeyboard = model.needsKeyboard
        // Leaving the screen, even for a moment, is what hands the keyboard back to the other app.
        if model.showing == .nothing || (window.isKeyWindow && !model.needsKeyboard) { window.orderOut(nil) }
        guard model.showing != .nothing else { return }
        show()
        // Someone who is typing in another app would otherwise type the rest into the answer.
        if model.needsKeyboard, !hadField, model.showing == .typedRequest || secondsSinceKeyPress() > 2 { window.makeKey() }
    }

    private func show() {
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let old = place
        if let screen = NSScreen.main {
            // A full-screen app may hide the menu bar, but never the camera.
            let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 8
            place = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: top - size.height, width: size.width, height: size.height)
        } else {
            place.size = size
        }
        // The text keeps its place at the top while the panel grows or shrinks around it.
        content.frame = NSRect(x: 0, y: window.frame.height - size.height, width: size.width, height: size.height)

        let isNew = !window.isVisible
        if isNew { window.alphaValue = 0 }
        if isNew || old.maxY != place.maxY || old.midX != place.midX {
            window.setFrame(isNew && isLively ? place.offsetBy(dx: 0, dy: 16) : place, display: true)
        }
        animate(over: 0.18) {
            if self.window.frame != self.place { $0.setFrame(self.place, display: true) }
            $0.alphaValue = 1
        }
        if isNew { window.orderFrontRegardless() }
    }

    private var isLively: Bool { moves && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func fadeOut() async {
        guard isLively else { return }
        animate(over: 0.4) { $0.alphaValue = 0 }
        try? await Task.sleep(for: .seconds(0.4))
    }

    private func animate(over seconds: Double, _ change: (NSWindow) -> Void) {
        guard isLively else { return change(window) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            change(window.animator())
        }
    }
}

class FloatingPanel: NSPanel {
    /// Only while there is a field to type in. At all other times the keyboard stays with the app being controlled.
    var mayTakeKeyboard = false
    var keyboardChanged: (Bool) -> Void = { _ in }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = appName
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { mayTakeKeyboard }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        keyboardChanged(true)
    }

    override func resignKey() {
        super.resignKey()
        keyboardChanged(false)
    }

    func hold(_ content: NSView) {
        let radius = Look.radius
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.maskImage = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { bounds in
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            return true
        }
        background.maskImage?.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        background.maskImage?.resizingMode = .stretch
        let surface = Surface()
        surface.autoresizingMask = [.width, .height]
        content.autoresizingMask = [.minYMargin]
        background.addSubview(surface)
        background.addSubview(content)
        contentView = background
    }
}

/// The colour of the panel. A little of what is behind shines through.
private final class Surface: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let settings = NSWorkspace.shared
        Look.dusk.withAlphaComponent(settings.accessibilityDisplayShouldReduceTransparency ? 1 : 0.88).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Look.radius, yRadius: Look.radius).fill()
        Look.paper.withAlphaComponent(settings.accessibilityDisplayShouldIncreaseContrast ? 0.9 : 0.2).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Look.radius - 0.5, yRadius: Look.radius - 0.5).stroke()
    }
}

/// Buttons work on the first click, although the panel is not the active window.
private final class ClickableHostingView: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
