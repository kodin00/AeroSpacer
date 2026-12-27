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
                followNativeFocus(nativeFocused)
                lastKnownNativeFocusedWindowId = nativeFocused?.windowId
            }
            (nativeFocused?.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused?.windowId
        },
        reassert: { targetWindowId in
            Window.get(byId: targetWindowId)?.macAppUnsafe.reassertWindowFocus(targetWindowId)
        },
    )
}
