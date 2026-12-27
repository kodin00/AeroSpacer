import Common

extension Workspace {
    @MainActor
    func prepareTilingWindowInsertion() -> BindingData {
        guard let (parent, index) = mostRecentWindowRecursive?.nearestAliveTilingParent() else {
            return BindingData(parent: rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: config.defaultWindowsInsertionPoint.index(relativeTo: index))
    }
}

extension WindowsInsertionPoint {
    fileprivate func index(relativeTo mruIndex: Int) -> Int {
        switch self {
            case .afterTheMruWindow: mruIndex + 1
            case .beforeTheMruWindow: mruIndex
        }
    }
}
