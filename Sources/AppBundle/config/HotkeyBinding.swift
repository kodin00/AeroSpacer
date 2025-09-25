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
    for (id, binding) in bindings {
        if let hotkey = hotkeys[id] {
            hotkey.isEnabled = true
        } else {
            hotkeys[id] = HotKey(key: binding.keyCode, modifiers: binding.modifiers, keyDownHandler: { onHotkeyPressed(binding) })
        }
    }
}

@MainActor private func onHotkeyPressed(_ binding: HotkeyBinding) {
    Task.startUnstructured {
        if let activeMode {
            broadcastEvent(.bindingTriggered(
                mode: activeMode,
                binding: binding.descriptionWithKeyNotation,
            ))
            try await runLightSession(.hotkeyBinding, .checkServerIsEnabledOrDie()) { () throws in
                _ = await config.modes[activeMode]?.bindings[binding.descriptionWithKeyCode]?.commands
                    .run(.defaultEnv, .emptyStdin)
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

struct HotkeyBinding: Equatable, Sendable {
    let modifiers: NSEvent.ModifierFlags
    let keyCode: Key
    let commands: Shell<any Command>
    let descriptionWithKeyCode: String
    let descriptionWithKeyNotation: String

    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.commands = commands
        self.descriptionWithKeyCode = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    static func == (lhs: HotkeyBinding, rhs: HotkeyBinding) -> Bool {
        lhs.modifiers == rhs.modifiers &&
            lhs.keyCode == rhs.keyCode &&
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
        let binding = parseBinding(binding, backtrace, mapping)
            .map { modifiers, key -> HotkeyBinding in
                let commands = parseShellOfCommandsForConfig(rawCommand, backtrace, &c)
                return HotkeyBinding(modifiers, key, commands, descriptionWithKeyNotation: binding)
            }
            .getOrNil(appendErrorTo: &c.errors)
        if let binding {
            if result.keys.contains(binding.descriptionWithKeyCode) {
                c.errors.append(.init(backtrace, "'\(binding.descriptionWithKeyCode)' Binding redeclaration"))
            }
            result[binding.descriptionWithKeyCode] = binding
        }
    }
    return result
}

func parseBinding(_ raw: String, _ backtrace: ConfigBacktrace, _ mapping: [String: KeyOrModifier]) -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> {
    let rawKeys = raw.split(separator: "-")
    let modifiers: ResOrConfigParseDiagnostic<NSEvent.ModifierFlags> = rawKeys.dropLast()
        .mapAllOrFailure { modifierSlice in
            let modifier = String(modifierSlice)
            if case .modifiers(let flags) = mapping[modifier] {
                return .success(flags)
            }
            return modifiersMap[modifier].toResult(.init(backtrace, "Can't parse modifiers in '\(raw)' binding"))
        }
        .map { NSEvent.ModifierFlags($0) }
    let key: ResOrConfigParseDiagnostic<Key> = rawKeys.last
        .flatMap { keySlice in
            let key = String(keySlice)
            if case .key(let mappedKey) = mapping[key] {
                return mappedKey
            }
            return keyNotationToKeyCode[key]
        }
        .toResult(.init(backtrace, "Can't parse the key in '\(raw)' binding"))
    return modifiers.flatMap { modifiers -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> in
        key.flatMap { key -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> in
            .success((modifiers, key))
        }
    }
}
