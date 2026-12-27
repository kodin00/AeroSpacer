import AppKit
import Common

struct MoveCommand: Command {
    let args: MoveCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        if await shouldFailBecauseFullscreen_nonCancellable(
            window: currentWindow,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        if args.parent {
            guard let container = currentWindow.parentContainerToMoveOrReportError(io) else { return .fail }
            return moveTilingNode(container, window: currentWindow, direction: direction, io, args)
        }
        switch currentWindow.windowParentCases {
            case nil: return .fail
            case .tilingContainer:
                return moveTilingNode(currentWindow, window: currentWindow, direction: direction, io, args)
            case .floatingWindowsContainer:
                return await moveFloatingWindow_nonCancellable(currentWindow, direction, args, io)
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
                return .fail(io.err(moveOutMacosUnconventionalWindow))
            case .macosPopupWindowsContainer:
                return .fail(io.err(bugPrompt())) // Impossible
        }
    }
}

extension Window {
    /// The node that `--parent` flag of `move`, `move-node-to-workspace` and `move-node-to-monitor` commands operates on
    @MainActor
    func parentContainerToMoveOrReportError(_ io: CmdIo) -> TilingContainer? {
        switch windowParentCases {
            case nil:
                return nil
            case .tilingContainer:
                guard let (container, _) = nearestAliveTilingParent() else {
                    io.err(bugPrompt())
                    return nil
                }
                if container.isRootContainer {
                    io.err("Can't move the parent container of window \(windowId): it's the root container of the workspace")
                    return nil
                }
                return container
            case .floatingWindowsContainer,
                 .macosMinimizedWindowsContainer,
                 .macosFullscreenWindowsContainer,
                 .macosHiddenAppsWindowsContainer,
                 .macosPopupWindowsContainer:
                io.err("Can't move the parent container of window \(windowId): the window isn't a tiling window")
                return nil
        }
    }
}

/// - Parameters:
///   - node: The node to move. Either `window` itself or its parent container (`--parent` flag)
@MainActor private func moveTilingNode(
    _ node: TreeNode,
    window: Window,
    direction: CardinalDirection,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
) -> BinaryExitCode {
    guard let parent = node.parent as? TilingContainer else { return .fail(io.err(bugPrompt())) }
    guard let indexOfCurrent = node.ownIndex(in: .all) else { return .fail(io.err(bugPrompt())) }
    guard parent.orientation == direction.orientation,
          let siblingIndex = parent.inhabitedSiblingIndex(of: indexOfCurrent, in: direction)
    else {
        return moveOut(tilingNode: node, window: window, direction: direction, io, args)
    }
    switch parent.children[siblingIndex].tilingTreeNodeCasesOrDie().resolvedThroughMustBeFlattenedRecursive() {
        case .tilingContainer(let topLevelSiblingTargetContainer):
            return deepMoveIn(node: node, into: topLevelSiblingTargetContainer, moveDirection: direction, io)
        case .window: // "swap windows"
            let prevBinding = node.unbindFromParent()
            node.bind(to: parent, adaptiveWeight: prevBinding.adaptiveWeight, index: siblingIndex)
            return .succ
    }
}

@MainActor private func moveFloatingWindow_nonCancellable(
    _ window: Window,
    _ direction: CardinalDirection,
    _ args: MoveCmdArgs,
    _ io: CmdIo,
) async -> BinaryExitCode {
    guard let rect = try? await window.getAxRect(.nonCancellable) else {
        return .fail(io.err("Can't get the position of floating window \(window.windowId)"))
    }
    // Windows of invisible workspaces are hidden in the corner of the screen. Moving them would drag them on screen
    if window.isHiddenInCorner || window.nodeWorkspace?.isVisible != true {
        return .fail(io.err("Can't move floating window \(window.windowId), because its workspace is invisible"))
    }
    guard let monitor = window.nodeMonitorInfo else { return .fail(io.err(windowIsntPartOfTree(window))) }
    let step = args.floatingPixels.map { CGFloat($0) } ?? monitor.rect.getDimension(direction.orientation) * 0.1
    let bounds = monitor.visibleRect
    let topLeft = switch direction.orientation {
        case .h: Point(
                x: moveCoordinate(rect.minX, by: step, isPositive: direction.isPositive, min: bounds.minX, max: bounds.maxX - rect.width),
                y: rect.minY,
            )
        case .v: Point(
                x: rect.minX,
                y: moveCoordinate(rect.minY, by: step, isPositive: direction.isPositive, min: bounds.minY, max: bounds.maxY - rect.height),
            )
    }
    window.setAxFrame(topLeft, nil)
    return .succ
}

