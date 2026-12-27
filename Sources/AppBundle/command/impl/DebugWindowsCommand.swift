import AppKit
import Common
import OrderedCollections

private let disclaimer =
    """
    !!! DISCLAIMER !!!
    !!! 'debug-windows' command is not stable API. Please don't rely on the command existence and output format !!!
    !!! The only intended use case is to report bugs about incorrect windows handling !!!
    """

@MainActor private var debugWindowsState: DebugWindowsState = .notRecording
@MainActor private var debugWindowsLog: OrderedDictionary<CombinedWindowId, String> = [:]
private let debugWindowsLimit = 10

struct CombinedWindowId: Hashable {
    // periphery:ignore - Used by Hashable conformance
    var opaque: OpaqueWindowId
    // periphery:ignore - Used by Hashable conformance
    var native: UInt32
}

enum DebugWindowsState {
    case recording
    case notRecording
    case recordingAborted
}

struct DebugWindowsCommand: Command {
    let args: DebugWindowsCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        if let appBundleId = args.appBundleId {
            return await dumpAppWindowsDebugInfo(appBundleId, io)
        }
        if let windowId = args.windowId {
            guard let window = Window.get(byId: windowId) else {
                return .fail(io.err("Can't find window with the specified window-id: \(windowId)"))
            }
            let nativeWindowId = window.macAppUnsafe.nativeWindowId(of: window.windowId).orDie()
            guard let a = try? await dumpWindowDebugInfo(window, nativeWindowId, .nonCancellable) else { return .fail(io.err(bugPrompt())) }
            io.out(a + "\n")
            io.out(disclaimer)
            return .succ
        }
        switch debugWindowsState {
            case .recording:
                debugWindowsState = .notRecording
                io.out(debugWindowsLog.values.joined(separator: "\n\n"))
                io.out("\n" + disclaimer + "\n")
                io.out("Debug session finished" + "\n")
                debugWindowsLog = [:]
                return .succ
            case .notRecording:
                debugWindowsState = .recording
                debugWindowsLog = [:]
                io.out(
                    """
                    Debug windows session has started
                    1. Focus the problematic window
                    2. Run 'aerospace debug-windows' once again to finish the session and get the results
                    """,
                )
                // Make sure that the Terminal window that started the recording is recorded first
                guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
                if let window = target.windowOrNil {
                    do {
                        try await debugWindowsIfRecording(window, .nonCancellable)
                    } catch {
                        return .fail(io.err(bugPrompt(String(describing: error))))
                    }
                }
                return .succ
            case .recordingAborted:
                io.out(
                    """
                    Recording of the previous session was aborted after \(debugWindowsLimit) windows has been focused
                    Run the command one more time to start new debug session
                    """,
                )
                debugWindowsState = .notRecording
                debugWindowsLog = [:]
                return .fail
        }
    }
}

@MainActor
private func dumpWindowDebugInfo(_ window: Window, _ nativeWindowId: UInt32, _ cm: CancellationMode) async throws -> String {
    let window = window as! MacWindow
    var result: [String: Json] = try await window.dumpAxInfo(cm)

    let windowLevel = try await window.getWindowLevel(cm)
    let windowLevelJson = windowLevel?.toJson() ?? .null
    result["Aero.windowLevel"] = windowLevelJson
    result["Aero.windowId_opaque"] = .string(window.windowId.description)
    result["Aero.windowId_native"] = .int(nativeWindowId)
    result = result + (try await dumpAppDebugInfo(window.macApp, cm))

    let isDialog = try await window.isDialogHeuristic(windowLevel, cm)
    let isWindow = try await window.isWindowHeuristic(windowLevel, cm)
    result = result + dumpWindowType(isWindow: isWindow, isDialog: isDialog)
    result = result + (await dumpTreeNodeDebugInfo(window))

    return JSONEncoder.aeroSpaceDefault.encodeToString(result).prettyDescription
        .prefixLines(with: "\(window.app.rawAppBundleId ?? "nil-bundle-id").\(window.windowId) ||| ")
}

@MainActor
private func dumpAppDebugInfo(_ macApp: MacApp, _ cm: CancellationMode) async throws -> [String: Json] {
    let appInfoDic = macApp.nsApp.bundleURL.flatMap { Bundle.init(url: $0) }?.infoDictionary ?? [:]
    var result: [String: Json] = [:]
    result["Aero.macOS.version"] = .string(ProcessInfo().operatingSystemVersionString) // because built-in apps might behave differently depending on the OS version
    result["Aero.App.appBundleId"] = .stringOrNull(macApp.rawAppBundleId)
    result["Aero.App.pid"] = .int(Int(macApp.pid))
    result["Aero.App.versionShort"] = .stringOrNull(appInfoDic["CFBundleShortVersionString"] as? String)
    result["Aero.App.version"] = .stringOrNull(appInfoDic["CFBundleVersion"] as? String)
    result["Aero.App.nsApp.activationPolicy"] = .string(macApp.nsApp.activationPolicy.prettyDescription)
    result["Aero.App.nsApp.execPath"] = .stringOrNull(macApp.nsApp.executableURL?.description)
    result["Aero.App.nsApp.appBundlePath"] = .stringOrNull(macApp.nsApp.bundleURL?.description)
    result["Aero.AXApp"] = .dict(try await macApp.dumpAppAxInfo(cm))
    return result
}

