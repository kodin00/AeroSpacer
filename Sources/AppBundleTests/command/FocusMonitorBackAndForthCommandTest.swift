@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusMonitorBackAndForthCommandTest {
    init() {
        setUpWorkspacesForTests()
        config.onFocusedMonitorChanged = .empty // The default config moves the mouse
        _prevFocusedMonitor = nil
    }

    @Test func testParse() {
        testParseSingleCommandSucc("focus-monitor-back-and-forth", FocusMonitorBackAndForthCmdArgs(rawArgs: []))
        testParseCommandFail("focus-monitor-back-and-forth next", msg: "ERROR: Unknown argument 'next'", exitCode: 2)
        testParseCommandFail("focus-monitor-back-and-forth --wrap-around", msg: "ERROR: Unknown flag '--wrap-around'", exitCode: 2)
    }

    @Test func testNoPrevMonitor_fails() async {
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        // _prevFocusedMonitor is nil from init — the focus hasn't left the focused monitor yet

        let result = await parseCommand("focus-monitor-back-and-forth").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Can't find prev monitor"])
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testFocusesPrevMonitorBackAndForth() async {
        defer { gcMonitors() }
        gcMonitors([mainMonitor, secondMonitor])
        assertTrue(mainMonitor.setVisibleWorkspace(Workspace.getOrCreate(byName: "a")))
        assertTrue(secondMonitor.setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertTrue(Workspace.getOrCreate(byName: "b").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()

        for expectedWorkspace in ["a", "b"] {
            // Shell.run would reset the fake monitors
            let io = CmdIoImpl(stdin: .emptyStdin)
            let exitCode = FocusMonitorBackAndForthCommand(args: FocusMonitorBackAndForthCmdArgs(rawArgs: [])).run(.defaultEnv, io)
            assertEquals(exitCode, .succ)
            assertEquals(io.stderr, [])
            assertEquals(globalFocus.workspace.name, expectedWorkspace)
            await checkOnFocusChangedCallbacks_nonCancellable()
        }
    }

    @Test func testPrevMonitorIsDisconnected_fails() async {
        defer { gcMonitors() }
        gcMonitors([mainMonitor, secondMonitor])
        assertTrue(mainMonitor.setVisibleWorkspace(Workspace.getOrCreate(byName: "a")))
        assertTrue(secondMonitor.setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))
        assertTrue(Workspace.getOrCreate(byName: "b").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        #expect(prevFocusedMonitor != nil)
        gcMonitors([mainMonitor])

        let result = await parseCommand("focus-monitor-back-and-forth").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't find prev monitor"])
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testMonitorRearrangement_doesNotRecordPrevMonitor() async {
        defer { gcMonitors() }
        gcMonitors([mainMonitor, secondMonitor])
        assertTrue(secondMonitor.setVisibleWorkspace(Workspace.getOrCreate(byName: "b")))
        assertTrue(Workspace.getOrCreate(byName: "b").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        _prevFocusedMonitor = nil

        gcMonitors([mainMonitor, FakeMonitorInfo(rect: Rect(topLeftX: 1920, topLeftY: 200, width: 1920, height: 1080))])
        await checkOnFocusChangedCallbacks_nonCancellable()
        #expect(prevFocusedMonitor == nil)
    }

    @Test func testFocusChangeWithinTheMonitor_doesNotRecordPrevMonitor() async {
        assertTrue(Workspace.getOrCreate(byName: "a").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        _prevFocusedMonitor = nil
        assertTrue(Workspace.getOrCreate(byName: "b").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()

        assertEquals(_prevFocusedWorkspaceName, "a") // The callbacks did observe the focus change
        #expect(prevFocusedMonitor == nil) // But the monitor hasn't changed
    }
}

private let mainMonitor = FakeMonitorInfo(rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))
private let secondMonitor = FakeMonitorInfo(rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080))

private struct FakeMonitorInfo: MonitorInfo {
    let monitorAppKitNsScreenScreensId = 1
    let name = "Fake Monitor"
    let vendorId: UInt32 = 1
    let modelId: UInt32 = 2
    let serialNumber: UInt32 = 3
    let rect: Rect
    var visibleRect: Rect { rect }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    var isMain: Bool { rect.topLeftCorner == .zero }
}
