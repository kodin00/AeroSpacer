import AppKit
import Carbon
import Common
import os

/// Listens to the keyboard. HotkeyMatcher makes all the decisions.
///
/// macOS doesn't deliver a key press to anyone until the tap callback returns. That's why the callback runs on its own
/// thread. The main thread might be busy, and it must never slow down typing in other apps.
@MainActor
enum HotkeyEventTap {
    private static var isFailureReported = false

    static func setBindings(_ bindings: [HotkeyBinding]) {
        if isUnitTest { return }
        matcher.withLock { $0.setBindings(bindings) }
        // Once created, the tap lives forever, because it might need to swallow keyUp after the last binding is gone
        if getTap() != nil || !bindings.isEmpty { ensureIsRunning() }
    }

    /// Try to create the tap once again, and report the failure once again
    static func resetFailure() { isFailureReported = false }

    /// The hotkey is already handled by the tap
    static func isHandling(keyCode: UInt32) -> Bool {
        // The tap might have missed keyUp in these cases
        if IsSecureEventInputEnabled() { return false }
        guard let tap = getTap(), CGEvent.tapIsEnabled(tap: tap) else { return false }
        return matcher.withLock { $0.isSwallowed(keyCode: keyCode) }
    }

    fileprivate static func ensureIsRunning() {
        if isFailureReported { return }
        if let tap = getTap() {
            if CGEvent.tapIsEnabled(tap: tap) { return }
            if tryReenable(tap) { return }
            CFMachPortInvalidate(tap) // It also stops the thread
        }
        let tap = startTap()
        tapLock.withLockUnchecked { $0 = tap }
        if tap == nil {
            isFailureReported = true
            reportFailure()
        }
    }

    private static func startTap() -> CFMachPort? {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let tap = unsafe CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | (1 << $1.rawValue) },
            callback: tapCallback,
            userInfo: nil,
        )
        guard let tap, let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        nonisolated(unsafe) let _source = source
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), unsafe _source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "HotkeyEventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return tap
    }

    private static func reportFailure() {
        let body = """
            macOS didn't let AeroSpacer listen to the keyboard (CGEvent.tapCreate failed).

            - Bindings with side-specific modifiers (e.g. lalt-h) and double-tap bindings (e.g. alt-alt) don't work
            - Other bindings fall back to the old macOS API, and should still work

            Please check that AeroSpacer is enabled in System Settings -> Privacy & Security -> Accessibility.
            If it is, then remove it from the list, add it again, and restart AeroSpacer.
            """
        // Don't hide config errors
        let previous = MessageModel.shared.message?.body
        if previous?.contains(body) == true { return }
        MessageModel.shared.message = Message(
            description: "AeroSpacer Keyboard Shortcuts",
            body: [previous, body].filterNotNil().joined(separator: "\n\n"),
            containsWarnings: true,
        )
    }
}

private let tapLock = OSAllocatedUnfairLock<CFMachPort?>(uncheckedState: nil)
private func getTap() -> CFMachPort? { tapLock.withLockUnchecked { $0 } }

private let matcher = OSAllocatedUnfairLock(initialState: HotkeyMatcher())

/// Without the permission, macOS disables the tap over and over. Fighting back may freeze the keyboard in all apps
private func tryReenable(_ tap: CFMachPort) -> Bool {
    if !AXIsProcessTrusted() { return false }
    CGEvent.tapEnable(tap: tap, enable: true)
    return CGEvent.tapIsEnabled(tap: tap)
}

/// Runs on the thread of the tap. It must be fast. It must not wait for the main thread, and must not use AX API
private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = getTap() { _ = tryReenable(tap) }
        // If it didn't help, then the main thread recreates the tap or reports the failure
        Task.startUnstructured { @MainActor in HotkeyEventTap.ensureIsRunning() }
        return nil
    }
    let keyboardEvent: KeyboardEvent
    let modifiers = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
    let keyCode = UInt32(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    switch type {
        case .keyDown:
            let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            keyboardEvent = .keyDown(keyCode: keyCode, modifiers: modifiers, isAutorepeat: isAutorepeat)
        case .keyUp:
            keyboardEvent = .keyUp(keyCode: keyCode)
        case .flagsChanged:
            keyboardEvent = .flagsChanged(modifiers: modifiers, time: ProcessInfo.processInfo.systemUptime, mouseDownsCount: getMouseDownsCount())
        default:
            return unsafe Unmanaged.passUnretained(event)
    }
    let reaction = matcher.withLock { $0.handle(keyboardEvent) }
    if case .trigger(let binding, _) = reaction {
        Task.startUnstructured { @MainActor in
            // Key presses are invisible during Secure Input. It's impossible to tell shift-shift from typing 'AB'
            if case .doubleTapModifier = binding.trigger, IsSecureEventInputEnabled() { return }
            onHotkeyPressed(binding)
        }
    }
    return unsafe reaction.isSwallowed ? nil : Unmanaged.passUnretained(event)
}

/// It's cheaper than to make all the clicks go through the tap
private func getMouseDownsCount() -> UInt32 {
    [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown]
        .reduce(0) { $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1) }
}
