@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct AutoTilingTest {
    init() {
        setUpWorkspacesForTests()
        config.enableAutoTiling = true
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
    }

    @discardableResult
    private func openWindow(_ id: OpaqueWindowId, on workspace: Workspace) -> TestWindow {
        let data = workspace.prepareTilingWindowInsertion(autoTile: true)
        let window = TestWindow.new(id: id, parent: macosPopupWindowsContainer)
        window.bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        workspace.normalizeContainers()
        return window
    }

    @Test func testFirstTwoWindowsUseRootOrientation() {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        openWindow(2, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testThirdWindowStacksAndFurtherSplitsAlternate() {
        let workspace = Workspace.getOrCreate(byName: "a")
        for id: OpaqueWindowId in [1, 2, 3] { openWindow(id, on: workspace) }
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .window(3)]),
        ]))
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .h_tiles([.window(3), .window(4)])]),
        ]))
    }

    @Test func testSplitsMostRecentlyFocusedTileAndPreservesWeights() {
        let workspace = Workspace.getOrCreate(byName: "a")
        let first = openWindow(1, on: workspace)
        let second = openWindow(2, on: workspace)
        first.setWeight(.h, 700)
        second.setWeight(.h, 300)
        assertTrue(first.focusWindow())
        let third = openWindow(3, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .v_tiles([.window(1), .window(3)]), .window(2),
        ]))
        assertEquals(first.parent?.getWeight(.h), 700)
        assertEquals(second.getWeight(.h), 300)
        assertEquals(first.getWeight(.v), third.getWeight(.v))
    }

    @Test func testVerticalRootSplitsHorizontally() {
        config.defaultRootContainerOrientation = .vertical
        let workspace = Workspace.getOrCreate(byName: "a")
        for id: OpaqueWindowId in [1, 2, 3] { openWindow(id, on: workspace) }
        assertEquals(workspace.rootTilingContainer.layoutDescription, .v_tiles([
            .window(1), .h_tiles([.window(2), .window(3)]),
        ]))
    }

    @Test func testWideTileIsSplitSideBySideAndTallTileIsStacked() {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        let second = openWindow(2, on: workspace)
        second.setWeight(.h, 600)
        // Ultrawide monitor: the columns are still wider than tall => one more column that takes half of the tile
        second.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 1720, topLeftY: 0, width: 1720, height: 1440)
        let third = openWindow(3, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        assertEquals(second.getWeight(.h), 300)
        assertEquals(third.getWeight(.h), 300)
        // The column is taller than wide now => stack
        third.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 2580, topLeftY: 0, width: 860, height: 1440)
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .window(2), .v_tiles([.window(3), .window(4)]),
        ]))
    }

    @Test func testBeforeTheMruWindow() {
        config.defaultWindowsInsertionPoint = .beforeTheMruWindow
        let workspace = Workspace.getOrCreate(byName: "a")
        let first = openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        assertTrue(first.focusWindow())
        openWindow(3, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(2), .v_tiles([.window(3), .window(1)]),
        ]))
        // The same orientation as the parent
        let third = Window.get(byId: 3).orDie()
        third.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 1000)
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(2), .v_tiles([.window(4), .window(3), .window(1)]),
        ]))
    }

    @Test func testInvisibleWindowsAreNotCounted() {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace).lifeStatus = .invisible
        openWindow(2, on: workspace)
        openWindow(3, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
    }

    @Test func testSplitsTheTileOfAHalfDeadContainer() {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        openWindow(3, on: workspace).lifeStatus = .invisible
        workspace.normalizeContainers()
        assertTrue(Window.get(byId: 2).orDie().focusWindow())
        assertEquals((workspace.rootTilingContainer.children.last as? TilingContainer)?.lifeStatus, .mustBeFlattened)

        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.children.count, 2)
        let split = workspace.rootTilingContainer.children.last as? TilingContainer
        assertEquals(split?.lifeStatus, .alive)
        assertEquals(split?.orientation, .v)
        assertEquals(split?.children.map { $0.allLeafWindowsRecursive.map(\.windowId) }, [[2, 3], [4]])
    }

    @Test func testStaleRectOfMovedWindowIsIgnored() async {
        let target = Workspace.getOrCreate(byName: "b")
        openWindow(1, on: target)
        let source = Workspace.getOrCreate(byName: "a")
        for id: OpaqueWindowId in [2, 3] {
            let window = openWindow(id, on: source)
            assertTrue(window.focusWindow())
            // The only window of the source workspace takes the whole monitor
            window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
            await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
            target.normalizeContainers()
        }
        assertEquals(target.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .window(3)]),
        ]))
    }

    @Test func testDisabledPreservesSiblingInsertion() {
        config.enableAutoTiling = false
        let workspace = Workspace.getOrCreate(byName: "a")
        for id: OpaqueWindowId in [1, 2, 3] { openWindow(id, on: workspace) }
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .window(2), .window(3),
        ]))
    }

    @Test func testAccordionKeepsSiblingInsertion() {
        config.defaultRootContainerLayout = .accordion
        let workspace = Workspace.getOrCreate(byName: "a")
        for id: OpaqueWindowId in [1, 2, 3] { openWindow(id, on: workspace) }
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_accordion([
            .window(1), .window(2), .window(3),
        ]))
    }

    @Test func testFloatingFocusSplitsMostRecentTile() {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        let floating = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        assertTrue(floating.focusWindow())
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .window(4)]),
        ]))
        assertTrue(floating.isFloating)
    }

    @Test func testSecondWindowOpensNextToTheLastWindowOfCollapsedStack() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let first = openWindow(1, on: workspace)
        let second = openWindow(2, on: workspace)
        let third = openWindow(3, on: workspace)
        // [1 | 2/3] -> close 1 -> the vertical stack becomes the root -> close 3 -> single window in the vertical root
        await first.closeAxWindow()
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .v_tiles([.window(2), .window(3)]))
        await third.closeAxWindow()
        workspace.normalizeContainers()
        assertTrue(second.focusWindow())
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(4)]))
    }

    @Test func testMovingWindowToWorkspaceSplitsMostRecentTile() async {
        let target = Workspace.getOrCreate(byName: "b")
        let first = openWindow(1, on: target)
        openWindow(2, on: target)
        assertTrue(first.focusWindow())
        let source = Workspace.getOrCreate(byName: "a")
        let moved = openWindow(3, on: source)
        assertTrue(moved.focusWindow())

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        target.normalizeContainers()
        assertEquals(target.rootTilingContainer.layoutDescription, .h_tiles([
            .v_tiles([.window(1), .window(3)]), .window(2),
        ]))
        assertTrue(source.isEffectivelyEmpty)
    }

    @Test func testMovingWindowToWorkspaceWithSingleTileKeepsSiblingInsertion() async {
        let target = Workspace.getOrCreate(byName: "b")
        openWindow(1, on: target)
        let moved = openWindow(2, on: Workspace.getOrCreate(byName: "a"))
        assertTrue(moved.focusWindow())

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        target.normalizeContainers()
        assertEquals(target.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testMovingWindowToWorkspaceDoesNotSplitWhenDisabled() async {
        config.enableAutoTiling = false
        let target = Workspace.getOrCreate(byName: "b")
        openWindow(1, on: target)
        openWindow(2, on: target)
        let moved = openWindow(3, on: Workspace.getOrCreate(byName: "a"))
        assertTrue(moved.focusWindow())

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        target.normalizeContainers()
        assertEquals(target.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
    }

    @Test func testFloatingToTilingSplitsMostRecentTile() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        let second = openWindow(2, on: workspace)
        assertTrue(second.focusWindow())
        let floating = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        assertTrue(floating.focusWindow())

        await parseCommand("layout tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .window(3)]),
        ]))
    }

    @Test func testRetilingExistingWindowDoesNotSplit() async throws {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        let floating = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        _ = try await floating.relayoutWindow(on: workspace, .nonCancellable, forceTile: true)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .window(2), .window(3),
        ]))
    }

    @Test func testClosingSplitWindowRestoresOriginalTile() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        let third = openWindow(3, on: workspace)
        await third.closeAxWindow()
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        openWindow(4, on: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_tiles([.window(2), .window(4)]),
        ]))
    }

    @Test func testFloatingRuleRemovesTemporarySplit() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        openWindow(1, on: workspace)
        openWindow(2, on: workspace)
        let third = openWindow(3, on: workspace)
        await parseCommand("layout floating").cmdOrDie.run(.defaultEnv.withWindowId(3), .emptyStdin)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertTrue(third.isFloating)
    }
}
