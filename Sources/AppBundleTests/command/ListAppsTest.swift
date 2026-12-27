@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ListAppsTest {
    @Test func testParse() {
        assertNotNil(parseCommand("list-apps --macos-native-hidden").cmdOrDie)
        assertNotNil(parseCommand("list-apps --macos-native-hidden no").cmdOrDie)
        assertNotNil(parseCommand("list-apps --format %{app-bundle-id}").cmdOrDie)
        assertNotNil(parseCommand("list-apps --count").cmdOrDie)
        assertEquals(parseCommand("list-apps --format %{app-bundle-id} --count").errorOrNil, "ERROR: Conflicting flags: --count, --format")
    }

    @Test func testParseAllVar() {
        assertNil(parseCommand("list-apps --format '%{all}' --json").errorOrNil)
        assertNil(parseCommand("list-apps --format ' %{all} ' --json").errorOrNil)
        assertEquals(parseCommand("list-apps --format '%{all}'").errorOrNil, "%{all} interpolation variable is only allowed when --json is used")
        assertEquals(parseCommand("list-apps --format '%{all} %{app-name}' --json").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
        assertEquals(parseCommand("list-apps --format '%{app-name} %{all}'").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
        assertEquals(parseCommand("list-apps --format 'foo %{all}'").errorOrNil, "%{all} interpolation variable must be used alone, without other variables or text")
    }

    @Test func testAllVarExpandsToAllAppVars() {
        let args = ListAppsCmdArgs(rawArgs: []).with(\._format, [.interVar(.plainInterVar(.all))])
        assertEquals(args.format, FormatVar.AppFormatVar.allCases.map { .interVar(.formatVar(.app($0))) })
    }
}
