import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindow: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private var cameFrom: NSRunningApplication?
    private lazy var window = makeWindow()

    init(model: SettingsModel) { self.model = model }

    func show() {
        if !window.isVisible {
            cameFrom = NSWorkspace.shared.frontmostApplication
            window.center()
        }
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        model.windowClosed()
        // Without this the app would stay in front with no window, and the next request would have nothing to act on.
        guard NSApplication.shared.isActive, let cameFrom, cameFrom != .current else { return }
        NSApplication.shared.yieldActivation(to: cameFrom)
        cameFrom.activate(from: .current)
    }

    private func makeWindow() -> NSWindow {
        let height = min(720, (NSScreen.main?.visibleFrame.height ?? 720) - 60)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "\(appName) Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.contentView = NSHostingView(rootView: SettingsView(model: model, pickApp: { [weak self] in await self?.pickApp() }))
        window.contentMinSize = NSSize(width: 460, height: 320)
        window.setContentSize(NSSize(width: 520, height: height))
        window.delegate = self
        return window
    }

    private func pickApp() async -> String? {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.application]
        picker.directoryURL = URL(filePath: "/Applications")
        picker.message = "Choose an app that should stay private."
        picker.prompt = "Add"
        guard await picker.beginSheetModal(for: window) == .OK, let url = picker.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}
