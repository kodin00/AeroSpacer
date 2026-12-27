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
}
