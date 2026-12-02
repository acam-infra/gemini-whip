import Foundation

/// Pure, deterministic CLI argument parser supporting subcommands and `--flag=value` syntax.
public enum CLIParser {
    public static func parse(_ rawArguments: [String]) throws -> CLICommand {
        let args = expandEqualsArguments(rawArguments)
        guard let first = args.first else {
            return .help(topic: nil)
        }

        switch first {
        case "-h", "--help":
            return .help(topic: nil)
        case "-V", "--version", "version":
            return .version
        case "help":
            let topic = args.count > 1 ? args[1] : nil
            return .help(topic: topic)
        case "run":
            return try parseRun(Array(args.dropFirst()))
        case "approve":
            return try parseApprove(Array(args.dropFirst()))
        case "continue":
            return try parseContinue(Array(args.dropFirst()))
        case "inspect":
            return try parseInspect(Array(args.dropFirst()))
        default:
            throw CLIParseError.unknownCommand(first)
        }
    }

    // MARK: - Subcommand Parsers

    private static func parseRun(_ args: [String]) throws -> CLICommand {
        var global = GlobalOptions()
        var opts = RunOptions()
        var idx = 0

        while idx < args.count {
            let arg = args[idx]
            if arg == "-h" || arg == "--help" {
                return .help(topic: "run")
            }
            if try consumeGlobalFlag(arg, args: args, index: &idx, into: &global) {
                continue
            }

            switch arg {
            case "--no-approve":
                opts.enableApprove = false
            case "--no-continue":
                opts.enableContinue = false
            case "-i", "--interval":
                let val = try requirePositiveDouble(arg, args: args, index: &idx)
                opts.interval = val
                opts.approval.interval = val
                opts.autoContinue.interval = val
            case "-a", "--action":
                opts.approval.action = try requireAction(arg, args: args, index: &idx)
            case "-l", "--label":
                opts.approval.customLabels.append(try requireValue(arg, args: args, index: &idx))
            case "-c", "--contains":
                opts.approval.containsMatch = true
            case "--strict-shortcut":
                opts.approval.strictShortcutOnly = true
            case "--approval-cooldown":
                opts.approval.cooldown = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--no-mouse-fallback":
                opts.approval.mouseFallback = false
            case "-m", "--message", "--msg":
                opts.autoContinue.message = try requireValue(arg, args: args, index: &idx)
            case "--idle":
                opts.autoContinue.idleConfirmSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--cooldown", "--continue-cooldown":
                opts.autoContinue.cooldownSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--max", "--max-sends":
                opts.autoContinue.maxSendCount = try requireNonNegativeInt(arg, args: args, index: &idx)
            case "--immediate":
                opts.autoContinue.sendIfInitiallyIdle = true
            case "--stop-keyword":
                opts.autoContinue.customStopKeywords.append(try requireValue(arg, args: args, index: &idx))
            case "--all-windows", "--multi-window":
                opts.allWindows = true
            case "--event-driven", "--events":
                opts.eventDriven = true
            case "--debounce":
                opts.debounceSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--heartbeat":
                opts.heartbeatSeconds = try requirePositiveDouble(arg, args: args, index: &idx)
            case "--send-spacing":
                opts.globalSendSpacingSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--max-stale":
                opts.maxStaleSends = try requireNonNegativeInt(arg, args: args, index: &idx)
            case "--restore-focus":
                opts.restoreFocus = true
            case "--follow-sidebar":
                opts.followSidebar = true
            case "--stall-timeout":
                opts.stallTimeoutSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--max-stall-recoveries":
                opts.maxStallRecoveries = try requireNonNegativeInt(arg, args: args, index: &idx)
            case "--wake-grace":
                opts.wakeGraceSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            default:
                throw CLIParseError.unknownFlag(arg)
            }
            idx += 1
        }

        if !opts.enableApprove && !opts.enableContinue {
            throw CLIParseError.invalidConfiguration("Cannot combine --no-approve and --no-continue; nothing left to run.")
        }

        return .run(global, opts)
    }

