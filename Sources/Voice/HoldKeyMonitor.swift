import AppKit
import Carbon.HIToolbox
import Core

/// Watches the key that is held down while speaking.
///
/// `onDown` comes at once, before it is clear whether the person wants to speak.
/// `onPress` comes once the key has been down on its own for 0.2 seconds. After it comes exactly one of
/// `onRelease`, when the person lets go, or `onCancel`, when another key joins in and it was a shortcut after all.
@MainActor
public final class HoldKeyMonitor {
    /// Nil for Control-Option-Space, which is a whole shortcut by itself, so no other key can join in.
    private let modifier: HoldModifier?
    private let onDown: () -> Void
    private let onPress: () -> Void
    private let onRelease: () -> Void
    private let onCancel: () -> Void
    private let keyboard: Keyboard
    private var decision = HoldDecision()
    private var stopWatching: () -> Void = {}
    private var hotKey: HotKey?
    private var hold: Task<Void, Never>?
    private var lastOwnKey: TimeInterval = 0

    public convenience init(key: HoldKey, onDown: @escaping () -> Void, onPress: @escaping () -> Void,
                            onRelease: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.init(key: key, onDown: onDown, onPress: onPress, onRelease: onRelease, onCancel: onCancel, keyboard: Keyboard())
    }

    init(key: HoldKey, onDown: @escaping () -> Void, onPress: @escaping () -> Void, onRelease: @escaping () -> Void,
         onCancel: @escaping () -> Void, keyboard: Keyboard) {
        modifier = HoldModifier(key)
        self.onDown = onDown
        self.onPress = onPress
        self.onRelease = onRelease
        self.onCancel = onCancel
        self.keyboard = keyboard
    }

    isolated deinit {
        stopWatching()
    }

    /// Works in every app and needs no permission.
    public func start() {
        stop()
        if modifier == nil {
            hotKey = HotKey(keyCode: kVK_Space, modifiers: controlKey | optionKey) { [weak self] isDown in
                self?.handle(isDown ? .down : .up)
            }
        } else {
            stopWatching = keyboard.watch(.flagsChanged) { [weak self] in self?.read($0) }
        }
    }

    public func stop() {
        stopWatching()
        stopWatching = {}
        hotKey = nil
        handle(.otherKey)
        handle(.up)
    }

    private func read(_ event: NSEvent) {
        guard let modifier else { return }
        // Keys the app sends itself don't count, so the person can interrupt it while it types.
        if event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) {
            lastOwnKey = ProcessInfo.processInfo.systemUptime
            return
        }
        let isOrdinaryKey = event.type == .keyDown
        handle(isOrdinaryKey ? .otherKey : modifier.meaning(ofKey: event.keyCode, flags: event.modifierFlags.rawValue),
               at: event.timestamp)
    }

    private func handle(_ event: HoldDecision.Event, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let wasOpen = decision.isOpen
        switch decision.handle(event, at: time) {
        case .press: onPress()
        case .release: onRelease()
        case .cancel: onCancel()
        case nil: break
        }
        if decision.isOpen, !wasOpen {
            onDown()
            follow(holdSince: time)
        }
    }

    private func follow(holdSince start: TimeInterval) {
        // Ordinary keys are watched only during a hold, so the app is never told what is typed the rest of the time.
        let stopWatching = modifier == nil ? {} : keyboard.watch(.keyDown) { [weak self] in self?.read($0) }
        // Without this, macOS may slow down the timers of an app that only sits in the menu bar.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Hold to speak")
        hold?.cancel()
        hold = Task { [weak self] in
            while !Task.isCancelled, let self, decision.isOpen {
                let now = ProcessInfo.processInfo.systemUptime, age = keyboard.secondsSinceKeyPress()
                if modifier == nil || now - age <= max(start, lastOwnKey) {
                    handle(.timePassed)
                } else if age > 0.1 { // By then `read` would know if the app sent this key itself.
                    handle(.otherKey)
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            stopWatching()
            ProcessInfo.processInfo.endActivity(activity)
        }
    }
}

/// The real keyboard. Tests use a made-up one.
@MainActor
struct Keyboard {
    /// Passes on one kind of key event, in this app and all others, until the returned function is called.
    /// Ordinary keys in other apps come only if the app has the Accessibility permission for all apps.
    /// Shortcuts that macOS takes for itself, such as Command-Tab, never come.
    var watch: (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> () -> Void = { kind, onEvent in
        let monitors = [
            NSEvent.addLocalMonitorForEvents(matching: kind) { onEvent($0); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: kind, handler: onEvent),
        ].compactMap(\.self)
        return { monitors.forEach(NSEvent.removeMonitor) }
    }

    /// How long ago an ordinary key was pressed, also one that `watch` misses or that the app sent itself.
    /// This needs no permission, but macOS updates it only twice a second.
    var secondsSinceKeyPress: () -> TimeInterval = {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
    }
}
