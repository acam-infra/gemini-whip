import XCTest
@testable import GeminiWhipCore

final class CLIParserTests: XCTestCase {
    func testNoArgsShowsHelp() throws {
        XCTAssertEqual(try CLIParser.parse([]), .help(topic: nil))
    }

    func testVersionFlag() throws {
        XCTAssertEqual(try CLIParser.parse(["--version"]), .version)
        XCTAssertEqual(try CLIParser.parse(["version"]), .version)
    }

    func testRunSubcommandWithEqualsAndFlags() throws {
        let cmd = try CLIParser.parse([
            "run",
            "--action=allow-chat",
            "--msg", "继续",
            "--idle=5.5",
            "--cooldown", "12",
            "--approval-cooldown", "1.2",
            "--interval", "0.5",
            "--max", "3",
            "--immediate",
            "--locale", "ja",
            "--locale", "all",
            "--dry-run",
            "--debug",
        ])

        guard case .run(let global, let opts) = cmd else {
            return XCTFail("Expected .run command")
        }
        XCTAssertEqual(opts.approval.action, .allowChat)
        XCTAssertEqual(opts.autoContinue.message, "继续")
        XCTAssertEqual(opts.autoContinue.idleConfirmSeconds, 5.5)
        XCTAssertEqual(opts.autoContinue.cooldownSeconds, 12.0)
        XCTAssertEqual(opts.approval.cooldown, 1.2)
        XCTAssertEqual(opts.interval, 0.5)
        XCTAssertEqual(opts.autoContinue.maxSendCount, 3)
        XCTAssertTrue(opts.autoContinue.sendIfInitiallyIdle)
        XCTAssertEqual(global.locales, ["ja"])
        XCTAssertTrue(global.loadAllLocales)
        XCTAssertTrue(global.dryRun)
        XCTAssertTrue(global.debug)
    }

    func testApproveSubcommand() throws {
        let cmd = try CLIParser.parse([
            "approve",
            "-w",
            "-a", "deny",
            "-l", "Custom Allow",
            "-c",
            "--no-mouse-fallback",
            "--window-id", "1866",
            "-q",
        ])

        guard case .approve(let global, let opts) = cmd else {
            return XCTFail("Expected .approve command")
        }
        XCTAssertTrue(opts.watch)
        XCTAssertEqual(opts.action, .deny)
        XCTAssertEqual(opts.customLabels, ["Custom Allow"])
        XCTAssertTrue(opts.containsMatch)
        XCTAssertFalse(opts.mouseFallback)
        XCTAssertTrue(global.quiet)
        XCTAssertEqual(global.targetConfig.windowID, 1866)
    }

    func testContinueSubcommand() throws {
        let cmd = try CLIParser.parse([
            "continue",
            "--message", "Keep going",
            "--stop-keyword", "cancel",
            "--app", "Gemini",
        ])

        guard case .autoContinue(let global, let opts) = cmd else {
            return XCTFail("Expected .autoContinue command")
        }
        XCTAssertEqual(global.appName, "Gemini")
        XCTAssertEqual(opts.message, "Keep going")
        XCTAssertEqual(opts.customStopKeywords, ["cancel"])
    }

    func testInvalidCombinationsThrow() {
        XCTAssertThrowsError(try CLIParser.parse(["run", "--no-approve", "--no-continue"])) { error in
            guard case CLIParseError.invalidConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        XCTAssertThrowsError(try CLIParser.parse(["approve", "--action", "invalid"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidAction("invalid"))
        }

        XCTAssertThrowsError(try CLIParser.parse(["approve", "--interval", "0"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidNumber(flag: "--interval", value: "0"))
        }

        XCTAssertThrowsError(try CLIParser.parse(["unknown"])) { error in
            XCTAssertEqual(error as? CLIParseError, .unknownCommand("unknown"))
        }
    }

    func testRunMultiWindowAndEventDrivenFlags() throws {
        let cmd = try CLIParser.parse([
            "run",
            "--all-windows",
            "--event-driven",
            "--debounce=0.3",
            "--heartbeat", "2.5",
            "--send-spacing", "1.8",
            "--max-stale", "2",
            "--restore-focus",
            "--follow-sidebar",
            "--stall-timeout", "600",
            "--max-stall-recoveries", "3",
            "--wake-grace", "10",
        ])

        guard case .run(_, let opts) = cmd else {
            return XCTFail("Expected .run command")
        }
        XCTAssertTrue(opts.allWindows)
        XCTAssertTrue(opts.eventDriven)
        XCTAssertEqual(opts.debounceSeconds, 0.3)
        XCTAssertEqual(opts.heartbeatSeconds, 2.5)
        XCTAssertEqual(opts.globalSendSpacingSeconds, 1.8)
        XCTAssertEqual(opts.maxStaleSends, 2)
        XCTAssertTrue(opts.restoreFocus)
        XCTAssertTrue(opts.followSidebar)
        XCTAssertEqual(opts.stallTimeoutSeconds, 600.0)
        XCTAssertEqual(opts.maxStallRecoveries, 3)
        XCTAssertEqual(opts.wakeGraceSeconds, 10.0)
    }
}
