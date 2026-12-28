@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct CloseTabGroupTest {
    private let rect = Rect(topLeftX: 100, topLeftY: 50, width: 800, height: 600)
    private let otherRect = Rect(topLeftX: 0, topLeftY: 0, width: 800, height: 600)

    @Test func testCloseAllTabs() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [4: otherRect])
        assertEquals(await app.close(tabCount: 3), true)
        assertEquals(app.pressed, [1, 2, 3])
        assertEquals(app.listed.keys.toSet(), [4])
    }

    @Test func testNextTabIsListedWithDelay() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [:])
        app.delayInPolls = 5
        assertEquals(await app.close(tabCount: 3), true)
        assertEquals(app.pressed, [1, 2, 3])
    }

    @Test func testHeightChangesWhenTabBarDisappears() async {
        let app = FakeTabbedApp(tabs: [1, 2], rect, otherWindows: [:])
        app.rectWithoutTabBar = Rect(topLeftX: 100, topLeftY: 50, width: 800, height: 572)
        assertEquals(await app.close(tabCount: 2), true)
        assertEquals(app.pressed, [1, 2])
    }

    @Test func testAppAsksToSaveChanges() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [:])
        app.unsaved = [2]
        assertEquals(await app.close(tabCount: 3), false)
        assertEquals(app.pressed, [1, 2])
        assertEquals(app.listed.keys.toSet(), [2])
    }

    @Test func testAppClosesTheWholeWindowAtOnce() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [4: otherRect])
        app.isWholeWindowClosedAtOnce = true
        assertEquals(await app.close(tabCount: 3), true)
        assertEquals(app.pressed, [1])
    }

    /// E.g. Xcode opens the welcome window when the last project is closed
    @Test func testDontCloseUnrelatedNewWindow() async {
        let app = FakeTabbedApp(tabs: [1, 2], rect, otherWindows: [:])
        app.isWholeWindowClosedAtOnce = true
        app.windowOpenedAfterClose = (10, otherRect)
        assertEquals(await app.close(tabCount: 2), true)
        assertEquals(app.pressed, [1])
        assertEquals(app.listed.keys.toSet(), [10])
    }

    @Test func testDontGuessIfSeveralWindowsAppear() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [:])
        app.windowOpenedAfterClose = (10, rect)
        assertEquals(await app.close(tabCount: 3), false)
        assertEquals(app.pressed, [1])
    }

    @Test func testDontCloseMoreWindowsThanTabs() async {
        let app = FakeTabbedApp(tabs: [1, 2, 3], rect, otherWindows: [:])
        assertEquals(await app.close(tabCount: 2), true)
        assertEquals(app.pressed, [1, 2])
    }

    @Test func testAppDoesntRespond() async {
        let app = FakeTabbedApp(tabs: [1, 2], rect, otherWindows: [:])
        app.isResponding = false
        assertEquals(await app.close(tabCount: 2), false)
        assertEquals(app.pressed, [])
    }
}

@MainActor
private final class FakeTabbedApp {
    private var tabs: [UInt32]
    private(set) var listed: [UInt32: Rect]
    private(set) var pressed: [UInt32] = []
    var unsaved: Set<UInt32> = []
    var delayInPolls = 0
    var rectWithoutTabBar: Rect
    var isWholeWindowClosedAtOnce = false
    var windowOpenedAfterClose: (UInt32, Rect)? = nil
    var isResponding = true
    private let rect: Rect
    private var scheduled: (polls: Int, action: () -> ())? = nil

    init(tabs: [UInt32], _ rect: Rect, otherWindows: [UInt32: Rect]) {
        self.tabs = tabs
        self.rect = rect
        self.rectWithoutTabBar = rect
        listed = otherWindows
        listed[tabs[0]] = rect
    }

    func close(tabCount: Int) async -> Bool {
        await closeTabGroup(frontmostTab: tabs[0], tabCount: tabCount, TabGroupAx(
            getListedWindowIds: { self.isResponding ? self.listed.keys.toSet() : nil },
            getRect: { self.listed[$0] },
            pressCloseButton: { self.press($0) },
            sleep: {
                guard let scheduled = self.scheduled else { return }
                self.scheduled = scheduled.polls > 1 ? (scheduled.polls - 1, scheduled.action) : nil
                if self.scheduled == nil { scheduled.action() }
            },
        ))
    }

    private func press(_ id: UInt32) -> Bool {
        pressed.append(id)
        if unsaved.contains(id) { return true }
        listed[id] = nil
        tabs = isWholeWindowClosedAtOnce ? [] : tabs.filter { $0 != id }
        if let (id, rect) = windowOpenedAfterClose { listed[id] = rect }
        windowOpenedAfterClose = nil
        let showNextTab = {
            if let next = self.tabs.first { self.listed[next] = self.tabs.count > 1 ? self.rect : self.rectWithoutTabBar }
        }
        if delayInPolls > 0 { scheduled = (delayInPolls, showNextTab) } else { showNextTab() }
        return true
    }
}
