import AppKit
import Common
import os

/// Apps can refuse the requested size, e.g. because of the minimum size of the window. Don't move such windows back and forth on
/// every layout. Must be started only if the fix didn't help, otherwise the next shrink would be ignored for the whole cooldown
final class SpanFixCooldown: Sendable {
    private static let duration: Duration = .seconds(5)
    private let windowIdToEnd = OSAllocatedUnfairLock<[OpaqueWindowId: ContinuousClock.Instant]>(initialState: [:])

    func isActive(_ windowId: OpaqueWindowId, now: ContinuousClock.Instant) -> Bool {
        windowIdToEnd.withLock { $0[windowId].map { now < $0 } ?? false }
    }

    func start(_ windowId: OpaqueWindowId, now: ContinuousClock.Instant) {
        windowIdToEnd.withLock { windowIdToEnd in
            windowIdToEnd = windowIdToEnd.filter { now < $0.value }
            windowIdToEnd[windowId] = now + Self.duration
        }
    }
}

extension CGSize {
    /// Apps can round the size
    func isNoticeablyBigger(than other: CGSize) -> Bool { width > other.width + 1 || height > other.height + 1 }
}
