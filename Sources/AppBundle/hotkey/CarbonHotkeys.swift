import AppKit
import Common
import HotKey

@MainActor private var hotkeys: [String: HotKey] = [:]

/// The fallback for HotkeyEventTap. macOS consults event taps first, so normally Carbon never sees the keys that the tap
/// has swallowed. Carbon takes over when the tap is blind: Secure Input is active (e.g. password fields), macOS has
/// disabled the tap, or macOS didn't let us create it.
@MainActor
enum CarbonHotkeys {
    static func reset() {
        // Explicitly unregister all hotkeys. We cannot always rely on destruction of the HotKey object to trigger
        // unregistration because we might be running inside a hotkey handler that is keeping its HotKey object alive.
        for (_, key) in hotkeys {
            key.isEnabled = false
        }
        hotkeys = [:]
    }

    static func setBindings(_ bindings: [String: HotkeyBinding]) {
        for (id, hotkey) in hotkeys where !bindings.keys.contains(id) {
            hotkey.isEnabled = false
        }
        for (id, binding) in bindings {
            guard case .keyCombo(let modifiers, let keyCode) = binding.trigger else { continue }
            if let hotkey = hotkeys[id] {
                hotkey.isEnabled = true
            } else {
                hotkeys[id] = HotKey(key: keyCode, modifiers: modifiers, keyDownHandler: {
                    if !HotkeyEventTap.isHandling(keyCode: keyCode.carbonKeyCode) { onHotkeyPressed(binding) }
                })
            }
        }
    }
}

extension HotKey {
    fileprivate var isEnabled: Bool {
        get { !isPaused }
        set {
            if isEnabled != newValue {
                isPaused = !newValue
            }
        }
    }
}

/// Carbon can't distinguish sides, and it doesn't support double taps
func getCarbonFallbackBindings(_ bindings: [String: HotkeyBinding]) -> [String: HotkeyBinding] {
    // If there are both 'alt-h' and 'lalt-h' then Carbon can't tell which one was pressed. Better nothing than the wrong one
    let ambiguous: [(NSEvent.ModifierFlags, Key)] = bindings.values.compactMap {
        if case .keyCombo(let modifiers, let key) = $0.trigger, modifiers.sidesCount > 0 { (modifiers.droppingSides, key) } else { nil }
    }
    return bindings.filter { (_, binding) in
        guard case .keyCombo(let modifiers, let key) = binding.trigger, modifiers.sidesCount == 0 else { return false }
        return !ambiguous.contains { $0 == (modifiers, key) }
    }
}
