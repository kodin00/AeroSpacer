import AppKit
import Common

@MainActor
final class DoubleTapModifierMonitor {
    static let shared = DoubleTapModifierMonitor()

    private var bindings: [UInt: HotkeyBinding] = [:]
    private var state = DoubleTapModifierState()
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    private init() {}

    /// - Parameter bindings: double-tap bindings by the raw value of their modifier
    func setBindings(_ bindings: [UInt: HotkeyBinding]) {
        self.bindings = bindings
        if isUnitTest { return }
        if bindings.isEmpty {
            uninstall()
        } else {
            installIfNeeded()
        }
    }

    private func installIfNeeded() {
        guard globalFlagsMonitor == nil else { return }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            let timestamp = event.timestamp
            Task.startUnstructured { @MainActor in
                self?.handleFlagsChanged(flags, at: timestamp)
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags, at: event.timestamp)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            Task.startUnstructured { @MainActor in
                self?.state.handleKeyDown()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.state.handleKeyDown()
            return event
        }
    }

    private func uninstall() {
        for monitor in [globalFlagsMonitor, localFlagsMonitor, globalKeyMonitor, localKeyMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        state = DoubleTapModifierState()
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags, at timestamp: TimeInterval) {
        guard let triggered = state.handleFlagsChanged(flags, at: timestamp),
              let binding = bindings[triggered.rawValue]
        else { return }
        onHotkeyPressed(binding)
    }
}
