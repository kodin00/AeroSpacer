import AppKit
import Common

enum AxHitTestResult {
    case window(nativeWindowId: UInt32, pid: pid_t)
    /// The element under the point doesn't belong to a window that has an id. E.g. macOS menubar dropdown, or Finder's desktop
    case noWindow
    /// Nothing is known about the point. E.g. the app under the point doesn't respond
    case failed

    @MainActor var managedWindow: Window? {
        switch self {
            case .window(let nativeWindowId, let pid): Window.get(byNativeId: nativeWindowId, pid: pid)
            case .noWindow, .failed: nil
        }
    }
}

/// Finds the topmost window at the point, no matter if AeroSpacer manages it or not
@concurrent
nonisolated func axHitTest(_ location: Point) async -> AxHitTestResult {
    var element: AXUIElement?
    if unsafe AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(location.x), Float(location.y), &element) != .success {
        return .failed
    }
    guard let element else { return .failed }

    let window: AXUIElement
    switch element.getIndividual(Ax.parentWindowRecursive) {
        case .res(let parentWindow?): window = parentWindow
        case .timeout: return .failed
        case .res(nil):
            switch element.getIndividual(Ax.roleAttr) {
                case .res(kAXWindowRole): window = element
                case .res: return .noWindow
                case .timeout: return .failed
            }
    }

    switch window.containingNativeWindowId() {
        case .res(let nativeWindowId?):
            var pid: pid_t = 0
            return unsafe AXUIElementGetPid(window, &pid) == .success ? .window(nativeWindowId: nativeWindowId, pid: pid) : .failed
        case .res(nil): return .noWindow
        case .timeout: return .failed
    }
}