func dumpWindowType(isWindow: ResOrTimeout<Bool>, isDialog: ResOrTimeout<Bool>) -> [String: Json] {
    switch (isWindow, isDialog) {
        case (.res(let isWindow), .res(let isDialog)):
            [
                "Aero.AxUiElementWindowType": .string(AxUiElementWindowType.new(isWindow: isWindow, isDialog: { isDialog }).rawValue),
                "Aero.AxUiElementWindowType_isDialogHeuristic": .bool(isDialog),
            ]
        case (.timeout, _), (_, .timeout):
            [
                "Aero.AxUiElementWindowType": .string("timeout"),
                "Aero.AxUiElementWindowType_isDialogHeuristic": .string("timeout"),
            ]
    }
}

@MainActor
private func dumpTreeNodeDebugInfo(_ window: MacWindow) async -> [String: Json] {
    var matchingCallbacks: [Json] = []
    for callback in config.onWindowDetected where await callback.matches(window) {
        matchingCallbacks.append(callback.debugJson)
    }
    return [
        "Aero.workspace": .stringOrNull(window.nodeWorkspace?.name),
        "Aero.treeNodeParent": .string(String(describing: window.parent)),
        "Aero.on-window-detected": .array(matchingCallbacks),
    ]
}

@MainActor
private func dumpAppWindowsDebugInfo(_ appBundleId: String, _ io: CmdIo) async -> BinaryExitCode {
    let apps = MacApp.allAppsMap.values.filter { $0.rawAppBundleId == appBundleId }.sorted { $0.pid < $1.pid }
    if apps.isEmpty {
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == appBundleId }
        if running.isEmpty {
            return .fail(io.err("No running application with app-bundle-id '\(appBundleId)'"))
        }
        return .fail(io.err(running.lazy.map {
            "Application '\(appBundleId)' (pid=\($0.processIdentifier), activationPolicy=\($0.activationPolicy.prettyDescription)) is running, but it's not registered in AeroSpacer"
        }.joined(separator: "\n")))
    }
    var entries: [String] = []
    for app in apps {
        guard let windowLevels = try? await refreshWindowLevels(.nonCancellable),
              let appDump = try? await dumpAppDebugInfo(app, .nonCancellable),
              let windows = try? await app.dumpAllWindowsAxInfo(windowLevels, .nonCancellable)
        else { return .fail(io.err(bugPrompt())) }
        guard case .res(let windows) = windows else {
            return .fail(io.err("Application '\(appBundleId)' (pid=\(app.pid)) doesn't respond to Accessibility API requests"))
        }
        for (index, (nativeWindowId, dump)) in windows.enumerated() {
            let windowId = nativeWindowId.flatMap { app.opaqueWindowId(of: $0) }
            let macWindow = windowId.flatMap { MacWindow.allWindowsMap[$0] }
            var result = dump + appDump
            result["Aero.windowId_native"] = nativeWindowId.map { .int($0) } ?? .null
            result["Aero.windowId_opaque"] = .stringOrNull(windowId?.description)
            result["Aero.windowLevel"] = nativeWindowId.flatMap { windowLevels[$0] }?.toJson() ?? .null
            result["Aero.debug.registered"] = .bool(macWindow != nil)
            if let macWindow {
                result = result + (await dumpTreeNodeDebugInfo(macWindow))
            }
            let idForPrefix = windowId?.description ?? nativeWindowId?.description ?? "nil-window-id-\(index)"
            entries.append(
                JSONEncoder.aeroSpaceDefault.encodeToString(result).prettyDescription
                    .prefixLines(with: "\(appBundleId).\(idForPrefix) ||| "),
            )
        }
    }
    if entries.isEmpty {
        return .fail(io.err("Application '\(appBundleId)' doesn't have any AX windows"))
    }
    io.out(entries.joined(separator: "\n\n") + "\n")
    io.out(disclaimer)
    return .succ
}

@MainActor
func debugWindowsIfRecording(_ window: Window, _ cm: CancellationMode) async throws {
    switch debugWindowsState {
        case .recording: break
        case .notRecording, .recordingAborted: return
    }
    if debugWindowsLog.count > debugWindowsLimit {
        debugWindowsState = .recordingAborted
        debugWindowsLog = [:]
    }
    let nativeWindowId = window.macAppUnsafe.nativeWindowId(of: window.windowId).orDie()
    let combinedId = CombinedWindowId(opaque: window.windowId, native: nativeWindowId)
    if debugWindowsLog.keys.contains(combinedId) {
        return
    }
    debugWindowsLog[combinedId] = try await dumpWindowDebugInfo(window, nativeWindowId, cm)
}
