import AppKit
import Carbon.HIToolbox
import Core
import Testing
@testable import Voice

struct HoldDecisionTests {
    /// Runs made-up events at made-up times and returns what came of them.
    private func outcomes(_ events: [(HoldDecision.Event, TimeInterval)]) -> [HoldDecision.Outcome] {
        var decision = HoldDecision()
        return events.compactMap { decision.handle($0, at: $1) }
    }

    @Test func aLongHoldIsSpeech() {
        #expect(outcomes([(.down, 10), (.timePassed, 10.1), (.timePassed, 10.21), (.timePassed, 11), (.up, 12)]) == [.press, .release])
    }

    @Test func aShortPressDoesNothing() {
        #expect(outcomes([(.down, 10), (.timePassed, 10.19), (.up, 10.19), (.timePassed, 10.5)]) == [])
    }

    @Test func aShortcutNeverStartsTheMicrophone() {
        #expect(outcomes([(.down, 10), (.otherKey, 10.1), (.timePassed, 10.3), (.timePassed, 12), (.up, 13)]) == [])
    }

    @Test func aKeyThatJoinsLaterCancels() {
        #expect(outcomes([(.down, 10), (.timePassed, 10.21), (.otherKey, 10.4), (.otherKey, 10.5), (.up, 11)]) == [.press, .cancel])
    }

    @Test func theNextHoldWorksAfterAShortcut() {
        #expect(outcomes([(.down, 10), (.otherKey, 10.1), (.up, 10.2), (.down, 10.3), (.timePassed, 10.51), (.up, 11)]) == [.press, .release])
    }

    @Test func otherKeysAloneDoNothing() {
        #expect(outcomes([(.otherKey, 10), (.timePassed, 11), (.up, 12)]) == [])
    }
}

struct HoldModifierTests {
    @Test(arguments: [
        (HoldKey.rightOption, 61, 0x80140, HoldDecision.Event.down),
        (.rightOption, 61, 0x100, .up),
        (.rightOption, 58, 0x80120, .up), // Left Option
        (.rightOption, 56, 0xA0142, .otherKey), // Shift joins in
        (.rightOption, 61, 0xA0142, .otherKey), // Shift was down first
        (.rightOption, 61, 0x90140, .down), // Caps Lock is on
        (.rightCommand, 54, 0x100110, .down),
        (.rightCommand, 55, 0x100108, .up), // Left Command
        (.rightCommand, 61, 0x180150, .otherKey), // Option joins in
    ])
    func readsModifierKeys(key: HoldKey, keyCode: UInt16, flags: UInt, meaning: HoldDecision.Event) throws {
        #expect(try #require(HoldModifier(key)).meaning(ofKey: keyCode, flags: flags) == meaning)
    }
}

@MainActor
struct HoldKeyMonitorTests {
    private let keys = MadeUpKeyboard()
    private let log = Log()
    private let monitor: HoldKeyMonitor

    init() {
        monitor = HoldKeyMonitor(key: .rightOption, onDown: { [log] in log.downs += 1 }, onPress: { [log] in log.lines.append("press") },
                                 onRelease: { [log] in log.lines.append("release") }, onCancel: { [log] in log.lines.append("cancel") },
                                 keyboard: keys.keyboard)
        monitor.start()
    }

    @Test func pressAndRelease() async throws {
        keys.pressRightOption()
        #expect(log.downs == 1 && log.lines.isEmpty)
        try await log.waitFor(["press"])
        keys.releaseRightOption()
        #expect(log.lines == ["press", "release"])
    }

    @Test func anotherKeyCancelsAtOnce() async throws {
        keys.pressRightOption()
        try await log.waitFor(["press"])
        keys.pressE()
        keys.releaseRightOption()
        #expect(log.lines == ["press", "cancel"])
    }

    @Test func aKeyThatMacOSOnlyReportsLaterCancelsToo() async throws {
        keys.lastKeyPress = ProcessInfo.processInfo.systemUptime - 0.01
        keys.pressRightOption()
        try await log.waitFor(["press"]) // The key before the hold did not count.
        keys.lastKeyPress = ProcessInfo.processInfo.systemUptime
        try await log.waitFor(["press", "cancel"])
    }