/// Stops at the bounds. If the coordinate is already out of bounds then it never moves in the opposite direction
private func moveCoordinate(_ current: CGFloat, by step: CGFloat, isPositive: Bool, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
    isPositive
        ? min(current + step, max(current, upper))
        : max(current - step, min(current, lower))
}

@MainActor private func hitWorkspaceBoundaries(
    _ node: TreeNode,
    _ window: Window,
    _ workspace: Workspace,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            switch args.boundariesAction {
                case .stop: return .succ
                case .fail: return .fail
                case .createImplicitContainer:
                    createImplicitContainerAndMoveNode(node, workspace, direction)
                    return .succ
                case .createImplicitContainerOrFail:
                    return createImplicitContainerAndMoveNodeOrFail(node, workspace, direction)
                case .wrapAroundAllMonitors:
                    return .fail(io.err("Must be discarded by args parser"))
            }
        case .allMonitorsOuterFrame:
            let currentMonitor = workspace.workspaceMonitorInfo
            guard let (monitors, index) = currentMonitor.findRelativeMonitor(inDirection: direction) else {
                return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
            }

            if let targetMonitor = monitors.getOrNil(atIndex: index) {
                return moveWindowToMonitor(
                    window,
                    targetMonitor,
                    io,
                    parent: args.parent,
                    direction: direction,
                    focusFollowsWindow: globalFocus.windowOrNil == window,
                    failIfNoop: false,
                )
            } else {
                guard let wrapped = monitors.get(wrappingIndex: index) else { return .fail(io.err(bugPrompt("\(index) \(monitors)"))) }
                return hitAllMonitorsOuterFrameBoundaries(node, window, workspace, io, args, direction, wrapped)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ node: TreeNode,
    _ window: Window,
    _ workspace: Workspace,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
    _ direction: CardinalDirection,
    _ wrappedMonitor: MonitorInfo,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop: return .succ
        case .fail: return .fail
        case .createImplicitContainer:
            createImplicitContainerAndMoveNode(node, workspace, direction)
            return .succ
        case .createImplicitContainerOrFail:
            return createImplicitContainerAndMoveNodeOrFail(node, workspace, direction)
        case .wrapAroundAllMonitors:
            if wrappedMonitor.rect.topLeftCorner == workspace.workspaceMonitorInfo.rect.topLeftCorner {
                return wrapAroundTheWorkspace(node, workspace, direction)
            }

            return moveWindowToMonitor(
                window,
                wrappedMonitor,
                io,
                parent: args.parent,
                direction: direction,
                focusFollowsWindow: globalFocus.windowOrNil == window,
                failIfNoop: false,
            )
    }
}

@MainActor private func wrapAroundTheWorkspace(
    _ node: TreeNode,
    _ workspace: Workspace,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    if workspace.rootTilingContainer.orientation == direction.orientation {
        node.bind(
            to: workspace.rootTilingContainer,
            adaptiveWeight: WEIGHT_AUTO,
            index: direction.isPositive ? 0 : INDEX_BIND_LAST,
        )
    } else {
        createImplicitContainerAndMoveNode(node, workspace, direction.opposite)
    }
    return .succ
}

private let moveOutMacosUnconventionalWindow = "moving macOS fullscreen, minimized windows and windows of hidden apps isn't yet supported. This behavior is subject to change"

