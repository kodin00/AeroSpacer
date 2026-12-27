@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct LayoutRecursiveTest {
    init() { setUpWorkspacesForTests() }

    @Test func testTilesSkipWindowAwaitingOnWindowDetected() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let settled = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        assertTrue(workspace.focusWorkspace())
        let width = workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps.width
        try await workspace.layoutWorkspace()

        let new = TestWindow.new(id: 2, parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO)
        new.isAwaitingOnWindowDetected = true

        try await workspace.layoutWorkspace()
        assertEquals(try await settled.getAxRect(.cancellable)?.width, width)
        assertNil(try await new.getAxRect(.cancellable))

        new.isAwaitingOnWindowDetected = false
        try await workspace.layoutWorkspace()
        assertEquals(try await settled.getAxRect(.cancellable)?.width, width / 2)
        assertEquals(try await new.getAxRect(.cancellable)?.width, width / 2)
    }

    @Test func testAccordionSkipsMostRecentWindowAwaitingOnWindowDetected() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let last = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let new = TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        new.markAsMostRecentChild()
        new.isAwaitingOnWindowDetected = true
        assertTrue(workspace.focusWorkspace())
        let rect = workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        let padding = config.accordionPadding.resolve(containerDimension: 0)

        try await workspace.layoutWorkspace()
        assertEquals(try await first.getAxRect(.cancellable)?.minX, rect.minX)
        assertEquals(try await first.getAxRect(.cancellable)?.width, rect.width - padding)
        assertEquals(try await last.getAxRect(.cancellable)?.minX, rect.minX + padding)
        assertEquals(try await last.getAxRect(.cancellable)?.width, rect.width - padding)
        assertNil(try await new.getAxRect(.cancellable))
    }

    @Test func testFloatingWindowAwaitingOnWindowDetectedIsSkipped() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let rect = Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 400)
        let settled = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect)
        let new = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, rect: rect)
        settled.isFullscreen = true
        new.isFullscreen = true
        new.isAwaitingOnWindowDetected = true
        assertTrue(workspace.focusWorkspace())

        try await workspace.layoutWorkspace()
        assertFalse(settled.isFullscreen)
        assertNotEquals(try await settled.getAxRect(.cancellable)?.width, 300)
        assertTrue(new.isFullscreen)
        assertEquals(try await new.getAxRect(.cancellable)?.width, 300)
    }
}
