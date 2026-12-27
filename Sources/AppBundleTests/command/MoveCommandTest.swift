@testable import AppBundle
import Common
import CoreGraphics
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertNil(parseCommand("move --fail-if-fullscreen left").errorOrNil)
        assertNil(parseCommand("move --fail-if-macos-native-fullscreen --window-id 1 right").errorOrNil)
        assertNil(parseCommand("move --fail-if-macos-native-fullscreen --window-id=1 right").errorOrNil)
        assertEquals(parseCommand("move --window-id=foo right").errorOrNil, "ERROR: Failed to parse 'foo' CLI argument: Can't convert 'foo' to window ID")
        assertNil(parseCommand("move --floating-pixels 25 down").errorOrNil)
        assertNotNil(parseCommand("move --floating-pixels -1 down").errorOrNil)
        assertNotNil(parseCommand("move --floating-pixels nope down").errorOrNil)
        assertNil(parseCommand("move --parent left").errorOrNil)
        assertNil(parseCommand("move --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right").errorOrNil)
        assertEquals(
            parseCommand("move --boundaries-action wrap-around-all-monitors right").errorOrNil,
            "workspace and wrap-around-all-monitors is an invalid combination of values",
        )
    }

    @Test func testWrapAroundAllMonitors_onSingleMonitor() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
        }

        let command = "move --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors"
        var result = await parseCommand("\(command) right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(3), .window(1), .window(2)]))
        assertEquals(globalFocus.windowOrNil?.windowId, 3)

        result = await parseCommand("\(command) left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    @Test func testWrapAroundAllMonitors_onSingleMonitorWithOppositeRootOrientation() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand(
            "move --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors up",
        ).cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .v_tiles([
                    .h_tiles([.window(2)]),
                    .window(1),
                ]),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testWrapAroundAllMonitors_acrossTwoMonitors() async {
        let (leftMonitor, rightMonitor) = setUpTwoMonitors()
        let leftWorkspace = Workspace.getOrCreate(byName: "left")
        let rightWorkspace = Workspace.getOrCreate(byName: "right")
        assertEquals(leftMonitor.setVisibleWorkspace(leftWorkspace), true)
        assertEquals(rightMonitor.setVisibleWorkspace(rightWorkspace), true)

        leftWorkspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        rightWorkspace.rootTilingContainer.apply {
            TestWindow.new(id: 3, parent: $0)
            assertEquals(TestWindow.new(id: 4, parent: $0).focusWindow(), true)
        }

        let result = await parseCommand(
            "move --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right",
        ).cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(leftWorkspace.rootTilingContainer.layoutDescription, .h_tiles([.window(4), .window(1), .window(2)]))
        assertEquals(rightWorkspace.rootTilingContainer.layoutDescription, .h_tiles([.window(3)]))
        assertEquals(globalFocus.windowOrNil?.windowId, 4)
        assertEquals(globalFocus.workspace, leftWorkspace)

        let reverseResult = await parseCommand(
            "move --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors left",
        ).cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(reverseResult.exitCode.rawValue, 0)
        assertEquals(leftWorkspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(rightWorkspace.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(4)]))
        assertEquals(globalFocus.windowOrNil?.windowId, 4)
        assertEquals(globalFocus.workspace, rightWorkspace)
    }

    @Test func testWrapAroundAllMonitors_usesSameMonitorAsFocus() async {
        for orientation in [Orientation.h, .v] {
            let positive: CardinalDirection = orientation == .h ? .right : .down
            let negative: CardinalDirection = orientation == .h ? .left : .up
            for (direction, sourceIndex, expectedIndex) in [(positive, 2, 0), (negative, 0, 2), (positive, 1, 2), (negative, 1, 0)] {
                setUpWorkspacesForTests()
                config.defaultRootContainerOrientation = orientation == .h ? .horizontal : .vertical
                let monitors = setUpMonitorsForTests((0 ..< 3).map { index in
                    Rect(
                        topLeftX: orientation == .h ? CGFloat(index) * 1920 : 0,
                        topLeftY: orientation == .v ? CGFloat(index) * 1080 : 0,
                        width: 1920,
                        height: 1080,
                    )
                })
                let workspaces = monitors.enumerated().map { index, monitor in
                    let workspace = Workspace.getOrCreate(byName: "monitor-\(index)")
                    assertEquals(monitor.setVisibleWorkspace(workspace), true)
                    return workspace
                }
                let windows = workspaces.enumerated().map { index, workspace in
                    TestWindow.new(id: OpaqueWindowId(UInt64(index + 1)), parent: workspace.rootTilingContainer)
                }
                let sourceWindow = windows[sourceIndex]
                assertEquals(sourceWindow.focusWindow(), true)

                let options = "--boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors \(direction.rawValue)"
                let focusResult = await parseCommand("focus \(options)").cmdOrDie.run(.defaultEnv, .emptyStdin)
                assertEquals(focusResult.exitCode.rawValue, 0)
                let focusWorkspace = globalFocus.workspace
                assertEquals(focusWorkspace, workspaces[expectedIndex])

                assertEquals(sourceWindow.focusWindow(), true)
                let moveResult = await parseCommand("move \(options)").cmdOrDie.run(.defaultEnv, .emptyStdin)
                assertEquals(moveResult.exitCode.rawValue, 0)
                assertEquals(sourceWindow.nodeWorkspace, focusWorkspace)
                assertEquals(globalFocus.workspace, focusWorkspace)
                assertEquals(globalFocus.windowOrNil?.windowId, sourceWindow.windowId)
            }
        }
    }

    @Test func testWrapAroundAllMonitors_doesNotStealFocusForExplicitWindow() async {
        let (leftMonitor, rightMonitor) = setUpTwoMonitors()
        let leftWorkspace = Workspace.getOrCreate(byName: "left")
        let rightWorkspace = Workspace.getOrCreate(byName: "right")
        assertEquals(leftMonitor.setVisibleWorkspace(leftWorkspace), true)
        assertEquals(rightMonitor.setVisibleWorkspace(rightWorkspace), true)

        leftWorkspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }
        TestWindow.new(id: 2, parent: rightWorkspace.rootTilingContainer)

        let result = await parseCommand(
            "move --window-id 2 --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right",
        ).cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(leftWorkspace.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1)]))
        assertEquals(rightWorkspace.rootTilingContainer.layoutDescription, .h_tiles([]))
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace, leftWorkspace)
    }

    @Test func testMoveFloatingWindowByPixels() async throws {
        let window = TestWindow.new(
            id: 1,
            parent: Workspace.getOrCreate(byName: name).floatingWindowsContainer,
            rect: Rect(topLeftX: 100, topLeftY: 200, width: 300, height: 400),
        )
        assertTrue(window.focusWindow())

        for command in ["left", "up", "right", "down"] {
            let result = await parseCommand("move --floating-pixels 25 \(command)").cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 0)
        }

        let rect = try await window.getAxRect(.nonCancellable).orDie()
        assertEquals(rect.topLeftX, 100)
        assertEquals(rect.topLeftY, 200)
        assertEquals(rect.width, 300)
        assertEquals(rect.height, 400)
    }

    @Test func testMoveFloatingWindowDefaultsToTenPercentOfMonitor() async throws {
        let window = TestWindow.new(
            id: 1,
            parent: Workspace.getOrCreate(byName: name).floatingWindowsContainer,
            rect: Rect(topLeftX: 100, topLeftY: 200, width: 300, height: 400),
        )
        assertTrue(window.focusWindow())

        let rightResult = await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let downResult = await parseCommand("move down").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(rightResult.exitCode.rawValue, 0)
        assertEquals(downResult.exitCode.rawValue, 0)
        let rect = try await window.getAxRect(.nonCancellable).orDie()
        assertEquals(rect.topLeftX, 292)
        assertEquals(rect.topLeftY, 308)
    }

    @Test func testMoveFloatingWindow_stopsAtMonitorEdge() async throws {
        let window = TestWindow.new(
            id: 1,
            parent: Workspace.getOrCreate(byName: name).floatingWindowsContainer,
            rect: Rect(topLeftX: 1600, topLeftY: 10, width: 300, height: 400),
        )
        assertTrue(window.focusWindow())

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await parseCommand("move up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let rect = try await window.getAxRect(.nonCancellable).orDie()
        assertEquals(rect.topLeftX, 1920 - 300)
        assertEquals(rect.topLeftY, 0)
    }

    @Test func testMoveFloatingWindow_neverMovesInOppositeDirection() async throws {
        let window = TestWindow.new(
            id: 1,
            parent: Workspace.getOrCreate(byName: name).floatingWindowsContainer,
            rect: Rect(topLeftX: 1800, topLeftY: 10, width: 300, height: 400), // Partially off screen
        )
        assertTrue(window.focusWindow())

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(try await window.getAxRect(.nonCancellable)?.topLeftX, 1800)
        await parseCommand("move --floating-pixels 50 left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(try await window.getAxRect(.nonCancellable)?.topLeftX, 1750)
    }

    @Test func testMoveFloatingWindow_invisibleWorkspace_fails() async throws {
        let window = TestWindow.new(
            id: 1,
            parent: Workspace.getOrCreate(byName: "invisible").floatingWindowsContainer,
            rect: Rect(topLeftX: 100, topLeftY: 200, width: 300, height: 400),
        )
        assertTrue(Workspace.getOrCreate(byName: name).focusWorkspace())

        let result = await parseCommand("move --window-id 1 right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move floating window 1, because its workspace is invisible"])
        assertEquals(try await window.getAxRect(.nonCancellable)?.topLeftX, 100)
    }

    @Test func testFailIfFullscreen() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            let window = TestWindow.new(id: 1, parent: $0)
            assertEquals(window.focusWindow(), true)
            window.isFullscreen = true
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move --fail-if-fullscreen right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testFailIfMacosNativeFullscreen() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            let window = TestWindow.new(id: 1, parent: $0)
            assertEquals(window.focusWindow(), true)
            window.isMacosFullscreenForTest = true
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move --fail-if-macos-native-fullscreen right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testFailIfFullscreenAllowsRegularWindows() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move --fail-if-fullscreen --fail-if-macos-native-fullscreen right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(1)]))
    }

    @Test func testMove_swapWindows() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(1)]))
    }

    @Test func testMove_swapWindows_skipsTombstones() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
            TestWindow.new(id: 3, parent: $0)
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(3), .window(1)]))

        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(1), .window(3)]))
    }

    @Test func testMoveInto_skipsTombstones() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                TestWindow.new(id: 3, parent: $0).lifeStatus = .invisible
                $0.lifeStatus = .deadOrInvisible
            }
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 4, parent: $0)
                TestWindow.new(id: 5, parent: $0).lifeStatus = .dead // The most recent child of its parent
            }
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .v_tiles([.window(2), .window(3)]),
                .v_tiles([.window(4), .window(1), .window(5)]),
            ]),
        )
    }

    @Test func testMoveInto_deepTargetInsideMustBeFlattenedContainer_bindsOutsideOfIt() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
                    TestWindow.new(id: 4, parent: $0)
                    $0.lifeStatus = .mustBeFlattened
                }
            }
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .v_tiles([
                    .window(2),
                    .v_tiles([.window(3), .window(4)]),
                    .window(1),
                ]),
            ]),
        )
    }

    @Test func testMoveInto_skipsMustBeFlattenedContainers() async {
        config.enableNormalizationFlattenContainers = true

        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            // Same orientation as the root. Without tombstones it would have been flattened
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                TestWindow.new(id: 3, parent: $0)
                $0.lifeStatus = .mustBeFlattened
            }
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.h_tiles([.window(2), .window(3)]), .window(1)]))

        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .h_tiles([.window(2), .window(3)])]))
    }

    @Test func testMoveOut_skipsMustBeFlattenedContainers() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            // Same orientation as the root. Without tombstones it would have been flattened
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                    assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
                    TestWindow.new(id: 4, parent: $0)
                }
                $0.lifeStatus = .mustBeFlattened
            }
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(1),
                .h_tiles([.window(2), .v_tiles([.window(4)])]),
                .window(3),
            ]),
        )
    }

    @Test func testMoveOut_whenOnlyTombstoneSiblings() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
                TestWindow.new(id: 2, parent: $0)
            }
            TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.v_tiles([.window(2)]), .window(1), .window(3)]))
    }

    @Test func testMoveInto_findTopMostContainerWithRightOrientation() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                }
            }
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(0),
                .h_tiles([
                    .window(1),
                    .h_tiles([
                        .window(2),
                    ]),
                ]),
            ]),
        )
    }

    @Test func testMove_mru() async {
        var window3: Window!
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                    window3 = TestWindow.new(id: 3, parent: $0)
                }
                TestWindow.new(id: 4, parent: $0)
            }
        }
        window3.markAsMostRecentChild()

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(0),
                .v_tiles([
                    .h_tiles([
                        .window(1),
                        .window(2),
                        .window(3),
                    ]),
                    .window(4),
                ]),
            ]),
        )
    }

    @Test func testSwap_preserveWeight() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer
        let window1 = TestWindow.new(id: 1, parent: root, adaptiveWeight: 1)
        let window2 = TestWindow.new(id: 2, parent: root, adaptiveWeight: 2)
        _ = window2.focusWindow()

        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(window2.hWeight, 2)
        assertEquals(window1.hWeight, 1)
    }

    @Test func testMoveIn_newWeight() async {
        var window1: Window!
        var window2: Window!
        Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0, adaptiveWeight: 1)
            window1 = TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                window2 = TestWindow.new(id: 2, parent: $0, adaptiveWeight: 1)
            }
        }
        _ = window1.focusWindow()

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(window2.hWeight, 1)
        assertEquals(window2.vWeight, 1)
        assertEquals(window1.vWeight, 1)
        assertEquals(window1.hWeight, 1)
    }

    @Test func testCreateImplicitContainer() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .v_tiles([
                    .window(2),
                    .h_tiles([.window(1), .window(3)]),
                ]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 0)
    }

    @Test func testStop_onRootNode() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries-action stop left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(1), .window(2), .window(3)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 0)
    }

    @Test func testStop_onRootNode_withOppositeOrientation() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries-action stop up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(1), .window(2), .window(3)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 0)
    }

    @Test func testStop_onRootNode_whenNoBoundary() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries-action stop left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(2), .window(1), .window(3)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 0)
    }

    @Test func testStop_onInnerNode() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        let result = await parseCommand("move --boundaries-action stop right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(1), .v_tiles([.window(3)]), .window(2)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 0)
    }

    @Test func testFail() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries-action fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(1), .window(2), .window(3)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 2)
    }

    @Test func testFail_gnuStyleEquals() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries=workspace --boundaries-action=fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([.window(1), .window(2), .window(3)]),
            ]),
        )
        assertEquals(result.exitCode.rawValue, 2)
    }

    @Test func testMoveOut() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
                TestWindow.new(id: 4, parent: $0)
            }
        }

        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(1),
                .window(2),
                .v_tiles([
                    .window(3),
                    .window(4),
                ]),
            ]),
        )
    }

    @Test func testMoveOutWithNormalization_right() async {
        config.enableNormalizationFlattenContainers = true

        let workspace = Workspace.getOrCreate(byName: name).apply {
            TestWindow.new(id: 1, parent: $0.rootTilingContainer)
            assertEquals(TestWindow.new(id: 2, parent: $0.rootTilingContainer).focusWindow(), true)
        }

        await parseCommand("move right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.rootTilingContainer.layoutDescription,
            .h_tiles([
                .window(1),
                .window(2),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testMoveOutWithNormalization_left() async {
        config.enableNormalizationFlattenContainers = true

        let workspace = Workspace.getOrCreate(byName: name).apply {
            assertEquals(TestWindow.new(id: 1, parent: $0.rootTilingContainer).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0.rootTilingContainer)
        }

        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            workspace.rootTilingContainer.layoutDescription,
            .h_tiles([
                .window(1),
                .window(2),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testMoveParent_swap() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        let result = await parseCommand("move --parent left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .v_tiles([
                    .window(2),
                    .window(3),
                ]),
                .window(1),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testMoveParent_moveIn() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
                TestWindow.new(id: 2, parent: $0)
            }
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 3, parent: $0)
                TestWindow.new(id: 4, parent: $0)
            }
        }

        await parseCommand("move --parent right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(0),
                .h_tiles([
                    .v_tiles([
                        .window(1),
                        .window(2),
                    ]),
                    .window(3),
                    .window(4),
                ]),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testMoveParent_moveOut() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
                    TestWindow.new(id: 4, parent: $0)
                }
            }
        }

        await parseCommand("move --parent left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .window(1),
                .h_tiles([
                    .window(3),
                    .window(4),
                ]),
                .v_tiles([
                    .window(2),
                ]),
            ]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
    }

    @Test func testMoveParent_createImplicitContainer() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        let result = await parseCommand("move --parent up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .v_tiles([
                    .v_tiles([.window(2), .window(3)]),
                    .h_tiles([.window(1)]),
                ]),
            ]),
        )
    }

    @Test func testMoveParent_allMonitorsOuterFrame_createImplicitContainer() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        // There is only one monitor in tests
        let result = await parseCommand("move --parent --boundaries all-monitors-outer-frame right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(
            workspace.layoutDescription,
            .workspace([
                .h_tiles([
                    .h_tiles([.window(1)]),
                    .v_tiles([.window(2), .window(3)]),
                ]),
            ]),
        )
    }

    @Test func testMoveParent_failsIfParentIsRootContainer() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("move --parent right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 1: it's the root container of the workspace"])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testMoveParent_skipsClosedSiblings() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
                TestWindow.new(id: 2, parent: $0)
            }
            TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
            TestWindow.new(id: 4, parent: $0)
        }

        await parseCommand("move --parent right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([.window(3), .window(4), .v_tiles([.window(1), .window(2)])]),
        )
    }

    @Test func testMoveParent_movesTheParentOfMustBeFlattenedContainer() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                    TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
                    $0.lifeStatus = .mustBeFlattened
                }
                TestWindow.new(id: 4, parent: $0)
            }
        }

        await parseCommand("move --parent left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([
                .v_tiles([.h_tiles([.window(2), .window(3)]), .window(4)]),
                .window(1),
            ]),
        )
    }

    @Test func testMoveParent_failsIfOnlyMustBeFlattenedContainerIsBelowRoot() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
                $0.lifeStatus = .mustBeFlattened
            }
        }

        let result = await parseCommand("move --parent left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 2: it's the root container of the workspace"])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    @Test func testMoveParent_allMonitorsOuterFrame_movesToNextMonitor() async {
        let monitors = setUpMonitorsForTests([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        let workspaceA = Workspace.getOrCreate(byName: "a")
        workspaceA.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        let workspaceB = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 4, parent: $0.rootTilingContainer)
        }
        assertTrue(monitors[1].setVisibleWorkspace(workspaceB))

        await parseCommand("move --parent --boundaries all-monitors-outer-frame right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspaceA.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(
            workspaceB.rootTilingContainer.layoutDescription,
            .h_tiles([.v_tiles([.window(2), .window(3)]), .window(4)]),
        )
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testMoveParent_wrapAroundAllMonitors_onSingleMonitor() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
                TestWindow.new(id: 4, parent: $0)
            }
        }

        await parseCommand("move --parent --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right")
            .cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(
            root.layoutDescription,
            .h_tiles([.v_tiles([.window(3), .window(4)]), .window(1), .window(2)]),
        )
    }

    @Test func testMoveParent_failsForFloatingWindow() async {
        let workspace = Workspace.getOrCreate(byName: name).apply {
            TestWindow.new(id: 1, parent: $0.rootTilingContainer)
            assertEquals(TestWindow.new(id: 2, parent: $0.floatingWindowsContainer).focusWindow(), true)
        }

        let result = await parseCommand("move --parent right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["Can't move the parent container of window 2: the window isn't a tiling window"])
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(workspace.floatingWindowsContainer.layoutDescription, .floatingWindowsContainer([.window(2)]))
    }

    @Test func testCreateImplicitContainerOrFail_succeeds() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --boundaries-action create-implicit-container-or-fail up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.layoutDescription, .workspace([.v_tiles([.window(2), .h_tiles([.window(1), .window(3)])])]))
    }

    @Test func testCreateImplicitContainerOrFail_fails() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 3)
        }

        let result = await parseCommand("move --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2)])]))
        assertEquals(workspace.rootTilingContainer.children.map(\.hWeight), [2, 3]) // The tree isn't touched
    }

    @Test func testCreateImplicitContainerOrFail_allMonitorsOuterFrame_fails() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 3)
        }

        let result = await parseCommand("move --boundaries all-monitors-outer-frame --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
    }

    @Test func testCreateImplicitContainerOrFail_normalizationDisabled_neverFails() async {
        config.enableNormalizationFlattenContainers = false
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 3)
        }

        let result = await parseCommand("move --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .h_tiles([.window(2)])])]))
    }

    @Test func testCreateImplicitContainerOrFail_accordionBecomesTiles() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 3)
        }

        let result = await parseCommand("move --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2)])]))
    }

    @Test func testCreateImplicitContainerOrFail_ignoresClosedWindows() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 2).focusWindow(), true)
            TestWindow.new(id: 3, parent: $0).lifeStatus = .dead
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 3)
        }

        let result = await parseCommand("move --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
    }

    @Test func testCreateImplicitContainerOrFail_parent_fails() async {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
                TestWindow.new(id: 2, parent: $0)
            }
            TestWindow.new(id: 3, parent: $0)
        }

        let result = await parseCommand("move --parent --boundaries-action create-implicit-container-or-fail left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)])]))
    }
}

