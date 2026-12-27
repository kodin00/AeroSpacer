import Common

@MainActor private var lastKnownNativeFocusedWindowId: OpaqueWindowId? = nil

func applyFocusCacheObservation(
    decision: NativeFocusObservationDecision,
    adopt: () -> (),
    reassert: (OpaqueWindowId) -> (),
) {
    switch decision {
        case .adoptNormally:
            adopt()
        case .suppressAndReassert(let targetWindowId):
            reassert(targetWindowId)
        case .suppressOnly:
            break
    }
}

/// Remember the native focus without following it
@MainActor func setLastKnownNativeFocusedWindow(_ windowId: OpaqueWindowId) {
    lastKnownNativeFocusedWindowId = windowId
}

/// The data should flow (from nativeFocused to focused) and
///                      (from nativeFocused to lastKnownNativeFocusedWindowId)
/// Alternative names: takeFocusFromMacOs, syncFocusFromMacOs
@MainActor func updateFocusCache(_ nativeFocused: Window?) {
    if nativeFocused?.parent is MacosPopupWindowsContainer {
        return
    }
    let decision = NativeFocusReboundGuard.shared.observeNativeFocus(
        nativeFocusedWindowId: nativeFocused?.windowId,
        nativeFocusedPid: nativeFocused?.app.pid,
        lastKnownNativeFocusedWindowId: lastKnownNativeFocusedWindowId,
        globalFocusedWindowId: globalFocus.windowOrNil?.windowId,
        isTargetWindowAliveAndVisible: NativeFocusReboundGuard.isTargetWindowAliveAndVisible,
        isMouseButtonDown: NativeFocusReboundGuard.isAnyMouseButtonDown,
        isInitialFocusInFlight: MacApp.isInitialFocusJobInFlight,
        isNativeFocusOnTargetWorkspace: nativeFocused?.visualWorkspace == globalFocus.workspace,
    )
    applyFocusCacheObservation(
        decision: decision,
        adopt: {
            if nativeFocused?.windowId != lastKnownNativeFocusedWindowId {
                // macOS hands focus to applications on its own: notification banners, background apps,
                // apps finishing their launch. Following that focus blindly calls focusWindow(), which
                // makes the window's workspace visible on its monitor, i.e. the visible workspace
                // switches under the user while they are working somewhere else.
                //
                // With `reveal-workspace-on-passive-focus = false`, a passive trigger no longer reveals
                // an invisible workspace. Instead the native focus is pulled back to the window AeroSpace
                // has focused. Otherwise, the user would type into a window they cannot see.
                let wouldYankTheScreen = !config.revealWorkspaceOnPassiveFocus
                    && !(refreshSessionEvent?.isExplicitUserTrigger ?? false)
                    && nativeFocused?.visualWorkspace.map { !$0.isVisible } == true
                if wouldYankTheScreen, let focusToRestore = globalFocus.windowOrNil {
                    focusToRestore.nativeFocus()
                } else {
                    _ = nativeFocused?.focusWindow()
                }
                lastKnownNativeFocusedWindowId = nativeFocused?.windowId
            }
            (nativeFocused?.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused?.windowId
        },
        reassert: { targetWindowId in
            Window.get(byId: targetWindowId)?.macAppUnsafe.reassertWindowFocus(targetWindowId)
        },
    )
}
