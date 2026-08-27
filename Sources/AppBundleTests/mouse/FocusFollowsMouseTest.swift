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
}
