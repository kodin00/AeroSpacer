import AppKit
import Common

struct FocusCommand: Command {
    let args: FocusCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if case .mruRelative(let nextPrev) = args.target {
            // Floating windows are part of the MRU order as-is. makeFloatingWindowsSeenAsTiling below isn't needed
            return focusMruRelative(nextPrev, target, env, io)
        }
        if let window = target.windowOrNil, await shouldFailBecauseFullscreen_nonCancellable(
            window: window,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        // todo bug: floating windows break mru
        // Only targets whose semantics depend on the tree need floating windows
        // temporarily bound into it: `.direction` navigates spatially, and the
        // dfs targets walk rootTilingContainer. `.windowId` resolves through
        // MacWindow.allWindowsMap and ignores the tree, so the preamble is pure
        // overhead there -- one synchronous ax call per floating window.
        var floatingAsTiling = args.floatingAsTiling
        if case .windowId = args.target { floatingAsTiling = false }
        let floatingWindows = floatingAsTiling ? await makeFloatingWindowsSeenAsTiling(workspace: target.workspace) : []
        defer {
            if floatingAsTiling {
                restoreFloatingWindows(floatingWindows: floatingWindows, workspace: target.workspace)
            }
        }
        return _run(target, io)
    }

    @MainActor private func _run(_ target: LiveFocus, _ io: CmdIo) -> BinaryExitCode {
        switch args.target {
            case .direction(let direction):
                let window = target.windowOrNil
                if let (parent, _, neighborIndex) = window?.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) {
                    guard let windowToFocus = parent.children[neighborIndex]
                        .findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) else { return .fail(io.err(bugPrompt())) }
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return hitWorkspaceBoundaries(target, io, args, direction)
                }
            case .windowId(let windowId):
                if let windowToFocus = Window.get(byId: windowId) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with ID \(windowId)"))
                }
            case .dfsIndex(let dfsIndex):
                if let windowToFocus = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.getOrNil(atIndex: Int(dfsIndex)) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with DFS index \(dfsIndex)"))
                }
            case .mruRelative:
                return .fail(io.err(bugPrompt("mru-next|mru-prev must be handled in run")))
            case .dfsRelative(let nextPrev):
                let windows = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    switch args.boundariesAction {
                        case .stop: return .succ
                        case .fail: return .fail
                        case .wrapAroundTheWorkspace: targetIndex = (targetIndex + windows.count) % windows.count
                        case .wrapAroundAllMonitors: return .fail(io.err(bugPrompt("Must be discarded by args parser")))
                    }
                }
                return .from(bool: windows[targetIndex].focusWindow())
            case .containerRelative(let nextPrev):
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                return focusContainerRelative(window, nextPrev, io)
        }
    }
}

/// Cycles through the windows of the parent container. Nested containers are skipped
@MainActor private func focusContainerRelative(_ window: Window, _ nextPrev: ContainerNextPrev, _ io: CmdIo) -> BinaryExitCode {
    guard let (parent, _) = window.nearestAliveTilingParent() else {
        return .fail(io.err("Window \(window.windowId) isn't in a tiling container"))
    }
    let windows: [Window] = parent.inhabitedChildren.compactMap {
        switch $0.tilingTreeNodeCasesOrDie().resolvedThroughMustBeFlattenedRecursive() {
            case .window(let window): window
            case .tilingContainer: nil
        }
    }
    guard let currentIndex = windows.firstIndex(of: window) else { return .fail(io.err(bugPrompt())) }
    let targetIndex = switch nextPrev {
        case .containerNext: currentIndex + 1
        case .containerPrev: currentIndex - 1
    }
    guard let windowToFocus = windows.get(wrappingIndex: targetIndex) else { return .fail(io.err(bugPrompt())) }
    return .from(bool: windowToFocus.focusWindow())
}

@MainActor private func hitWorkspaceBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            return switch args.boundariesAction {
                case .stop: .succ
                case .fail: .fail
                case .wrapAroundTheWorkspace: wrapAroundTheWorkspace(target, io, direction)
                case .wrapAroundAllMonitors: .fail(io.err("Must be discarded by args parser"))
            }
        case .allMonitorsOuterFrame:
            let currentMonitor = target.workspace.workspaceMonitorInfo
            guard let (monitors, index) = currentMonitor.findRelativeMonitor(inDirection: direction) else {
                return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
            }

            if let targetMonitor = monitors.getOrNil(atIndex: index) {
                return .from(bool: targetMonitor.visibleWorkspace.focusWorkspace())
            } else {
                guard let wrapped = monitors.get(wrappingIndex: index) else { return .fail(io.err(bugPrompt("\(index) \(monitors)"))) }
                return hitAllMonitorsOuterFrameBoundaries(target, io, args, direction, wrapped)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
    _ wrappedMonitor: MonitorInfo,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop:
            return .succ
        case .fail:
            return .fail
        case .wrapAroundTheWorkspace:
            return wrapAroundTheWorkspace(target, io, direction)
        case .wrapAroundAllMonitors:
            wrappedMonitor.visibleWorkspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)?.markAsMostRecentChild()
            return .from(bool: wrappedMonitor.visibleWorkspace.focusWorkspace())
    }
}

