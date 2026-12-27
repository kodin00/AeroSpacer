import AppKit
import Common

/// Skeleton with real windows substituted for the placeholder slots
struct ResolvedLayoutSkeleton {
    let orientation: Orientation
    let children: [ResolvedLayoutNode]
    /// The number of children of every container in which some children have an explicit weight
    let weightedContainerSizes: [Int]
}

struct ResolvedLayoutNode {
    let kind: Kind
    let weight: CGFloat? // nil means "no explicit weight". Resolved siblings always get a concrete weight

    enum Kind {
        case window(Window)
        case container(Orientation, children: [ResolvedLayoutNode])
    }
}

/// What the current weights of the workspace were computed from. If it changes, the tree must be rebuilt even if the
/// shape matches the skeleton. A manual resize changes only the weights, that's why it survives.
private struct AppliedLayoutSkeleton: Equatable {
    // periphery:ignore - Used by the synthesized ==
    let skeleton: LayoutSkeleton
    /// Weights are pixels of the parent's axis. If the monitor geometry changes, they still belong to the old monitor
    let size: CGSize
    // periphery:ignore - Used by the synthesized ==
    /// Configured shares are distorted if a sibling appears or disappears
    let weightedContainerSizes: [Int]
}

private let appliedLayoutSkeletonKey = TreeNodeLocal<AppliedLayoutSkeleton>()

extension LayoutSkeleton {
    /// Substitute windows for the placeholder slots. Returns nil if there are less than two windows.
    ///
    /// Windows fill the slots in the order the slots appear in the skeleton (the tree order), so the resolved tree
    /// preserves the visual order of the windows. The assignment is therefore a fixed point: it doesn't depend on
    /// the tree it produces, and repeated passes don't fight each other. `others` swallows the remaining windows.
    @MainActor func resolve(windows: [Window]) -> ResolvedLayoutSkeleton? {
        var resolver = LayoutSkeletonResolver(windows: windows, unvisitedPlaceholders: root.placeholderCount)
        guard case .container(let orientation, let children)? = resolver.resolve(root)?.kind else { return nil }
        return ResolvedLayoutSkeleton(
            orientation: orientation,
            children: children,
            weightedContainerSizes: resolver.weightedContainerSizes,
        )
    }

    /// The window that the given placeholder slot receives for the given visual order of windows.
    /// Used by `promote` to find the current master (the window in slot `1`).
    @MainActor func windowInPlaceholder(_ number: Int, windows: [Window]) -> Window? {
        var resolver = LayoutSkeletonResolver(windows: windows, unvisitedPlaceholders: root.placeholderCount)
        _ = resolver.resolve(root)
        return resolver.placeholderToWindow[number]
    }
}

private struct LayoutSkeletonResolver {
    private var windows: ArraySlice<Window>
    private var unvisitedPlaceholders: Int
    private(set) var placeholderToWindow: [Int: Window] = [:]
    private(set) var weightedContainerSizes: [Int] = []

    init(windows: [Window], unvisitedPlaceholders: Int) {
        self.windows = windows[...]
        self.unvisitedPlaceholders = unvisitedPlaceholders
    }

    mutating func resolve(_ container: LayoutSkeleton.Container) -> ResolvedLayoutNode? {
        var kinds: [ResolvedLayoutNode.Kind] = []
        var weights: [CGFloat?] = []
        for child in container.children {
            switch child {
                case .placeholder(let number, let weight):
                    unvisitedPlaceholders -= 1
                    guard let window = windows.popFirst() else { continue }
                    kinds.append(.window(window))
                    weights.append(weight.map { CGFloat($0) })
                    placeholderToWindow[number] = window
                case .others(let weight):
                    // The windows that remain after every placeholder slot takes one window each
                    let others = windows.prefix(max(0, windows.count - unvisitedPlaceholders))
                    windows = windows.dropFirst(others.count)
                    kinds += others.map { .window($0) }
                    weights += others.map { _ in weight.map { CGFloat($0) / CGFloat(others.count) } }
                case .container(let container):
                    guard let node = resolve(container) else { continue }
                    kinds.append(node.kind)
                    weights.append(node.weight)
            }
        }
        let weight = container.weight.map { CGFloat($0) }
        switch kinds.count {
            case 0: return nil
            // Collapse containers with a single child. The child takes the container's weight: the child's own
            // weight refers to the collapsed axis and is dropped
            case 1: return ResolvedLayoutNode(kind: kinds[0], weight: weight)
            default:
                if weights.contains(where: { $0 != nil }) { weightedContainerSizes.append(kinds.count) }
                let children = zip(kinds, shareWeights(weights)).map { ResolvedLayoutNode(kind: $0.0, weight: $0.1) }
                return ResolvedLayoutNode(kind: .container(container.orientation, children: children), weight: weight)
        }
    }
}

