@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SummonWorkspaceCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertEquals(parseCommand("summon-workspace").errorOrNil, "ERROR: Argument '<workspace>' is mandatory")
        testParseSingleCommandSucc("summon-workspace foo", SummonWorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.parse("foo").getOrDie())))
    }

    @Test func testParseWhenVisible() {
        let foo = SummonWorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.parse("foo").getOrDie()))
        assertEquals(foo.whenVisible, .move)
        testParseSingleCommandSucc("summon-workspace --when-visible move foo", foo.with(\.rawWhenVisibleAction, .move))
        testParseSingleCommandSucc("summon-workspace --when-visible focus foo", foo.with(\.rawWhenVisibleAction, .focus))
        testParseSingleCommandSucc("summon-workspace --when-visible swap foo", foo.with(\.rawWhenVisibleAction, .swap))
        assertEquals(
            parseCommand("summon-workspace --when-visible bar foo").errorOrNil,
            "ERROR: Can't parse 'bar'.\n       Possible values: (move|focus|swap)",
        )
    }

    @Test func testParseDoubleDash() {
        testParseSingleCommandSucc(
            "summon-workspace -- foo",
            SummonWorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.parse("foo").getOrDie())),
        )
        testParseSingleCommandSucc(
            "summon-workspace --fail-if-noop -- foo",
            SummonWorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.parse("foo").getOrDie())).with(\.failIfNoop, true),
        )
        assertEquals(parseCommand("summon-workspace --").errorOrNil, "ERROR: Argument '<workspace>' is mandatory")
        assertEquals(parseCommand("summon-workspace -- --fail-if-noop").errorOrNil, "ERROR: Workspace names starting with dash are disallowed")
    }

    @Test func testWhenVisible_move() async {
        let monitors = setUpTwoMonitors()

        let result = await parseCommand("summon-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(monitors[0].visibleWorkspace.name, "b")
        assertNotEquals(monitors[1].visibleWorkspace.name, "a")
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testWhenVisible_focus() async {
        let monitors = setUpTwoMonitors()

        let result = await parseCommand("summon-workspace --when-visible focus b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(monitors.map(\.visibleWorkspace.name), ["a", "b"])
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testWhenVisible_swap() async {
        let monitors = setUpTwoMonitors()

        let result = await parseCommand("summon-workspace --when-visible swap b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(monitors.map(\.visibleWorkspace.name), ["b", "a"])
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testWhenVisible_invisibleWorkspaceIsMoved() async {
        for action in ["move", "focus", "swap"] {
            let monitors = setUpTwoMonitors()

            let result = await parseCommand("summon-workspace --when-visible \(action) c").cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 0)
            assertEquals(monitors.map(\.visibleWorkspace.name), ["c", "b"])
            assertEquals(globalFocus.workspace.name, "c")
        }
    }

    @Test func testWhenVisible_swapIsAtomic() async {
        for assignment in [["a": [.main]], ["b": [.secondary]]] as [[String: [MonitorDescription]]] {
            config.workspaceToMonitorForceAssignment = assignment
            let monitors = setUpTwoMonitors()

            let result = await parseCommand("summon-workspace --when-visible swap b").cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 2)
            assertEquals(result.stderr, ["Can't swap workspaces 'a' and 'b'. workspace-to-monitor-force-assignment doesn't allow it"])
            assertEquals(monitors.map(\.visibleWorkspace.name), ["a", "b"])
            assertEquals(globalFocus.workspace.name, "a")
        }
    }

    private func setUpTwoMonitors() -> [MonitorInfo] {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[0].setVisibleWorkspace(Workspace.getOrCreate(byName: "a")))
        return monitors
    }
}
