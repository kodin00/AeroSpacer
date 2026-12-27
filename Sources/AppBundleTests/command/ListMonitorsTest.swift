@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ListMonitorsTest {
    @Test func testParseListMonitorsCommand() {
        testParseSingleCommandSucc("list-monitors", ListMonitorsCmdArgs(rawArgs: []))
        testParseSingleCommandSucc("list-monitors --focused", ListMonitorsCmdArgs(rawArgs: []).with(\.focused, true))
        testParseSingleCommandSucc("list-monitors --count", ListMonitorsCmdArgs(rawArgs: []).with(\.outputOnlyCount, true))
        assertEquals(parseCommand("list-monitors --format %{monitor-id} --count").errorOrNil, "ERROR: Conflicting flags: --count, --format")
    }

    @Test func testParseAllVar() {
        assertNil(parseCommand("list-monitors --format '%{all}' --json").errorOrNil)
        assertNil(parseCommand("list-monitors --format ' %{all} ' --json").errorOrNil)
        assertEquals(parseCommand("list-monitors --format '%{all}'").errorOrNil, "%{all} interpolation variable is only allowed when --json is used")
        assertEquals(parseCommand("list-monitors --format '%{all} %{monitor-id}' --json").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
        assertEquals(parseCommand("list-monitors --format '%{monitor-id} %{all}'").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
        assertEquals(parseCommand("list-monitors --format 'foo %{all}'").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
    }

    @Test func testRunAllVar() async throws {
        setUpWorkspacesForTests()
        let result = await parseCommand("list-monitors --format '%{all}' --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(try jsonKeys(result.stdout), FormatVar.MonitorFormatVar.allCases.map(\.rawValue).toSet())
    }

    @Test func testIdentityAndFrameOfSeveralMonitors() async {
        setUpWorkspacesForTests()
        setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: -1440, topLeftY: -100, width: 1440, height: 900),
        ])
        let result = await parseCommand(
            "list-monitors --format '%{monitor-id} %{monitor-serial-number} %{monitor-x} %{monitor-y} %{monitor-width} %{monitor-height}'",
        ).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["1 2 -1440 -100 1440 900", "2 1 0 0 1920 1080"])
    }
}