@MainActor private func moveOut(
    tilingNode node: TreeNode,
    window: Window,
    direction: CardinalDirection,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
) -> BinaryExitCode {
    let proposedSibling = node.parents.first(where: { proposedSibling in
        return switch proposedSibling.parent?.cases {
            case .tilingContainer(let proposedParent):
                switch proposedParent.lifeStatus {
                    case .alive: proposedParent.orientation == direction.orientation
                    case .mustBeFlattened, .deadOrInvisible: false
                }
            // Stop searching: we have hit the workspace
            case nil, .workspace: true
            // Impossible: tilingContainer's parent can only be a workspace or tilingContainer
            case .floatingWindowsContainer,
                 .macosMinimizedWindowsContainer,
                 .monitor,
                 .workspacesContainer,
                 .macosFullscreenWindowsContainer,
                 .macosHiddenAppsWindowsContainer,
                 .macosPopupWindowsContainer: true
        }
    }) as? TilingContainer
    guard let proposedSibling else { return .fail(io.err(bugPrompt())) } // Impossible
    switch proposedSibling.tilingContainerParentCases {
        case .unbound: return .fail
        case .tilingContainer(let parent):
            check(parent.orientation == direction.orientation)
            guard let ownIndex = proposedSibling.ownIndex(in: .all) else { return .fail(io.err(bugPrompt())) }
            node.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: ownIndex + direction.insertionOffset)
            return .succ
        case .workspace(let parent):
            return hitWorkspaceBoundaries(node, window, parent, io, args, direction)
    }
}

/// Fails without touching the tree if the normalization would flatten the implicit container right back into the current
/// layout. It happens when the node and at most one sibling are already laid out as tiles along the direction
@MainActor private func createImplicitContainerAndMoveNodeOrFail(
    _ node: TreeNode,
    _ workspace: Workspace,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    let root = workspace.rootTilingContainer
    let isNoop = config.enableNormalizationFlattenContainers &&
        node.nearestAliveTilingParent()?.parent == root &&
        root.orientation == direction.orientation &&
        root.layout == .tiles &&
        root.inhabitedChildren.count <= 2
    if isNoop { return .fail }
    createImplicitContainerAndMoveNode(node, workspace, direction)
    return .succ
}

@MainActor private func createImplicitContainerAndMoveNode(
    _ node: TreeNode,
    _ workspace: Workspace,
    _ direction: CardinalDirection,
) {
    let prevRoot = workspace.rootTilingContainer
    prevRoot.unbindFromParent()
    // Force tiles layout
    _ = TilingContainer(parent: workspace, adaptiveWeight: WEIGHT_AUTO, direction.orientation, .tiles, index: 0)
    check(prevRoot != workspace.rootTilingContainer)
    prevRoot.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: 0)
    node.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: direction.insertionOffset)
}

@MainActor func deepMoveIn(node: TreeNode, into container: TilingContainer, moveDirection: CardinalDirection, _ io: CmdIo) -> BinaryExitCode {
    let deepTarget = container.tilingTreeNodeCasesOrDie().findDeepMoveInTargetRecursive(moveDirection.orientation)
    switch deepTarget {
        case .tilingContainer(let deepTarget):
            node.bind(to: deepTarget, adaptiveWeight: WEIGHT_AUTO, index: 0)
        case .window(let deepTarget):
            guard let (parent, deepTargetIndex) = deepTarget.nearestAliveTilingParent() else { return .fail(io.err(bugPrompt())) }
            node.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: deepTargetIndex + 1)
    }
    return .succ
}

extension TilingTreeNodeCases {
    @MainActor fileprivate func findDeepMoveInTargetRecursive(_ orientation: Orientation) -> TilingTreeNodeCases {
        switch self {
            case .window:
                self
            case .tilingContainer(let container):
                switch container.lifeStatus {
                    case .alive where container.orientation == orientation:
                        .tilingContainer(container)
                    case .alive, .mustBeFlattened:
                        container.mostRecentInhabitedChild.orDie("Inhabited containers must have at least one inhabited child")
                            .tilingTreeNodeCasesOrDie()
                            .findDeepMoveInTargetRecursive(orientation)
                    case .deadOrInvisible:
                        die("Tombstone containers are skipped by the callers")
                }
        }
    }
}

func shouldFailBecauseFullscreen_nonCancellable(
    window: Window,
    failIfFullscreen: Bool,
    failIfMacosNativeFullscreen: Bool,
) async -> Bool {
    if failIfFullscreen && window.isFullscreen {
        return true
    }
    if failIfMacosNativeFullscreen {
        if true == (try? await window.isMacosFullscreen(.nonCancellable)) {
            return true
        }
    }
    return false
}
