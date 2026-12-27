import AppKit
import Carbon
import Common

/// Feeds DoubleTapModifierState with keyboard and mouse events, but only while the active mode has double-tap bindings
@MainActor
final class DoubleTapModifierMonitor {
    static let shared = DoubleTapModifierMonitor()

    private var bindings: [UInt: HotkeyBinding] = [:]
    private var state = DoubleTapModifierState()
    private var monitors: [Any] = []

    private init() {}

    /// - Parameter bindings: double-tap bindings by the raw value of their modifier
    func setBindings(_ bindings: [UInt: HotkeyBinding]) {
        self.bindings = bindings
        // The first tap must not be carried over to another mode, app or config
        state = DoubleTapModifierState(heldModifiers: NSEvent.modifierFlags)
        if isUnitTest { return }
        if bindings.isEmpty {
            uninstall()
        } else {
            installIfNeeded()
        }
    }

    /// Must be called when a hotkey is triggered, because the monitors don't see the key of the hotkey.
    /// Otherwise, quick alt-1, alt-2 looks like alt-alt
    func cancelPendingTap() {
        state.cancel()
    }

    private func installIfNeeded() {
        if !monitors.isEmpty { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { @MainActor [weak self] event in
            self?.handle(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { @MainActor [weak self] event in
            self?.handle(event)
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    private func uninstall() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors = []
    }

    private func handle(_ event: NSEvent) {
        // Key presses are invisible during Secure Input. It's impossible to tell shift-shift from typing 'AB'
        guard event.type == .flagsChanged && !IsSecureEventInputEnabled() else {
            state.cancel()
            return
        }
        if let modifier = state.handleFlagsChanged(event.modifierFlags, at: event.timestamp),
           let binding = bindings[modifier.droppingSides.rawValue]
        {
            onHotkeyPressed(binding)
        }
    }
}
