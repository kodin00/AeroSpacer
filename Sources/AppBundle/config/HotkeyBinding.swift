import AppKit
import Common
import Foundation
import HotKey

@MainActor private var hotkeys: [String: HotKey] = [:]

@MainActor func resetHotKeys() {
    // Explicitly unregister all hotkeys. We cannot always rely on destruction of the HotKey object to trigger
    // unregistration because we might be running inside a hotkey handler that is keeping its HotKey object alive.
    for (_, key) in hotkeys {
        key.isEnabled = false
    }
    hotkeys = [:]
    DoubleTapModifierMonitor.shared.setBindings([:])
}

extension HotKey {
    var isEnabled: Bool {
        get { !isPaused }
        set {
            if isEnabled != newValue {
                isPaused = !newValue
            }
        }
    }
}

@MainActor var activeMode: String? = mainModeId

/// The only bindings that should react to the keyboard right now. The hotkey backend must not listen to anything else
func getBindingsToListen(_ config: Config, activeMode: String?, frontmostAppBundleId: String?) -> [String: HotkeyBinding] {
    if let frontmostAppBundleId, config.keybindingsDisabledForFrontmostApps.contains(frontmostAppBundleId) { return [:] }
    return activeMode.flatMap { config.modes[$0] }?.bindings ?? [:]
}

@MainActor func syncHotkeys() {
    let bindings = getBindingsToListen(
        config,
        activeMode: activeMode,
        frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
    )
    for (id, hotkey) in hotkeys where !bindings.keys.contains(id) {
        hotkey.isEnabled = false
    }
    var doubleTapBindings: [UInt: HotkeyBinding] = [:]
    for (id, binding) in bindings {
        switch binding.trigger {
            case .keyCombo(let modifiers, let keyCode):
                if let hotkey = hotkeys[id] {
                    hotkey.isEnabled = true
                } else {
                    hotkeys[id] = HotKey(key: keyCode, modifiers: modifiers, keyDownHandler: { onHotkeyPressed(binding) })
                }
            case .doubleTapModifier(let modifier):
                doubleTapBindings[modifier.rawValue] = binding
        }
    }
    DoubleTapModifierMonitor.shared.setBindings(doubleTapBindings)
}

@MainActor func onHotkeyPressed(_ binding: HotkeyBinding) {
    DoubleTapModifierMonitor.shared.cancelPendingTap()
    Task.startUnstructured {
        if let activeMode {
            broadcastEvent(.bindingTriggered(
                mode: activeMode,
                binding: binding.descriptionWithKeyNotation,
            ))
            try await runLightSession(.hotkeyBinding, .checkServerIsEnabledOrDie()) { () throws in
                _ = await config.modes[activeMode]?.bindings[binding.descriptionWithKeyCode]?.commands
                    .run(CmdEnv(hotkeyModifiers: binding.trigger.modifiers), .emptyStdin)
            }
        }
    }
}

@MainActor func activateMode_nonCancellable(_ targetMode: String?) async {
    let oldMode = activeMode
    activeMode = targetMode
    syncHotkeys()
    if oldMode != targetMode {
        broadcastEvent(.modeChanged(mode: targetMode))
        _ = await config.onModeChanged.run(.defaultEnv, .emptyStdin)
    }
}

enum HotkeyTrigger: Equatable, Sendable {
    case keyCombo(modifiers: NSEvent.ModifierFlags, keyCode: Key)
    case doubleTapModifier(NSEvent.ModifierFlags)

    /// Modifiers that are held while the binding is triggered. nil if the modifiers are already released
    var modifiers: NSEvent.ModifierFlags? {
        switch self {
            case .keyCombo(let modifiers, _): modifiers
            case .doubleTapModifier: nil
        }
    }
}

struct HotkeyBinding: Equatable, Sendable {
    let trigger: HotkeyTrigger
    let commands: Shell<any Command>
    let descriptionWithKeyCode: String
    let descriptionWithKeyNotation: String

    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.trigger = .keyCombo(modifiers: modifiers, keyCode: keyCode)
        self.commands = commands
        self.descriptionWithKeyCode = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    init(doubleTapModifier: NSEvent.ModifierFlags, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.trigger = .doubleTapModifier(doubleTapModifier)
        self.commands = commands
        let modStr = doubleTapModifier.toString()
        self.descriptionWithKeyCode = "\(modStr)-\(modStr)"
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    static func == (lhs: HotkeyBinding, rhs: HotkeyBinding) -> Bool {
        lhs.trigger == rhs.trigger &&
            lhs.descriptionWithKeyCode == rhs.descriptionWithKeyCode &&
            lhs.commands.strictEquals(rhs.commands)
    }
}

func parseBindings(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext, _ mapping: [String: KeyOrModifier]) -> [String: HotkeyBinding] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: HotkeyBinding] = [:]
    for (binding, rawCommand): (String, OrderedJson) in rawTable {
        let backtrace = backtrace + .key(binding)
        let parsedBinding = parseBinding(binding, backtrace, mapping)
            .map { trigger -> HotkeyBinding in
                let commands = parseShellOfCommandsForConfig(rawCommand, backtrace, &c)
                return switch trigger {
                    case .keyCombo(let modifiers, let key):
                        HotkeyBinding(modifiers, key, commands, descriptionWithKeyNotation: binding)
                    case .doubleTapModifier(let modifier):
                        HotkeyBinding(doubleTapModifier: modifier, commands, descriptionWithKeyNotation: binding)
                }
            }
            .getOrNil(appendErrorTo: &c.errors)
        if let parsedBinding {
            if result.keys.contains(parsedBinding.descriptionWithKeyCode) {
                c.errors.append(.init(backtrace, "'\(parsedBinding.descriptionWithKeyCode)' Binding redeclaration"))
            }
            result[parsedBinding.descriptionWithKeyCode] = parsedBinding
        }
    }
    return result
}

func parseBinding(_ raw: String, _ backtrace: ConfigBacktrace, _ mapping: [String: KeyOrModifier]) -> ResOrConfigParseDiagnostic<HotkeyTrigger> {
    let rawKeys = raw.split(separator: "-").map(String.init)
    let key: Key? = rawKeys.last.flatMap { if case .key(let key) = mapping[$0] { key } else { nil } }
    // The key takes precedence, because nothing stops users from having an 'alt' alias for a key
    if key == nil, rawKeys.count == 2, rawKeys[0] == rawKeys[1],
       let modifier = parseModifier(rawKeys[0], mapping), modifiersMap.values.contains(modifier)
    {
        return .success(.doubleTapModifier(modifier))
    }
    return rawKeys.dropLast()
        .mapAllOrFailure { parseModifier($0, mapping).toResult(.init(backtrace, "Can't parse modifiers in '\(raw)' binding")) }
        .flatMap { modifiers in
            key.map { .keyCombo(modifiers: NSEvent.ModifierFlags(modifiers), keyCode: $0) }
                .toResult(.init(backtrace, "Can't parse the key in '\(raw)' binding"))
        }
}

private func parseModifier(_ raw: String, _ mapping: [String: KeyOrModifier]) -> NSEvent.ModifierFlags? {
    if case .modifiers(let flags) = mapping[raw] { flags } else { modifiersMap[raw] }
}