    @Test func keysTheAppSendsDoNotCount() async throws {
        keys.pressRightOption()
        keys.pressE(fromThisApp: true)
        try await log.waitFor(["press"])
        keys.pressE(fromThisApp: true)
        keys.releaseRightOption()
        #expect(log.lines == ["press", "release"])
    }

    @Test func ordinaryKeysAreWatchedOnlyDuringAHold() async throws {
        #expect(!keys.isWatching(.keyDown))
        keys.pressRightOption()
        #expect(keys.isWatching(.keyDown))
        keys.releaseRightOption()
        try await waitUntil { !keys.isWatching(.keyDown) }
    }

    @Test func stoppingEndsAHold() async throws {
        keys.pressRightOption()
        try await log.waitFor(["press"])
        monitor.stop()
        #expect(log.lines == ["press", "cancel"])
        #expect(!keys.isWatching(.flagsChanged))
    }
}

struct HotKeyTests {
    @Test(arguments: [(kEventHotKeyPressed, true), (kEventHotKeyReleased, false)])
    func readsItsOwnEvents(kind: Int, isDown: Bool) throws {
        let hotKey = try #require(HotKey.read(madeUpEvent(kind: kind, signature: HotKey.signature)))
        #expect(hotKey == (7, isDown))
    }

    @Test func leavesOtherEventsAlone() throws {
        #expect(try HotKey.read(madeUpEvent(kind: kEventHotKeyPressed, signature: 1)) == nil)
    }

    private func madeUpEvent(kind: Int, signature: OSType) throws -> EventRef {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, EventAttributes(kEventAttributeNone), &event)
        var id = EventHotKeyID(signature: signature, id: 7)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        return try #require(event)
    }
}

/// Hands made-up events straight to the monitor. Nothing is sent to the Mac and no real key is watched.
@MainActor
private final class MadeUpKeyboard {
    private var readers: [(id: Int, kind: NSEvent.EventTypeMask, read: (NSEvent) -> Void)] = []
    private var lastID = 0
    var lastKeyPress: TimeInterval = 0

    var keyboard: Keyboard {
        Keyboard(watch: { [self] kind, read in
            lastID += 1
            readers.append((lastID, kind, read))
            return { [self, id = lastID] in readers.removeAll { $0.id == id } }
        }, secondsSinceKeyPress: { [self] in ProcessInfo.processInfo.systemUptime - lastKeyPress })
    }

    func isWatching(_ kind: NSEvent.EventTypeMask) -> Bool { readers.contains { $0.kind == kind } }
    func pressRightOption() { send(.flagsChanged, to: .flagsChanged, key: 61, flags: 0x80140) }
    func releaseRightOption() { send(.flagsChanged, to: .flagsChanged, key: 61, flags: 0x100) }
    func pressE(fromThisApp: Bool = false) { send(.keyDown, to: .keyDown, key: 14, flags: 0x80140, fromThisApp: fromThisApp) }

    private func send(_ type: CGEventType, to kind: NSEvent.EventTypeMask, key: CGKeyCode, flags: UInt64, fromThisApp: Bool = false) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!
        event.type = type
        event.flags = CGEventFlags(rawValue: flags)
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1e9)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: fromThisApp ? Int64(getpid()) : 0)
        if type == .keyDown { lastKeyPress = ProcessInfo.processInfo.systemUptime }
        for reader in readers where reader.kind == kind { reader.read(NSEvent(cgEvent: event)!) }
    }
}

@MainActor
private final class Log {
    var lines: [String] = []
    var downs = 0
    func waitFor(_ expected: [String]) async throws {
        try await waitUntil { lines.count >= expected.count }
        #expect(lines == expected)
    }
}

@MainActor
private func waitUntil(_ isTrue: () -> Bool) async throws {
    let start = ContinuousClock.now
    while !isTrue() {
        try #require(ContinuousClock.now - start < .seconds(10), "Waited too long")
        try await Task.sleep(for: .milliseconds(5))
    }
}
