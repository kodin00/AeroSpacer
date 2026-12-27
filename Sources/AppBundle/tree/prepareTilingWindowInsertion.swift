import Common

extension Workspace {
    /// May create a container. The caller must bind the new window before normalization runs
    @MainActor
    func prepareTilingWindowInsertion(autoTile: Bool) -> BindingData {
        if autoTile, let split = prepareAutoTilingSplit() { return split }
        guard let (parent, index) = mostRecentWindowRecursive?.nearestAliveTilingParent() else {
            return BindingData(parent: rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: config.defaultWindowsInsertionPoint.index(relativeTo: index))
    }

    /// Split the most recent tile to make room for one more window.
    /// `nil` if auto tiling is disabled, or if there is nothing to split (the window is going to be the first or
    /// the second visible window in the container).
    /// May create a container. The caller must bind the new window before normalization runs
    @MainActor
    func prepareAutoTilingSplit() -> BindingData? {
        guard config.enableAutoTiling && config.workspaceLayout[name] == nil else { return nil }
        // The root might have inherited the orientation of a collapsed stack ([A | B/C] -> close A -> close C).
        // The second window must go next to the first one in the default orientation, the same as in a fresh workspace
        let root = rootTilingContainer
        if root.layout == .tiles && root.children.singleOrNil() is Window {
            root.changeOrientation(defaultRootContainerOrientation)
        }
        // If a floating window is focused, split the most recent tile instead of adding one more sibling to the root
        let mruWindow = mostRecentWindowRecursive?.takeIf { $0.parent is TilingContainer } ?? root.mostRecentWindowRecursive
        guard let mruWindow, mruWindow.lifeStatus.isInhabited,
              let (parent, index) = mruWindow.nearestAliveTilingParent(),
              parent.layout == .tiles && parent.inhabitedChildren.count >= 2
        else { return nil }
        // Split the tile along its longer side: wide tiles are split side by side, tall tiles are stacked.
        // If the tile has never been laid out, alternate the orientation
        let orientation: Orientation = mruWindow.lastAppliedLayoutPhysicalRect.map { $0.width >= $0.height ? .h : .v }
            ?? parent.orientation.opposite
        return parent.children[index].prepareSplit(orientation, insertionPoint: config.defaultWindowsInsertionPoint)
    }
}

extension TreeNode {
    /// Make room for one more window next to this tile. The tile gives up half of its space, the other tiles aren't
    /// affected. `nil` if the node isn't a tile of an alive `tiles` container.
    /// May create a container. The caller must bind the new window before normalization runs
    @MainActor
    fileprivate func prepareSplit(_ orientation: Orientation, insertionPoint: WindowsInsertionPoint) -> BindingData? {
        guard let parent = parent as? TilingContainer, parent.lifeStatus == .alive, parent.layout == .tiles,
              let index = ownIndex(in: .all)
        else { return nil }
        if parent.orientation == orientation {
            // A nested container of the same orientation is pointless. Share the space of the tile with a new sibling
            let weight = getWeight(orientation) / 2
            setWeight(orientation, weight)
            return BindingData(parent: parent, adaptiveWeight: weight, index: insertionPoint.index(relativeTo: index))
        }
        let previousBinding = unbindFromParent()
        let split = TilingContainer(
            parent: parent,
            adaptiveWeight: previousBinding.adaptiveWeight,
            orientation,
            .tiles,
            index: previousBinding.index,
        )
        bind(to: split, adaptiveWeight: 1, index: 0)
        return BindingData(parent: split, adaptiveWeight: 1, index: insertionPoint.index(relativeTo: 0))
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
