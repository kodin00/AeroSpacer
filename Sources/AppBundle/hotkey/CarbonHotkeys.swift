import AppKit
import Common
import HotKey

@MainActor private var hotkeys: [String: HotKey] = [:]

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
                hotkeys[id] = HotKey(key: keyCode, modifiers: modifiers, keyDownHandler: { onHotkeyPressed(binding) })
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
