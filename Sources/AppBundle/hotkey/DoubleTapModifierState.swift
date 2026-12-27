import AppKit

/// Detects two clean taps of the same modifier. Pure: it doesn't know where the events come from
struct DoubleTapModifierState: Equatable {
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    /// It limits both the duration of a single tap, and the time between the ends of two taps
    static let threshold: TimeInterval = 0.35

    private struct Moment: Equatable {
        let modifier: NSEvent.ModifierFlags
        let time: TimeInterval
    }

    private var heldModifiers: NSEvent.ModifierFlags
    private var press: Moment? = nil
    private var lastTap: Moment? = nil

    init(heldModifiers: NSEvent.ModifierFlags = []) {
        self.heldModifiers = heldModifiers.intersection(Self.relevantModifiers)
    }

    /// Something else happened: a key or a mouse button was pressed, a hotkey was triggered, etc
    mutating func cancel() {
        press = nil
        lastTap = nil
    }

    /// Returns the modifier if the event completes the double tap
    mutating func handleFlagsChanged(_ rawFlags: NSEvent.ModifierFlags, at time: TimeInterval) -> NSEvent.ModifierFlags? {
        let previous = heldModifiers
        heldModifiers = rawFlags.intersection(Self.relevantModifiers)

        if previous.isEmpty, isSingleModifier(heldModifiers) {
            press = Moment(modifier: heldModifiers, time: time)
            return nil
        }
        guard heldModifiers.isEmpty, let press, time - press.time <= Self.threshold else {
            cancel() // Another modifier is involved, or the modifier was held for too long
            return nil
        }
        self.press = nil
        if let lastTap, lastTap.modifier == press.modifier, time - lastTap.time <= Self.threshold {
            self.lastTap = nil
            return press.modifier
        }
        lastTap = Moment(modifier: press.modifier, time: time)
        return nil
    }
}

private func isSingleModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
    flags == .command || flags == .option || flags == .control || flags == .shift
}