@MainActor private func wrapAroundTheWorkspace(_ target: LiveFocus, _ io: CmdIo, _ direction: CardinalDirection) -> BinaryExitCode {
    guard let windowToFocus = target.workspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) else {
        return .fail(io.err(noWindowIsFocused))
    }
    return .from(bool: windowToFocus.focusWindow())
}

typealias FloatingWindowPlacement = (window: Window, tilingParent: TilingContainer, index: Int)

/// Where the floating windows would be in the tiling tree. The windows must be inserted in the returned order
@MainActor func floatingWindowPlacements(workspace: Workspace) async -> [FloatingWindowPlacement] {
    let floatingWindowsWithTheirCenters = try? await workspace.floatingWindows
        .mapConcurrentlyOnMain(.nonCancellable) { @MainActor @Sendable window in
            // todo bug: we shouldn't access ax api here. What if the window was moved but it wasn't committed to ax yet?
            (try? await window.getCenter(.nonCancellable)).map { (window, $0) }
        }
        .filterNotNil()
    guard let floatingWindowsWithTheirCenters else { return [] }

    return floatingWindowsWithTheirCenters
        .filter { $0.0.parent === workspace.floatingWindowsContainer }
        .compactMap { (window, center) -> (placement: FloatingWindowPlacement, projection: CGFloat)? in
            let tilingParent: TilingContainer
            let index: Int
            if let target = center.coerce(in: workspace.rootTilingContainer.lastAppliedLayoutVirtualRect ?? workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)?
                .findWindowRecursively(in: workspace.rootTilingContainer, virtual: true, fullscreenCoversAll: false)
            {
                guard let targetCenter = target.lastAppliedLayoutVirtualRect?.center else { return nil }
                guard let (_tilingParent, targetIndex) = target.nearestAliveTilingParent() else { return nil }
                tilingParent = _tilingParent
                index = switch tilingParent.layout {
                    case .tiles:
                        center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                            ? targetIndex + 1
                            : targetIndex
                    case .accordion:
                        center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                            ? tilingParent.children.count
                            : 0
                }
            } else {
                index = 0
                tilingParent = workspace.rootTilingContainer
            }
            return (
                placement: (window: window, tilingParent: tilingParent, index: index),
                projection: center.getProjection(tilingParent.orientation),
            )
        }
        .sortedBy(\.projection)
        .reversed()
        .map(\.placement)
}

@MainActor private func makeFloatingWindowsSeenAsTiling(workspace: Workspace) async -> [FloatingWindowData] {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    let floatingWindows: [FloatingWindowData] = await floatingWindowPlacements(workspace: workspace).map { placement in
        FloatingWindowData(
            window: placement.window,
            tilingParent: placement.tilingParent,
            adaptiveWeight: placement.window.unbindFromParent().adaptiveWeight,
            index: placement.index,
        )
    }

    for floating in floatingWindows { // Make floating windows be seen as tiling
        floating.window.bind(to: floating.tilingParent, adaptiveWeight: 1, index: floating.index)
    }
    return floatingWindows
}

@MainActor private func restoreFloatingWindows(floatingWindows: [FloatingWindowData], workspace: Workspace) {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    for floating in floatingWindows {
        floating.window.bind(to: workspace.floatingWindowsContainer, adaptiveWeight: floating.adaptiveWeight, index: INDEX_BIND_LAST)
    }
}

private struct FloatingWindowData {
    let window: Window
    let tilingParent: TilingContainer
    let adaptiveWeight: CGFloat
    let index: Int
}

extension TreeNode {
    @MainActor func findInhabitedLeafWindowRecursive(snappedTo direction: CardinalDirection) -> Window? {
        switch nodeCases {
            case .workspace(let workspace):
                return workspace.rootTilingContainer.findInhabitedLeafWindowRecursive(snappedTo: direction)
            case .window(let window):
                return window.lifeStatus.isInhabited ? window : nil
            case .tilingContainer(let container):
                if direction.orientation == container.orientation {
                    return (direction.isPositive ? container.inhabitedChildren.last : container.inhabitedChildren.first)?
                        .findInhabitedLeafWindowRecursive(snappedTo: direction)
                } else {
                    return container.mostRecentInhabitedChild?.findInhabitedLeafWindowRecursive(snappedTo: direction)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer,
                 .monitor, .workspacesContainer,
                 .floatingWindowsContainer:
                die("Impossible")
        }
    }
}
