@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DoubleTapModifierBindingTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParsing() {
        let parsed = parseConfig(
            """
            config-version = 2
            [mode.main.binding]
            alt-alt = 'workspace-back-and-forth'
            """,
        )
        assertEquals(parsed.errors, [])
        assertEquals(parsed.config.modes[mainModeId]?.bindings["alt-alt"]?.trigger, .doubleTapModifier(.option))
    }

    @Test func testParsingWithAliases() {
        let parsed = parseConfig(
            """
            config-version = 2
            [key-mapping.key-notation-to-key-code]
            opt = 'alt'
            hyper = 'ctrl-alt-shift-cmd'
            cmd = 'c'
            [mode.main.binding]
            opt-opt = 'workspace-back-and-forth'
            hyper-hyper = 'focus left'
            cmd-cmd = 'focus right'
            alt-shift = 'focus up'
            """,
        )
        // Only a single modifier can be tapped
        assertEquals(parsed.strErrors, [
            "[ERROR] mode.main.binding.alt-shift: Can't parse the key in 'alt-shift' binding",
            "[ERROR] mode.main.binding.hyper-hyper: Can't parse the key in 'hyper-hyper' binding",
        ])
        let bindings = parsed.config.modes[mainModeId]?.bindings
        assertEquals(bindings?["alt-alt"]?.trigger, .doubleTapModifier(.option))
        assertEquals(bindings?["alt-alt"]?.descriptionWithKeyNotation, "opt-opt")
        assertEquals(bindings?["cmd-c"]?.trigger, .keyCombo(modifiers: .command, keyCode: .c))
    }

    @Test func testTwoQuickTapsTrigger() {
        assertEquals(detect([.flags(.option, 1.00), .flags([], 1.08), .flags(.option, 1.22), .flags([], 1.30)]), [.option])
        // The third tap starts from scratch
        assertEquals(detect([
            .flags(.shift, 1.00), .flags([], 1.05),
            .flags(.shift, 1.10), .flags([], 1.15),
            .flags(.shift, 1.20), .flags([], 1.25),
        ]), [.shift])
    }

    @Test func testSlowTapsDontTrigger() {
        // The second tap is too late
        assertEquals(detect([.flags(.option, 3.00), .flags([], 3.05), .flags(.option, 3.55), .flags([], 3.60)]), [])
        // The modifier is held instead of being tapped
        assertEquals(detect([.flags(.option, 1.00), .flags([], 5.00), .flags(.option, 5.10), .flags([], 5.15)]), [])
        assertEquals(detect([.flags(.option, 1.00), .flags([], 1.05), .flags(.option, 1.10), .flags([], 5.00)]), [])
    }

    @Test func testOtherInputCancels() {
        // alt-1, alt-2. Or two option-clicks
        assertEquals(detect([
            .flags(.option, 2.00), .cancel, .flags([], 2.08),
            .flags(.option, 2.15), .cancel, .flags([], 2.22),
        ]), [])
        // The input is only in the first tap, in the second tap, and between the taps
        assertEquals(detect([.flags(.option, 1.0), .cancel, .flags([], 1.1), .flags(.option, 1.2), .flags([], 1.3)]), [])
        assertEquals(detect([.flags(.option, 1.0), .flags([], 1.1), .flags(.option, 1.2), .cancel, .flags([], 1.3)]), [])
        assertEquals(detect([.flags(.option, 1.0), .flags([], 1.1), .cancel, .flags(.option, 1.2), .flags([], 1.3)]), [])
    }

    @Test func testOtherModifiersCancel() {
        assertEquals(detect([
            .flags(.option, 4.00), .flags([.option, .shift], 4.04), .flags(.shift, 4.06), .flags([], 4.10),
            .flags(.option, 4.14), .flags([], 4.18),
        ]), [])
        // Different modifiers
        assertEquals(detect([.flags(.option, 1.0), .flags([], 1.1), .flags(.shift, 1.2), .flags([], 1.3)]), [])
        // The second option key is pressed while the first one is held
        assertEquals(detect([
            .flags(.option, 1.00), .flags(.option, 1.02), .flags(.option, 1.04), .flags([], 1.06),
            .flags(.option, 1.10), .flags([], 1.15),
        ]), [])
        // fn between the taps
        assertEquals(detect([
            .flags(.option, 1.0), .flags([], 1.05), .flags(.function, 1.1), .flags([], 1.15), .flags(.option, 1.2), .flags([], 1.25),
        ]), [])
    }

    @Test func testSides() {
        func taps(_ first: NSEvent.ModifierFlags, _ second: NSEvent.ModifierFlags) -> [NSEvent.ModifierFlags] {
            detect([.flags(first, 1.0), .flags([], 1.1), .flags(second, 1.2), .flags([], 1.3)])
        }
        assertEquals(taps(.leftOption, .leftOption), [.leftOption])
        assertEquals(taps(.rightShift, .rightShift), [.rightShift])
        assertEquals(taps(.leftOption, .rightOption), [.option])
        assertEquals(taps(.leftOption, .leftShift), [])
        // Both keys are held at the same time
        assertEquals(detect([
            .flags(.leftOption, 1.00), .flags([.leftOption, .rightOption], 1.02), .flags(.rightOption, 1.04), .flags([], 1.06),
            .flags(.leftOption, 1.10), .flags([], 1.15),
        ]), [])
    }

    @Test func testModifiersHeldAtStartAreNotTaps() {
        // 'alt-shift-semicolon' switched the mode, and its modifiers are not released yet
        assertEquals(detect(held: [.option, .shift], [
            .flags(.option, 1.00), .flags([], 1.05),
            .flags(.option, 1.10), .flags([], 1.15),
        ]), [])
    }
}

private enum Input {
    case flags(NSEvent.ModifierFlags, TimeInterval)
    case cancel
}

private func detect(held: NSEvent.ModifierFlags = [], _ inputs: [Input]) -> [NSEvent.ModifierFlags] {
    var state = DoubleTapModifierState(heldModifiers: held)
    var result: [NSEvent.ModifierFlags] = []
    for input in inputs {
        switch input {
            case .flags(let flags, let time):
                if let modifier = state.handleFlagsChanged(flags, at: time) { result.append(modifier) }
            case .cancel: state.cancel()
        }
    }
    return result
}
