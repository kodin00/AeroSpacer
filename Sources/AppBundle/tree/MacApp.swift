import AppKit
import Common
import os

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    let nsApp: NSRunningApplication
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    private let tabBars: ThreadGuardedValue<AxTabBars> = .init(.init())
    @MainActor private var nativeTabs = NativeTabTracker()
    @MainActor private var untrackedWindowIds: Set<UInt32> = []
    @MainActor private var refreshWip: AwaitableOneTimeBroadcastLatch? = nil
    @MainActor private var tabGroupsBeingClosed: Set<OpaqueWindowId> = []
    private var windowsCount = 0
    var lastFocusedNativeWindowOpaqueId: OpaqueWindowId? = nil
    private var thread: Thread?
    private var setFrameJobs: [OpaqueWindowId: RunLoopJob] = [:]
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    @MainActor private static var focusJob: RunLoopJob? = nil
    @MainActor private static var initialFocusJobInFlightLock: OSAllocatedUnfairLock<Bool>? = nil
    @MainActor private static var focusVerificationTask: Task<Void, Never>? = nil
    @MainActor static var isInitialFocusJobInFlight: Bool {
        focusJob?.isCancelled != true && (initialFocusJobInFlightLock?.withLock { $0 } ?? false)
    }

    /*conforms*/ var name: String? { nsApp.localizedName }
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }
    /*conforms*/ var bundlePath: String? { nsApp.bundleURL?.path }

    // todo think if it's possible to integrate this global mutable state to https://github.com/nikitabobko/AeroSpace/issues/1215
    //      and make deinitialization automatic in deinit
    @MainActor static var allAppsMap: [pid_t: MacApp] = [:]
    @MainActor private static var wipPids: [pid_t: AwaitableOneTimeBroadcastLatch] = [:]

    private init(
        _ nsApp: NSRunningApplication,
        _ axApp: AXUIElement,
        _ axSubscriptions: [AxSubscription],
        _ thread: Thread,
    ) {
        self.nsApp = nsApp
        self.axApp = .init(axApp)
        self.pid = nsApp.processIdentifier
        self.rawAppBundleId = nsApp.bundleIdentifier
        self.appId = KnownBundleId.new(bundleId: nsApp.bundleIdentifier, execName: nsApp.executableURL?.lastPathComponent)
        assert(!axSubscriptions.isEmpty)
        self.appAxSubscriptions = .init(axSubscriptions)
        self.thread = thread
    }

    @MainActor @discardableResult static func getOrRegister(_ nsApp: NSRunningApplication) async throws -> MacApp? {
        // Don't perceive any of the lock screen windows as real windows
        // Otherwise, false positive ax notifications might trigger that lead to gcWindows
        if nsApp.bundleIdentifier == lockScreenAppBundleId { return nil }
        let pid = nsApp.processIdentifier
        // AX requests crash if you send them to yourself
        if pid == myPid { return nil }

        if let existing = allAppsMap[pid] { return existing }
        try checkCancellation(.cancellable)
        if let wip = wipPids[pid] {
            try await wip.await(.cancellable)
            return allAppsMap[pid]
        }
        let wip = AwaitableOneTimeBroadcastLatch()
        wipPids[pid] = wip

        let thread = Thread {
            $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: nsApp.idForDebug)) {
                let axApp = AXUIElementCreateApplication(nsApp.processIdentifier)
                let handlers: HandlerToNotifKeyMapping = unsafe [
                    (refreshObs, [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] + (experimentalNativeTabs ? [kAXMainWindowChangedNotification] : [])),
                ]
                let job = RunLoopJob(.cancellable)
                func optionalSubscriptions() -> [AxSubscription] {
                    if !experimentalNativeTabs { return [] }
                    // Merging windows into native tabs only fires kAXTitleChangedNotification on tab buttons
                    let handlers: HandlerToNotifKeyMapping = unsafe [(nativeTabButtonObs, [kAXTitleChangedNotification])]
                    return switch try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers) {
                        case .success(let subscriptions): subscriptions
                        case .failure, nil: []
                    }
                }
                let (app, isApiDisabled): (MacApp?, Bool) = switch try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers) {
                    case .success(let subscriptions):
                        (MacApp(nsApp, axApp, subscriptions + optionalSubscriptions(), Thread.current), false)
                    // AXIsProcessTrusted() keeps returning true in this state. E.g. after the app bundle is replaced on disk
                    case .failure(let error): (nil, error == .apiDisabled)
                    case nil: (nil, false)
                }
                let isGood = app != nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let tabBarsThreadGuarded = app?.tabBars
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    if isApiDisabled { TrayMenuModel.shared.isAxApiDisabled = true }
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    tabBarsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(nsApp.idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
    }

    func nativeWindowId(of windowId: OpaqueWindowId) -> UInt32? { experimentalNativeTabs ? windowIdMapping.forward[windowId] : UInt32.init(windowId.rawId) }

    func opaqueWindowId(of nativeWindowId: UInt32) -> OpaqueWindowId? { experimentalNativeTabs ? windowIdMapping.backward[nativeWindowId] : OpaqueWindowId(UInt64(nativeWindowId)) }

    @MainActor private func getOrRegisterOpaqueWindowId(_ nativeWindowId: UInt32) -> OpaqueWindowId {
        if !experimentalNativeTabs { return OpaqueWindowId(UInt64(nativeWindowId)) }
        if let existing = windowIdMapping.backward[nativeWindowId] { return existing }
        let windowId = OpaqueWindowId.nextUniqId()
        windowIdMapping.put(windowId, nativeWindowId)
        return windowId
    }

    @MainActor func closeAndUnregisterAxWindow(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return }
        nativeTabs.forgetWindow(nativeWindowId)
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard let closeButton = window.getIndividual(Ax.closeButtonAttr).valueOrNil() else { return }
            if AXUIElementPerformAction(closeButton.cast, kAXPressAction as CFString) == .success {
                windows.threadGuarded.removeValue(forKey: nativeWindowId)
            }
        }
    }

    /// - Returns: nil if the window doesn't have native tabs. false if some tabs are still open
    @MainActor func closeTabGroup(_ windowId: OpaqueWindowId) async -> Bool? {
        if !experimentalNativeTabs || serverArgs.isReadOnly { return nil }
        guard let frontmostTab = nativeWindowId(of: windowId) else { return nil }
        if tabGroupsBeingClosed.contains(windowId) { return false }
        // Don't rely on NativeTabTracker. It doesn't know about tabs that were opened in background
        let tabCount = try? await withWindow(windowId, .nonCancellable) { window, job in
            try findTabBar(of: window, job).valueOrNil()?.1
        }
        guard let tabCount else { return nil }

        tabGroupsBeingClosed.insert(windowId)
        defer { tabGroupsBeingClosed.remove(windowId) }
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        var lastTab = frontmostTab
        let isClosed = await AppBundle::closeTabGroup(frontmostTab: frontmostTab, tabCount: tabCount, TabGroupAx(
            getListedWindowIds: { [self] in
                try? await thread?.runInLoop(.nonCancellable) { [axApp] _ in
                    axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil()?.map(\.windowId).toSet()
                }
            },
            getRect: { [self] in await withListedWindow($0) { AppBundle::getAxRect(window: $0) } },
            pressCloseButton: { [self] in
                lastTab = $0
                return await withListedWindow($0) { window in
                    window.getIndividual(Ax.closeButtonAttr).valueOrNil()
                        .map { AXUIElementPerformAction($0.cast, kAXPressAction as CFString) == .success }
                } == true
            },
            sleep: { await Task.startUnstructured { try? await Task.sleep(for: .milliseconds(25)) }.value },
        ))
        if isClosed { // Otherwise, a new window of the app might be mistaken for a survived tab
            nativeTabs.forgetWindow(lastTab)
            if let nativeWindowId = nativeWindowId(of: windowId) { nativeTabs.forgetWindow(nativeWindowId) }
        }
        return isClosed
    }

    /// Compared to withWindow, the window might be not registered yet
    private func withListedWindow<T>(_ nativeWindowId: UInt32, _ body: @Sendable @escaping (AXUIElement) -> T?) async -> T? {
        try? await thread?.runInLoop(.nonCancellable) { [axApp] _ in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil()?.first { $0.windowId == nativeWindowId }.flatMap { body($0.ax) }
        }
    }

    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.sizeAttr).valueOrNil()
        }
    }

    // todo merge together with detectNewWindows
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let nativeWindowId = try await thread?.runInLoop(cm) { [nsApp, axApp, windows] job in
            try axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil()
                .flatMap { try windows.threadGuarded.getOrRegisterAxWindow(windowId: $0.windowId, $0.ax.cast, nsApp, job) }?
                .windowId
        }
        guard let nativeWindowId else { return nil }
        // macOS can focus a newly-frontmost native tab before a refresh pairs it with its tab group
        if experimentalNativeTabs, opaqueWindowId(of: nativeWindowId).flatMap({ MacWindow.allWindowsMap[$0] }) == nil {
            guard case .res(let lifeStatuses) = try await refreshAndGetAliveWindowIds(frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, cm),
                  let windowId = opaqueWindowId(of: nativeWindowId),
                  lifeStatuses[windowId] != nil
            else { return nil }
        }
        return try await MacWindow.getOrRegister(windowId: getOrRegisterOpaqueWindowId(nativeWindowId), macApp: self)
    }

    private func getFocusedNativeWindowId(_ cm: CancellationMode) async throws -> UInt32? {
        try await thread?.runInLoop(cm) { [axApp] _ in
            axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil()?.windowId
        }
    }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        MacApp.initialFocusJobInFlightLock = nil
        MacApp.focusVerificationTask?.cancel()
        MacApp.focusVerificationTask = nil
        NativeFocusReboundGuard.shared.clear()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        //
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        // On multi-monitor setups, even with "Displays have separate Spaces" disabled, an app's own
        // key window can drift across monitors (or remain on an off-screen window on another monitor)
        // relative to AeroSpacer's last observation. Only single-window apps can safely skip per-window
        // targeting across monitors when "Displays have separate Spaces" is off.
        let isMultiMonitor = globalUnsortedMonitorInfos.count > 1
        if shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: NSScreen.screensHaveSeparateSpaces,
            isMultiMonitor: isMultiMonitor,
            windowsCount: windowsCount,
            isLastFocusedWindow: lastFocusedNativeWindowOpaqueId == windowId,
        ) {
            activateApp(nsApp)
        } else {
            let inFlightLock = OSAllocatedUnfairLock(initialState: true)
            let job = withWindowAsync(windowId, .cancellable, onComplete: {
                inFlightLock.withLock { $0 = false }
            }) { [nsApp] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                try performPublicNativeFocus(
                    job: job,
                    setMain: { window.set(Ax.isMainAttr, true) },
                    // Only cross-monitor activations are known to pick a wrong window. Save an AX request otherwise
                    setFocused: { if isMultiMonitor { window.set(Ax.isFocused, true) } },
                    raise: { AXUIElementPerformAction(window, kAXRaiseAction as CFString) },
                    activate: { activateApp(nsApp) },
                )
            }
            MacApp.focusJob = job
            if !job.isCancelled {
                MacApp.initialFocusJobInFlightLock = inFlightLock
                if shouldArmNativeFocusReboundGuard(isMultiMonitor: isMultiMonitor, windowsCount: windowsCount) {
                    let knownWindowIds: Set<OpaqueWindowId>? = windowsCount > 0
                        ? MacWindow.allWindows.filter { $0.app.pid == pid }.map(\.windowId).toSet()
                        : nil
                    NativeFocusReboundGuard.shared.arm(
                        targetWindowId: windowId,
                        pid: pid,
                        knownWindowIds: knownWindowIds,
                    )
                    scheduleFocusVerification(for: windowId)
                }
            }
        }
    }

    @MainActor func reassertWindowFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        MacApp.initialFocusJobInFlightLock = nil
        MacApp.focusJob = withWindowAsync(windowId, .cancellable) { window, job in
            // Skip destroyed windows (e.g. closed via Cmd-W before refresh GC removes them).
            if case .res(nil) = window.containingNativeWindowId() { return }
            // Don't bring the window back if it has just been minimized. The model doesn't know about it yet
            if window.getIndividual(Ax.minimizedAttr).valueOrNil() == true { return }
            // Target app is already frontmost, so omit activateApp() to avoid triggering another
            // LaunchServices SETFRONT activation cycle that could restore its old key window again.
            try performPublicNativeFocus(
                job: job,
                setMain: { window.set(Ax.isMainAttr, true) },
                setFocused: { window.set(Ax.isFocused, true) },
                raise: { AXUIElementPerformAction(window, kAXRaiseAction as CFString) },
                activate: {},
            )
        }
    }

    @MainActor private func scheduleFocusVerification(for windowId: OpaqueWindowId) {
        MacApp.focusVerificationTask = Task.startUnstructured { @MainActor [weak self] in
            try? await Task.sleep(for: NativeFocusReboundGuard.defaultVerificationDelay)
            guard let self, !Task.isCancelled else { return }

            if NativeFocusReboundGuard.shared.isPending(targetWindowId: windowId, pid: self.pid) {
                if globalFocus.windowOrNil?.windowId != windowId {
                    NativeFocusReboundGuard.shared.clear()
                    return
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == self.pid,
                   let targetNativeId = self.nativeWindowId(of: windowId),
                   let landedNativeId = try? await self.getFocusedNativeWindowId(.cancellable),
                   !Task.isCancelled,
                   landedNativeId != targetNativeId
                {
                    let landedOpaqueId = self.opaqueWindowId(of: landedNativeId)
                    let landedWindow = landedOpaqueId.flatMap { Window.get(byId: $0) }
                    let isPopup = landedWindow?.parent is MacosPopupWindowsContainer
                    if !isPopup,
                       NativeFocusReboundGuard.shared.consumeReassertionIfPending(
                           targetWindowId: windowId,
                           pid: self.pid,
                           observedSiblingWindowId: landedOpaqueId,
                           isSiblingOnTargetWorkspace: landedWindow?.visualWorkspace == globalFocus.workspace,
                           globalFocusedWindowId: globalFocus.windowOrNil?.windowId,
                           isTargetWindowAliveAndVisible: NativeFocusReboundGuard.isTargetWindowAliveAndVisible,
                           isMouseButtonDown: NativeFocusReboundGuard.isAnyMouseButtonDown,
                       )
                    {
                        self.reassertWindowFocus(windowId)
                    }
                }
            }

            guard let deadline = NativeFocusReboundGuard.shared.deadline(forTargetWindowId: windowId, pid: self.pid) else {
                return
            }
            let targetWake = deadline + NativeFocusReboundGuard.defaultPostDeadlineRefreshDelay
            let remaining = ContinuousClock.now.duration(to: targetWake)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            guard !Task.isCancelled else { return }
            if NativeFocusReboundGuard.shared.consumePostDeadlineRefreshIfNeeded(
                targetWindowId: windowId,
                pid: self.pid,
            ) {
                scheduleCancellableCompleteRefreshSession(.ax(kAXFocusedWindowChangedNotification))
            }
        }
    }

    func setAxFrame(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { [axApp] window, job in
            try disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, windowId, topLeft, size, job)
            }
        }
    }

    func setAxFrameForTermination(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        let semaphore = DispatchSemaphore(value: 0)
        let job = withWindowAsync(windowId, .nonCancellable) { [axApp] window, job in
            try? disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, windowId, topLeft, size, job)
            }
            semaphore.signal()
        }
        switch job.isCancelled {
            case true: return
            case false: semaphore.wait()
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil()?.count
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func getAxRectForTermination(_ windowId: OpaqueWindowId) -> Rect? {
        let future = CompletableFuture<Rect?>()
        let job = withWindowAsync(windowId, .nonCancellable) { window, _ in
            future.complete(AppBundle::getAxRect(window: window))
        }
        return switch job.isCancelled {
            case true: nil
            case false: future.blockingGet()
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .res(false)
    }

    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .res(.window)
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } ?? .res(false)
    }

    func setNativeFullscreen(_ windowId: OpaqueWindowId, _ value: Bool) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.isFullscreenAttr, value)
        }
    }

    func setNativeMinimized(_ windowId: OpaqueWindowId, _ value: Bool) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.minimizedAttr, value)
        }
    }

    func dumpWindowAxInfo(windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> [String: Json] {
        try await withWindow(windowId, cm) { window, job in
            dumpAxRecursive(window, .window)
        } ?? [:]
    }

    /// Unlike 'dumpWindowAxInfo', it also dumps AX windows that are not registered, and AX windows without window id.
    /// The only intended use case is 'debug-windows' command. https://github.com/nikitabobko/AeroSpace/issues/1235
    func dumpAllWindowsAxInfo(
        _ windowLevels: [UInt32: MacOsWindowLevel],
        _ cm: CancellationMode,
    ) async throws -> ResOrTimeout<[(nativeWindowId: UInt32?, dump: [String: Json])]> {
        try await thread?.runInLoop(cm) { [nsApp, axApp, windows, appId] job in
            let app = axApp.threadGuarded
            func dumpWindow(_ nativeWindowId: UInt32?, _ ax: AXUIElement) -> [String: Json] {
                let windowLevel = nativeWindowId.flatMap { windowLevels[$0] }
                return dumpAxRecursive(ax, .window) + dumpWindowType(
                    isWindow: ax.isWindowHeuristic(axApp: app, appId, nsApp.activationPolicy, windowLevel),
                    isDialog: ax.isDialogHeuristic(appId, windowLevel),
                )
            }

            guard case .res(let axWindows) = app.getIndividual(Ax.windowsWithoutFilteringAttr) else { return .timeout }
            var result: [(nativeWindowId: UInt32?, dump: [String: Json])] = []
            var enumeratedIds: Set<UInt32> = []
            for ax in axWindows ?? [] {
                try job.checkCancellation()
                switch ax.containingNativeWindowId() {
                    case .res(let id?):
                        enumeratedIds.insert(id)
                        result.append((id, dumpWindow(id, ax)))
                    case .res(nil):
                        let failure: [String: Json] = ["Aero.debug.windowIdFailed": .string("The AX window doesn't have window id. AeroSpacer ignores such AX windows")]
                        result.append((nil, dumpWindow(nil, ax) + failure))
                    case .timeout:
                        result.append((nil, dumpWindow(nil, ax) + ["Aero.debug.windowIdFailed": .string("timeout")]))
                }
            }
            // Registered windows that are not enumerated in kAXWindowsAttribute (e.g. windows on inactive macOS Spaces)
            for (id, window) in windows.threadGuarded.sorted(by: { $0.key < $1.key }) where !enumeratedIds.contains(id) {
                try job.checkCancellation()
                result.append((id, dumpWindow(id, window.ax) + ["Aero.debug.absentInAxWindowsAttr": .bool(true)]))
            }
            return .res(result)
        } ?? .res([])
    }

    func dumpAppAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await thread?.runInLoop(cm) { [axApp] job in
            dumpAxRecursive(axApp.threadGuarded, .app)
        } ?? [:]
    }

    func getAxTitle(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.titleAttr).valueOrNil()
        }
    }

    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.isFullscreenAttr).valueOrNil()
        }
    }

    func isMacosNativeMinimized(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.minimizedAttr).valueOrNil()
        }
    }

    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            let (isFullscreen, isMinimized) = window.getMultiple(Ax.isFullscreenAttr, Ax.minimizedAttr, stopOnError: false)
            if isFullscreen.valueOrNil() == true { return .nativeFullscreen }
            if isMinimized.valueOrNil() == true { return .nativeMinimized }
            return .normal
        }
    }

    @MainActor func getWindowLevel(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await AppBundle::getWindowLevel(forNativeId: nativeWindowId, cm)
    }

    @MainActor static func refreshAllAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
    ) async throws -> [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] {
        for app in MacApp.allAppsMap.values { // gc dead apps
            try checkCancellation(.cancellable)
            if app.nsApp.isTerminated {
                await app.destroy()
            }
        }
        return try await withThrowingTaskGroup(
            of: (MainActorRef<MacApp>, ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>).self,
            returning: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>].self,
        ) { group in
            @MainActor func refreshTheApp(_ app: MacApp) {
                group.addTask { @Sendable @MainActor in
                    return (MainActorRef.init(app), try await app.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId, .cancellable))
                }
            }
            // Register new apps
            for nsApp in NSWorkspace.shared.runningApplications {
                try checkCancellation(.cancellable)
                if nsApp.activationPolicy == .regular, let app = try await MacApp.getOrRegister(nsApp) {
                    refreshTheApp(app)
                }
            }
            for app in MacApp.allAppsMap.values {
                try checkCancellation(.cancellable)
                // "About this Mac" window, TouchID, and a lot of other utility windows
                // We don't monitor them actively as we do for regular apps, but if a window of one of those utility
                // apps got focused it will end up in allAppsMap
                if app.nsApp.activationPolicy != .regular {
                    refreshTheApp(app)
                }
            }
            var result: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] = [:]
            for try await (macAppRef, windowIds) in group {
                result[macAppRef.value] = windowIds
            }
            return result
        }
    }

    @MainActor private func refreshAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
        _ cm: CancellationMode,
    ) async throws -> ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]> {
        if !experimentalNativeTabs { return try await _refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId, cm) }
        // NativeTabTracker compares the previous refresh with the current one. Overlapping refreshes would confuse it
        while let wip = refreshWip {
            try await wip.await(cm)
        }
        let latch = AwaitableOneTimeBroadcastLatch()
        refreshWip = latch
        defer {
            refreshWip = nil
            await latch.signalToAll()
        }
        return try await _refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId, cm)
    }

    @MainActor private func _refreshAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
        _ cm: CancellationMode,
    ) async throws -> ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]> {
        if nsApp.isTerminated {
            await destroy()
            return .res([:])
        }
        guard let thread else { return .res([:]) }
        // #lockscreen
        // Second line of defence against lock screen. See the first line of defence: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        let isScreenLocked = frontmostAppBundleId == lockScreenAppBundleId
        let prunedWindowIds = untrackedWindowIds
        let previousTracker = nativeTabs
        let refreshed: ResOrTimeout<AxRefreshResult> = try await thread.runInLoop(cm) { [nsApp, windows, axApp, tabBars] job in
            try job.checkCancellation()
            let axWindows: [WindowIdAndAxUiElement]
            switch axApp.threadGuarded.getIndividual(Ax.windowsAttr) {
                case .res(let it): axWindows = it ?? []
                case .timeout: return .timeout
            }
            var aliveOrInvisible = windows.threadGuarded.filter { !prunedWindowIds.contains($0.key) }
            var localTabBars = tabBars.threadGuarded
            if !isScreenLocked {
                aliveOrInvisible = try aliveOrInvisible.filter {
                    try job.checkCancellation()
                    return switch $0.value.ax.containingNativeWindowId() {
                        case .res(_?), .timeout: true
                        case .res(nil): false
                    }
                }
            }

            var listedWindowIds: Set<UInt32> = []
            var unregisteredWindowIds: Set<UInt32> = []
            for (id, window) in axWindows {
                try job.checkCancellation()
                if try aliveOrInvisible.getOrRegisterAxWindow(windowId: id, window, nsApp, job) != nil {
                    listedWindowIds.insert(id)
                } else {
                    unregisteredWindowIds.insert(id)
                }
            }

            let result: AxRefreshResult
            if experimentalNativeTabs && !isScreenLocked {
                switch try readNativeTabSnapshot(
                    windows: aliveOrInvisible,
                    listedWindowIds: listedWindowIds,
                    unregisteredWindowIds: unregisteredWindowIds,
                    previousTracker: previousTracker,
                    tabBars: &localTabBars,
                    job,
                ) {
                    case .timeout: return .timeout
                    case .res(let snapshot): result = .nativeTabs(snapshot)
                }
                try job.checkCancellation()
            } else {
                result = .plain(aliveOrInvisible.keys.associate { !experimentalNativeTabs || listedWindowIds.contains($0) ? .alive : .invisible })
            }

            windows.threadGuarded = aliveOrInvisible
            tabBars.threadGuarded = localTabBars
            return .res(result)
        }
        if experimentalNativeTabs { try checkCancellation(cm) } // Don't update NativeTabTracker
        guard case .res(let axResult) = refreshed else { return .timeout }
        untrackedWindowIds.subtract(prunedWindowIds)

        let lifeStatuses: [UInt32: WindowLifeStatus]
        let takeovers: [(from: UInt32, to: UInt32)]
        switch axResult {
            case .plain(let statuses):
                lifeStatuses = statuses
                takeovers = []
            case .nativeTabs(let snapshot):
                (lifeStatuses, takeovers) = nativeTabs.update(snapshot) {
                    NSWindow.windowNumbers(options: [.allApplications, .allSpaces])?.map(\.uint32Value).toSet()
                }
                untrackedWindowIds.formUnion(snapshot.aliveWindowIds.subtracting(lifeStatuses.keys))
        }
        windowsCount = lifeStatuses.count

        if !takeovers.isEmpty {
            if let node = applyTabTakeovers(takeovers, to: &windowIdMapping, focusedWindowId: globalFocus.windowOrNil?.windowId) {
                _ = Window.get(byId: node)?.focusWindow()
            }
        }

        var aliveOrInvisibleMap: [OpaqueWindowId: WindowLifeStatus] = [:]
        for (id, lifeStatus) in lifeStatuses {
            aliveOrInvisibleMap[getOrRegisterOpaqueWindowId(id)] = lifeStatus
        }
        for windowId in setFrameJobs.keys {
            if !aliveOrInvisibleMap.keys.contains(windowId) {
                setFrameJobs.removeValue(forKey: windowId)?.cancel()
            }
        }
        windowIdMapping.removeAll { windowId, _ in
            aliveOrInvisibleMap[windowId] == nil && MacWindow.allWindowsMap[windowId] == nil && !isInClosedWindowsCache(windowId)
        }
        return .res(aliveOrInvisibleMap)
    }

    private func destroy() async {
        _ = await Task.startUnstructured { @MainActor [pid] in _ = MacApp.allAppsMap.removeValue(forKey: pid) }.result
        for (_, job) in setFrameJobs {
            job.cancel()
        }
        setFrameJobs = [:]
        thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in CFRunLoopStop(CFRunLoopGetCurrent()) }
        thread = nil // Disallow all future job submissions
    }

    private func withWindow<T>(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> T?,
    ) async throws -> T? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await thread?.runInLoop(cm) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return nil }
            return try body(window.ax, job)
        }
    }

    private func withWindowAsync(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        onComplete: (@Sendable () -> ())? = nil,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> (),
    ) -> RunLoopJob {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return .cancelled }
        return thread?.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            defer { onComplete?() }
            guard let window = windows.threadGuarded[nativeWindowId] else { return }
            try? body(window.ax, job)
        } ?? .cancelled
    }
}