/// Explicit weights are the shares of the parent's axis. The rest of the axis is split equally among the siblings
/// that don't have an explicit weight
private func shareWeights(_ weights: [CGFloat?]) -> [CGFloat] {
    let specifiedSum = weights.compactMap { $0 }.reduce(0, +)
    let unspecifiedCount = weights.count(where: { $0 == nil })
    if unspecifiedCount == 0 {
        // Every sibling has an explicit weight. Weights are relative, so normalize them to sum to 1:
        // layoutTiles adjusts the weights additively (equal delta per child), which would squash unequal
        // relative weights otherwise
        return weights.map { ($0 ?? 1) / specifiedSum }
    }
    let share = (1 - specifiedSum) / CGFloat(unspecifiedCount)
    return weights.map { $0 ?? share }
}

extension Workspace {
    /// Reshape the workspace into the requested skeleton. Idempotent: the tree is rebuilt only when the current shape
    /// doesn't match the skeleton, or when the weights are outdated. See: ``AppliedLayoutSkeleton``
    @MainActor func normalizeLayoutSkeleton(_ skeleton: LayoutSkeleton) {
        let root = rootTilingContainer
        guard root.layout == .tiles else { return }
        let windows = root.allInhabitedLeafWindowsRecursive
        if windows.isEmpty { return } // Maybe the screen is locked. The windows will be back
        guard let resolved = skeleton.resolve(windows: windows) else {
            cleanUserData(key: appliedLayoutSkeletonKey) // The next window needs the configured weights
            return
        }
        root.forceOrientation(resolved.orientation)
        let rect = workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        let applied = AppliedLayoutSkeleton(
            skeleton: skeleton,
            size: CGSize(width: rect.width, height: rect.height),
            weightedContainerSizes: resolved.weightedContainerSizes,
        )
        if root.matchesResolved(resolved.children) && getUserData(key: appliedLayoutSkeletonKey) == applied { return }
        root.rebuildResolved(resolved.children, in: applied.size)
        putUserData(key: appliedLayoutSkeletonKey, data: applied)
    }
}

extension TilingContainer {
    /// Tombstones aren't part of the skeleton, that's why they are ignored
    @MainActor fileprivate func matchesResolved(_ nodes: [ResolvedLayoutNode]) -> Bool {
        let children = inhabitedChildren
        return children.count == nodes.count && zip(children, nodes).allSatisfy { child, node in
            switch (child.tilingTreeNodeCasesOrDie().resolvedThroughMustBeFlattenedRecursive(), node.kind) {
                case (.window(let child), .window(let window)):
                    child == window
                case (.tilingContainer(let child), .container(let orientation, let nodes)):
                    child.layout == .tiles && child.orientation == orientation && child.matchesResolved(nodes)
                default: false
            }
        }
    }

    @MainActor fileprivate func rebuildResolved(_ nodes: [ResolvedLayoutNode], in size: CGSize) {
        // Binding marks the bound node as the most recent one. Remember the MRU order to restore it afterwards
        let workspaceMru = parent?.mostRecentWindowRecursive
        let leavesByMru = leavesRecursive { Array($0._mruChildren) }
        let leaves = leavesRecursive(\.children)
        for child in children {
            child.unbindFromParent()
        }
        bindResolved(nodes, in: size)
        // Tombstones (invisible windows, placeholders of macOS fullscreen windows) aren't part of the skeleton, but
        // they come back to life in place. Keep them next to their neighbors to preserve the visual order
        var previous: TreeNode? = nil
        for leaf in leaves {
            if !leaf.tilingTreeNodeCasesOrDie().isInhabited {
                let (parent, index): (NonLeafTreeNodeObject, Int) = if let previous {
                    (previous.parent.orDie(), previous.ownIndex(in: .all).orDie() + 1)
                } else {
                    (self, 0)
                }
                leaf.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index)
            }
            previous = leaf
        }
        for leaf in leavesByMru.reversed() {
            leaf.markAsMostRecentChild()
        }
        workspaceMru?.markAsMostRecentChild()
    }

    /// Windows and placeholders of macOS fullscreen windows
    private func leavesRecursive(_ children: (TilingContainer) -> [TreeNode]) -> [TreeNode] {
        children(self).flatMap { child in
            if let container = child as? TilingContainer, !container.isActiveMacosFullscreenPlaceholder {
                container.leavesRecursive(children)
            } else {
                [child]
            }
        }
    }

    /// Weights are pixels of the parent's axis, not fractions. `layoutTiles` normalizes the weights by adding an equal
    /// delta to each child, so fractions would be flattened to an equal split on the first layout pass
    @MainActor private func bindResolved(_ nodes: [ResolvedLayoutNode], in size: CGSize) {
        for node in nodes {
            let share = node.weight ?? 1
            let weight = share * (orientation == .h ? size.width : size.height)
            switch node.kind {
                case .window(let window):
                    window.bind(to: self, adaptiveWeight: weight, index: INDEX_BIND_LAST)
                case .container(let orientation, let children):
                    let container = TilingContainer(parent: self, adaptiveWeight: weight, orientation, .tiles, index: INDEX_BIND_LAST)
                    container.bindResolved(children, in: self.orientation == .h
                        ? CGSize(width: weight, height: size.height)
                        : CGSize(width: size.width, height: weight))
            }
        }
    }
}
