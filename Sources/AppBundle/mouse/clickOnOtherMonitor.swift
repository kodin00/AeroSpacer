enum ClickOnOtherMonitorAction: Equatable {
    case focusWindow(Window)
    /// The desktop was clicked
    case focusWorkspace
    /// Something that AeroSpacer doesn't manage was clicked. Leave the focus to macOS
    case refresh
}

/// - Parameter hitWindow: the window of the hit, if AeroSpacer manages it
@MainActor
func clickOnOtherMonitorAction(_ hit: AxHitTestResult, _ hitWindow: Window?, _ clickedWorkspace: Workspace) -> ClickOnOtherMonitorAction {
    switch hit {
        case .window:
            // Don't rely on the native focus to pick the clicked window up. The clicked app is often not frontmost yet at
            //  mouse up, and updateFocusCache ignores the window if it already was the last known native focused window
            if let hitWindow, hitWindow.nodeWorkspace === clickedWorkspace { .focusWindow(hitWindow) } else { .refresh }
        case .noWindow, .failed: .focusWorkspace
    }
}
