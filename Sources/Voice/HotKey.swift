import Carbon.HIToolbox

/// A key combination that works in every app, needs no permission and does not reach the app in front.
/// It is taken over for as long as this object exists.
@MainActor
final class HotKey {
    nonisolated static let signature: OSType = 0x5650_4B59 // "VPKY"
    private static var callbacks: [UInt32: (Bool) -> Void] = [:]
    private static var lastID: UInt32 = 0
    private static let handler: Void = {
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            guard let event, let (id, isDown) = HotKey.read(event) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotKey.callbacks[id]?(isDown) }
            return noErr
        }, events.count, events, nil, nil)
    }()

    private let id: UInt32
    private var registration: EventHotKeyRef?

    init(keyCode: Int, modifiers: Int = 0, onChange: @escaping (_ isDown: Bool) -> Void) {
        _ = Self.handler
        Self.lastID += 1
        id = Self.lastID
        Self.callbacks[id] = onChange
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: Self.signature, id: id),
                            GetEventDispatcherTarget(), 0, &registration)
    }

    isolated deinit {
        UnregisterEventHotKey(registration)
        Self.callbacks[id] = nil
    }

    /// Which of our hot keys an event is about. Nil for anyone else's.
    nonisolated static func read(_ event: EventRef) -> (id: UInt32, isDown: Bool)? {
        var hotKey = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
        guard status == noErr, hotKey.signature == signature else { return nil }
        return (hotKey.id, GetEventKind(event) == UInt32(kEventHotKeyPressed))
    }
}

/// The Escape key, taken over only between `turnOn()` and `turnOff()`. Use it while a task or a recording runs.
@MainActor
public final class StopKey {
    private let onPress: () -> Void
    private var hotKeys: [HotKey] = []

    public init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    public func turnOn() {
        guard hotKeys.isEmpty else { return }
        // Escape also has to work while one of the hold keys is down.
        hotKeys = [0, optionKey, cmdKey, controlKey | optionKey].map { modifiers in
            HotKey(keyCode: kVK_Escape, modifiers: modifiers) { [onPress] isDown in if isDown { onPress() } }
        }
    }

    public func turnOff() {
        hotKeys = []
    }
}
