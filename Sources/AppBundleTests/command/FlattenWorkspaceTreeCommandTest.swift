@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FlattenWorkspaceTreeCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testSimple() async {
        let workspace = Workspace.getOrCreate(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                }
            }
            TestWindow.new(id: 3, parent: $0.floatingWindowsContainer) // floating
        }
        assertEquals(workspace.focusWorkspace(), true)

        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2)]), .floatingWindowsContainer([.window(3)])]))
    }

    @Test func testDeeplyNested() async {
        let workspace = Workspace.getOrCreate(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                    TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                        TestWindow.new(id: 3, parent: $0)
                        TestWindow.new(id: 4, parent: $0)
                    }
                }
            }
        }
        assertEquals(workspace.focusWorkspace(), true)

        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2), .window(3), .window(4)])]))
    }

    @Test func testFlattenThenResize_behavesLikeResizeAlone() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1440).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        // Both commands run within a single session, so no layout pass normalizes the weights in between
        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await parseCommand("resize width 960").cmdOrDie.run(.defaultEnv, .emptyStdin)

        // flatten-workspace-tree makes it 640, 640, 640. Then diff = 960 - 640 = 320, childDiff = 160
        assertEquals(workspace.rootTilingContainer.children.map(\.hWeight), [960, 480, 480])
    }

    @Test func testFlattenThenMove() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        // The emptied v_tiles must not be the left neighbor of window 1. 'move' used to die on it
        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let result = await parseCommand("move --boundaries-action fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2), .window(3)])]))
    }

    @Test func testKeepsPlaceOfMacosFullscreenWindow() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer
        assertEquals(TestWindow.new(id: 1, parent: root).focusWindow(), true)
        let nested = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        TestWindow.new(id: 2, parent: nested)
        let fullscreen = TestWindow.new(id: 3, parent: nested)
        fullscreen.bindAsMacosFullscreenWindow(to: workspace)

        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.inhabitedChildren.compactMap { ($0 as? Window)?.windowId }, [1, 2])
        assertEquals(fullscreen.bindInPlaceOfMacosFullscreenPlaceholder(workspace), true)
        assertEquals(root.allInhabitedLeafWindowsRecursive.map(\.windowId).toSet(), [1, 2, 3])
    }
}
