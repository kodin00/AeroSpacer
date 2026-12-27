@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct PreLayoutTest {
    private let appActivation: RefreshSessionEvent = .globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue)

    init() { setUpWorkspacesForTests() }

    @Test func testAppActivation() {
        let visible = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        let invisible = TestWindow.new(id: 2, parent: Workspace.getOrCreate(byName: "invisible").rootTilingContainer)

        assertFalse(isPreLayoutUseful(appActivation, nativeFocused: visible))
        assertTrue(isPreLayoutUseful(appActivation, nativeFocused: invisible))
        assertTrue(isPreLayoutUseful(appActivation, nativeFocused: nil))
    }

    // Tiles must snap back immediately when the drag is finished
    @Test func testMouseDragEnd() {
        let visible = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)

        assertTrue(isPreLayoutUseful(.resetManipulatedWithMouse, nativeFocused: visible))
    }
}
