import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox
import Core
import ScreenCaptureKit
import Vision

struct RealMachine: Machine {
    init() {
        // Set on this element, it applies to every request. One slow answer must not hold up a whole list.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
    }

    var now: ContinuousClock.Instant { .now }
    func sleep(for time: Duration) async throws { try await Task.sleep(for: time) }

    // MARK: Apps

    func frontApp() -> RunningApp? { NSWorkspace.shared.frontmostApplication.map(RunningApp.init) }

    func apps() -> [AppChoice] {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> AppChoice? in
            guard app.activationPolicy == .regular, let url = app.bundleURL else { return nil }
            return AppChoice(names: [app.localizedName ?? "", url.deletingPathExtension().lastPathComponent], url: url, isRunning: true)
        }
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities"].map { URL(filePath: $0) }
        return running + AppMatcher.apps(in: folders + [.applicationDirectory])
    }

    func open(_ app: URL) async throws -> RunningApp {
        RunningApp(try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()))
    }

    func open(_ page: URL, in browser: URL?) async throws -> RunningApp {
        let configuration = NSWorkspace.OpenConfiguration()
        guard let browser else { return RunningApp(try await NSWorkspace.shared.open(page, configuration: configuration)) }
        return RunningApp(try await NSWorkspace.shared.open([page], withApplicationAt: browser, configuration: configuration))
    }

    // MARK: Looking

    func mayControl(_ app: RunningApp) -> Bool { ControlPermission.isAllowed(for: app.bundleID.isEmpty ? nil : app.bundleID) }

    func element(for app: RunningApp) -> any UIElement { AXElement(ref: AXUIElementCreateApplication(app.pid)) }

    func openMenus(of app: RunningApp) -> [CGRect] {
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return windows().filter { $0.pid == app.pid && $0.level == menuLevel }.map(\.frame)
    }

    func isCovered(_ point: CGPoint, in app: RunningApp) -> Bool {
        guard let top = windows().first(where: { [getpid(), app.pid].contains($0.pid) && $0.frame.contains(point) }) else { return false }
        return top.pid == getpid() && (top.level > 0 || app.pid != getpid())
    }

    func letClicksThroughPanel(_ goThrough: Bool) async {
        await MainActor.run {
            for window in NSApplication.shared.windows where window.isVisible { window.ignoresMouseEvents = goThrough }
        }
        // The window server hears of it a moment later. The click itself also needs a moment to arrive.
        try? await Task.sleep(for: .milliseconds(goThrough ? 20 : 0))
    }

    /// From front to back.
    private func windows() -> [(pid: pid_t, level: Int, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID] as? pid_t, let level = window[kCGWindowLayer] as? Int,
                  let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (pid, level, frame)
        }
    }

    func textLines(of app: RunningApp, in frame: CGRect) async throws -> [TextLine]? {
        guard PicturePermission.isAllowed else { return nil }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let windows = content.windows.filter { $0.owningApplication?.processID == app.pid && $0.windowLayer == 0 }
        guard let window = windows.first(where: { $0.frame == frame }) ?? windows.first else { return nil }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        let picture = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)

        // The first time after an install, macOS needs about half a minute to get ready. That goes on in the background for the next time.
        let (answers, answer) = AsyncStream.makeStream(of: [TextLine].self)
        Task.detached {
            defer { answer.finish() }
            var request = RecognizeTextRequest()
            request.automaticallyDetectsLanguage = true
            guard let lines = try? await request.perform(on: picture) else { return }
            answer.yield(lines.compactMap { line in
                line.topCandidates(1).first.map { TextLine(text: $0.string, box: line.boundingBox.cgRect, in: window.frame) }
            })
        }
        Task.detached {
            try? await Task.sleep(for: .seconds(3))
            answer.finish()
        }
        return await answers.first { _ in true }
    }

    // MARK: Keys

    var maySendEvents: Bool { CGPreflightPostEventAccess() }

    @MainActor func keyboard() -> Keyboard {
        Keyboard(map: Self.keyMap(), isGuarded: IsSecureEventInputEnabled(),
                 belongsToPanel: NSApp.map { $0.keyWindow != nil && !$0.isActive } ?? false)
    }

    @MainActor private static func keyMap() -> KeyMap {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource, TISCopyCurrentASCIICapableKeyboardLayoutInputSource]
        let layouts = sources.lazy.compactMap { copy -> Data? in
            guard let source = copy()?.takeRetainedValue(), let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            return Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
        }
        guard let layout = layouts.first else { return KeyMap { _, _ in nil } }
        return layout.withUnsafeBytes { bytes in
            KeyMap { code, modifiers in
                let held = modifiers.reduce(0) { $0 | $1.carbonFlag } >> 8
                var (deadKeys, length) = (UInt32(0), 0)
                var characters = [UniChar](repeating: 0, count: 4)
                let result = UCKeyTranslate(
                    bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDown), UInt32(held),
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
                return result == noErr ? String(utf16CodeUnits: characters, count: length) : nil
            }
        }
    }

    func press(_ stroke: KeyStroke, in app: RunningApp) throws {
        for event in try downAndUp(stroke.code) {
            event.flags.formUnion(CGEventFlags(stroke.modifiers.map(\.eventFlag)))
            // Sent the usual way, Escape would set off this app's own stop key and never arrive.
            if stroke == KeyStroke(code: UInt16(kVK_Escape)) { event.postToPid(app.pid) } else { event.post(tap: .cghidEventTap) }
        }
    }

    func type(_ text: String) throws {
        let characters = Array(text.utf16)
        for event in try downAndUp(0) {
            event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
            event.post(tap: .cghidEventTap)
        }
    }

    /// Both are made before the first is sent, so that no key stays down.
    private func downAndUp(_ key: UInt16) throws -> [CGEvent] {
        try [true, false].map { isDown in try event { CGEvent(keyboardEventSource: $0, virtualKey: key, keyDown: isDown) } }
    }

    // MARK: Pointer

    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    func movePointer(to point: CGPoint) throws { try post([.mouseMoved], at: point) }
    func click(at point: CGPoint) throws { try post([.leftMouseDown, .leftMouseUp], at: point) }

    func scroll(at point: CGPoint, up: Int, left: Int) throws {
        let event = try event {
            CGEvent(scrollWheelEvent2Source: $0, units: .pixel, wheelCount: 2, wheel1: Int32(up), wheel2: Int32(left), wheel3: 0)
        }
        event.location = point
        event.post(tap: .cghidEventTap)
    }

    private func post(_ types: [CGEventType], at point: CGPoint) throws {
        let events = try types.map { type in
            let event = try event { CGEvent(mouseEventSource: $0, mouseType: type, mouseCursorPosition: point, mouseButton: .left) }
            event.setIntegerValueField(.mouseEventClickState, value: type == .mouseMoved ? 0 : 1)
            return event
        }
        for event in events { event.post(tap: .cghidEventTap) }
    }

    private func event(_ make: (CGEventSource?) -> CGEvent?) throws -> CGEvent {
        guard maySendEvents, let event = make(CGEventSource(stateID: .privateState)) else { throw MacError.controlNotAllowed }
        // The person may still hold down Option or another key. Only the flags that belong to arrows and the like stay.
        event.flags = event.flags.intersection([.maskNumericPad, .maskSecondaryFn])
        return event
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension RunningApp {
    init(_ app: NSRunningApplication) {
        let bundleID = app.bundleIdentifier ?? ""
        self.init(pid: app.processIdentifier, name: app.localizedName ?? bundleID, bundleID: bundleID, url: app.bundleURL)
    }
}

extension KeyCombo.Modifier {
    fileprivate var eventFlag: CGEventFlags {
        switch self {
        case .control: .maskControl
        case .option: .maskAlternate
        case .shift: .maskShift
        case .command: .maskCommand
        }
    }

    fileprivate var carbonFlag: Int {
        switch self {
        case .control: controlKey
        case .option: optionKey
        case .shift: shiftKey
        case .command: cmdKey
        }
    }
}
