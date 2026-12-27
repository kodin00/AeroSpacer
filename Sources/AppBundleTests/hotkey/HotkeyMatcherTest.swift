@testable import AppBundle
import AppKit
import Common
import HotKey
import Testing

@Suite
struct HotkeyMatcherTest {
    @Test func testTriggerAndSwallow() {
        var matcher = matcher(binding(.option, .h))
        assertEquals(matcher.down(.h, .leftOption), "alt-h")
        assertEquals(matcher.up(.h), "swallow")
        assertEquals(matcher.down(.h, .rightOption), "alt-h")
        assertEquals(matcher.up(.h), "swallow")
    }

    @Test func testUnboundEventsPass() {
        var matcher = matcher(binding(.option, .h))
        assertEquals(matcher.down(.j, .leftOption), "pass")
        assertEquals(matcher.up(.j), "pass")
        assertEquals(matcher.down(.h, []), "pass")
        assertEquals(matcher.up(.h), "pass")
        assertEquals(matcher.down(.h, [.leftOption, .leftShift]), "pass")
        assertEquals(matcher.up(.h), "pass")
    }

    @Test func testKeysWithoutModifiers() {
        var matcher = matcher(binding([], .escape), binding(.option, .leftArrow), binding([], .f1))
        assertEquals(matcher.down(.escape, .capsLock), "esc")
        // macOS reports .function and .numericPad for arrows and F-keys
        assertEquals(matcher.down(.leftArrow, [.leftOption, .function, .numericPad]), "alt-left")
        assertEquals(matcher.down(.f1, .function), "f1")
    }

    @Test func testAutorepeat() {
        var matcher = matcher(binding(.option, .h))
        assertEquals(matcher.down(.h, .leftOption), "alt-h")
        assertEquals(matcher.repeats(.h, .leftOption), "swallow")
        assertEquals(matcher.repeats(.h, []), "swallow") // The modifier is released first
        assertEquals(matcher.up(.h), "swallow")

        // Typing 'hhh', and then pressing alt
        assertEquals(matcher.down(.h, []), "pass")
        assertEquals(matcher.repeats(.h, .leftOption), "pass")
        assertEquals(matcher.up(.h), "pass")
    }

    @Test func testModifierIsReleasedBeforeTheKey() {
        var matcher = matcher(binding(.option, .h))
        assertEquals(matcher.down(.h, .leftOption), "alt-h")
        assertEquals(matcher.flags([], 1), "pass")
        assertEquals(matcher.up(.h), "swallow")
        assertEquals(matcher.down(.h, []), "pass")
        assertEquals(matcher.up(.h), "pass")
    }

    @Test func testBindingsChangeWhileTheKeyIsHeld() {
        // The hotkey switches the mode, disables AeroSpacer, reloads the config, or focuses an excluded app
        for newBindings in [[], [binding([], .r)]] {
            var matcher = matcher(binding(.option, .r))
            assertEquals(matcher.down(.r, .leftOption), "alt-r")
            matcher.setBindings(newBindings)
            assertEquals(matcher.repeats(.r, []), "swallow")
            assertEquals(matcher.isSwallowed(keyCode: Key.r.carbonKeyCode), true)
            assertEquals(matcher.up(.r), "swallow")
            assertEquals(matcher.isSwallowed(keyCode: Key.r.carbonKeyCode), false)
            assertEquals(matcher.down(.r, []), newBindings.isEmpty ? "pass" : "r")
        }
    }

    @Test func testKeyHeldByTheAppIsNotSwallowed() {
        // The app sees keyDown before the binding appears. It must see keyUp too
        var matcher = matcher()
        assertEquals(matcher.down(.r, []), "pass")
        matcher.setBindings([binding([], .r)])
        assertEquals(matcher.repeats(.r, []), "pass")
        assertEquals(matcher.up(.r), "pass")
    }

    @Test func testLostKeyUp() {
        var matcher = matcher(binding(.option, .h))
        assertEquals(matcher.down(.h, .leftOption), "alt-h")
        // keyUp is lost, because the tap was disabled, or Secure Input was activated
        assertEquals(matcher.down(.h, []), "pass")
        assertEquals(matcher.repeats(.h, []), "pass")
        assertEquals(matcher.up(.h), "pass")
    }

    @Test func testSeveralKeysAtOnce() {
        var matcher = matcher(binding(.option, .h), binding(.option, .l))
        assertEquals(matcher.down(.h, .leftOption), "alt-h")
        assertEquals(matcher.down(.l, .leftOption), "alt-l")
        assertEquals(matcher.down(.x, .leftOption), "pass")
        assertEquals(matcher.up(.h), "swallow")
        assertEquals(matcher.up(.x), "pass")
        assertEquals(matcher.up(.l), "swallow")
    }

    @Test func testSides() {
        var matcher = matcher(binding(.leftOption, .two))
        assertEquals(matcher.down(.two, .leftOption), "lalt-2")
        // right-alt-2 types '@' on some layouts
        assertEquals(matcher.down(.two, .rightOption), "pass")
        assertEquals(matcher.up(.two), "pass")
    }

