@testable import AppBundle
import Common
import Testing

/// The focused workspace must stay visible after monitors are added, removed or moved
@MainActor
@Suite(.serializedGlobally)
struct MonitorReconcileTest {
    private let left = Rect(topLeftX: -1920, topLeftY: -1080, width: 1920, height: 1080)
    private let laptop = Rect(topLeftX: 0, topLeftY: 0, width: 1728, height: 1117)
    private let right = Rect(topLeftX: 1728, topLeftY: -1080, width: 1920, height: 1080)

    // The laptop lid is closed
    private let closedLeft = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
    private let closedRight = Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)

    init() { setUpWorkspacesForTests() }

    @Test func testFocusedWorkspaceStaysVisible_whenItsMonitorDisconnects() async {
        setUpThreeMonitors()
        assertTrue(Workspace.getOrCreate(byName: "R").focusWorkspace())

        simulateMonitorsChange([laptop])
        await refreshModel_nonCancellable()

        assertEquals(globalFocus.workspace.name, "R")
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "R")
        assertInvariants()
    }

    @Test func testFocusedWorkspaceStaysVisible_whenForceAssignmentResolvesToAnotherMonitor() async {
        config.workspaceToMonitorForceAssignment = ["1": [.sequenceNumber(1)], "2": [.sequenceNumber(2)]]
        setUpThreeMonitors()
        assertTrue(Workspace.getOrCreate(byName: "2").focusWorkspace())

        simulateMonitorsChange([closedLeft, closedRight])
        for _ in 1 ... 2 {
            await refreshModel_nonCancellable()

            assertEquals(globalFocus.workspace.name, "2")
            assertEquals(monitorInfosForTests[1].visibleWorkspace.name, "2")
            assertFalse(Workspace.getOrCreate(byName: "R").isVisible)
            assertInvariants()
        }
    }

    @Test func testFocusedWorkspaceIsNotMoved_whenItStaysVisible() async {
        setUpThreeMonitors()
        assertTrue(Workspace.getOrCreate(byName: "2").focusWorkspace())

        simulateMonitorsChange([closedLeft, closedRight])
        await refreshModel_nonCancellable()

        assertEquals(globalFocus.workspace.name, "2")
        assertEquals(monitorInfosForTests[0].visibleWorkspace.name, "2")
        assertInvariants()
    }

    @Test func testVisibleWorkspacesStay_whenMonitorsMove() async {
        setUpThreeMonitors()
        assertTrue(Workspace.getOrCreate(byName: "R").focusWorkspace())

        simulateMonitorsChange([left, laptop, Rect(topLeftX: 1728, topLeftY: 0, width: 1920, height: 1080)])
        await refreshModel_nonCancellable()

        assertEquals(monitorInfosForTests.map(\.visibleWorkspace.name), ["1", "2", "R"])
        assertInvariants()
    }

    @Test func testVisibleWorkspacesStay_whenScreensDisappearForAMoment() async {
        setUpThreeMonitors()
        assertTrue(Workspace.getOrCreate(byName: "R").focusWorkspace())
        let monitors = monitorInfosForTests

        monitorInfosForTests = []
        await refreshModel_nonCancellable()
        assertEquals(globalFocus.workspace.name, "R")

        monitorInfosForTests = monitors
        await refreshModel_nonCancellable()
        assertEquals(monitorInfosForTests.map(\.visibleWorkspace.name), ["1", "2", "R"])
        assertInvariants()
    }

    private func setUpThreeMonitors() {
        config.persistentWorkspaces = ["1", "2", "R"]
        let monitors = setUpMonitorsForTests([left, laptop, right])
        for (monitor, name) in zip(monitors, ["1", "2", "R"]) {
            assertTrue(monitor.setVisibleWorkspace(Workspace.getOrCreate(byName: name)))
        }
    }

    private func assertInvariants() {
        assertTrue(globalFocus.workspace.isVisible)
        assertEquals(Monitor.all.count, monitorInfosForTests.count)
        for monitor in monitorInfosForTests {
            assertEquals(monitor.visibleWorkspace.workspaceMonitorInfo.rect.topLeftCorner, monitor.rect.topLeftCorner)
        }
    }
}
