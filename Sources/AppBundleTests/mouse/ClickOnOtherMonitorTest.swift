@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ClickOnOtherMonitorTest {
    private let windowHit = AxHitTestResult.window(nativeWindowId: 1, pid: 1)

    init() { setUpWorkspacesForTests() }

    @Test func testFocusTheClickedWindow_notTheMostRecentOne() {
        let workspace = Workspace.getOrCreate(byName: name)
        let clicked = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let mostRecent = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        mostRecent.markAsMostRecentChild()

        assertEquals(clickOnOtherMonitorAction(windowHit, clicked, workspace), .focusWindow(clicked))
    }

    @Test func testLeaveUnmanagedWindowsToMacOs() {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        assertEquals(clickOnOtherMonitorAction(windowHit, nil, workspace), .refresh)
    }

    @Test func testLeaveWindowsOfOtherWorkspacesToMacOs() {
        let window = TestWindow.new(id: 1, parent: Workspace.getOrCreate(byName: "other").rootTilingContainer)

        assertEquals(clickOnOtherMonitorAction(windowHit, window, Workspace.getOrCreate(byName: name)), .refresh)
    }

    @Test func testFocusTheWorkspaceWhenThereIsNoWindowUnderTheClick() {
        let workspace = Workspace.getOrCreate(byName: name)

        assertEquals(clickOnOtherMonitorAction(.noWindow, nil, workspace), .focusWorkspace)
        assertEquals(clickOnOtherMonitorAction(.failed, nil, workspace), .focusWorkspace)
    }
}
