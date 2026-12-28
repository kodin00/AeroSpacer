import AppKit

// NSEvent.ModifierFlags and CGEventFlags share the same bits. The upper bits say that a modifier is held. The lower bits,
// which have no public names in AppKit, say which physical key it is. See NX_DEVICELALTKEYMASK, etc. in IOLLEvent.h
//
// In bindings, a modifier without the lower bits means "any side"
extension NSEvent.ModifierFlags {
    static let leftOption = option.union(.init(rawValue: 0x20))
    static let rightOption = option.union(.init(rawValue: 0x40))
    static let leftControl = control.union(.init(rawValue: 0x1))
    static let rightControl = control.union(.init(rawValue: 0x2000))
    static let leftCommand = command.union(.init(rawValue: 0x8))
    static let rightCommand = command.union(.init(rawValue: 0x10))
    static let leftShift = shift.union(.init(rawValue: 0x2))
    static let rightShift = shift.union(.init(rawValue: 0x4))

    /// Drops everything that bindings don't care about: caps lock, fn, etc
    var bindableModifiers: NSEvent.ModifierFlags {
        sidedModifiers.reduce(into: []) { result, it in
            if contains(it.anySide) { result.formUnion(intersection(it.left.union(it.right))) }
        }
    }

    /// The number of modifiers that are pinned to a side
    var sidesCount: Int {
        sidedModifiers.count { !intersection($0.left.union($0.right)).subtracting($0.anySide).isEmpty }
    }

    var droppingSides: NSEvent.ModifierFlags { intersection([.option, .control, .command, .shift]) }

    /// - Parameter self: modifiers of a binding
    /// - Parameter pressed: modifiers of a keyboard event. The match is exact: no other modifiers can be held.
    ///   Events that are synthesized by other apps may lack the side. Bindings that ask for a side don't match them.
    func matches(pressed: NSEvent.ModifierFlags) -> Bool {
        let pressed = pressed.bindableModifiers
        return sidedModifiers.allSatisfy {
            let mask = $0.left.union($0.right)
            let expected = intersection(mask)
            return expected == $0.anySide ? pressed.contains($0.anySide) : expected == pressed.intersection(mask)
        }
    }

    func toString() -> String {
        sidedModifiers
            .flatMap { it -> [String] in
                switch (contains(it.left), contains(it.right)) {
                    case (true, true): ["l" + it.name, "r" + it.name]
                    case (true, false): ["l" + it.name]
                    case (false, true): ["r" + it.name]
                    case (false, false): contains(it.anySide) ? [it.name] : []
                }
            }
            .joined(separator: "-")
    }
}

private struct SidedModifier {
    let name: String
    let anySide: NSEvent.ModifierFlags
    let left: NSEvent.ModifierFlags
    let right: NSEvent.ModifierFlags
}

private let sidedModifiers: [SidedModifier] = [
    .init(name: "alt", anySide: .option, left: .leftOption, right: .rightOption),
    .init(name: "ctrl", anySide: .control, left: .leftControl, right: .rightControl),
    .init(name: "cmd", anySide: .command, left: .leftCommand, right: .rightCommand),
    .init(name: "shift", anySide: .shift, left: .leftShift, right: .rightShift),
]