    private static func parseApprove(_ args: [String]) throws -> CLICommand {
        var global = GlobalOptions()
        var opts = ApprovalOptions()
        var idx = 0

        while idx < args.count {
            let arg = args[idx]
            if arg == "-h" || arg == "--help" {
                return .help(topic: "approve")
            }
            if try consumeGlobalFlag(arg, args: args, index: &idx, into: &global) {
                continue
            }

            switch arg {
            case "-a", "--action":
                opts.action = try requireAction(arg, args: args, index: &idx)
            case "-l", "--label":
                opts.customLabels.append(try requireValue(arg, args: args, index: &idx))
            case "-c", "--contains":
                opts.containsMatch = true
            case "--strict-shortcut":
                opts.strictShortcutOnly = true
            case "-w", "--watch":
                opts.watch = true
            case "-i", "--interval":
                opts.interval = try requirePositiveDouble(arg, args: args, index: &idx)
            case "--cooldown":
                opts.cooldown = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--no-mouse-fallback":
                opts.mouseFallback = false
            default:
                throw CLIParseError.unknownFlag(arg)
            }
            idx += 1
        }

        return .approve(global, opts)
    }

    private static func parseContinue(_ args: [String]) throws -> CLICommand {
        var global = GlobalOptions()
        var opts = ContinueOptions()
        var idx = 0

        while idx < args.count {
            let arg = args[idx]
            if arg == "-h" || arg == "--help" {
                return .help(topic: "continue")
            }
            if try consumeGlobalFlag(arg, args: args, index: &idx, into: &global) {
                continue
            }

            switch arg {
            case "-m", "--message", "--msg":
                opts.message = try requireValue(arg, args: args, index: &idx)
            case "-i", "--interval":
                opts.interval = try requirePositiveDouble(arg, args: args, index: &idx)
            case "--idle":
                opts.idleConfirmSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--cooldown":
                opts.cooldownSeconds = try requireNonNegativeDouble(arg, args: args, index: &idx)
            case "--max", "--max-sends":
                opts.maxSendCount = try requireNonNegativeInt(arg, args: args, index: &idx)
            case "--immediate":
                opts.sendIfInitiallyIdle = true
            case "--stop-keyword":
                opts.customStopKeywords.append(try requireValue(arg, args: args, index: &idx))
            default:
                throw CLIParseError.unknownFlag(arg)
            }
            idx += 1
        }

        return .autoContinue(global, opts)
    }

    private static func parseInspect(_ args: [String]) throws -> CLICommand {
        var global = GlobalOptions()
        var opts = InspectOptions()
        var idx = 0

        while idx < args.count {
            let arg = args[idx]
            if arg == "-h" || arg == "--help" {
                return .help(topic: "inspect")
            }
            if try consumeGlobalFlag(arg, args: args, index: &idx, into: &global) {
                continue
            }

            switch arg {
            case "-a", "--action":
                opts.action = try requireAction(arg, args: args, index: &idx)
            case "-l", "--label":
                opts.customLabels.append(try requireValue(arg, args: args, index: &idx))
            case "-c", "--contains":
                opts.containsMatch = true
            case "--strict-shortcut":
                opts.strictShortcutOnly = true
            case "--stop-keyword":
                opts.customStopKeywords.append(try requireValue(arg, args: args, index: &idx))
            case "--show-i18n":
                opts.showI18n = true
            default:
                throw CLIParseError.unknownFlag(arg)
            }
            idx += 1
        }

        return .inspect(global, opts)
    }

    // MARK: - Helpers

    private static func consumeGlobalFlag(
        _ arg: String,
        args: [String],
        index: inout Int,
        into global: inout GlobalOptions
    ) throws -> Bool {
        switch arg {
        case "--bundle-id":
            global.bundleID = try requireValue(arg, args: args, index: &index)
        case "--app":
            global.appName = try requireValue(arg, args: args, index: &index)
        case "--window-id":
            let raw = try requireValue(arg, args: args, index: &index)
            guard let id = UInt32(raw), id != 0 else {
                throw CLIParseError.invalidNumber(flag: arg, value: raw)
            }
            global.windowID = id
        case "--no-browser-fallback":
            global.allowBrowserFallback = false
        case "--locale":
            let val = try requireValue(arg, args: args, index: &index)
            if val.lowercased() == "all" {
                global.loadAllLocales = true
            } else {
                global.locales.append(val)
            }
        case "--no-prompt":
            global.promptPermission = false
        case "-n", "--dry-run":
            global.dryRun = true
        case "-v", "--debug":
            global.debug = true
        case "-q", "--quiet":
            global.quiet = true
        case "--no-color":
            global.noColor = true
        default:
            return false
        }
        index += 1
        return true
    }

