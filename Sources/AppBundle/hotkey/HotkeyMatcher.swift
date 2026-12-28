import AppKit
import HotKey

enum KeyboardEvent {
    case keyDown(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, isAutorepeat: Bool)
    case keyUp(keyCode: UInt32)
    /// - Parameter mouseDownsCount: how many times mouse buttons have been pressed so far
    case flagsChanged(modifiers: NSEvent.ModifierFlags, time: TimeInterval, mouseDownsCount: UInt32)
}

enum KeyboardEventReaction: Equatable {
    /// Let the focused app have the event
    case pass
    /// Hide the event from the focused app
    case swallow
    case trigger(HotkeyBinding, swallow: Bool)

    var isSwallowed: Bool {
        switch self {
            case .pass: false
            case .swallow: true
            case .trigger(_, let swallow): swallow
        }
    }
}

/// Decides what to do with every keyboard event. Pure: it doesn't know where the events come from
struct HotkeyMatcher: Sendable {
    fileprivate struct Candidate {
        let modifiers: NSEvent.ModifierFlags
        let binding: HotkeyBinding
    }

    // Candidates are sorted by priority
    private var keyCombos: [UInt32: [Candidate]] = [:]
    private var doubleTaps: [Candidate] = []

    private var swallowedKeyCodes: Set<UInt32> = []
    private var doubleTapState = DoubleTapModifierState()
    private var mouseDownsCount: UInt32 = 0

    mutating func setBindings(_ bindings: some Sequence<HotkeyBinding>) {
        keyCombos = [:]
        doubleTaps = []
        // 'lalt-h' takes precedence over 'alt-h'. The description makes the order of the rest predictable
        for binding in bindings.sorted(by: { ($1.sidesCount, $0.descriptionWithKeyCode) < ($0.sidesCount, $1.descriptionWithKeyCode) }) {
            switch binding.trigger {
                case .keyCombo(let modifiers, let key):
                    keyCombos[key.carbonKeyCode, default: []].append(Candidate(modifiers: modifiers, binding: binding))
                case .doubleTapModifier(let modifier):
                    doubleTaps.append(Candidate(modifiers: modifier, binding: binding))
            }
        }
        // The first tap must not be carried over to another mode, app or config
        doubleTapState.cancel()
        // Don't touch swallowedKeyCodes. If the hotkey switches the mode, then its key is still held at this moment
    }

    mutating func handle(_ event: KeyboardEvent) -> KeyboardEventReaction {
        switch event {
            case .keyDown(let keyCode, let modifiers, let isAutorepeat):
                doubleTapState.cancel()
                if isAutorepeat {
                    // Hotkeys don't autorepeat. If the first event was swallowed then the app must not see the rest
                    return swallowedKeyCodes.contains(keyCode) ? .swallow : .pass
                }
                guard let binding = keyCombos[keyCode]?.firstMatch(modifiers) else {
                    swallowedKeyCodes.remove(keyCode) // In case if keyUp was lost
                    return .pass
                }
                swallowedKeyCodes.insert(keyCode)
                return .trigger(binding, swallow: true)
            case .keyUp(let keyCode):
                // A lone keyUp confuses apps. The modifiers might be already released, the mode might be already different
                return swallowedKeyCodes.remove(keyCode) == nil ? .pass : .swallow
            case .flagsChanged(let modifiers, let time, let mouseDownsCount):
                if self.mouseDownsCount != mouseDownsCount {
                    self.mouseDownsCount = mouseDownsCount
                    doubleTapState.cancel()
                }
                guard let modifier = doubleTapState.handleFlagsChanged(modifiers, at: time),
                      let binding = doubleTaps.firstMatch(modifier)
                else { return .pass }
                // Never swallow modifiers. Otherwise, apps think that they are stuck
                return .trigger(binding, swallow: false)
        }
    }

    /// The hotkey was triggered, and its key hasn't been released yet
    func isSwallowed(keyCode: UInt32) -> Bool { swallowedKeyCodes.contains(keyCode) }
}

extension [HotkeyMatcher.Candidate] {
    fileprivate func firstMatch(_ pressed: NSEvent.ModifierFlags) -> HotkeyBinding? {
        first { $0.modifiers.matches(pressed: pressed) }?.binding
    }
}

extension HotkeyBinding {
    fileprivate var sidesCount: Int {
        switch trigger {
            case .keyCombo(let modifiers, _), .doubleTapModifier(let modifiers): modifiers.sidesCount
        }
    }
}
