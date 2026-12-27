import Common

struct MoveNodeToWorkspaceCommand: Command {
    let args: MoveNodeToWorkspaceCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if args.root {
            guard let targetWorkspace = resolveTargetWorkspace(.success(target.workspace), target, io) else { return .fail }
            return moveRootTilingContainerToWorkspace(target, targetWorkspace, io, focusFollowsWindow: args.focusFollowsWindow, failIfNoop: args.failIfNoop)
        }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        let subjectWs = window.nodeWorkspace.toResult("Window \(window.windowId) doesn't belong to any workspace")
        guard let targetWorkspace = resolveTargetWorkspace(subjectWs, target, io) else { return .fail }
        return moveWindowToWorkspace(
            window,
            targetWorkspace,
            io,
            parent: args.parent,
            focusFollowsWindow: args.focusFollowsWindow,
            failIfNoop: args.failIfNoop,
        )
    }

    @MainActor
    private func resolveTargetWorkspace(_ subjectWs: ResOrStr<Workspace>, _ target: LiveFocus, _ io: CmdIo) -> Workspace? {
        switch args.target.val {
            case .relative(let nextPrev):
                guard let subjectWs = subjectWs.getOrNil(appendErrorTo: &io.stderr) else { return nil }
                let ws = getNextPrevWorkspace(
                    current: subjectWs,
                    isNext: nextPrev == .next,
                    wrapAround: args.wrapAround,
                    stdin: args.useStdin ? io.readStdin() : nil,
                    target: target,
                )
                return ws.getOrNil(appendErrorTo: &io.stderr)
            case .direct(let name):
                return Workspace.getOrCreate(byName: name.raw)
        }
    }
}

/// - Parameter parent: Move the parent container of the window instead of the window itself (`--parent` flag)
@MainActor
func moveWindowToWorkspace(
    _ window: Window,
    _ targetWorkspace: Workspace,
    _ io: CmdIo,
    parent: Bool,
    focusFollowsWindow: Bool,
    failIfNoop: Bool,
    index: Int = INDEX_BIND_LAST,
) -> BinaryExitCode {
    let node: TreeNode
    if parent {
        guard let container = window.parentContainerToMoveOrReportError(io) else { return .fail }
        node = container
    } else {
        node = window
    }
    if node.nodeWorkspace == targetWorkspace {
        let nodeDescription = parent ? "The parent container of window '\(window.windowId)'" : "Window '\(window.windowId)'"
        return switch failIfNoop {
            case true: .fail
            case false:
                .succ(io.err("\(nodeDescription) already belongs to workspace '\(targetWorkspace.name)'. Tip: use --fail-if-noop to exit with non-zero code"))
        }
    }
    if window.isFloating {
        window.bind(to: targetWorkspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: index)
    } else if node == window, let split = targetWorkspace.prepareAutoTilingSplit() {
        window.bind(to: split.parent, adaptiveWeight: split.adaptiveWeight, index: split.index)
    } else {
        // With --parent, the window is always a tiling window, so its parent container goes to the root tiling container
        node.bind(to: targetWorkspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: index)
    }
    if config.enableAutoTiling && !targetWorkspace.isVisible {
        // The rect from the old workspace must not affect how the tile is split before its next layout
        window.lastAppliedLayoutPhysicalRect = nil
    }
    return .from(bool: focusFollowsWindow ? window.focusWindow() : true)
}

/// The root tiling container is moved the same way as a tiling window: it's appended to the root tiling container of
/// the target workspace. If the target workspace doesn't have tiling windows, the normalization
/// (enable-normalization-flatten-containers) merges the moved container into the target root, which preserves its layout
@MainActor
private func moveRootTilingContainerToWorkspace(_ target: LiveFocus, _ targetWorkspace: Workspace, _ io: CmdIo, focusFollowsWindow: Bool, failIfNoop: Bool) -> BinaryExitCode {
    let subjectWs = target.workspace
    if subjectWs == targetWorkspace {
        return switch failIfNoop {
            case true: .fail
            case false:
                .succ(io.err("Tiling root node already belongs to workspace '\(targetWorkspace.name)'. Tip: use --fail-if-noop to exit with non-zero code"))
        }
    }
    let root = subjectWs.rootTilingContainer
    let mruInhabitedWindow = root.mostRecentWindowRecursive?.takeIf { $0.lifeStatus.isInhabited }
        ?? root.allInhabitedLeafWindowsRecursive.last
    guard let mruInhabitedWindow else {
        return switch failIfNoop {
            case true: .fail
            case false:
                .succ(io.err("Workspace '\(subjectWs.name)' doesn't have tiling windows. Tip: use --fail-if-noop to exit with non-zero code"))
        }
    }
    // Prefer the subject window if it's moved together with the root
    let windowToFocus = target.windowOrNil?.takeIf { $0.parentsWithSelf.contains(root) } ?? mruInhabitedWindow
    root.bind(to: targetWorkspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    return .from(bool: focusFollowsWindow ? windowToFocus.focusWindow() : true)
}
