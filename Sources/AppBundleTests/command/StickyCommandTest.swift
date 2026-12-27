@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct StickyCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertEquals(args("sticky")?.toggle, .toggle)
        assertEquals(args("sticky on")?.toggle, .on)
        assertEquals(args("sticky --window-id 42 off")?.toggle, .off)
        assertEquals(args("sticky --fail-if-noop on")?.failIfNoop, true)
        testParseCommandFail("sticky --fail-if-noop", msg: "--fail-if-noop requires 'on' or 'off' argument", exitCode: 2)
    }

    private func args(_ command: String) -> StickyCmdArgs? {
        (parseCommand(command).cmdOrDie.flatten().singleOrNil() as? StickyCommand)?.args
    }

    @Test func testToggleOnOffAndNoop() async {
        let window = tilingWindow(1, in: "a")
        assertTrue(window.focusWindow())

        await run("sticky")
        assertEquals(window.isSticky, true)
        await run("sticky")
        assertEquals(window.isSticky, false)
        await run("sticky on")
        assertEquals(window.isSticky, true)

        let alreadySticky = await run("sticky on")
        assertEquals(alreadySticky.exitCode.rawValue, 0)
        assertEquals(alreadySticky.stderr, ["Already sticky. Tip: use --fail-if-noop to exit with non-zero code"])
        assertEquals(await run("sticky --fail-if-noop on").exitCode, .fail)

        await run("sticky off")
        assertEquals(window.isSticky, false)
    }

    @Test func testWindowId() async {
        let window1 = tilingWindow(1, in: "a")
        let window2 = tilingWindow(2, in: "a")
        assertTrue(window1.focusWindow())
        await run("sticky --window-id 2 on")
        assertEquals(window1.isSticky, false)
        assertEquals(window2.isSticky, true)
    }

    @Test func testStickyMakesTilingWindowFloating() async {
        let window = tilingWindow(1, in: "a")
        assertTrue(window.focusWindow())
        await run("sticky on")
        assertTrue(window.isFloating)
        assertEquals(window.nodeWorkspace?.name, "a")

        await run("sticky off")
        assertTrue(window.isFloating) // It isn't tiled again
    }

    @Test func testLayoutTilingTurnsStickyOff() async {
        let window = tilingWindow(1, in: "a")
        assertTrue(window.focusWindow())
        await run("sticky on")
        await run("layout tiling")
        assertEquals(window.isFloating, false)
        assertEquals(window.isSticky, false)
    }

    @Test func testStickyWindowFollowsVisibleWorkspaceWithoutStealingFocus() async {
        let sticky = tilingWindow(1, in: "a")
        let ordinary = TestWindow.new(id: 2, parent: sticky.nodeWorkspace.orDie().floatingWindowsContainer)
        let other = tilingWindow(3, in: "b")
        assertTrue(sticky.focusWindow())
        await run("sticky on")

        await run("workspace b")
        moveStickyWindowsToVisibleWorkspaces()
        assertEquals(sticky.nodeWorkspace?.name, "b")
        assertEquals(ordinary.nodeWorkspace?.name, "a")
        assertEquals(globalFocus.windowOrNil, other)

        assertTrue(sticky.focusWindow())
        assertEquals(globalFocus.workspace.name, "b")

        await run("sticky off")
        await run("workspace a")
        moveStickyWindowsToVisibleWorkspaces()
        assertEquals(sticky.nodeWorkspace?.name, "b")
    }

    @Test func testStickyWindowStaysWhenMovedToHiddenWorkspace() async {
        let window = tilingWindow(1, in: "a")
        assertTrue(window.focusWindow())
        await run("sticky on")
        await run("move-node-to-workspace b")
        moveStickyWindowsToVisibleWorkspaces()
        assertEquals(window.isSticky, true)
        assertEquals(window.nodeWorkspace?.name, "a")
    }

    @Test func testListWindows() async {
        let window = tilingWindow(1, in: "a")
        tilingWindow(2, in: "b")
        assertTrue(window.focusWindow())
        await run("sticky on")
        await run("workspace b")
        moveStickyWindowsToVisibleWorkspaces()
        let result = await run("list-windows --workspace visible --format '%{window-id} %{window-is-sticky}'")
        assertEquals(result.stdout.sorted(), ["1 true", "2 false"])
    }

    @Test func testMacosFullscreenWindowCantBeSticky() async {
        let window = tilingWindow(1, in: "a")
        window.bind(to: Workspace.getOrCreate(byName: "a").macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        assertEquals(await run("sticky --window-id 1 on").exitCode, .fail)
        assertEquals(window.isSticky, false)
    }

    @discardableResult
    private func tilingWindow(_ id: OpaqueWindowId, in workspace: String) -> TestWindow {
        TestWindow.new(id: id, parent: Workspace.getOrCreate(byName: workspace).rootTilingContainer)
    }

    @discardableResult
    private func run(_ command: String) async -> CmdResult {
        await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }
}
