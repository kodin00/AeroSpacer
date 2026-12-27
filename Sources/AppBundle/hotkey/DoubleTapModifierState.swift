import AppKit

struct DoubleTapModifierState: Equatable {
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    var threshold: TimeInterval = 0.35

    private var pendingModifier: NSEvent.ModifierFlags? = nil
    private var pressedAlone: Bool = false
    private var lastTapModifier: NSEvent.ModifierFlags? = nil
    private var lastTapTime: TimeInterval = 0

    mutating func handleKeyDown() {
        pressedAlone = false
        lastTapModifier = nil
    }

    mutating func handleFlagsChanged(
        _ rawFlags: NSEvent.ModifierFlags,
        at timestamp: TimeInterval,
    ) -> NSEvent.ModifierFlags? {
        let flags = rawFlags.intersection(Self.relevantModifiers)
        if flags.isEmpty {
            defer {
                pendingModifier = nil
                pressedAlone = false
            }
            guard let pending = pendingModifier, pressedAlone else {
                return nil
            }
            if lastTapModifier == pending, timestamp - lastTapTime <= threshold {
                lastTapModifier = nil
                return pending
            }
            lastTapModifier = pending
            lastTapTime = timestamp
            return nil
        }

        if pendingModifier == nil, isSingleModifier(flags) {
            pendingModifier = flags
            pressedAlone = true
        } else {
            pressedAlone = false
            lastTapModifier = nil
        }
        return nil
    }

    private func isSingleModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags == .command || flags == .option || flags == .control || flags == .shift
    }
}
