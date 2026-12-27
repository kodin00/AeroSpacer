@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveWorkspaceToMonitorCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertEquals(parseMoveWorkspaceToMonitorTarget("move-workspace-to-monitor next"), .relative(.next))
        assertEquals(parseMoveWorkspaceToMonitorTarget("move-workspace-to-monitor main"), .patterns([.main]))
    }

    @Test func testParseDoubleDash() {
        assertEquals(parseMoveWorkspaceToMonitorTarget("move-workspace-to-monitor -- next"), .patterns([.pattern("next")!]))
        assertEquals(parseCommand("move-workspace-to-monitor --").errorOrNil, "ERROR: Argument \'(left|down|up|right|next|prev|<monitor-pattern>)\' is mandatory")
    }

    @Test func testMoveWorkspaceToMonitor() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.rootTilingContainer).focusWindow())
        }

        let result = await parseCommand("move-workspace-to-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(monitors[1].visibleWorkspace, workspaceA)
        assertTrue(monitors[0].visibleWorkspace.isEffectivelyEmpty)
        assertEquals(globalFocus.workspace, workspaceA)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testMoveWorkspaceToMonitor_forceAssignment() async {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a")
        assertTrue(workspaceA.focusWorkspace())

        let result = await parseCommand("move-workspace-to-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(
            result.stderr,
            ["Can't move workspace 'a' to monitor 'Test Monitor 2'. workspace-to-monitor-force-assignment doesn't allow it"],
        )
        assertEquals(monitors[0].visibleWorkspace, workspaceA)
    }
}

@MainActor
private func parseMoveWorkspaceToMonitorTarget(_ raw: String) -> MonitorTarget? {
    guard case .cmd(.cmd(let cmd)) = parseCommand(raw),
          let args = cmd.args as? MoveWorkspaceToMonitorCmdArgs
    else { return nil }
    return args.target.val
}
