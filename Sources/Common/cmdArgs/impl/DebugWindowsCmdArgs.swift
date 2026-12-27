public struct DebugWindowsCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .debugWindows,
        help: debug_windows_help_generated,
        flags: [
            "--window-id": windowIdSubArgParser(),
            "--app-bundle-id": singleValueSubArgParser(\.appBundleId, "<app-bundle-id>", Res.success),
        ],
        posArgs: [],
        conflictingFlags: [["--window-id", "--app-bundle-id"]],
    )

    public var appBundleId: String?
}
