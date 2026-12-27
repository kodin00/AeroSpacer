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

        // AeroSpace is disabled
        assertEquals(ids(nil, "com.example.editor"), [])
        assertEquals(ids(nil, "com.example.vnc"), [])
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
