import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SwiftUI quits the app after its last window is closed, if MenuBarExtra has 'isInserted'.
    /// Our windows are only auxiliary: SecureInputPanel, VolumePanel, the config errors window
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
