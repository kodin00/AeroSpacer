import AppKit
import Common

struct StickyCommand: Command {
    let args: StickyCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        let newState: Bool = switch args.toggle {
            case .on: true
            case .off: false
            case .toggle: !window.isSticky
        }
        if newState == window.isSticky {
            return switch args.failIfNoop {
                case true: .fail
                case false:
                    .succ(io.err((newState ? "Already sticky. " : "Already not sticky. ") +
                            "Tip: use --fail-if-noop to exit with non-zero code"))
            }
        }
        if newState {
            switch window.windowParentCases {
                case .floatingWindowsContainer: break
                case .tilingContainer:
                    window.bindAsFloatingWindow(to: target.workspace)
                    if let size = window.lastFloatingSize { window.setAxFrame(nil, size) }
                case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                     .macosHiddenAppsWindowsContainer, .macosPopupWindowsContainer, nil:
                    return .fail(io.err("Minimized windows, macOS fullscreen windows and windows of hidden apps can't be made sticky"))
            }
        }
        window.isSticky = newState
        return .succ
    }
}

/// Sticky windows follow the visible workspace of their monitor
@MainActor func moveStickyWindowsToVisibleWorkspaces() {
    for workspace in Workspace.all where !workspace.isVisible {
        guard let target = workspace.nodeMonitorInfo?.visibleWorkspace, target != workspace else { continue }
        for window in workspace.floatingWindows where window.isSticky {
            let mru = target.mostRecentWindowRecursive // Don't steal the focus
            window.bindAsFloatingWindow(to: target)
            mru?.markAsMostRecentChild()
        }
    }
}
