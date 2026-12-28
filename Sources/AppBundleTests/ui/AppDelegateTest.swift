@testable import AppBundle
import AppKit
import Testing

@Suite @MainActor struct AppDelegateTest {
    @Test func closingTheLastWindowDoesNotQuitTheApp() {
        #expect(!AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared))
    }
}
