@testable import AppBundle
import CoreGraphics
import Testing

@Suite struct SpanFixCooldownTest {
    @Test func testCooldown() {
        let cooldown = SpanFixCooldown()
        let now = ContinuousClock.now
        assertFalse(cooldown.isActive(1, now: now))

        cooldown.start(1, now: now)
        assertTrue(cooldown.isActive(1, now: now))
        assertTrue(cooldown.isActive(1, now: now + .seconds(4)))
        assertFalse(cooldown.isActive(1, now: now + .seconds(5)))
        assertFalse(cooldown.isActive(2, now: now)) // Other windows aren't affected
    }

    @Test func testIsNoticeablyBigger() {
        let requested = CGSize(width: 1000, height: 500)
        assertFalse(requested.isNoticeablyBigger(than: requested))
        assertFalse(CGSize(width: 1001, height: 501).isNoticeablyBigger(than: requested)) // Rounding
        assertFalse(CGSize(width: 900, height: 400).isNoticeablyBigger(than: requested))
        assertTrue(CGSize(width: 1183, height: 500).isNoticeablyBigger(than: requested))
        assertTrue(CGSize(width: 900, height: 600).isNoticeablyBigger(than: requested))
    }
}
