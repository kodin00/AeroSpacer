@testable import AppBundle
import AppKit
import Common
import Testing

// The test monitor is 1920x1080
@MainActor
@Suite(.serializedGlobally)
struct AccordionPaddingTest {
    let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.getOrCreate(byName: name)
    }

    @Test func testPercentIsRelativeToTheContainer() async throws {
        config.accordionPadding = .percent(10)
        let root = workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let accordion = TilingContainer(parent: root, adaptiveWeight: 1, .h, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 2, parent: accordion)
        let last = TestWindow.new(id: 3, parent: accordion)

        try await workspace.layoutWorkspace()
        let containerWidth = try #require(accordion.lastAppliedLayoutPhysicalRect).width
        assertEquals(containerWidth, 960)
        assertEquals(first.lastAppliedLayoutPhysicalRect?.width, 960 - 96)
        assertEquals(last.lastAppliedLayoutPhysicalRect?.width, 960 - 96)
    }

    @Test func testMaxPercentKeepsWindowsVisible() async throws {
        config.accordionPadding = .percent(AccordionPadding.percentRange.upperBound)
        for (orientation, dimension) in [(Orientation.h, 1920.0), (.v, 1079.0)] {
            let root = workspace.rootTilingContainer
            root.layout = .accordion
            root.changeOrientation(orientation)
            root.children.forEach { $0.unbindFromParent() }
            let windows = (1 ... 5).map { TestWindow.new(id: OpaqueWindowId($0), parent: root) }
            windows[2].markAsMostRecentChild()

            try await workspace.layoutWorkspace()
            for window in windows {
                let rect = try #require(window.lastAppliedLayoutPhysicalRect)
                #expect(rect.getDimension(orientation) >= dimension * 0.19)
            }
        }
    }
}
