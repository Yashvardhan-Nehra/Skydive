import Core
import Foundation
import IOKit.hidsystem

/// Decides when a held key means speech. It is told about keys and time, and never looks at either itself.
struct HoldDecision {
    enum Event { case down, up, otherKey, timePassed }
    enum Outcome { case press, release, cancel }

    /// Shorter presses never start the microphone.
    static let minimumHold: TimeInterval = 0.2

    private enum State {
        case up
        case waiting(since: TimeInterval)
        case speaking
        /// It is a shortcut. Nothing happens until the hold key is up again.
        case shortcut
    }
    private var state = State.up

    /// True while more time or another key would still change something.
    var isOpen: Bool {
        switch state {
        case .waiting, .speaking: true
        case .up, .shortcut: false
        }
    }

    mutating func handle(_ event: Event, at time: TimeInterval) -> Outcome? {
        switch (state, event) {
        case (.up, .down):
            state = .waiting(since: time)
        case (.waiting(let start), .timePassed) where time - start >= Self.minimumHold:
            state = .speaking
            return .press
        case (.waiting, .otherKey):
            state = .shortcut
        case (.speaking, .otherKey):
            state = .shortcut
            return .cancel
        case (.speaking, .up):
            state = .up
            return .release
        case (_, .up):
            state = .up
        default:
            break
        }
        return nil
    }
}

/// Right Option or right Command, as they appear in modifier events. Each side of the keyboard has its own flag.
struct HoldModifier {
    private let keyCode: UInt16
    private let flag: Int32

    /// Nil for a hold key that is not a single modifier.
    init?(_ key: HoldKey) {
        switch key {
        case .rightOption: (keyCode, flag) = (61, NX_DEVICERALTKEYMASK)
        case .rightCommand: (keyCode, flag) = (54, NX_DEVICERCMDKEYMASK)
        case .controlOptionSpace: return nil
        }
    }

    /// Caps Lock is left out, because it can stay on while nothing is held.
    private static let allFlags = NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK | NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK
        | NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK | NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK | NX_SECONDARYFNMASK

    /// What a change of the modifier keys means for the hold key.
    func meaning(ofKey keyCode: UInt16, flags: UInt) -> HoldDecision.Event {
        guard flags & UInt(flag) != 0 else { return .up }
        let othersAreDown = flags & UInt(Self.allFlags & ~flag) != 0
        return keyCode == self.keyCode && !othersAreDown ? .down : .otherKey
    }
}
