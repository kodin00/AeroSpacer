@testable import AppBundle
import AppKit
import Common
import Foundation
import HotKey
import Testing

let projectRoot: URL = {
    var url = URL(filePath: #filePath).absoluteURL
    check(FileManager.default.fileExists(atPath: url.path))
    while !FileManager.default.fileExists(atPath: url.appending(component: ".git").path) {
        url.deleteLastPathComponent()
    }
    return url
}()

var name: String { Test.current.orDie().name }

extension Trait where Self == SerializedGloballyTrait {
    // todo: make tests parallel
    static var serializedGlobally: Self { SerializedGloballyTrait() }
}

struct SerializedGloballyTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    @concurrent func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        try await runExclusively(function)
    }
}

@MainActor private var previousTestCompletion: Task<Void, Never>? = nil

// todo: that's a cool serialization trick AI came up with.
// - I need to think if I need to serialize refreshing sessions like this
// - I also need to understand how it relates to AwaitableOneTimeLatch
@MainActor private func runExclusively(_ body: @concurrent @Sendable () async throws -> Void) async throws {
    let previous = previousTestCompletion
    let (completion, completionContinuation) = AsyncStream.makeStream(of: Never.self)
    previousTestCompletion = Task.startUnstructured { for await _ in completion {} }
    defer { completionContinuation.finish() }
    await previous?.value
    try await body()
}

@MainActor
func setUpWorkspacesForTests() {
    config = defaultConfig
    configUrl = defaultConfigUrl
    config.enableNormalizationFlattenContainers = false // Make layout tests more predictable
    config.enableNormalizationOppositeOrientationForNestedContainers = false // Make layout tests more predictable
    config.defaultRootContainerOrientation = .horizontal // Make default layout predictable
    config.onFocusedMonitorChanged = .empty // Default config moves the mouse. Don't move the real mouse in tests

    // Don't create any bindings and workspaces for tests
    config.modes = [mainModeId: Mode(bindings: [:])]
    config.persistentWorkspaces = []

    for workspace in Workspace.all {
        for child in workspace.children {
            child.unbindFromParent()
        }
    }
    for child in macosMinimizedWindowsContainer.children + macosPopupWindowsContainer.children {
        child.unbindFromParent()
    }
    monitorInfosForTests = [testMonitorInfo]
    gcMonitors()
    check(Workspace.getOrCreate(byName: "setUpWorkspacesForTests").focusWorkspace())
    check(mainMonitorInfo.setVisibleWorkspace(globalFocus.workspace))
    Workspace.garbageCollectUnusedWorkspaces()
    check(globalFocus.workspace.isEffectivelyEmpty)
    check(globalFocus.workspace === Workspace.all.singleOrNil(), Workspace.all.map(\.description).joined(separator: ", "))

    TestApp.shared.focusedWindow = nil
    TestApp.shared.windows = []
    NativeFocusReboundGuard.shared.clear()

    global_layoutForNextDetectedWindow = nil
    resetClosedWindowsCache()
    resetWindowMruForTests()
}

/// Replaces the single test monitor with monitors of the given rects. The monitor at (0, 0) is the main monitor.
/// Like on real monitors reconfiguration, visible workspaces stay on the closest monitors (e.g. the main monitor keeps its
/// workspace), and the rest of the monitors get empty workspaces
@MainActor
@discardableResult
func setUpMonitorsForTests(_ rects: [Rect]) -> [MonitorInfo] {
    simulateMonitorsChange(rects)
    gcMonitors()
    return monitorInfosForTests
}

/// Same as setUpMonitorsForTests, but AeroSpacer doesn't know about the change until it looks at the monitors
@MainActor
func simulateMonitorsChange(_ rects: [Rect]) {
    check(rects.count(where: { $0.topLeftCorner == .zero }) == 1, "Exactly one (main) monitor must be at (0, 0). rects: \(rects)")
    monitorInfosForTests = rects.enumerated().map { (index, rect) in
        MonitorInfoImpl(
            monitorAppKitNsScreenScreensId: index + 1,
            name: "Test Monitor \(index + 1)",
            rect: rect,
            visibleRect: rect,
            isMain: rect.topLeftCorner == .zero,
            vendorId: 1,
            modelId: 2,
            serialNumber: UInt32(index + 1),
        )
    }
}

extension ParsedCmd {
    var errorOrNil: String? {
        return switch self {
            case .failure(let e): e.msg
            case .cmd, .help: nil
        }
    }

    var cmdOrDie: T { cmdOrNil ?? dieT("\(self)") }
}

func testParseCommandFail(_ command: String, msg expectedMsg: String, exitCode expectedExitCode: Int32, sourceLocation: SourceLocation = #_sourceLocation) {
    let parsed = parseCommand(command)
    switch parsed {
        case .cmd(let command): Issue.record("\(command) isn't supposed to be parcelable")
        case .help: die() // todo test help
        case .failure(let failure):
            assertEquals(failure, .init(expectedMsg, expectedExitCode), sourceLocation: sourceLocation)
    }
}

extension WorkspaceCmdArgs {
    init(target: WorkspaceTarget, autoBackAndForth: Bool? = nil, wrapAround: Bool? = nil) {
        self = WorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._autoBackAndForth = autoBackAndForth
        self._wrapAround = wrapAround
    }
}

extension MoveNodeToWorkspaceCmdArgs {
    init(target: WorkspaceTarget, wrapAround: Bool? = nil) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._wrapAround = wrapAround
    }

    init(workspace: String) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(.direct(.parse(workspace).getOrDie()))
    }
}

extension HotkeyBinding {
    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>) {
        let descriptionWithKeyNotation = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.init(modifiers, keyCode, commands, descriptionWithKeyNotation: descriptionWithKeyNotation)
    }
}

extension FocusCommand {
    static func new(direction: CardinalDirection) -> FocusCommand {
        FocusCommand(args: FocusCmdArgs(rawArgs: [], cardinalOrDfsDirection: .direction(direction)))
    }
}

func parseCommand(_ raw: String) -> ParsedCmd<Shell<any Command>> { parseCommand(raw, allowExecAndForget: true, allowEval: true) }

/// Keys of the only object in the JSON array
func jsonKeys(_ stdout: [String], sourceLocation: SourceLocation = #_sourceLocation) throws -> Set<String> {
    let array = try JSONSerialization.jsonObject(with: Data(stdout.joined().utf8)) as? [[String: Any]]
    return try #require(array?.singleOrNil(), sourceLocation: sourceLocation).keys.toSet()
}
