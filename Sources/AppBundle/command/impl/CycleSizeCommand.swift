import AppKit
import Common

struct CycleSizeCommand: Command {
    let args: CycleSizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let resizeTarget = resolveResizeTarget(target.windowOrNil, args.axis) else {
            return .fail(io.err("cycle-size command doesn't support floating windows yet https://github.com/nikitabobko/AeroSpace/issues/9"))
        }
        let parentWeight = resizeTarget.parentWeight
        guard parentWeight > 0 else { return .fail }

        let sizes = args.sizes.val
        let currentSize = (resizeTarget.nodeWeight / parentWeight * 100).rounded()
        // If the current size isn't one of the requested sizes then start the cycle from the beginning
        let nextIndex = sizes.firstIndex { CGFloat($0) == currentSize }.map { ($0 + 1) % sizes.count } ?? 0

        return resizeTarget.setShare(CGFloat(sizes[nextIndex]) / 100) ? .succ : .fail
    }
}

extension ResizeTarget {
    /// Makes ``node`` occupy `share` of ``parent``. The siblings share the rest and keep their relative sizes.
    /// Unlike ``changeWeight(by:)``, small siblings can't get a negative weight.
    /// Returns `false` if ``node`` has no visible siblings
    @MainActor
    fileprivate func setShare(_ share: CGFloat) -> Bool {
        let siblings = parent.inhabitedChildren.filter { $0 != node }
        if siblings.isEmpty { return false }
        let parentWeight = parentWeight
        let siblingsWeight = parentWeight - nodeWeight
        let newSiblingsWeight = parentWeight * (1 - share)
        for sibling in siblings {
            let newWeight = siblingsWeight > 0
                ? sibling.getWeight(orientation) / siblingsWeight * newSiblingsWeight
                : newSiblingsWeight / CGFloat(siblings.count)
            sibling.setWeight(orientation, newWeight)
        }
        node.setWeight(orientation, parentWeight * share)
        return true
    }
}
