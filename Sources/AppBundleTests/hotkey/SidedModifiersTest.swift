@testable import AppBundle
import AppKit
import Common
import Testing

@Suite
struct SidedModifiersTest {
    @Test func testAnySideMatchesBothSides() {
        for pressed: NSEvent.ModifierFlags in [.leftOption, .rightOption, [.leftOption, .rightOption], .option] {
            assertTrue(NSEvent.ModifierFlags.option.matches(pressed: pressed))
        }
        assertTrue(NSEvent.ModifierFlags([.option, .shift]).matches(pressed: [.rightOption, .leftShift]))
    }

    @Test func testSideMatchesOnlyThatSide() {
        assertTrue(NSEvent.ModifierFlags.leftOption.matches(pressed: .leftOption))
        assertFalse(NSEvent.ModifierFlags.leftOption.matches(pressed: .rightOption))
        assertFalse(NSEvent.ModifierFlags.leftOption.matches(pressed: [.leftOption, .rightOption]))
        assertFalse(NSEvent.ModifierFlags.leftOption.matches(pressed: .option)) // Synthesized event without the side

        let both: NSEvent.ModifierFlags = [.leftOption, .rightOption]
        assertTrue(both.matches(pressed: [.leftOption, .rightOption]))
        assertFalse(both.matches(pressed: .leftOption))

        // The side matters only for the modifier that asks for it
        let mixed: NSEvent.ModifierFlags = [.rightCommand, .shift]
        assertTrue(mixed.matches(pressed: [.rightCommand, .leftShift]))
        assertTrue(mixed.matches(pressed: [.rightCommand, .rightShift]))
        assertFalse(mixed.matches(pressed: [.leftCommand, .rightShift]))
    }

    @Test func testMatchIsExact() {
        assertFalse(NSEvent.ModifierFlags.option.matches(pressed: []))
        assertFalse(NSEvent.ModifierFlags.option.matches(pressed: [.leftOption, .leftShift]))
        assertFalse(NSEvent.ModifierFlags.option.matches(pressed: .leftControl))
        assertFalse(NSEvent.ModifierFlags([]).matches(pressed: .leftOption))
        assertTrue(NSEvent.ModifierFlags([]).matches(pressed: []))
    }

    @Test func testIrrelevantFlagsAreIgnored() {
        // Arrows and F-keys always come with .function, and arrows come with .numericPad. 0x100 is NX_NONCOALSESCEDMASK
        let noise: NSEvent.ModifierFlags = [.capsLock, .function, .numericPad, .init(rawValue: 0x100)]
        assertTrue(NSEvent.ModifierFlags.option.matches(pressed: noise.union(.leftOption)))
        assertTrue(NSEvent.ModifierFlags.rightOption.matches(pressed: noise.union(.rightOption)))
        assertTrue(NSEvent.ModifierFlags([]).matches(pressed: noise))
        assertEquals(noise.union(.rightShift).bindableModifiers, .rightShift)
        assertEquals(noise.bindableModifiers, [])
    }

    @Test func testToString() {
        assertEquals(NSEvent.ModifierFlags([.shift, .command, .control, .option]).toString(), "alt-ctrl-cmd-shift")
        assertEquals(NSEvent.ModifierFlags([.rightShift, .leftCommand, .control]).toString(), "ctrl-lcmd-rshift")
        assertEquals(NSEvent.ModifierFlags([.leftOption, .rightOption]).toString(), "lalt-ralt")
        assertEquals(NSEvent.ModifierFlags([]).toString(), "")
    }

    @Test func testSidesCount() {
        assertEquals(NSEvent.ModifierFlags([.option, .shift]).sidesCount, 0)
        assertEquals(NSEvent.ModifierFlags([.leftOption, .shift]).sidesCount, 1)
        assertEquals(NSEvent.ModifierFlags([.leftOption, .rightShift]).sidesCount, 2)
        assertEquals(NSEvent.ModifierFlags([.leftOption, .rightShift]).droppingSides, [.option, .shift])
    }
}
