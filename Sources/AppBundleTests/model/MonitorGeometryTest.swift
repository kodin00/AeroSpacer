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
        let resizedMonitor = ResizedMonitorInfo(
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1728, height: 1117),
        )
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
        let unknownMonitor = ResizedMonitorInfo(rect: Rect(topLeftX: 3000, topLeftY: 0, width: 1728, height: 1117))
        assertTrue(unknownMonitor.toMonitorOrRearrangeMonitors() === monitor)
    }

    @Test func testScreensWithTheSameOriginAreOneMonitor() {
        let workspace = globalFocus.workspace
        defer { gcMonitors() }

        gcMonitors([
            ResizedMonitorInfo(rect: Rect(topLeftX: 0, topLeftY: 0, width: 1728, height: 1117)),
            ResizedMonitorInfo(rect: Rect(topLeftX: 0, topLeftY: 0, width: 3000, height: 1200)),
        ])

        assertEquals(Monitor.all.count, 1)
        assertEquals(workspace.workspaceMonitorInfo.rect.width, 1728)
    }

    // layoutWorkspaces holds MonitorInfo across awaits, so it can ask for the workspace of a monitor that is already gone
    @Test func testVisibleWorkspace_staleMonitor_degradesToClosestMonitor() {
        let visibleWorkspace = mainMonitorInfo.visibleWorkspace
        for (x, y) in [(2000, 0), (-1920, 0), (0, -1080), (1, 1)] as [(CGFloat, CGFloat)] {
            let staleMonitor = ResizedMonitorInfo(rect: Rect(topLeftX: x, topLeftY: y, width: 1920, height: 1080))
            assertEquals(staleMonitor.visibleWorkspace, visibleWorkspace)
            // Repeated lookups are stable, and the stale monitor is never registered as a new monitor
            assertEquals(staleMonitor.visibleWorkspace, visibleWorkspace)
            assertEquals(Monitor.all.count, 1)
        }
        assertEquals(mainMonitorInfo.visibleWorkspace, globalFocus.workspace)
    }
}

private struct ResizedMonitorInfo: MonitorInfo {
    let monitorAppKitNsScreenScreensId = 1
    let name = "Test Monitor"
    let rect: Rect
    var visibleRect: Rect { rect }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    let isMain = true
}
