import AppKit
import Common

@MainActor
private(set) var activeRefreshTask: Task<(), any Error>? = nil

@MainActor
func scheduleCancellableCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) {
    activeRefreshTask?.cancel()
    let prev = activeRefreshTask
    activeRefreshTask = Task.startUnstructured { @MainActor in
        _ = await prev?.result
        try checkCancellation(.cancellable)
        await runHeavyCompleteRefreshSession(
            event,
            assumeCancellable: true,
            optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces,
        )
    }
}

@MainActor
func runHeavyCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    assumeCancellable: Bool,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) async {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \((axTaskLocalAppThreadToken?.idForDebug).prettyDescription)")
    defer { signposter.endInterval(#function, state) }
    if !TrayMenuModel.shared.isEnabled { return }
    let res = await Res {
        try await $refreshSessionEvent.withValue(event) {
            let nativeFocused = try await getNativeFocusedWindow(.cancellable)
            if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
            // updateFocusCache reveals a focused window's workspace, so inspect visibility first.
            let shouldOptimisticallyPreLayout =
                optimisticallyPreLayoutWorkspaces && isPreLayoutUseful(event, nativeFocused: nativeFocused)
            updateFocusCache(nativeFocused)

            if shouldLayoutWorkspaces && shouldOptimisticallyPreLayout {
                reconcileMonitors() // Otherwise, layoutWorkspaces may rearrange monitors and hide the focused workspace
                try await layoutWorkspaces()
            }

            await refreshModel_nonCancellable()
            try await refresh()
            reconcileMonitors()

            updateTrayText()
            SecureInputPanel.shared.refresh()
            try await normalizeLayoutReason()
            returnIgnoredNativeFocus()
            moveStickyWindowsToVisibleWorkspaces()
            normalizeContainers() // normalizeLayoutReason might have attached and detached windows
            if shouldLayoutWorkspaces { try await layoutWorkspaces() }
        }
    }
    switch res {
        case .success(()): break
        case .failure(let err as CancellationError): check(assumeCancellable, "Non cancellable refresh session was canceled: \(err) (\(type(of: err)))")
        case .failure(let err): die("Illegal error: \(err)")
    }
}

/// If an app is activated on a visible workspace, then there is nothing to reveal. The layout after the refresh is enough.
///
/// Other events need the layout regardless of the visibility. E.g. after a drag with mouse, windows must snap back immediately
@MainActor
func isPreLayoutUseful(_ event: RefreshSessionEvent, nativeFocused: Window?) -> Bool {
    switch event {
        case .globalObserver: nativeFocused?.nodeWorkspace?.isVisible != true
        default: true
    }
}

@MainActor
func runLightSession<T>(
    _ event: RefreshSessionEvent,
    _: RunSessionGuard,
    body: @MainActor () async throws -> T,
) async throws -> T {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \((axTaskLocalAppThreadToken?.idForDebug).prettyDescription)")
    defer { signposter.endInterval(#function, state) }
    activeRefreshTask?.cancel() // Give priority to runSession
    return try await $refreshSessionEvent.withValue(event) {
        let nativeFocused = try await getNativeFocusedWindow(.cancellable)
        if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
        updateFocusCache(nativeFocused)
        let focusBefore = globalFocus.windowOrNil

        await refreshModel_nonCancellable()
        let result = try await body()
        await refreshModel_nonCancellable()

        let focusAfter = globalFocus.windowOrNil

        defer { updateTrayText() }
        SecureInputPanel.shared.refresh()
        if !event.isFocusFollowsMouse { try await layoutWorkspaces() }
        if focusBefore != focusAfter {
            focusAfter?.nativeFocus() // syncFocusToMacOs
        }
        if !event.isFocusFollowsMouse { scheduleCancellableCompleteRefreshSession(event) }
        return result
    }
}

enum RunSessionGuard: Sendable {
    case forceRun

    @MainActor
    static var isServerEnabled: Self? { TrayMenuModel.shared.isEnabled ? forceRun : nil }
    @MainActor
    static func isServerEnabled(orIsAllowedWhenDisabled command: (any Command)?) -> Self? {
        command is EnableCommand || command is QuitServerCommand ? .forceRun : .isServerEnabled
    }
    @MainActor
    static func checkServerIsEnabledOrDie(fileId: MyFileId = #myFileId) -> Self {
        .isServerEnabled ?? dieT("server is disabled", fileId: fileId)
    }
}

@MainActor
func refreshModel_nonCancellable() async {
    if refreshSessionEvent?.isFocusFollowsMouse == true {
        await checkOnFocusChangedCallbacks_nonCancellable()
    } else {
        reconcileMonitors() // Must go first. Light sessions and refresh() must not see stale monitors
        moveStickyWindowsToVisibleWorkspaces() // Must go before the callbacks. It might change the focus of empty workspaces
        Workspace.garbageCollectUnusedWorkspaces()
        checkOnMonitorsChanged()
        await checkOnFocusChangedCallbacks_nonCancellable()
        normalizeContainers()
    }
}

/// Picks up monitor changes. If it hides the focused workspace (its monitor disconnected, or workspace-to-monitor-force-assignment
/// resolves to another monitor now), the workspace is made visible on its new monitor
@MainActor
private func reconcileMonitors() {
    let focusedWorkspace = globalFocus.workspace
    let wasVisible = focusedWorkspace.isVisible
    gcMonitors()
    Workspace.forceAssignWorkspaces()
    if wasVisible && !focusedWorkspace.isVisible {
        _ = focusedWorkspace.workspaceMonitorInfo.setVisibleWorkspace(focusedWorkspace)
    }
}

@MainActor
private func refresh() async throws {
    // Garbage collect terminated apps and windows before working with all windows
    let mapping: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] = try await MacApp
        .refreshAllAndGetAliveWindowIds(frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    let aliveWindowIds = mapping.values.compactMap(\.valueOrNilIfTimeout).flatMap(\.keys).toSet()
    let timedOutApps = mapping.filter { $0.value == .timeout }.keys.toSet()

    for window in MacWindow.allWindows {
        if !aliveWindowIds.contains(window.windowId) && !timedOutApps.contains(window.macApp) {
            window.lifeStatus = .dead
            window.garbageCollect(skipClosedWindowsCache: false)
        }
    }
    for (app, windows) in mapping {
        for (windowId, lifeStatus) in windows.valueOrNilIfTimeout ?? [:] {
            try await MacWindow.getOrRegister(windowId: windowId, macApp: app)?.lifeStatus = lifeStatus
        }
    }

    // Garbage collect workspaces after apps, because workspaces contain apps.
    Workspace.garbageCollectUnusedWorkspaces()
}

func refreshObs(_: AXObserver, _: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    Task.startUnstructured { @MainActor in
        if !TrayMenuModel.shared.isEnabled { return }
        scheduleCancellableCompleteRefreshSession(.ax(notif))
    }
}

@MainActor private var lastTabButtonRefresh: ContinuousClock.Instant? = nil
@MainActor private var isTabButtonRefreshScheduled = false

func nativeTabButtonObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    if ax.getIndividual(Ax.subroleAttr).valueOrNil() != NSAccessibility.Subrole.tabButtonSubrole.rawValue { return }
    let notif = notif as String
    Task.startUnstructured { @MainActor in
        if !TrayMenuModel.shared.isEnabled { return }
        await scheduleThrottledRefreshSession(.ax(notif))
    }
}

@MainActor
private func scheduleThrottledRefreshSession(_ event: RefreshSessionEvent) async {
    if isTabButtonRefreshScheduled { return }
    isTabButtonRefreshScheduled = true
    defer { isTabButtonRefreshScheduled = false }
    if let next = lastTabButtonRefresh?.advanced(by: .milliseconds(500)), ContinuousClock.now < next {
        try? await Task.sleep(until: next, clock: .continuous)
    }
    // Titles may change endlessly (e.g. a spinner in a terminal). Don't let them cancel each refresh that takes more than 500 ms
    _ = await activeRefreshTask?.result
    if !TrayMenuModel.shared.isEnabled { return }
    lastTabButtonRefresh = .now
    scheduleCancellableCompleteRefreshSession(event)
}

enum OptimalHideCorner: Sendable {
    case bottomLeftCorner, bottomRightCorner
}

/// Which bottom corner should hidden windows of the monitor be parked at?
///
/// The parked window sticks out of the monitor in different directions (see MacWindow.hideInCorner):
/// - bottomRightCorner: to the right and down
/// - bottomLeftCorner: to the left and down
///
/// So the best corner depends on where the other monitors are
func optimalHideCorner(monitorRect: Rect, allMonitorRects: [Rect]) -> OptimalHideCorner {
    let xOff = monitorRect.width * 0.1
    let yOff = monitorRect.height * 0.1
    // brc = bottomRightCorner
    let brc = monitorRect.bottomRightCorner
    let brc1 = brc + Point(x: 2, y: -yOff)
    let brc2 = brc + Point(x: -xOff, y: 2)
    let brc3 = brc + Point(x: 2, y: 2)

    // blc = bottomLeftCorner
    let blc = monitorRect.bottomLeftCorner
    let blc1 = blc + Point(x: -2, y: -yOff)
    let blc2 = blc + Point(x: xOff, y: 2)
    let blc3 = blc + Point(x: -2, y: 2)

    func contains(_ rect: Rect, _ point: Point) -> Int { rect.contains(point) ? 1 : 0 }
    let important = 10

    // The number of other monitors in the direction where the parked window sticks out.
    // The size of the window isn't taken into account
    func countReachableMonitors(from corner: Point, toTheRight: Bool) -> Int {
        allMonitorRects.count(where: { other in
            other.topLeftCorner != monitorRect.topLeftCorner &&
                (toTheRight ? other.maxX > corner.x : other.minX < corner.x) &&
                other.maxY > corner.y
        })
    }

    let blcScore = allMonitorRects.sumOfInt { contains($0, blc1) + contains($0, blc2) + important * contains($0, blc3) }
        + important * countReachableMonitors(from: blc, toTheRight: false)
    let brcScore = allMonitorRects.sumOfInt { contains($0, brc1) + contains($0, brc2) + important * contains($0, brc3) }
        + important * countReachableMonitors(from: brc, toTheRight: true)

    return blcScore < brcScore ? .bottomLeftCorner : .bottomRightCorner
}

@MainActor
private func layoutWorkspaces() async throws {
    if case .off(let keepWindowsHidden) = TrayMenuModel.shared.enabledState {
        if keepWindowsHidden { return } // Leave windows of invisible workspaces hidden in the corner
        for workspace in Workspace.all {
            workspace.allLeafWindowsRecursive.forEach { ($0 as! MacWindow).unhideFromCorner() } // todo as!
            try await workspace.layoutWorkspace() // Unhide tiling windows from corner
        }
        return
    }
    let monitors = globalUnsortedMonitorInfos
    var monitorToOptimalHideCorner: [Point: OptimalHideCorner] = [:]
    let allMonitorRects = monitors.map(\.rect)
    for monitor in monitors {
        monitorToOptimalHideCorner[monitor.rect.topLeftCorner] =
            optimalHideCorner(monitorRect: monitor.rect, allMonitorRects: allMonitorRects)
    }

    // to reduce flicker, first unhide visible workspaces, then hide invisible ones
    _ = try await monitors.mapConcurrentlyOnMain(.cancellable) { monitor in
        let workspace = monitor.visibleWorkspace
        workspace.allLeafWindowsRecursive.forEach { ($0 as! MacWindow).unhideFromCorner() } // todo as!
        try await workspace.layoutWorkspace()
    }
    for workspace in Workspace.all where !workspace.isVisible {

        // hotfix: A concurrent refresh session may garbage collect the workspace while this loop is suspended
        // todo: drop this hotfix after we linearize all sessions
        guard let monitorInfo = workspace.nodeMonitorInfo else { continue }

        let corner = monitorToOptimalHideCorner[monitorInfo.rect.topLeftCorner] ?? .bottomRightCorner
        // Each window is backed by an independent application AX run loop. Avoid making a slow
        // application block parking windows belonging to other applications.
        let windows = workspace.allLeafWindowsRecursive.map { $0 as! MacWindow } // todo as!
        _ = try await windows.mapConcurrentlyOnMain(.cancellable) { window in
            try await window.hideInCorner(corner)
        }
    }
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}