private final class AxWindow {
    let windowId: UInt32
    let ax: AXUIElement
    // periphery:ignore
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(windowId: UInt32, _ ax: AXUIElement, _ axSubscriptions: [AxSubscription]) {
        self.windowId = windowId
        self.ax = ax
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    static func new(windowId: UInt32, _ ax: AXUIElement, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> AxWindow? {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        return switch try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers) {
            case .success(let subscriptions): AxWindow(windowId: windowId, ax, subscriptions)
            case .failure: nil
        }
    }
}

private struct AxTabBars {
    private var nextId = 1
    private var tabBars = BiDictionary<Int, AXUIElement>()

    subscript(id: Int) -> AXUIElement? { tabBars.forward[id] }

    mutating func id(for tabBar: AXUIElement) -> Int {
        if let id = tabBars.backward[tabBar] { return id }
        defer { nextId += 1 }
        tabBars.put(nextId, tabBar)
        return nextId
    }

    mutating func retain(_ ids: Set<Int>) {
        tabBars.removeAll { id, _ in !ids.contains(id) }
    }
}

private enum AxRefreshResult: Sendable {
    case plain([UInt32: WindowLifeStatus])
    case nativeTabs(NativeTabSnapshot)
}

private func readNativeTabSnapshot(
    windows: [UInt32: AxWindow],
    listedWindowIds: Set<UInt32>,
    unregisteredWindowIds: Set<UInt32>,
    previousTracker: NativeTabTracker,
    tabBars: inout AxTabBars,
    _ job: RunLoopJob,
) throws -> ResOrTimeout<NativeTabSnapshot> {
    let aliveWindowIds = windows.keys.toSet()
    tabBars.retain(previousTracker.tabGroups.keys.toSet())

    var statuses: [Int: TabBarStatus] = [:]
    for (id, group) in previousTracker.tabGroups {
        guard let tabBar = tabBars[id] else { continue }
        try job.checkCancellation()
        switch tabBar.containingNativeWindowId() {
            case .timeout: return .timeout
            case .res(let host?) where host == group.host || listedWindowIds.contains(host):
                try job.checkCancellation()
                switch tabBar.getIndividual(Ax.tabsAttr) {
                    case .timeout: return .timeout
                    case .res(let tabs): statuses[id] = .hosted(host: host, tabCount: tabs?.count ?? group.tabCount)
                }
            case .res(let host?):
                if unregisteredWindowIds.contains(host) { statuses[id] = .hostedByUnregisteredWindow }
            case .res(nil):
                try job.checkCancellation()
                switch tabBar.getIndividual(Ax.tabsAttr) {
                    case .timeout: return .timeout
                    case .res(let tabs?) where tabs.count >= 2:
                        // Finder detaches the tab bar from its host for a moment during a tab switch while keeping its tabs
                        break
                    case .res:
                        try job.checkCancellation()
                        let isHostClosed: Bool
                        switch windows[group.host]?.ax.containingNativeWindowId() {
                            case .timeout: return .timeout
                            case .res(_?): isHostClosed = false
                            case .res(nil), nil: isHostClosed = true
                        }
                        statuses[id] = .dissolved(isHostClosed: isHostClosed)
                }
        }
    }

    var (windowIds, activeTabBars) = previousTracker.windowsToSearchForTabBars(
        aliveWindowIds: aliveWindowIds,
        listedWindowIds: listedWindowIds,
        tabBarStatuses: statuses,
    )
    var discovered: [UInt32: (tabBarId: Int, tabCount: Int)] = [:]
    for id in windowIds {
        guard let window = windows[id]?.ax else { continue }
        switch try findTabBar(of: window, job) {
            case .timeout: return .timeout
            case .res(nil): continue
            case .res(let (tabBar, tabCount)?):
                let tabBarId = tabBars.id(for: tabBar.cast)
                if activeTabBars.insert(tabBarId).inserted {
                    discovered[id] = (tabBarId, tabCount)
                }
        }
    }
    return .res(NativeTabSnapshot(
        aliveWindowIds: aliveWindowIds,
        listedWindowIds: listedWindowIds,
        tabBarStatuses: statuses,
        discoveredTabBars: discovered,
    ))
}

func findTabBar(of window: any AxUiElementMock, _ job: RunLoopJob) throws -> ResOrTimeout<(any AxUiElementMock, Int)?> {
    try job.checkCancellation()
    guard case .res(let subrole) = window.getIndividual(Ax.subroleAttr) else { return .timeout }
    guard subrole == kAXStandardWindowSubrole else { return .res(nil) }
    try job.checkCancellation()
    guard case .res(let children) = window.getIndividual(Ax.childrenAttr) else { return .timeout }
    for child in children ?? [] {
        try job.checkCancellation()
        guard case .res(let role) = child.getIndividual(Ax.roleAttr) else { return .timeout }
        guard role == kAXTabGroupRole else { continue }
        try job.checkCancellation()
        guard case .res(let tabs) = child.getIndividual(Ax.tabsAttr) else { return .timeout }
        if let tabs, tabs.count >= 2 { return .res((child, tabs.count)) }
    }
    return .res(nil)
}

extension [UInt32: AxWindow] {
    @discardableResult fileprivate mutating func getOrRegisterAxWindow(
        windowId id: UInt32,
        _ axWindow: AXUIElement,
        _ nsApp: NSRunningApplication,
        _ job: RunLoopJob,
    ) throws -> AxWindow? {
        if let existing = self[id] { return existing }
        // Delay new window detection if mouse is down
        // It helps with apps that allow dragging their tabs out to create new windows
        // https://github.com/nikitabobko/AeroSpace/issues/1001
        if isLeftMouseButtonDown { return nil }

        if let window = try AxWindow.new(windowId: id, axWindow, nsApp, job) {
            self[id] = window
            return window
        } else {
            return nil
        }
    }
}

private func getAxRect(window: AXUIElement) -> Rect? {
    let (topLeftCorner, size) = window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr, stopOnError: true)
    guard let topLeftCorner = topLeftCorner.valueOrNil(), let size = size.valueOrNil() else { return nil }
    return Rect(topLeftX: topLeftCorner.x, topLeftY: topLeftCorner.y, width: size.width, height: size.height)
}