    private static func requireValue(_ flag: String, args: [String], index: inout Int) throws -> String {
        guard index + 1 < args.count else {
            throw CLIParseError.missingValue(flag)
        }
        index += 1
        return args[index]
    }

    private static func requirePositiveDouble(_ flag: String, args: [String], index: inout Int) throws -> Double {
        let raw = try requireValue(flag, args: args, index: &index)
        guard let value = Double(raw), value > 0, value.isFinite else {
            throw CLIParseError.invalidNumber(flag: flag, value: raw)
        }
        return value
    }

    private static func requireNonNegativeDouble(_ flag: String, args: [String], index: inout Int) throws -> Double {
        let raw = try requireValue(flag, args: args, index: &index)
        guard let value = Double(raw), value >= 0, value.isFinite else {
            throw CLIParseError.invalidNumber(flag: flag, value: raw)
        }
        return value
    }

    private static func requireNonNegativeInt(_ flag: String, args: [String], index: inout Int) throws -> Int {
        let raw = try requireValue(flag, args: args, index: &index)
        guard let value = Int(raw), value >= 0 else {
            throw CLIParseError.invalidNumber(flag: flag, value: raw)
        }
        return value
    }

    private static func requireAction(_ flag: String, args: [String], index: inout Int) throws -> PermissionAction {
        let raw = try requireValue(flag, args: args, index: &index).lowercased()
        guard let action = PermissionAction(rawValue: raw) else {
            throw CLIParseError.invalidAction(raw)
        }
        return action
    }

    /// Splits `--flag=value` into `["--flag", "value"]`, respecting `--` end-of-options markers.
    private static func expandEqualsArguments(_ raw: [String]) -> [String] {
        var expanded: [String] = []
        var passthrough = false
        for arg in raw {
            if passthrough {
                expanded.append(arg)
                continue
            }
            if arg == "--" {
                passthrough = true
                continue
            }
            if arg.hasPrefix("--"), let eqIdx = arg.firstIndex(of: "=") {
                let key = String(arg[..<eqIdx])
                let val = String(arg[arg.index(after: eqIdx)...])
                expanded.append(key)
                expanded.append(val)
            } else {
                expanded.append(arg)
            }
        }
        return expanded
    }

    // MARK: - Help Text

