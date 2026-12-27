@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusMonitorCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertEquals(parseFocusMonitorTarget("focus-monitor next"), .relative(.next))
        assertEquals(parseFocusMonitorTarget("focus-monitor left"), .direction(.left))
        assertEquals(parseFocusMonitorTarget("focus-monitor main"), .patterns([.main]))
        assertEquals(parseCommand("focus-monitor --wrap-around main").errorOrNil, "--wrap-around is incompatible with <monitor-pattern> argument")
    }

    @Test func testParseDoubleDash() {
        assertEquals(parseFocusMonitorTarget("focus-monitor -- next"), .patterns([.pattern("next")!]))
        assertEquals(parseFocusMonitorTarget("focus-monitor -- main 2"), .patterns([.main, .sequenceNumber(2)]))
        assertEquals(parseCommand("focus-monitor --").errorOrNil, "ERROR: Argument \'(left|down|up|right|next|prev|<monitor-pattern>)\' is mandatory")
    }

    @Test func testFocusMonitorInDirection() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))

        await parseCommand("focus-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")

        await parseCommand("focus-monitor left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testFocusMonitorInDirection_noMonitorInDirection() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))

        let result = await parseCommand("focus-monitor left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No monitors in direction left"])
        assertEquals(globalFocus.workspace.name, "a")

        await parseCommand("focus-monitor --wrap-around left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testFocusMonitorInDirection_verticalMonitors() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 0, topLeftY: 1080, width: 1920, height: 1080),
        ])
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))

        let result = await parseCommand("focus-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No monitors in direction right"])
        assertEquals(globalFocus.workspace.name, "a")

        await parseCommand("focus-monitor down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testFocusMonitorNextPrev() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: -1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))
        assertTrue(monitors[2].setVisibleWorkspace(Workspace.getOrCreate(byName: "c")))

        // Monitors are ordered from left to right: c, a, b
        await parseCommand("focus-monitor next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")

        let result = await parseCommand("focus-monitor next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't find target monitor"])
        assertEquals(globalFocus.workspace.name, "b")

        await parseCommand("focus-monitor --wrap-around next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "c")

        await parseCommand("focus-monitor --wrap-around prev").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testFocusMonitorPatterns() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        assertTrue(monitors[1].setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))

        await parseCommand("focus-monitor secondary").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")

        await parseCommand("focus-monitor main").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "a")

        await parseCommand("focus-monitor 'Test Monitor 2'").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")

        await parseCommand("focus-monitor 1").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "a")
    }
}

@MainActor
private func parseFocusMonitorTarget(_ raw: String) -> MonitorTarget? {
    guard case .cmd(.cmd(let cmd)) = parseCommand(raw),
          let args = cmd.args as? FocusMonitorCmdArgs
    else { return nil }
    return args.target.val
}