private let spanFixCooldown = SpanFixCooldown()

private func setFrame(_ window: AXUIElement, _ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?, _ job: RunLoopJob) throws {
    // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
    //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
    if let size { window.set(Ax.sizeAttr, size) }
    try job.checkCancellation()
    if let topLeft { window.set(Ax.topLeftCornerAttr, topLeft) } else { return }
    try job.checkCancellation()
    if let size { window.set(Ax.sizeAttr, size) }
    try job.checkCancellation()
    if let topLeft, let size { try unstickSpanningWindow(window, windowId, topLeft, size, job) }
}

/// macOS ignores shrinking a window that already spans onto another display.
/// Slide it back so it no longer spans, resize it, then move it into place
private func unstickSpanningWindow(_ window: AXUIElement, _ windowId: OpaqueWindowId, _ topLeft: Point, _ size: CGSize, _ job: RunLoopJob) throws {
    // The common cases go first to save an AX request
    if !hasMultipleDisplays() || spanFixCooldown.isActive(windowId, now: .now) { return }
    guard let actual = window.getIndividual(Ax.sizeAttr).valueOrNil(),
          actual.isNoticeablyBigger(than: size),
          spansMultipleDisplays(topLeft, actual)
    else { return }
    try job.checkCancellation()

    // Don't check for cancellation until the window is back in place
    let dx = max(0, actual.width - size.width)
    let dy = max(0, actual.height - size.height)
    window.set(Ax.topLeftCornerAttr, Point(x: topLeft.x - dx, y: topLeft.y - dy))
    window.set(Ax.sizeAttr, size)
    window.set(Ax.topLeftCornerAttr, topLeft)

    if window.getIndividual(Ax.sizeAttr).valueOrNil()?.isNoticeablyBigger(than: size) == true {
        spanFixCooldown.start(windowId, now: .now)
    }
}

