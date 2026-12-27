@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ReloadConfigCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParseReloadConfigCommand() {
        testParseSingleCommandSucc("reload-config", ReloadConfigCmdArgs(rawArgs: []))
        testParseSingleCommandSucc("reload-config --dry-run", ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true))
        testParseSingleCommandSucc(
            "reload-config --dry-run --config-path /tmp/aerospace.toml",
            ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true).with(\.configPath, "/tmp/aerospace.toml"),
        )
        testParseSingleCommandSucc(
            "reload-config --config-path /tmp/aerospace.toml --dry-run --no-gui",
            ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true).with(\.noGui, true).with(\.configPath, "/tmp/aerospace.toml"),
        )
    }

    @Test func testParseConfigPathFailures() {
        assertEquals(parseCommand("reload-config --config-path /tmp/aerospace.toml").errorOrNil, "--config-path requires --dry-run")
        assertEquals(parseCommand("reload-config --dry-run --config-path").errorOrNil, "ERROR: '--config-path' must be followed by '<path>'")
        assertEquals(
            parseCommand("reload-config --dry-run --config-path aerospace.toml").errorOrNil,
            "ERROR: Failed to parse 'aerospace.toml' CLI argument: Path must be absolute",
        )
    }

    @Test func testRunConfigPath_onlyValidates() async throws {
        let file = FileManager.default.temporaryDirectory.appending(component: "aerospace-test-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: file) }
        let prevConfigUrl = configUrl
        let command = "reload-config --no-gui --dry-run --config-path '\(file.path)'"

        try "accordion-padding = 123".write(to: file, atomically: true, encoding: .utf8)
        assertTrue(config.accordionPadding != .points(123))
        let valid = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(valid.exitCode.rawValue, 0)
        assertEquals(valid.stdout, [])
        assertTrue(config.accordionPadding != .points(123))
        assertEquals(configUrl, prevConfigUrl)

        try "unknown-key = 123".write(to: file, atomically: true, encoding: .utf8)
        let invalid = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(invalid.exitCode.rawValue, 2)
        assertTrue(invalid.stdout.joined().contains("unknown-key"))

        try FileManager.default.removeItem(at: file)
        let missing = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(missing.exitCode.rawValue, 2)
        assertTrue(missing.stdout.joined().contains("Can't read contents of"))
    }
}
