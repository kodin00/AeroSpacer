@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveNodeToWorkspaceCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("move-node-to-workspace next", MoveNodeToWorkspaceCmdArgs(target: .relative(.next)))
        assertEquals(parseCommand("move-node-to-workspace --fail-if-noop next").errorOrNil, "--fail-if-noop is incompatible with (next|prev)")
        assertEquals(parseCommand("move-node-to-workspace --stdin foo").errorOrNil, "--stdin and --no-stdin require using (next|prev) argument")
        testParseSingleCommandSucc("move-node-to-workspace --stdin next", MoveNodeToWorkspaceCmdArgs(target: .relative(.next)).with(\.commonState.explicitStdinFlag, true))
        testParseSingleCommandSucc("move-node-to-workspace --no-stdin next", MoveNodeToWorkspaceCmdArgs(target: .relative(.next)).with(\.commonState.explicitStdinFlag, false))
        testParseSingleCommandSucc("move-node-to-workspace --root foo", MoveNodeToWorkspaceCmdArgs(workspace: "foo").with(\.root, true))
        testParseSingleCommandSucc("move-node-to-workspace --root next", MoveNodeToWorkspaceCmdArgs(target: .relative(.next)).with(\.root, true))
        testParseSingleCommandSucc("move-node-to-workspace --parent next", MoveNodeToWorkspaceCmdArgs(target: .relative(.next)).with(\.parent, true))
        testParseSingleCommandSucc("move-node-to-workspace --parent foo", MoveNodeToWorkspaceCmdArgs(workspace: "foo").with(\.parent, true))
        assertNotNil(parseCommand("move-node-to-workspace --root --parent foo").errorOrNil)
    }

    @Test func testParseDoubleDash() {
        testParseSingleCommandSucc("move-node-to-workspace -- foo", MoveNodeToWorkspaceCmdArgs(workspace: "foo"))
        assertEquals(parseCommand("move-node-to-workspace -- prev").errorOrNil, "ERROR: 'prev' is a reserved workspace name")
        assertEquals(parseCommand("move-node-to-workspace --").errorOrNil, "ERROR: Argument \'(<workspace-name>|next|prev)\' is mandatory")
        testParseSingleCommandSucc(
            "move-node-to-workspace --focus-follows-window -- foo",
            MoveNodeToWorkspaceCmdArgs(workspace: "foo").with(\.focusFollowsWindow, true),
        )
    }

    @Test func testSimple() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(workspaceA.isEffectivelyEmpty)
        assertEquals((Workspace.getOrCreate(byName: "b").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testEmptyWorkspaceSubject() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testAnotherWindowSubject() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            _ = TestWindow.new(id: 2, parent: $0).focusWindow()
        }

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testPreserveFloatingLayout() async {
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.floatingWindowsContainer).focusWindow())
        }

        await parseCommand("move-node-to-workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(workspaceA.isEffectivelyEmpty)
        assertEquals((Workspace.getOrCreate(byName: "b").floatingWindowsContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testSummonWindow() async {
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                _ = TestWindow.new(id: 1, parent: $0).focusWindow()
            }
        }
        Workspace.getOrCreate(byName: "b").rootTilingContainer.apply {
            TestWindow.new(id: 2, parent: $0)
        }

        assertEquals(globalFocus.workspace, workspaceA)

        await parseCommand("move-node-to-workspace --window-id 2 a").cmdOrDie
            .run(.defaultEnv, .emptyStdin)

        assertEquals(globalFocus.workspace, workspaceA)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(Workspace.getOrCreate(byName: "b").rootTilingContainer.children.count, 0)
        assertEquals(workspaceA.rootTilingContainer.children.count, 2)
    }

    @Test func testNoWindowIsFocused() async {
        let result = await parseCommand("move-node-to-workspace b").cmdOrDie
            .run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [noWindowIsFocused])
    }

    @Test func testFailIfNoop_succWithMessage() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        let result = await parseCommand("move-node-to-workspace a").cmdOrDie
            .run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr.count, 1)
        assertTrue(result.stderr.first?.contains("already belongs to workspace 'a'") == true)
        assertEquals(Workspace.getOrCreate(byName: "a").rootTilingContainer.children.count, 1)
    }

    @Test func testFailIfNoop_fails() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        let result = await parseCommand("move-node-to-workspace --fail-if-noop a").cmdOrDie
            .run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [])
        assertEquals(Workspace.getOrCreate(byName: "a").rootTilingContainer.children.count, 1)
    }

    @Test func testFocusFollowsWindow() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }
        assertEquals(globalFocus.workspace.name, "a")

        await parseCommand("move-node-to-workspace --focus-follows-window b").cmdOrDie
            .run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertTrue(workspaceA.isEffectivelyEmpty)
    }

    @Test func testMoveParent() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                _ = TestWindow.new(id: 2, parent: $0).focusWindow()
                TestWindow.new(id: 3, parent: $0)
            }
        }

        let result = await parseCommand("move-node-to-workspace --parent b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(
            Workspace.getOrCreate(byName: "b").rootTilingContainer.layoutDescription,
            .h_tiles([
                .v_tiles([.window(2), .window(3)]),
            ]),
        )
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testMoveParent_focusFollowsWindow() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                _ = TestWindow.new(id: 2, parent: $0).focusWindow()
                TestWindow.new(id: 3, parent: $0)
            }
        }

        await parseCommand("move-node-to-workspace --parent --focus-follows-window b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(
            Workspace.getOrCreate(byName: "b").rootTilingContainer.layoutDescription,
            .h_tiles([
                .v_tiles([.window(2), .window(3)]),
            ]),
        )
        assertEquals(globalFocus.workspace.name, "b")
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testMoveParent_failsIfParentIsRootContainer() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move-node-to-workspace --parent b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 1: it's the root container of the workspace"])
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testMoveParent_failsForFloatingWindow() async {
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.floatingWindowsContainer).focusWindow())
        }

        let result = await parseCommand("move-node-to-workspace --parent b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 1: the window isn't a tiling window"])
        assertEquals((workspaceA.floatingWindowsContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testMoveParent_failIfNoop_succWithMessage() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                _ = TestWindow.new(id: 2, parent: $0).focusWindow()
                TestWindow.new(id: 3, parent: $0)
            }
        }

        let result = await parseCommand("move-node-to-workspace --parent a").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(
            result.stderr,
            ["The parent container of window '2' already belongs to workspace 'a'. Tip: use --fail-if-noop to exit with non-zero code"],
        )
        assertEquals(
            workspaceA.rootTilingContainer.layoutDescription,
            .h_tiles([
                .window(1),
                .v_tiles([.window(2), .window(3)]),
            ]),
        )
    }

    @Test func testRelativeNext() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }
        // Make "b" alive so the relative target has somewhere to go
        _ = Workspace.getOrCreate(byName: "b").rootTilingContainer

        await parseCommand("move-node-to-workspace next").cmdOrDie
            .run(.defaultEnv, .emptyStdin)

        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
        assertEquals((Workspace.getOrCreate(byName: "b").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testRelativeNoNextWorkspace_failsToResolve() async {
        // "a" is the only alive workspace besides the focused one. Calling `prev` from the first workspace without
        // wrap-around has nowhere to go.
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        let result = await parseCommand("move-node-to-workspace prev").cmdOrDie
            .run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Rached the beginning of the supplied workspaces list"])
        // Window untouched
        assertEquals((Workspace.getOrCreate(byName: "a").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testRelativeWrapAround() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        // Stdin-controlled list keeps the wrap behavior independent of which workspaces happen to be alive.
        await parseCommand("move-node-to-workspace --wrap-around --stdin prev").cmdOrDie
            .run(.defaultEnv, CmdStdin("a\nb\n"))

        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
        assertEquals((Workspace.getOrCreate(byName: "b").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testRelativeStdin() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
        }

        // Workspaces listed via stdin: focus is "a", next should be the workspace listed after it.
        await parseCommand("move-node-to-workspace --stdin next").cmdOrDie
            .run(.defaultEnv, CmdStdin("a\nx\ny\n"))

        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
        assertEquals((Workspace.getOrCreate(byName: "x").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }

    @Test func testRoot_emptyTargetWorkspace() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        let root = workspaceA.rootTilingContainer.apply {
            $0.layout = .accordion
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 1, parent: $0)
                assertTrue(TestWindow.new(id: 2, parent: $0).focusWindow())
            }
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move-node-to-workspace --root b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertTrue(workspaceA.isEffectivelyEmpty)
        assertTrue(workspaceA.rootTilingContainer !== root)
        assertEquals(Workspace.getOrCreate(byName: "b").rootTilingContainer.layoutDescription, .h_tiles([
            .h_accordion([
                .v_tiles([.window(1), .window(2)]),
                .window(3),
            ]),
        ]))
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testRoot_emptyTargetWorkspace_normalizationPreservesLayoutAndMru() async {
        config.enableNormalizationFlattenContainers = true
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            $0.layout = .accordion
            let window1 = TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
            assertTrue(window1.focusWindow())
        }

        await parseCommand("move-node-to-workspace --root b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let workspaceB = Workspace.getOrCreate(byName: "b")
        workspaceB.normalizeContainers()
        assertEquals(workspaceB.rootTilingContainer.layoutDescription, .h_accordion([.window(1), .window(2), .window(3)]))
        assertEquals(workspaceB.mostRecentWindowRecursive?.windowId, 1)
    }

    @Test func testRoot_tombstonesAreNotFocused() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0).lifeStatus = .invisible
        }

        await parseCommand("move-node-to-workspace --root --window-id 1 --focus-follows-window b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testRoot_onlyTombstones_failIfNoop() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer).lifeStatus = .invisible
        assertTrue(workspaceA.focusWorkspace())

        let result = await parseCommand("move-node-to-workspace --root --fail-if-noop b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertTrue(Workspace.getOrCreate(byName: "b").isEffectivelyEmpty)
    }

    @Test func testRoot_nonEmptyTargetWorkspace() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertTrue(TestWindow.new(id: 2, parent: $0).focusWindow())
        }
        let rootB = Workspace.getOrCreate(byName: "b").rootTilingContainer.apply {
            TestWindow.new(id: 3, parent: $0)
        }

        await parseCommand("move-node-to-workspace --root b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
        assertTrue(Workspace.getOrCreate(byName: "b").rootTilingContainer === rootB)
        assertEquals(rootB.layoutDescription, .h_tiles([
            .window(3),
            .h_tiles([.window(1), .window(2)]),
        ]))
    }

    @Test func testRoot_floatingWindowsStay() async {
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            TestWindow.new(id: 1, parent: $0.rootTilingContainer)
            assertTrue(TestWindow.new(id: 2, parent: $0.floatingWindowsContainer).focusWindow())
        }

        await parseCommand("move-node-to-workspace --root b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspaceA.floatingWindows.map(\.windowId), [2])
        assertTrue(workspaceA.rootTilingContainer.isEffectivelyEmpty)
        assertEquals(Workspace.getOrCreate(byName: "b").rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [1])
        assertEquals(Workspace.getOrCreate(byName: "b").floatingWindows.map(\.windowId), [])
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testRoot_noTilingWindows_succWithMessage() async {
        Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.floatingWindowsContainer).focusWindow())
        }

        let result = await parseCommand("move-node-to-workspace --root b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["Workspace 'a' doesn't have tiling windows. Tip: use --fail-if-noop to exit with non-zero code"])
        assertEquals(Workspace.getOrCreate(byName: "a").floatingWindows.map(\.windowId), [1])
        assertTrue(Workspace.getOrCreate(byName: "b").isEffectivelyEmpty)
    }

    @Test func testRoot_noTilingWindows_failIfNoop() async {
        Workspace.getOrCreate(byName: "a").apply {
            assertTrue(TestWindow.new(id: 1, parent: $0.floatingWindowsContainer).focusWindow())
        }

        let result = await parseCommand("move-node-to-workspace --root --fail-if-noop b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [])
        assertTrue(Workspace.getOrCreate(byName: "b").isEffectivelyEmpty)
    }

    @Test func testRoot_sameWorkspace_succWithMessage() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            assertTrue(TestWindow.new(id: 1, parent: $0).focusWindow())
        }

        let result = await parseCommand("move-node-to-workspace --root a").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["Tiling root node already belongs to workspace 'a'. Tip: use --fail-if-noop to exit with non-zero code"])
        assertEquals(Workspace.getOrCreate(byName: "a").rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testRoot_sameWorkspace_failIfNoop() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            assertTrue(TestWindow.new(id: 1, parent: $0).focusWindow())
        }

        let result = await parseCommand("move-node-to-workspace --root --fail-if-noop a").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [])
        assertEquals(Workspace.getOrCreate(byName: "a").rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testRoot_focusFollowsWindow() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertTrue(TestWindow.new(id: 2, parent: $0).focusWindow())
            TestWindow.new(id: 3, parent: $0) // Becomes the most recent window, but it's not focused
        }
        assertEquals(globalFocus.workspace.name, "a")

        await parseCommand("move-node-to-workspace --root --focus-follows-window b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
    }

    @Test func testRoot_focusFollowsWindow_floatingFocusedWindow() async {
        Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
            assertTrue(TestWindow.new(id: 3, parent: $0.floatingWindowsContainer).focusWindow())
        }

        await parseCommand("move-node-to-workspace --root --focus-follows-window b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.workspace.name, "b")
        assertEquals(globalFocus.windowOrNil?.windowId, 2) // The most recent window of the moved root
        assertEquals(Workspace.getOrCreate(byName: "a").floatingWindows.map(\.windowId), [3])
    }

    @Test func testRoot_withWindowIdFlag_movesThatWindowsWorkspaceRoot() async {
        let workspaceA = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                assertTrue(TestWindow.new(id: 1, parent: $0).focusWindow())
            }
        }
        Workspace.getOrCreate(byName: "b").rootTilingContainer.apply {
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }

        await parseCommand("move-node-to-workspace --root --window-id 2 c").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1)])) // Focused workspace must be untouched
        assertTrue(Workspace.getOrCreate(byName: "b").isEffectivelyEmpty)
        assertEquals(Workspace.getOrCreate(byName: "c").rootTilingContainer.layoutDescription, .h_tiles([.h_tiles([.window(2), .window(3)])]))
        assertEquals(globalFocus.workspace, workspaceA)
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testRoot_relativeNext() async {
        Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertTrue(TestWindow.new(id: 2, parent: $0).focusWindow())
        }
        // Make "b" alive so the relative target has somewhere to go
        _ = Workspace.getOrCreate(byName: "b").rootTilingContainer

        await parseCommand("move-node-to-workspace --root next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertTrue(Workspace.getOrCreate(byName: "a").isEffectivelyEmpty)
        assertEquals(Workspace.getOrCreate(byName: "b").rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [1, 2])
    }
}
