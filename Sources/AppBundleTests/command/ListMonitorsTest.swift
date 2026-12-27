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
}
