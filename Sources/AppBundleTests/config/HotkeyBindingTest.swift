@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct HotkeyBindingTest {
    @Test func testBindingsToListen() {
        let config = parseConfig(
            """
            config-version = 2
            keybindings-disabled-for-frontmost-apps = ['com.example.vnc']
            [mode.main.binding]
                alt-h = 'focus left'
            [mode.service.binding]
                esc = 'mode main'
            """,
        ).config
        func ids(_ mode: String?, _ app: String?) -> [String] {
            getBindingsToListen(config, activeMode: mode, frontmostAppBundleId: app).keys.sorted()
        }

        assertEquals(ids("main", "com.example.editor"), ["alt-h"])
        assertEquals(ids("main", nil), ["alt-h"])
        assertEquals(ids("service", "com.example.editor"), ["esc"])
        assertEquals(ids("unknown", "com.example.editor"), [])

        // The frontmost app is excluded in every mode
        assertEquals(ids("main", "com.example.vnc"), [])
        assertEquals(ids("service", "com.example.vnc"), [])

        // AeroSpacer is disabled
        assertEquals(ids(nil, "com.example.editor"), [])
        assertEquals(ids(nil, "com.example.vnc"), [])
    }

    @Test func testSideSpecificModifiers() {
        let result = parseConfig(
            """
            config-version = 2
            [key-mapping.key-notation-to-key-code]
                meh = 'lctrl-lalt'
            [mode.main.binding]
                alt-h = 'focus left'
                lalt-h = 'focus right'
                shift-ralt-left = 'focus up'
                lalt-ralt-h = 'focus down'
                meh-h = 'close'
                rcmd-rcmd = 'workspace-back-and-forth'
            """,
        )
        assertEquals(result.errors, [])
        let bindings = (result.config.modes[mainModeId]?.bindings ?? [:]).mapValues(\.trigger)
        assertEquals(bindings, [
            "alt-h": .keyCombo(modifiers: .option, keyCode: .h),
            "lalt-h": .keyCombo(modifiers: .leftOption, keyCode: .h),
            "ralt-shift-left": .keyCombo(modifiers: [.rightOption, .shift], keyCode: .leftArrow),
            "lalt-ralt-h": .keyCombo(modifiers: [.leftOption, .rightOption], keyCode: .h),
            "lalt-lctrl-h": .keyCombo(modifiers: [.leftOption, .leftControl], keyCode: .h),
            "rcmd-rcmd": .doubleTapModifier(.rightCommand),
        ])
        // 'config' and 'trigger-binding' commands use the notation from the config
        assertEquals(result.config.modes[mainModeId]?.bindings["ralt-shift-left"]?.descriptionWithKeyNotation, "shift-ralt-left")
    }

    @Test func testSideSpecificModifiersErrors() {
        let result = parseConfig(
            """
            config-version = 2
            [mode.main.binding]
                lalt-shift-h = 'focus left'
                shift-lalt-h = 'focus left'
                left-alt-h = 'focus left'
                lalt-ralt = 'focus left'
            """,
        )
        assertEquals(result.strErrors, [
            "[ERROR] mode.main.binding.lalt-ralt: Can't parse the key in 'lalt-ralt' binding",
            "[ERROR] mode.main.binding.left-alt-h: Can't parse modifiers in 'left-alt-h' binding",
            "[ERROR] mode.main.binding.shift-lalt-h: 'lalt-shift-h' Binding redeclaration",
        ])
    }

    @Test func testCarbonFallback() {
        func fallback(_ bindings: HotkeyBinding...) -> [String] {
            getCarbonFallbackBindings(bindings.grouped(by: \.descriptionWithKeyCode).mapValues { $0[0] }).keys.sorted()
        }
        let altH = HotkeyBinding(.option, .h, .empty)
        let altL = HotkeyBinding(.option, .l, .empty)
        let altShiftH = HotkeyBinding([.option, .shift], .h, .empty)
        let leftAltH = HotkeyBinding(.leftOption, .h, .empty)
        let altAlt = HotkeyBinding(doubleTapModifier: .option, .empty, descriptionWithKeyNotation: "alt-alt")

        assertEquals(fallback(altH, altShiftH, altAlt), ["alt-h", "alt-shift-h"])
        // Carbon can't express it, and it would steal right-alt-h
        assertEquals(fallback(leftAltH), [])
        // Carbon can't tell 'alt-h' from 'lalt-h'
        assertEquals(fallback(altH, leftAltH, altL, altShiftH), ["alt-l", "alt-shift-h"])
    }
}
