@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveNodeToMonitorCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("move-node-to-monitor next", MoveNodeToMonitorCmdArgs(target: .relative(.next)))
        testParseSingleCommandSucc("move-node-to-monitor --fail-if-noop main", MoveNodeToMonitorCmdArgs(target: .patterns([.main])).with(\.failIfNoop, true))
        assertEquals(parseCommand("move-node-to-monitor --fail-if-noop next").errorOrNil, "--fail-if-noop is incompatible with (left|down|up|right|next|prev)")
        assertEquals(parseCommand("move-node-to-monitor --fail-if-noop left").errorOrNil, "--fail-if-noop is incompatible with (left|down|up|right|next|prev)")
        testParseSingleCommandSucc("move-node-to-monitor --parent next", MoveNodeToMonitorCmdArgs(target: .relative(.next)).with(\.parent, true))
        testParseSingleCommandSucc(
            "move-node-to-monitor --parent --fail-if-noop main",
            MoveNodeToMonitorCmdArgs(target: .patterns([.main])).with(\.parent, true).with(\.failIfNoop, true),
        )
    }

    @Test func testParseDoubleDash() {
        testParseSingleCommandSucc("move-node-to-monitor -- next", MoveNodeToMonitorCmdArgs(target: .patterns([.pattern("next")!])))
        testParseSingleCommandSucc(
            "move-node-to-monitor -- main 2",
            MoveNodeToMonitorCmdArgs(target: .patterns([.main, .sequenceNumber(2)])),
        )
        testParseSingleCommandSucc(
            "move-node-to-monitor --fail-if-noop -- next",
            MoveNodeToMonitorCmdArgs(target: .patterns([.pattern("next")!])).with(\.failIfNoop, true),
        )
        assertEquals(parseCommand("move-node-to-monitor --").errorOrNil, "ERROR: Argument \'(left|down|up|right|next|prev|<monitor-pattern>)\' is mandatory")
    }

    @Test func testMoveNodeToMonitorInDirection() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                assertTrue(TestWindow.new(id: 1, parent: $0).focusWindow())
                TestWindow.new(id: 2, parent: $0)
            }
        }
        let workspaceB = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 3, parent: $0.rootTilingContainer)
        }
        assertTrue(monitors[1].setVisibleWorkspace(workspaceB))

        let result = await parseCommand("move-node-to-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(2)]))
        // The window enters the monitor from the left side
        assertEquals(workspaceB.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3)]))
        assertEquals(globalFocus.workspace, workspaceA)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testMoveNodeToMonitorInDirection_verticalMonitors() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 0, topLeftY: 1080, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                assertTrue(TestWindow.new(id: 1, parent: $0).focusWindow())
                TestWindow.new(id: 2, parent: $0)
            }
        }
        let workspaceB = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 3, parent: $0.rootTilingContainer)
        }
        assertTrue(monitors[1].setVisibleWorkspace(workspaceB))

        let result = await parseCommand("move-node-to-monitor down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(2)]))
        assertEquals(workspaceB.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(1)]))
    }

    @Test func testMoveNodeToMonitor_focusFollowsWindow() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.rootTilingContainer).focusWindow())
        }
        let workspaceB = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 2, parent: $0.rootTilingContainer)
        }
        assertTrue(monitors[1].setVisibleWorkspace(workspaceB))

        await parseCommand("move-node-to-monitor --focus-follows-window next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertTrue(workspaceA.isEffectivelyEmpty)
        assertEquals(workspaceB.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1)]))
        assertEquals(globalFocus.workspace, workspaceB)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testMoveNodeToMonitor_noMonitorInDirection() async {
        setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.rootTilingContainer).focusWindow())
        }

        let result = await parseCommand("move-node-to-monitor left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No monitors in direction left"])
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testMoveParent_failIfNoop() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        // The only monitor in tests is the main monitor
        let result = await parseCommand("move-node-to-monitor --parent --fail-if-noop main").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [])
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(1),
                .v_tiles([.window(2), .window(3)]),
            ]),
        )
    }

    @Test func testMoveParent_failsIfParentIsRootContainer() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move-node-to-monitor --parent main").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 1: it's the root container of the workspace"])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }
}