@MainActor
private func setUpTwoMonitors() -> (left: MonitorInfo, right: MonitorInfo) {
    let monitors = setUpMonitorsForTests([
        Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
        Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
    ])
    return (monitors[0], monitors[1])
}

extension TreeNode {
    var layoutDescription: LayoutDescription {
        return switch nodeCases {
            case .window(let window): .window(window.windowId)
            case .workspace(let workspace): .workspace(workspace.children.map(\.layoutDescription))
            case .floatingWindowsContainer(let container): .floatingWindowsContainer(container.children.map(\.layoutDescription))
            case .macosMinimizedWindowsContainer: .macosMinimized
            case .macosFullscreenWindowsContainer: .macosFullscreen
            case .macosHiddenAppsWindowsContainer: .macosHiddeAppWindow
            case .monitor: .monitor
            case .workspacesContainer: .workspacesContainer
            case .macosPopupWindowsContainer: .macosPopupWindowsContainer
            case .tilingContainer(let container):
                switch container.layout {
                    case .tiles:
                        container.orientation == .h
                            ? .h_tiles(container.children.map(\.layoutDescription))
                            : .v_tiles(container.children.map(\.layoutDescription))
                    case .accordion:
                        container.orientation == .h
                            ? .h_accordion(container.children.map(\.layoutDescription))
                            : .v_accordion(container.children.map(\.layoutDescription))
                }
        }
    }
}

enum LayoutDescription: Equatable {
    case workspace([LayoutDescription])
    case h_tiles([LayoutDescription])
    case v_tiles([LayoutDescription])
    case h_accordion([LayoutDescription])
    case v_accordion([LayoutDescription])
    case floatingWindowsContainer([LayoutDescription])
    case window(OpaqueWindowId)
    case macosPopupWindowsContainer
    case macosMinimized
    case macosHiddeAppWindow
    case macosFullscreen

    // todo think about it
    case workspacesContainer
    case monitor
}
