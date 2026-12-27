public struct ListAppsCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .listApps,
        help: list_apps_help_generated,
        flags: [
            "--macos-native-hidden": boolFlag(\.macosHidden),

            // Formatting flags
            "--format": formatParser(\._format, for: .app),
            "--count": trueBoolFlag(\.outputOnlyCount),
            "--json": trueBoolFlag(\.json),
        ],
        posArgs: [],
        conflictingFlags: [
            ["--count", "--format"],
            ["--count", "--json"],
        ],
    )

    public var macosHidden: Bool?
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false
}

extension ListAppsCmdArgs {
    public var format: [InterToken<InterVar>] {
        _format.isEmpty
            ? [
                .interVar(.formatVar(.app(.appPid))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
                .interVar(.formatVar(.app(.appBundleId))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
                .interVar(.formatVar(.app(.appName))),
            ]
            : _format.expandAllVar(for: .app)
    }
}

func parseListAppsCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ListAppsCmdArgs> {
    parseSpecificCmdArgs(ListAppsCmdArgs(rawArgs: args), args)
        .flatMap { if let msg = validateFormat($0._format, json: $0.json) { .failure(msg) } else { .cmd($0) } }
}

func validateFormat(_ format: [InterToken<InterVar>], json: Bool) -> String? {
    if json, let msg = getErrorIfFormatIsIncompatibleWithJson(format) { return msg }
    return getErrorIfAllVarIsMisused(format, json: json)
}

private func getErrorIfAllVarIsMisused(_ format: [InterToken<InterVar>], json: Bool) -> String? {
    if !format.contains(.interVar(.plainInterVar(.all))) { return nil }
    let significantTokens = format.filter { token in
        switch token {
            case .interVar: true
            case .literal(let literal): literal.contains(where: { $0 != " " })
        }
    }
    return switch true {
        case significantTokens.count > 1: "%{all} interpolation variable must be used alone, without other variables or text"
        case !json: "%{all} interpolation variable is only allowed when --json is used"
        default: nil
    }
}

private func getErrorIfFormatIsIncompatibleWithJson(_ format: [InterToken<InterVar>]) -> String? {
    for x in format {
        switch x {
            case .interVar(.plainInterVar(.rightPadding)):
                return "%{right-padding} interpolation variable is not allowed when --json is used"
            case .interVar: break // skip
            case .literal(let literal):
                if literal.contains(where: { $0 != " " }) {
                    return "Only interpolation variables and spaces are allowed in '--format' when '--json' is used"
                }
        }
    }
    return nil
}
