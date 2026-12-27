@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ClosedWindowsCacheTest {
    init() {
        setUpWorkspacesForTests()
        resetClosedWindowsCache()
    }

    @Test func testCachingKeepsMostRecentWindow() {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let mostRecent = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        #expect(mostRecent.focusWindow())

        cacheClosedWindowIfNeeded()

        #expect(isInClosedWindowsCache(mostRecent.windowId))
        #expect(workspace.toLiveFocus().windowOrNil === mostRecent)
    }

    /// getStubWorkspace picks the most recent workspace
    @Test func testCachingKeepsMostRecentWorkspace() throws {
        let older = Workspace.getOrCreate(byName: "older")
        let recent = Workspace.getOrCreate(byName: "recent")
        TestWindow.new(id: 1, parent: older.rootTilingContainer)
        TestWindow.new(id: 2, parent: recent.rootTilingContainer)
        let container = try #require(recent.parent as? WorkspacesContainer)
        for workspace in Workspace.all { _ = workspace.rootTilingContainer }
        recent.markAsMostRecentChild()
        let childrenBefore = Workspace.all.map(\.children.count)

        cacheClosedWindowIfNeeded()

        #expect(container.mostRecentChild === recent)
        #expect(Workspace.all.map(\.children.count) == childrenBefore)
    }

    @Test func testFrozenWorkspaceCapturesExistingContainers() {
        let workspace = Workspace.getOrCreate(byName: name)
        let floating = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let hidden = TestWindow.new(id: 2, parent: workspace.macOsNativeHiddenAppsWindowsContainer)
        let fullscreen = TestWindow.new(id: 3, parent: workspace.macOsNativeFullscreenWindowsContainer)

        let frozen = FrozenWorkspace(workspace)

        #expect(frozen.floatingWindows.map(\.id) == [floating.windowId])
        #expect(frozen.macosUnconventionalWindows.map(\.id) == [hidden.windowId, fullscreen.windowId])
    }
}
