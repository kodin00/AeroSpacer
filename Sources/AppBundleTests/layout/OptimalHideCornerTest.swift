@testable import AppBundle
import Common
import CoreGraphics
import Testing

@Suite struct OptimalHideCornerTest {
    private let main = rect(0, 0, 1000, 1000)

    @Test func testSingleMonitor() {
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main]), .bottomRightCorner)
    }

    // A window parked in the bottom right corner would reach the other monitor
    @Test func testMonitorBelowRight() {
        let lowerRight = rect(1200, 1100, 500, 500)
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main, lowerRight]), .bottomLeftCorner)
    }

    @Test func testMonitorBelowLeft() {
        let lowerLeft = rect(-1200, 1100, 500, 500)
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main, lowerLeft]), .bottomRightCorner)
    }

    // Parked windows stick out downwards. They can't reach a monitor that is entirely above the corner
    @Test func testMonitorOnTheRightButAboveTheCorner() {
        let rightAbove = rect(1200, 0, 500, 500)
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main, rightAbove]), .bottomRightCorner)
    }

    @Test func testBothCornersReachOtherMonitors() {
        let lowerLeft = rect(-1200, 1100, 500, 500)
        let lowerRight = rect(1200, 1100, 500, 500)
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main, lowerLeft, lowerRight]), .bottomRightCorner)
    }

    // The most common setup: two monitors side by side, aligned at the top
    @Test func testAdjacentMonitors() {
        let right = rect(1000, 0, 1000, 1000)
        assertEquals(optimalHideCorner(monitorRect: main, allMonitorRects: [main, right]), .bottomLeftCorner)
        assertEquals(optimalHideCorner(monitorRect: right, allMonitorRects: [main, right]), .bottomRightCorner)
    }
}

private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Rect {
    Rect(topLeftX: x, topLeftY: y, width: width, height: height)
}
