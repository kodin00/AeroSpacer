@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TriggerBindingCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("trigger-binding foo --mode main", TriggerBindingCmdArgs(rawArgs: []).with(\.binding, .initialized("foo")).with(\._mode, "main"))
        testParseCommandFail("trigger-binding foo", msg: "--mode flag is mandatory", exitCode: 2)
        testParseCommandFail("trigger-binding", msg: "ERROR: Argument \'<binding>\' is mandatory", exitCode: 2)
    }

    @Test func testTriggerByNotation() async {
        let parsed = parseConfig(
            """
            config-version = 2
            [mode.main.binding]
                shift-ralt-h = 'true'
                rcmd-rcmd = 'false'
            """,
        )
        assertEquals(parsed.errors, [])
        config.modes = parsed.config.modes
        func run(_ binding: String) async -> CmdResult {
            await parseCommand("trigger-binding --mode main \(binding)").cmdOrDie.run(.defaultEnv, .emptyStdin)
        }
        await assertEquals(run("shift-ralt-h").exitCode.rawValue, 0) // true
        await assertEquals(run("rcmd-rcmd").exitCode.rawValue, 1) // false
        // The notation must be the same as in the config
        await assertEquals(run("ralt-shift-h").stderr, ["Binding 'ralt-shift-h' is not presented in mode 'main'"])
    }

    @Test func testParseDoubleDash() {
        testParseSingleCommandSucc(
            "trigger-binding --mode main -- foo",
            TriggerBindingCmdArgs(rawArgs: []).with(\.binding, .initialized("foo")).with(\._mode, "main"),
        )
        testParseSingleCommandSucc(
            "trigger-binding --mode main -- --fail-if-noop",
            TriggerBindingCmdArgs(rawArgs: []).with(\.binding, .initialized("--fail-if-noop")).with(\._mode, "main"),
        )
        testParseCommandFail("trigger-binding --mode main --", msg: "ERROR: Argument '<binding>' is mandatory", exitCode: 2)
    }

    @Test func testParseGnuStyleEquals() {
        testParseSingleCommandSucc(
            "trigger-binding --mode=main foo",
            TriggerBindingCmdArgs(rawArgs: []).with(\.binding, .initialized("foo")).with(\._mode, "main"),
        )
        testParseSingleCommandSucc(
            "trigger-binding --mode=main -- --mode=foo",
            TriggerBindingCmdArgs(rawArgs: []).with(\.binding, .initialized("--mode=foo")).with(\._mode, "main"),
        )
    }
}
