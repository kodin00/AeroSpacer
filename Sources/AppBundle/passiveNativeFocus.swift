import Common

/// The native focused window that AeroSpacer refused to follow, because its workspace is invisible.
/// See: reveal-workspace-on-passive-focus
private struct IgnoredNativeFocus {
    let windowId: OpaqueWindowId
    /// The window that was focused in AeroSpacer at that moment
    let focusedWindowId: OpaqueWindowId
    let isReturned: Bool
}

@MainActor private var ignoredNativeFocus: IgnoredNativeFocus? = nil

/// macOS hands focus to applications on its own: notification banners, background apps, apps finishing their launch.
/// Following that focus makes the window's workspace visible, i.e. the visible workspace switches under the user while
/// they are working somewhere else.
///
/// With `reveal-workspace-on-passive-focus = false`, such focus is returned to the window AeroSpacer has focused.
/// Otherwise, the user would type into a window they cannot see
@MainActor func followNativeFocus(_ nativeFocused: Window?) {
    ignoredNativeFocus = nil
    guard let nativeFocused else { return }
    guard !config.revealWorkspaceOnPassiveFocus,
          refreshSessionEvent?.canRevealNativeFocusedWorkspace != true,
          nativeFocused.visualWorkspace?.isVisible == false,
          let focused = globalFocus.windowOrNil // Otherwise, there is nothing to return the focus to
    else {
        _ = nativeFocused.focusWindow()
        return
    }
    // The model can be stale here. macOS might have moved the focus because the user has just closed, minimized or hidden
    // the focused window. Focusing the window would undo that, so if it's possible, leave it to returnIgnoredNativeFocus
    let isSafeToReturnNow = focused.app.pid != nativeFocused.app.pid && (focused.app as? MacApp)?.nsApp.isHidden != true
    if isSafeToReturnNow { focused.nativeFocus() }
    ignoredNativeFocus = IgnoredNativeFocus(
        windowId: nativeFocused.windowId,
        focusedWindowId: focused.windowId,
        isReturned: isSafeToReturnNow,
    )
}

/// Must be called when the model is up-to-date
@MainActor func returnIgnoredNativeFocus() {
    guard let ignored = ignoredNativeFocus else { return }
    ignoredNativeFocus = nil
    guard let nativeFocused = Window.get(byId: ignored.windowId) else { return }
    if nativeFocused.visualWorkspace?.isVisible == true {
        _ = nativeFocused.focusWindow()
        return
    }
    let focus = globalFocus
    let target = focus.windowOrNil.flatMap { $0.isHiddenOrMinimizedByMacos ? nil : $0 }
        ?? focus.workspace.rootTilingContainer.mostRecentWindowRecursive
        ?? focus.workspace.floatingWindowsContainer.mostRecentWindowRecursive
    if let target {
        if ignored.isReturned && target.windowId == ignored.focusedWindowId { return }
        _ = target.focusWindow()
        target.nativeFocus()
    } else if Window.get(byId: ignored.focusedWindowId)?.isHiddenOrMinimizedByMacos == true {
        // The user hid the last window of the workspace. There is nothing to return the focus to
        _ = nativeFocused.focusWindow()
    }
}

extension Window {
    fileprivate var isHiddenOrMinimizedByMacos: Bool {
        switch windowParentCases {
            case .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer: true
            case .tilingContainer, .floatingWindowsContainer, .macosFullscreenWindowsContainer, .macosPopupWindowsContainer, nil: false
        }
    }
}
