import AppKit
import Common

@MainActor private var focusFollowsMouseMonitor: Any? = nil
@MainActor private var focusFollowsTask: Task<(), any Error>? = nil

@MainActor func syncFocusFollowsMouse(_ config: Config) {
    if config.focusFollowsMouse.enabled == (focusFollowsMouseMonitor != nil) {
        return
    }

    if !config.focusFollowsMouse.enabled {
        NSEvent.removeMonitor(focusFollowsMouseMonitor.orDie())
        focusFollowsMouseMonitor = nil
        focusFollowsTask?.cancel()
        focusFollowsTask = nil
        return
    }

    // Interestingly, this callback seems to not fire when the mouse is down which is good,
    // because this is how I want it to work for windows/tabs/files dragging
    focusFollowsMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { @MainActor event in
        let location = event.locationInWindow.asMyPoint.withYAxisFlipped
        focusFollowsTask?.cancel()
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        focusFollowsTask = Task.startUnstructured { @MainActor in
            try checkCancellation(.cancellable)
            let hit = await axHitTest(location)
            try checkCancellation(.cancellable)
            let workspace = location.monitorApproximation.visibleWorkspace
            guard let window = try await windowToFocusOnHover(hit, location, workspace) else { return }
            try await runLightSession(.focusFollowsMouse, token) {
                _ = window.focusWindow()
                window.nativeFocus()
            }
        }
    }
}

@MainActor
func windowToFocusOnHover(_ hit: AxHitTestResult, _ location: Point, _ workspace: Workspace) async throws -> Window? {
    switch hit {
        case .window(let nativeWindowId, let pid):
            try await managedWindowUnderMouse(Window.get(byNativeId: nativeWindowId, pid: pid), location, workspace)
        case .noWindow: nil
        case .failed: try await findWindowByLayout(location, workspace)
    }
}

@MainActor
func managedWindowUnderMouse(_ hitWindow: Window?, _ location: Point, _ workspace: Workspace) async throws -> Window? {
    guard let window = hitWindow, window.nodeWorkspace === workspace else { return nil }

    // Preserve AeroSpace's floating-window priority when the actual window under the pointer is managed.
    // If the actual window is unmanaged, the guard above returns before this geometry fallback so transient
    // overlays such as Choosy aren't dismissed in favor of a managed window behind them.
    guard case .tilingContainer = window.windowParentCases, !window.isFullscreen else { return window }
    // The hit window is only a proof that nothing unmanaged covers the workspace. Don't return it right away, because
    // in accordion the neighbours peek out from behind the most recent window, and hovering them must not focus them
    return try await findWindowByLayout(location, workspace) ?? window
}

@MainActor
private func findWindowByLayout(_ location: Point, _ workspace: Workspace) async throws -> Window? {
    for child in workspace.floatingWindowsContainer._mruChildren {
        try checkCancellation(.cancellable)
        guard let child = child as? Window else { continue }
        guard let rect = try await child.getAxRect(.cancellable) else { continue }
        if rect.contains(location) { return child }
    }
    return location.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
}
