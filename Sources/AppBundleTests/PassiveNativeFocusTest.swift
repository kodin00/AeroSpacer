@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct PassiveNativeFocusTest {
    private let visible: Workspace
    private let focused: TestWindow
    private let hidden: TestWindow

    init() {
        setUpWorkspacesForTests()
        config.revealWorkspaceOnPassiveFocus = false
        visible = Workspace.getOrCreate(byName: "visible")
        focused = TestWindow.new(id: 1, parent: visible.rootTilingContainer)
        hidden = TestWindow.new(id: 2, parent: Workspace.getOrCreate(byName: "hidden").rootTilingContainer)
        check(focused.focusWindow())
        updateFocusCache(nil) // Reset the state of the previous test
        hidden.nativeFocus()
    }

    @Test func testRevealByDefault() {
        config.revealWorkspaceOnPassiveFocus = defaultConfig.revealWorkspaceOnPassiveFocus
        sync(.globalObserver("activate"))
        assertEquals(globalFocus.windowOrNil, hidden)
        assertEquals(TestApp.shared.focusedWindow, hidden)
    }

    @Test func testPassiveFocusIsReturned() {
        sync(.globalObserver("activate"))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, focused)
    }

    @Test func testQueryFromStatusBarDoesntReveal() {
        sync(.socketServer(ListAppsCmdArgs(rawArgs: [])))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, focused)
    }

    @Test func testMouseClickReveals() {
        sync(.globalObserverLeftMouseUp)
        assertEquals(globalFocus.windowOrNil, hidden)
    }

    @Test func testFollowWindowsOfVisibleWorkspaces() {
        let sibling = TestWindow.new(id: 3, parent: visible.rootTilingContainer)
        sibling.nativeFocus()
        sync(.globalObserver("activate"))
        assertEquals(globalFocus.windowOrNil, sibling)
        assertEquals(TestApp.shared.focusedWindow, sibling)
    }

    @Test func testRevealWhenTheFocusedWorkspaceIsEmpty() {
        check(Workspace.getOrCreate(byName: "empty").focusWorkspace())
        sync(.globalObserver("activate"))
        assertEquals(globalFocus.windowOrNil, hidden)
    }

    @Test func testFocusedWindowWasClosed_focusItsNeighbour() {
        let neighbour = TestWindow.new(id: 3, parent: visible.rootTilingContainer)
        focused.markAsMostRecentChild()
        sync(.ax("destroyed")) { focused.unbindFromParent() }
        assertEquals(globalFocus.windowOrNil, neighbour)
        assertEquals(TestApp.shared.focusedWindow, neighbour)
    }

    @Test func testLastWindowWasClosed_stayOnTheWorkspace() {
        sync(.ax("destroyed")) { focused.unbindFromParent() }
        assertEquals(globalFocus.workspace, visible)
        assertEquals(globalFocus.windowOrNil, nil)
    }

    @Test func testAppWasHidden_focusTheNeighbour() {
        let neighbour = TestWindow.new(id: 3, parent: visible.rootTilingContainer)
        focused.markAsMostRecentChild()
        sync(.globalObserver("hide")) { hideApp(of: focused) }
        assertEquals(globalFocus.windowOrNil, neighbour)
        assertEquals(TestApp.shared.focusedWindow, neighbour)
    }

    @Test func testLastWindowWasHidden_reveal() {
        sync(.globalObserver("hide")) { hideApp(of: focused) }
        assertEquals(globalFocus.windowOrNil, hidden)
        assertEquals(TestApp.shared.focusedWindow, hidden)
    }

    @Test func testCommandFocusedAnEmptyWorkspace_stayThere() {
        let empty = Workspace.getOrCreate(byName: "empty")
        sync(.hotkeyBinding) { check(empty.focusWorkspace()) }
        assertEquals(globalFocus.workspace, empty)
    }

    private func hideApp(of window: Window) {
        window.bind(to: visible.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
    }

    /// Mimics runHeavyCompleteRefreshSession
    private func sync(_ event: RefreshSessionEvent, refreshModel: () -> () = {}) {
        $refreshSessionEvent.withValue(event) {
            updateFocusCache(TestApp.shared.focusedWindow)
            refreshModel()
            returnIgnoredNativeFocus()
        }
    }
}
