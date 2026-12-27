@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MonitorGeometryTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGeometryRefreshesWhenDisplaySizeChangesAtSameOrigin() {
        let workspace = globalFocus.workspace
        let monitor = workspace.nodeMonitorInfo.orDie().toMonitorOrRearrangeMonitors()
        let resizedMonitor = testMonitorInfo(Rect(topLeftX: 0, topLeftY: 0, width: 1728, height: 1117))
        defer { gcMonitors() }

        gcMonitors([resizedMonitor])

        assertTrue(workspace.nodeMonitorInfo.orDie().toMonitorOrRearrangeMonitors() === monitor)
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1728)
        assertEquals(workspace.rootTilingContainer.hWeight, 1728)
    }

    @Test func testMonitorsSurviveEmptyScreenList() {
        let workspace = globalFocus.workspace
        let monitor = workspace.nodeMonitorInfo.orDie().toMonitorOrRearrangeMonitors()
        defer { gcMonitors() }

        gcMonitors([])

        assertTrue(workspace.nodeMonitorInfo.orDie().toMonitorOrRearrangeMonitors() === monitor)
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1920)
        let unknownMonitor = testMonitorInfo(Rect(topLeftX: 3000, topLeftY: 0, width: 1728, height: 1117))
        assertTrue(unknownMonitor.toMonitorOrRearrangeMonitors() === monitor)
    }

    @Test func testScreensWithTheSameOriginAreOneMonitor() {
        let workspace = globalFocus.workspace
        defer { gcMonitors() }

        gcMonitors([
            testMonitorInfo(Rect(topLeftX: 0, topLeftY: 0, width: 1728, height: 1117)),
            testMonitorInfo(Rect(topLeftX: 0, topLeftY: 0, width: 3000, height: 1200)),
        ])

        assertEquals(Monitor.all.count, 1)
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1728)
    }

    // layoutWorkspaces holds MonitorInfo across awaits, so it can ask for the workspace of a monitor that is already gone
    @Test func testVisibleWorkspace_staleMonitor_degradesToClosestMonitor() {
        let visibleWorkspace = mainMonitorInfo.visibleWorkspace
        for (x, y) in [(2000, 0), (-1920, 0), (0, -1080), (1, 1)] as [(CGFloat, CGFloat)] {
            let staleMonitor = testMonitorInfo(Rect(topLeftX: x, topLeftY: y, width: 1920, height: 1080))
            assertEquals(staleMonitor.visibleWorkspace, visibleWorkspace)
            // Repeated lookups are stable, and the stale monitor is never registered as a new monitor
            assertEquals(staleMonitor.visibleWorkspace, visibleWorkspace)
            assertEquals(Monitor.all.count, 1)
        }
        assertEquals(mainMonitorInfo.visibleWorkspace, globalFocus.workspace)
    }

    @Test func testMonitorApproximationWithoutScreens() {
        monitorInfosForTests = []
        let point = Point(x: 3000, y: 100)
        assertEquals(point.monitorApproximation.rect.topLeftCorner, .zero)
        assertEquals(point.monitorApproximation.visibleWorkspace, globalFocus.workspace)
    }

    @Test func testWorkspacesOfDisconnectedMonitorMoveToMainMonitor() {
        let main = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let monitors = setUpMonitorsForTests([main, Rect(topLeftX: 1920, topLeftY: 0, width: 1440, height: 900)])
        let secondary = monitors[1].toMonitorOrRearrangeMonitors()
        let workspace = Workspace.getOrCreate(byName: "a")
        assertTrue(monitors[1].setVisibleWorkspace(workspace))

        // The secondary monitor moves
        setUpMonitorsForTests([main, Rect(topLeftX: 1920, topLeftY: 300, width: 1440, height: 900)])
        assertEquals(Monitor.all.count, 2)
        assertTrue(workspace.nodeMonitorInfo.orDie().toMonitorOrRearrangeMonitors() === secondary)
        assertEquals(workspace.workspaceMonitorInfo.rect.minY, 300)
        assertTrue(workspace.isVisible)

        // The secondary monitor disconnects
        setUpMonitorsForTests([main])
        assertEquals(Monitor.all.count, 1)
        assertEquals(workspace.workspaceMonitorInfo.rect.topLeftCorner, .zero)
        assertFalse(workspace.isVisible)
    }
}

private func testMonitorInfo(_ rect: Rect) -> MonitorInfo {
    MonitorInfoImpl(
        monitorAppKitNsScreenScreensId: 1,
        name: "Test Monitor",
        rect: rect,
        visibleRect: rect,
        isMain: true,
        vendorId: 1,
        modelId: 2,
        serialNumber: 3,
    )
}