    @Test func testTheMostSpecificBindingWins() {
        let any = binding(.option, .h)
        let left = binding(.leftOption, .h)
        let shift = binding([.option, .shift], .h)
        let leftShift = binding([.option, .leftShift], .h)
        let leftBoth = binding([.leftOption, .leftShift], .h)
        for bindings in [[any, left, shift, leftShift, leftBoth], [leftBoth, leftShift, shift, left, any]] {
            var matcher = HotkeyMatcher()
            matcher.setBindings(bindings)
            assertEquals(matcher.down(.h, .leftOption), "lalt-h")
            assertEquals(matcher.down(.h, .rightOption), "alt-h")
            assertEquals(matcher.down(.h, [.leftOption, .leftShift]), "lalt-lshift-h")
            assertEquals(matcher.down(.h, [.rightOption, .leftShift]), "alt-lshift-h")
            assertEquals(matcher.down(.h, [.rightOption, .rightShift]), "alt-shift-h")
        }
    }

    @Test func testDoubleTap() {
        var matcher = matcher(doubleTap(.option), doubleTap(.rightOption), binding(.option, .one))
        assertEquals(matcher.tapTwice(.leftOption, at: 1), "alt-alt")
        assertEquals(matcher.tapTwice(.rightOption, at: 2), "ralt-ralt")
        assertEquals(matcher.tapTwice(.leftShift, at: 3), "pass")

        // Quick alt-1, alt-1
        assertEquals(matcher.flags(.leftOption, 4.00), "pass")
        assertEquals(matcher.down(.one, .leftOption), "alt-1")
        assertEquals(matcher.up(.one), "swallow")
        assertEquals(matcher.flags([], 4.05), "pass")
        assertEquals(matcher.flags(.leftOption, 4.10), "pass")
        assertEquals(matcher.down(.one, .leftOption), "alt-1")
        assertEquals(matcher.up(.one), "swallow")
        assertEquals(matcher.flags([], 4.15), "pass")
    }

    @Test func testClicksCancelDoubleTap() {
        var matcher = matcher(doubleTap(.option))
        assertEquals(matcher.flags(.leftOption, 1.00, mouseDownsCount: 7), "pass")
        assertEquals(matcher.flags([], 1.05, mouseDownsCount: 8), "pass")
        assertEquals(matcher.flags(.leftOption, 1.10, mouseDownsCount: 8), "pass")
        assertEquals(matcher.flags([], 1.15, mouseDownsCount: 9), "pass")

        assertEquals(matcher.flags(.leftOption, 2.00, mouseDownsCount: 9), "pass")
        assertEquals(matcher.flags([], 2.05, mouseDownsCount: 9), "pass")
        assertEquals(matcher.flags(.leftOption, 2.10, mouseDownsCount: 9), "pass")
        assertEquals(matcher.flags([], 2.15, mouseDownsCount: 9), "alt-alt")
    }

    @Test func testBindingsChangeCancelsDoubleTap() {
        var matcher = matcher(doubleTap(.option))
        assertEquals(matcher.flags(.leftOption, 1.00), "pass")
        assertEquals(matcher.flags([], 1.05), "pass")
        matcher.setBindings([doubleTap(.option)])
        assertEquals(matcher.flags(.leftOption, 1.10), "pass")
        assertEquals(matcher.flags([], 1.15), "pass")
    }
}

private func matcher(_ bindings: HotkeyBinding...) -> HotkeyMatcher {
    var result = HotkeyMatcher()
    result.setBindings(bindings)
    return result
}

private func binding(_ modifiers: NSEvent.ModifierFlags, _ key: Key) -> HotkeyBinding {
    HotkeyBinding(modifiers, key, .empty)
}

private func doubleTap(_ modifier: NSEvent.ModifierFlags) -> HotkeyBinding {
    HotkeyBinding(doubleTapModifier: modifier, .empty, descriptionWithKeyNotation: "")
}

extension HotkeyMatcher {
    fileprivate mutating func down(_ key: Key, _ modifiers: NSEvent.ModifierFlags) -> String {
        handle(.keyDown(keyCode: key.carbonKeyCode, modifiers: modifiers, isAutorepeat: false)).description
    }

    fileprivate mutating func repeats(_ key: Key, _ modifiers: NSEvent.ModifierFlags) -> String {
        handle(.keyDown(keyCode: key.carbonKeyCode, modifiers: modifiers, isAutorepeat: true)).description
    }

    fileprivate mutating func up(_ key: Key) -> String {
        handle(.keyUp(keyCode: key.carbonKeyCode)).description
    }

    fileprivate mutating func flags(_ modifiers: NSEvent.ModifierFlags, _ time: TimeInterval, mouseDownsCount: UInt32 = 0) -> String {
        handle(.flagsChanged(modifiers: modifiers, time: time, mouseDownsCount: mouseDownsCount)).description
    }

    fileprivate mutating func tapTwice(_ modifier: NSEvent.ModifierFlags, at time: TimeInterval) -> String {
        assertEquals(flags(modifier, time), "pass")
        assertEquals(flags([], time + 0.05), "pass")
        assertEquals(flags(modifier, time + 0.1), "pass")
        return flags([], time + 0.15)
    }
}

extension KeyboardEventReaction {
    fileprivate var description: String {
        switch self {
            case .pass: "pass"
            case .swallow: "swallow"
            case .trigger(let binding, let swallow):
                // Key combos are always swallowed, modifiers never are
                if case .keyCombo = binding.trigger { swallow ? binding.descriptionWithKeyCode : "BUG" }
                else { swallow ? "BUG" : binding.descriptionWithKeyCode }
        }
    }
}