    public static func helpText(for topic: String?) -> String {
        switch topic {
        case "run":
            return """
            Usage: \(AppInfo.name) run [options]

            Unified watcher that auto-clicks Gemini.app permission prompts AND automatically
            sends a continue message when Gemini finishes responding and stays idle.
            Works across all Gemini.app UI languages by reading its native localization bundle.

            Approval options:
              -a, --action <type>          Permission action: allow, allow-chat, allow-always, deny (default: allow)
              -l, --label <text>           Custom button label override (repeatable)
              -c, --contains               Use substring matching for --label
                  --strict-shortcut        Only match shortcut-annotated permission buttons
                  --approval-cooldown <s>  Cooldown after clicking a permission button (default: 0.8)
                  --no-mouse-fallback      Disable CGEvent mouse-click fallback if AXPress fails
                  --no-approve             Disable permission prompt auto-clicking

            Auto-continue options:
              -m, --message <text>         Message to send when idle (alias: --msg; default: "Continue")
                  --idle <sec>             Sustained idle duration before sending (default: 4.0)
                  --cooldown <sec>         Minimum seconds between sends (default: 10.0)
                  --max <count>            Maximum automatic sends; 0 = unlimited (default: 0)
                  --immediate              Send once if already idle at startup
                  --stop-keyword <text>    Additional stop-button substring keyword (repeatable)
                  --no-continue            Disable auto-continue message sending

            Multi-window & event-driven options:
                  --all-windows            Monitor all visible Gemini windows with isolated state machines (alias: --multi-window)
                  --event-driven           Use AXObserver notifications + heartbeat fallback instead of pure polling (alias: --events)
                  --debounce <sec>         Debounce window for coalescing AX notifications (default: 0.25)
                  --heartbeat <sec>        Fallback heartbeat interval in event-driven mode (default: 2.0)
                  --send-spacing <sec>     Minimum spacing between foreground sends across tasks (default: 1.5)
                  --max-stale <count>      Pause a task after N consecutive sends with unchanged content hash (default: 0 = off)
                  --restore-focus          Restore previous frontmost app after sending a continue message
                  --follow-sidebar         Auto-click sidebar conversations marked "Needs attention" / "需要注意"
                  --stall-timeout <sec>    Stop & recover a stalled working step after N seconds unchanged (default: 0 = off)
                  --max-stall-recoveries N Maximum stall recoveries per task (default: 3)
                  --wake-grace <sec>       Grace cooldown after system sleep/wake before acting (default: 8.0)

            Loop & global options:
              -i, --interval <sec>         Polling interval in seconds (default: 0.75)
            \(sharedOptionsHelp)
            """
        case "approve":
            return """
            Usage: \(AppInfo.name) approve [options]

            Locate and click a Gemini.app permission confirmation button (default: Allow / ⌘+Return).
            Runs once by default; pass --watch to monitor continuously.

            Options:
              -a, --action <type>          Permission action: allow, allow-chat, allow-always, deny (default: allow)
              -l, --label <text>           Custom button label override (repeatable)
              -c, --contains               Use substring matching for --label
                  --strict-shortcut        Only match shortcut-annotated permission buttons
              -w, --watch                  Continuously watch and click matching buttons
              -i, --interval <sec>         Poll interval in watch mode (default: 0.5)
                  --cooldown <sec>         Cooldown after clicking in watch mode (default: 0.8)
                  --no-mouse-fallback      Disable CGEvent mouse-click fallback if AXPress fails
            \(sharedOptionsHelp)
            """
        case "continue":
            return """
            Usage: \(AppInfo.name) continue [options]

            Monitor Gemini.app and automatically send a message once generation stops and remains idle.

            Options:
              -m, --message <text>         Message to send when idle (alias: --msg; default: "Continue")
              -i, --interval <sec>         Poll interval in seconds (default: 1.5)
                  --idle <sec>             Sustained idle duration before sending (default: 4.0)
                  --cooldown <sec>         Minimum seconds between sends (default: 10.0)
                  --max <count>            Maximum automatic sends; 0 = unlimited (default: 0)
                  --immediate              Send once if already idle at startup
                  --stop-keyword <text>    Additional stop-button substring keyword (repeatable)
            \(sharedOptionsHelp)
            """
        case "inspect":
            return """
            Usage: \(AppInfo.name) inspect [options]

            Inspect the resolved Gemini.app window, detected locales, visible buttons, input element,
            and live i18n matcher classifications.

            Options:
              -a, --action <type>          Highlight permission matches for action (default: allow)
              -l, --label <text>           Test custom button label override (repeatable)
              -c, --contains               Use substring matching for --label
                  --strict-shortcut        Only match shortcut-annotated permission buttons
                  --stop-keyword <text>    Test additional stop-button keyword (repeatable)
                  --show-i18n              Print loaded localization templates and keywords
            \(sharedOptionsHelp)
            """
        default:
            return """
            \(AppInfo.name) \(AppInfo.version) — Locale-independent macOS automation CLI for Gemini.app

            Usage:
              \(AppInfo.name) <command> [options]

            Commands:
              run         Auto-approve permission prompts AND auto-continue when idle
              approve     Find and click a permission prompt button (once or --watch)
              continue    Monitor Gemini.app and send a continue message when idle
              inspect     Inspect visible buttons, input field, and active i18n rules
              version     Print version information
              help        Show help for a command

            Examples:
              \(AppInfo.name) run --message "Continue"
              \(AppInfo.name) run --action allow-chat --msg "继续" --idle 5
              \(AppInfo.name) approve --watch --action allow
              \(AppInfo.name) continue --msg "Keep going" --max 10
              \(AppInfo.name) inspect --show-i18n

            Run '\(AppInfo.name) <command> --help' for detailed options on any command.
            """
        }
    }

    private static let sharedOptionsHelp = """
              --bundle-id <id>             Target bundle ID (default: com.google.GeminiMacOS)
              --app <name>                 Target app or window name fallback (default: Gemini)
              --window-id <id>             Restrict actions to this native CGWindowID; send through Accessibility
              --no-browser-fallback        Disable Chrome/Safari/Arc/Edge/Brave window matching
              --locale <code|all>          Force extra .lproj locale(s), or 'all' (repeatable)
              --no-prompt                  Do not prompt for Accessibility permission
          -n, --dry-run                    Detect and log actions without clicking or sending
          -v, --debug                      Enable verbose diagnostic logging
          -q, --quiet                      Suppress non-error output
              --no-color                   Disable ANSI color output
          -h, --help                       Show this help message
        """
}
