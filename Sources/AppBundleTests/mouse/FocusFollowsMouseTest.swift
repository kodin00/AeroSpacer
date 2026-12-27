@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusFollowsMouseTest {
    init() { setUpWorkspacesForTests() }

    @Test func testResolvesTheExactManagedWindowUnderMouse() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        assertEquals(try await managedWindowUnderMouse(windowId: 1, location: .zero, workspace: workspace), window)
    }

    @Test func testPrefersAHiddenFloatingWindowOverAManagedTilingWindow() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(
            id: 2,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 10, width: 100, height: 100),
        )

        assertEquals(
            try await managedWindowUnderMouse(windowId: 1, location: Point(x: 20, y: 20), workspace: workspace),
            floating,
        )
    }

    @Test func testKeepsTheExactFloatingWindowWhenFloatingWindowsOverlap() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let exact = TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 10, width: 100, height: 100),
        )
        TestWindow.new(
            id: 2,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 10, width: 100, height: 100),
        )

        assertEquals(
            try await managedWindowUnderMouse(windowId: 1, location: Point(x: 20, y: 20), workspace: workspace),
            exact,
        )
    }

    @Test func testDoesNotPreferFloatingWindowOverFullscreenWindow() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let fullscreen = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        fullscreen.isFullscreen = true
        TestWindow.new(
            id: 2,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 10, width: 100, height: 100),
        )

        assertEquals(
            try await managedWindowUnderMouse(windowId: 1, location: Point(x: 20, y: 20), workspace: workspace),
            fullscreen,
        )
    }

    @Test func testDoesNotFallThroughAnUnmanagedOverlay() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 10, width: 100, height: 100),
        )

        assertNil(try await managedWindowUnderMouse(
            windowId: 2,
            location: Point(x: 20, y: 20),
            workspace: workspace,
        ))
    }

    @Test func testDoesNotFocusAWindowFromAnotherWorkspace() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: Workspace.getOrCreate(byName: "other").rootTilingContainer)

        assertNil(try await managedWindowUnderMouse(windowId: 1, location: .zero, workspace: workspace))
    }

    @Test func testKeepsTheMostRecentWindowWhenAnAccordionNeighbourIsHovered() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        let mostRecent = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let neighbour = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        mostRecent.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 70, height: 100)
        neighbour.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 30, topLeftY: 0, width: 70, height: 100)
        assertEquals(mostRecent.focusWindow(), true)

        // Only the neighbour is visible at x=90
        assertEquals(
            try await managedWindowUnderMouse(windowId: 2, location: Point(x: 90, y: 50), workspace: workspace),
            mostRecent,
        )
    }

    @Test func testPicksTheTileUnderMouse() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let left = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let right = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        left.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 50, height: 100)
        right.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 50, topLeftY: 0, width: 50, height: 100)
        assertEquals(left.focusWindow(), true)

        assertEquals(
            try await managedWindowUnderMouse(windowId: 2, location: Point(x: 75, y: 50), workspace: workspace),
            right,
        )
    }
}
