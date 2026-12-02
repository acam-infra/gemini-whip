import Foundation

public enum AppInfo {
    public static let name = "gemini-whip"
    public static let version = "0.2.1"
}

/// Shared options available across subcommands.
public struct GlobalOptions: Equatable, Sendable {
    public var bundleID: String = "com.google.GeminiMacOS"
    public var appName: String = "Gemini"
    public var windowID: UInt32?
    public var allowBrowserFallback: Bool = true
    public var locales: [String] = []
    public var loadAllLocales: Bool = false
    public var promptPermission: Bool = true
    public var dryRun: Bool = false
    public var debug: Bool = false
    public var quiet: Bool = false
    public var noColor: Bool = false

    public init() {}

    public var targetConfig: TargetConfig {
        TargetConfig(
            bundleID: bundleID,
            appName: appName,
            allowBrowserFallback: allowBrowserFallback,
            windowID: windowID
        )
    }
}

/// Options for permission-button approval (`approve` and approval half of `run`).
public struct ApprovalOptions: Equatable, Sendable {
    public var action: PermissionAction = .allow
    public var customLabels: [String] = []
    public var containsMatch: Bool = false
    public var strictShortcutOnly: Bool = false
    public var watch: Bool = false
    public var interval: TimeInterval = 0.5
    public var cooldown: TimeInterval = 0.8
    public var mouseFallback: Bool = true

    public init() {}
}

/// Options for auto-continue monitoring (`continue` and continue half of `run`).
public struct ContinueOptions: Equatable, Sendable {
    public var message: String = "Continue"
    public var interval: TimeInterval = 1.5
    public var idleConfirmSeconds: TimeInterval = 4.0
    public var cooldownSeconds: TimeInterval = 10.0
    public var maxSendCount: Int = 0
    public var sendIfInitiallyIdle: Bool = false
    public var customStopKeywords: [String] = []

    public init() {}
}

/// Options for unified `run` mode (auto-approve + auto-continue).
public struct RunOptions: Equatable, Sendable {
    public var enableApprove: Bool = true
    public var enableContinue: Bool = true
    public var interval: TimeInterval = 0.75
    public var allWindows: Bool = false
    public var eventDriven: Bool = false
    public var debounceSeconds: TimeInterval = 0.25
    public var heartbeatSeconds: TimeInterval = 2.0
    public var globalSendSpacingSeconds: TimeInterval = 1.5
    public var maxStaleSends: Int = 0
    public var restoreFocus: Bool = false
    public var followSidebar: Bool = false
    public var stallTimeoutSeconds: TimeInterval = 0
    public var maxStallRecoveries: Int = 3
    public var wakeGraceSeconds: TimeInterval = 8.0
    public var approval: ApprovalOptions = ApprovalOptions()
    public var autoContinue: ContinueOptions = ContinueOptions()

    public init() {
        self.approval.watch = true
        self.approval.interval = 0.75
        self.autoContinue.interval = 0.75
    }
}

/// Options for the `inspect` diagnostic subcommand.
public struct InspectOptions: Equatable, Sendable {
    public var action: PermissionAction = .allow
    public var customLabels: [String] = []
    public var containsMatch: Bool = false
    public var strictShortcutOnly: Bool = false
    public var customStopKeywords: [String] = []
    public var showI18n: Bool = false

    public init() {}
}

/// Parsed top-level CLI command.
public enum CLICommand: Equatable, Sendable {
    case run(GlobalOptions, RunOptions)
    case approve(GlobalOptions, ApprovalOptions)
    case autoContinue(GlobalOptions, ContinueOptions)
    case inspect(GlobalOptions, InspectOptions)
    case version
    case help(topic: String?)
}

/// Structured argument parsing error.
public enum CLIParseError: Error, Equatable, CustomStringConvertible, Sendable {
    case unknownCommand(String)
    case unknownFlag(String)
    case missingValue(String)
    case invalidNumber(flag: String, value: String)
    case invalidAction(String)
    case invalidConfiguration(String)

    public var description: String {
        switch self {
        case .unknownCommand(let cmd):
            return "Unknown command '\(cmd)'. Run '\(AppInfo.name) --help' for usage."
        case .unknownFlag(let flag):
            return "Unknown option '\(flag)'. Run '\(AppInfo.name) --help' for usage."
        case .missingValue(let flag):
            return "Option '\(flag)' requires a value."
        case .invalidNumber(let flag, let value):
            return "Option '\(flag)' requires a valid number, got '\(value)'."
        case .invalidAction(let value):
            let valid = PermissionAction.allCases.map(\.rawValue).joined(separator: ", ")
            return "Invalid permission action '\(value)'. Valid values: \(valid)."
        case .invalidConfiguration(let msg):
            return msg
        }
    }
}
