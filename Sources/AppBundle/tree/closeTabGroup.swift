import Common

/// Accessibility requests that closeTabGroup needs. nil means that the app didn't answer
struct TabGroupAx {
    let getListedWindowIds: @MainActor () async -> Set<UInt32>? // AXWindows
    let getRect: @MainActor (UInt32) async -> Rect?
    let pressCloseButton: @MainActor (UInt32) async -> Bool
    let sleep: @MainActor () async -> ()
}

private let maxPollsWhileTabIsOpen = 40
private let maxPollsWithoutNextTab = 20

/// Pressing the close button via accessibility API closes only the frontmost native tab, and then the app shows the next
/// one. That's why the tabs are closed one by one.
///
/// AX doesn't tell which windows are behind background tabs. A window is considered to be the next tab only if it's the only
/// window that appeared in AXWindows since the previous tab was closed, and it's in the same place on the screen. It's
/// better to leave a tab open than to close an unrelated window.
///
/// - Returns: false if some tabs are still open. E.g. the app asks the user to save the changes
@MainActor
func closeTabGroup(frontmostTab: UInt32, tabCount: Int, _ ax: TabGroupAx) async -> Bool {
    var tab = frontmostTab
    for remainingTabs in (0 ..< tabCount).reversed() {
        guard let listedBefore = await ax.getListedWindowIds(),
              let rect = await ax.getRect(tab),
              await ax.pressCloseButton(tab)
        else { return false }
        switch await waitForNextTab(closedTab: tab, listedBefore: listedBefore, rect, isLastTab: remainingTabs == 0, ax) {
            case .nextTab(let next): tab = next
            case .noMoreTabs: return true
            case .stillOpen, .ambiguous: return false
        }
    }
    return true
}

private enum NextTab {
    case nextTab(UInt32)
    case noMoreTabs
    case stillOpen
    case ambiguous
}

@MainActor
private func waitForNextTab(
    closedTab: UInt32,
    listedBefore: Set<UInt32>,
    _ rect: Rect,
    isLastTab: Bool,
    _ ax: TabGroupAx,
) async -> NextTab {
    var result = NextTab.stillOpen
    var pollsWithoutNextTab = 0
    for _ in 0 ..< maxPollsWhileTabIsOpen {
        if let listed = await ax.getListedWindowIds(), !listed.contains(closedTab) {
            if isLastTab { return .noMoreTabs }
            var candidates: [UInt32] = []
            for id in listed.subtracting(listedBefore) where await ax.getRect(id)?.isSamePlaceOfTabGroup(rect) == true {
                candidates.append(id)
            }
            if let nextTab = candidates.singleOrNil() { return .nextTab(nextTab) }
            result = candidates.isEmpty ? .noMoreTabs : .ambiguous
            pollsWithoutNextTab += 1
            if pollsWithoutNextTab >= maxPollsWithoutNextTab { return result }
        }
        await ax.sleep()
    }
    return result
}

extension Rect {
    /// The height is ignored because some apps change it once the tab bar disappears
    fileprivate func isSamePlaceOfTabGroup(_ other: Rect) -> Bool {
        abs(topLeftX - other.topLeftX) <= 1 && abs(topLeftY - other.topLeftY) <= 1 && abs(width - other.width) <= 1
    }
}
