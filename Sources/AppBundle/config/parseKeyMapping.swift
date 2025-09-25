import AppKit
import Common
import HotKey

enum KeyOrModifier: Equatable, Sendable {
    case key(Key)
    case modifiers(NSEvent.ModifierFlags)
}

private let keyMappingParser: [String: any ParserProtocol<KeyMapping>] = [
    "preset": Parser(\.preset, parsePreset),
    "key-notation-to-key-code": Parser(\.rawKeyNotationToKeyOrModifier, parseKeyNotationToKeyOrModifier),
]

struct KeyMapping: Withable, Equatable, Sendable {
    enum Preset: String, CaseIterable, Sendable {
        case qwerty, dvorak, colemak
    }

    init(
        preset: Preset = .qwerty,
        rawKeyNotationToKeyOrModifier: [String: KeyOrModifier] = [:],
    ) {
        self.preset = preset
        self.rawKeyNotationToKeyOrModifier = rawKeyNotationToKeyOrModifier
    }

    fileprivate var preset: Preset = .qwerty
    fileprivate var rawKeyNotationToKeyOrModifier: [String: KeyOrModifier] = [:]

    func resolve() -> [String: KeyOrModifier] {
        getKeysPreset(preset).mapValues { .key($0) } + rawKeyNotationToKeyOrModifier
    }
}

func parseKeyMapping(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> KeyMapping {
    parseNonEmptyTable(raw, KeyMapping(), keyMappingParser, backtrace, &c)
}

private func parsePreset(_ raw: OrderedJson, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<KeyMapping.Preset> {
    parseString(raw, backtrace).flatMap { parseEnum($0, KeyMapping.Preset.self).toParsedConfig(backtrace) }
}

private func parseKeyNotationToKeyOrModifier(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> [String: KeyOrModifier] {
    var result: [String: KeyOrModifier] = [:]
    guard let table = raw.asDictOrNil else {
        c.errors.append(expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace))
        return result
    }
    for (key, value): (String, OrderedJson) in table {
        if isValidKeyNotation(key) {
            let backtrace = backtrace + .key(key)
            if let value = parseString(value, backtrace)
                .flatMap({ parseKeyOrModifier($0, backtrace) })
                .getOrNil(appendErrorTo: &c.errors)
            {
                result[key] = value
            }
        } else {
            c.errors.append(.init(backtrace, "\(key.singleQuoted) is invalid key notation"))
        }
    }
    return result
}

private func isValidKeyNotation(_ str: String) -> Bool {
    str.rangeOfCharacter(from: .whitespacesAndNewlines) == nil && !str.contains("-")
}

private func parseKeyOrModifier(_ raw: String, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<KeyOrModifier> {
    var modifiers: NSEvent.ModifierFlags = []
    var key: Key? = nil
    for part in raw.split(separator: "-").map(String.init) {
        if let modifier = modifiersMap[part] {
            modifiers.insert(modifier)
        } else if let parsedKey = keyNotationToKeyCode[part] {
            if key != nil {
                return .failure(.init(backtrace, "\(raw.singleQuoted) contains multiple keys, only one key is allowed"))
            }
            key = parsedKey
        } else {
            return .failure(.init(backtrace, "\(part.singleQuoted) is invalid key code"))
        }
    }
    return switch (key, modifiers.isEmpty) {
        case (let key?, true): .success(.key(key))
        case (nil, false): .success(.modifiers(modifiers))
        case (nil, true): .failure(.init(backtrace, "\(raw.singleQuoted) is invalid key code"))
        case (_?, false):
            .failure(.init(backtrace, "\(raw.singleQuoted) contains both keys and modifiers, which is not supported. " +
                    "Use either a single key (e.g. 'a') or a modifier combination (e.g. 'ctrl-alt-shift-cmd')"))
    }
}
