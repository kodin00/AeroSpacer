import AppKit
import Common
import HotKey
import OrderedCollections

func getDefaultConfigUrlFromProject() -> URL {
    var url = URL(filePath: #filePath)
    check(FileManager.default.fileExists(atPath: url.path))
    while !FileManager.default.fileExists(atPath: url.appending(component: ".git").path) {
        url.deleteLastPathComponent()
    }
    let projectRoot: URL = url
    return projectRoot.appending(component: "docs/config-examples/default-config.toml")
}

var defaultConfigUrl: URL {
    if isUnitTest {
        return getDefaultConfigUrlFromProject()
    } else {
        return Bundle.main.url(forResource: "default-config", withExtension: "toml")
            // Useful for debug builds that are not app bundles
            ?? getDefaultConfigUrlFromProject()
    }
}
@MainActor let defaultConfig: Config = {
    let parsedConfig = parseConfig(Res { try String(contentsOf: defaultConfigUrl, encoding: .utf8) }.getOrDie())
    if !parsedConfig.errors.isEmpty {
        die("Can't parse default config: \(parsedConfig.errors)")
    }
    return parsedConfig.config
}()
@MainActor var config: Config = defaultConfig // todo move to Ctx?
@MainActor var configUrl: URL = defaultConfigUrl

struct Config: Withable {
    var configVersion: ConfigVersion = ._1
    var _afterLoginCommand: [any Command] = []
    var afterStartupCommand: Shell<any Command> = .empty
    var _indentForNestedContainersWithTheSameOrientation: Void = ()
    var enableNormalizationFlattenContainers: Bool = true
    var _nonEmptyWorkspacesRootContainersLayoutOnStartup: Void = ()
    var defaultRootContainerLayout: Layout = .tiles
    var defaultRootContainerOrientation: DefaultContainerOrientation = .auto
    var enableAutoTiling: Bool = false
    var experimentalNativeTabs: Bool = false
    var defaultWindowsInsertionPoint: WindowsInsertionPoint = .afterTheMruWindow
    var workspaceLayout: [String: LayoutSkeleton] = [:]
    var startAtLogin: Bool = false
    var autoReloadConfig: Bool = false
    var automaticallyUnhideMacosHiddenApps: Bool = false
    var showMenuBarIcon: Bool = true
    var accordionPadding: AccordionPadding = .points(30)
    var enableNormalizationOppositeOrientationForNestedContainers: Bool = true
    var persistentWorkspaces: OrderedSet<String> = []
    var execOnWorkspaceChange: [String] = [] // todo deprecate
    var keyMapping = KeyMapping()
    var keybindingsDisabledForFrontmostApps: [String] = []
    var execConfig: ExecConfig = ExecConfig()
    /// Also see: RefreshSessionEvent.canRevealNativeFocusedWorkspace
    var revealWorkspaceOnPassiveFocus: Bool = true
    var focusFollowsMouse: FocusFollowsMouse = FocusFollowsMouse()

    var onFocusChanged: Shell<any Command> = .empty
    // var onFocusedWorkspaceChanged: [any Command] = []
    var onFocusedMonitorChanged: Shell<any Command> = .empty

    var gaps: Gaps = .zero
    var singleWindowMaxAspectRatio: AspectRatio? = nil
    var applyAspectToAccordion: ApplyAspectOrientation = .all
    var workspaceToMonitorForceAssignment: [String: [MonitorDescription]] = [:]
    var modes: [String: Mode] = [:]
    var onWindowDetected: [WindowDetectedCallback] = []
    var onModeChanged: Shell<any Command> = .empty
}

enum AccordionPadding: Equatable, Sendable {
    case points(Int)
    /// Percent of the accordion container's dimension
    case percent(Double)

    /// Windows in the middle of the accordion lose two paddings (see layoutAccordion). 50% would leave nothing of them
    static let percentRange = 0.0 ... 40.0

    func resolve(containerDimension: CGFloat) -> CGFloat {
        switch self {
            case .points(let points): CGFloat(points)
            case .percent(let percent): containerDimension * percent / 100
        }
    }
}

struct FocusFollowsMouse: Withable {
    var enabled: Bool = false
}

enum ConfigVersion: Int, Comparable, CaseIterable, Sendable, CustomStringConvertible {
    case _1 = 1
    case _2 = 2

    static let max = allCases.max().orDie()
    static let min = allCases.min().orDie()
    static func < (lhs: ConfigVersion, rhs: ConfigVersion) -> Bool { lhs.rawValue < rhs.rawValue }

    var description: String { rawValue.description }
}

enum DefaultContainerOrientation: String {
    case horizontal, vertical, auto
}

enum WindowsInsertionPoint: String {
    case afterTheMruWindow = "after-the-mru-window"
    case beforeTheMruWindow = "before-the-mru-window"
}

struct AspectRatio: Equatable, Sendable {
    let width: CGFloat
    let height: CGFloat
}

enum ApplyAspectOrientation: String {
    case vertical, horizontal, all, none

    func matches(_ orientation: Orientation) -> Bool {
        switch self {
            case .all: return true
            case .horizontal: return orientation == .h
            case .vertical: return orientation == .v
            case .none: return false
        }
    }
}
