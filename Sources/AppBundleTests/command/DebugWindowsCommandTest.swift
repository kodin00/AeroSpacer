@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DebugWindowsCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("debug-windows", DebugWindowsCmdArgs(rawArgs: []))
        testParseSingleCommandSucc(
            "debug-windows --window-id 42",
            DebugWindowsCmdArgs(rawArgs: []).with(\.windowId, 42),
        )
        testParseSingleCommandSucc(
            "debug-windows --app-bundle-id com.example.app",
            DebugWindowsCmdArgs(rawArgs: []).with(\.appBundleId, "com.example.app"),
        )
        testParseCommandFail(
            "debug-windows --window-id 42 --app-bundle-id com.example.app",
            msg: "ERROR: Conflicting flags: --app-bundle-id, --window-id",
            exitCode: 2,
        )
    }

    @Test func testDumpWindowType() {
        assertEquals(dumpWindowType(isWindow: .res(true), isDialog: .res(true)), [
            "Aero.AxUiElementWindowType": .string("dialog"),
            "Aero.AxUiElementWindowType_isDialogHeuristic": .bool(true),
        ])
        assertEquals(dumpWindowType(isWindow: .res(false), isDialog: .res(true)), [
            "Aero.AxUiElementWindowType": .string("popup"),
            "Aero.AxUiElementWindowType_isDialogHeuristic": .bool(true),
        ])
        assertEquals(dumpWindowType(isWindow: .timeout, isDialog: .res(false)), [
            "Aero.AxUiElementWindowType": .string("timeout"),
            "Aero.AxUiElementWindowType_isDialogHeuristic": .string("timeout"),
        ])
    }

    @Test func testUnknownAppFails() async {
        let result = await DebugWindowsCommand(args: DebugWindowsCmdArgs(rawArgs: []).with(\.appBundleId, "com.example.not-running"))
            .run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No running application with app-bundle-id 'com.example.not-running'"])
    }
}