private func hasMultipleDisplays() -> Bool {
    var count: UInt32 = 0
    return unsafe CGGetActiveDisplayList(0, nil, &count) == .success && count > 1
}

private func spansMultipleDisplays(_ topLeft: Point, _ size: CGSize) -> Bool {
    let rect = CGRect(x: topLeft.x, y: topLeft.y, width: size.width, height: size.height).insetBy(dx: 1, dy: 1)
    var count: UInt32 = 0
    return unsafe CGGetDisplaysWithRect(rect, 0, nil, &count) == .success && count > 1
}

// Some undocumented magic
// References: https://github.com/koekeishiya/yabai/commit/3fe4c77b001e1a4f613c26f01ea68c0f09327f3a
//             https://github.com/rxhanson/Rectangle/pull/285
private func disableAnimations<T>(app: AXUIElement, _ job: RunLoopJob, _ body: () throws -> T) throws -> T {
    let wasEnabled = app.getIndividual(Ax.enhancedUserInterfaceAttr).valueOrNil() == true
    if wasEnabled {
        app.set(Ax.enhancedUserInterfaceAttr, false)
    }
    defer {
        if wasEnabled {
            app.set(Ax.enhancedUserInterfaceAttr, true)
        }
    }
    try job.checkCancellation()
    return try body()
}

private func activateApp(_ nsApp: NSRunningApplication) {
    if #available(macOS 14, *) {
        nsApp.activate()
    } else {
        // Deprecated since #macos14
        nsApp.activate(options: .activateIgnoringOtherApps)
    }
}

func shouldUseFastNativeFocus(
    screensHaveSeparateSpaces: Bool,
    isMultiMonitor: Bool,
    windowsCount: Int,
    isLastFocusedWindow: Bool,
) -> Bool {
    guard !screensHaveSeparateSpaces || !isMultiMonitor else { return false }
    if windowsCount == 1 { return true }
    return !isMultiMonitor && isLastFocusedWindow
}

func shouldArmNativeFocusReboundGuard(
    isMultiMonitor: Bool,
    windowsCount: Int,
) -> Bool {
    isMultiMonitor && windowsCount != 1
}

func performPublicNativeFocus(
    job: RunLoopJob,
    setMain: () -> (),
    setFocused: () -> (),
    raise: () -> (),
    activate: () -> (),
) throws {
    try job.checkCancellation()
    setMain()
    // AX calls can block while another focus request cancels this job.
    try job.checkCancellation()
    setFocused()
    try job.checkCancellation()
    raise()
    try job.checkCancellation()
    activate()
}
