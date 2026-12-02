import AppKit
import CoreGraphics
import Darwin
import Foundation

// Async-signal-safe termination flag set by SIGINT / SIGTERM handlers.
nonisolated(unsafe) private var gTerminationRequested: sig_atomic_t = 0

private func handleTerminationSignal(_: Int32) {
    gTerminationRequested = 1
}

/// Top-level command executor integrating Accessibility inspection, i18n matching,
/// button clicking, and auto-continue state transitions.
public final class Runner {
    private let catalogCache = LocalizationCatalogCache()
    private static let sidebarUserIdleSeconds: TimeInterval = 20

    private static func userIsIdleForSidebarSwitch() -> Bool {
        let activity: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        return activity.allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= sidebarUserIdleSeconds
        }
    }

    public init() {}

    public func execute(_ arguments: [String]) -> Int32 {
        let command: CLICommand
        do {
            command = try CLIParser.parse(arguments)
        } catch {
            fputs("error: \(error)\n", stderr)
            return 2
        }

        switch command {
        case .version:
            print("\(AppInfo.name) \(AppInfo.version)")
            return 0
        case .help(let topic):
            print(CLIParser.helpText(for: topic))
            return 0
        case .run(let global, let opts):
            return executeRun(global: global, opts: opts)
        case .approve(let global, let opts):
            return executeApprove(global: global, opts: opts)
        case .autoContinue(let global, let opts):
            return executeContinue(global: global, opts: opts)
        case .inspect(let global, let opts):
            return executeInspect(global: global, opts: opts)
        }
    }

    // MARK: - Unified Run Mode

    private func executeRun(global: GlobalOptions, opts: RunOptions) -> Int32 {
        if opts.allWindows || opts.eventDriven || opts.followSidebar || opts.stallTimeoutSeconds > 0 {
            return executeMultiTaskRun(global: global, opts: opts)
        }
        let logger = Logger(quiet: global.quiet, debugEnabled: global.debug, noColor: global.noColor)
        guard ensurePermission(global: global, logger: logger) else { return 3 }
        installSignalHandlers()

        var state = ContinueStateMachine(
            idleConfirmSeconds: opts.autoContinue.idleConfirmSeconds,
            cooldownSeconds: opts.autoContinue.cooldownSeconds,
            maxSendCount: opts.autoContinue.maxSendCount,
            sendIfInitiallyIdle: opts.autoContinue.sendIfInitiallyIdle
        )
        var lastApprovalDate = Date.distantPast
        var approvalCount = 0
        var loggedMissingApp = false
        var loggedLocaleBanner = false

        var summaryParts: [String] = []
        if opts.enableApprove {
            let labelDesc = opts.approval.customLabels.isEmpty
                ? "action=\(opts.approval.action.displayName)"
                : "labels=\(opts.approval.customLabels)"
            summaryParts.append("auto-approve(\(labelDesc))")
        }
        if opts.enableContinue {
            summaryParts.append("auto-continue(msg=\"\(opts.autoContinue.message)\", idle=\(opts.autoContinue.idleConfirmSeconds)s)")
        }
        if global.dryRun {
            summaryParts.append("dry-run")
        }

        logger.info("Starting \(AppInfo.name) run for \(global.appName) [\(summaryParts.joined(separator: ", "))]. Press Ctrl+C to stop.")

        while !isTerminationRequested() {
            var sleepDuration = opts.interval
            var exitCode: Int32?

            autoreleasepool {
                let resolution = TargetResolver.resolve(config: global.targetConfig)
                guard let match = resolution.match else {
                    if !resolution.hasRunningApp {
                        if !loggedMissingApp {
                            logger.warn("Waiting for \(global.appName) (\(global.bundleID)) to launch...")
                            loggedMissingApp = true
                        }
                        state.resetForMissingApp()
                    } else if global.debug {
                        logger.debug("\(global.appName) is running, but no visible window was found: \(resolution.debugNotes.joined(separator: "; "))")
                    }
                    return
                }
                loggedMissingApp = false

                let catalog = catalogCache.catalog(
                    for: match,
                    explicitLocales: global.locales,
                    loadAllLocales: global.loadAllLocales
                )
                if !loggedLocaleBanner {
                    let localesDesc = catalog.loadedLocales.isEmpty ? "fallback-only" : catalog.loadedLocales.joined(separator: ", ")
                    logger.info("Connected to \(match.app.localizedName ?? global.appName) (pid=\(match.app.processIdentifier), source=\(match.source), locales=[\(localesDesc)]).")
                    loggedLocaleBanner = true
                }

                let matcher = ButtonMatcher(catalog: catalog, customStopKeywords: opts.autoContinue.customStopKeywords)
                let snapshot = WindowInspector.inspect(match: match, includeAllAppWindows: global.windowID == nil)
                let now = Date()

                // 1. Check permission buttons first so waiting approval prompts never trigger premature continue sends.
                if opts.enableApprove,
                   let hit = findBestPermissionButton(in: snapshot.buttons, matcher: matcher, opts: opts.approval)
                {
                    if opts.enableContinue {
                        state.recordPermissionActivity(contentHash: snapshot.contentHash)
                    }

                    if now.timeIntervalSince(lastApprovalDate) >= opts.approval.cooldown {
                        if global.dryRun {
                            approvalCount += 1
                            lastApprovalDate = now
                            logger.info("[dry-run] Would click permission button (\(hit.match.reason)): \(hit.button.descriptor.summary)")
                            sleepDuration = max(opts.interval, opts.approval.cooldown)
                            return
                        }

                        let clickResult = ButtonClicker.click(
                            hit.button,
                            in: match.app,
                            mouseFallback: opts.approval.mouseFallback && global.windowID == nil
                        )
                        if clickResult.succeeded {
                            approvalCount += 1
                            lastApprovalDate = Date()
                            let detailSuffix = clickResult.detail.map { " [\($0)]" } ?? ""
                            logger.success("Approved #\(approvalCount) via \(clickResult.method)\(detailSuffix) (\(hit.match.reason)): \(hit.button.descriptor.summary)")
                            sleepDuration = max(opts.interval, opts.approval.cooldown)
                        } else {
                            logger.error("Failed to click permission button (\(clickResult.detail ?? clickResult.method)): \(hit.button.descriptor.summary)")
                        }
                    }
                    return
                }

                // 2. Evaluate auto-continue state machine.
                guard opts.enableContinue else { return }

                let stopHit = findStopButton(in: snapshot.buttons, matcher: matcher)
                let decision = state.evaluate(
                    hasStopButton: stopHit != nil,
                    contentHash: snapshot.contentHash,
                    now: now
                )

                if global.debug {
                    logger.debug(
                        "src=\(match.source) title=\"\(match.windowTitle)\" stop=\(stopHit?.match.matchedText ?? "none") decision=\(decision) hasInput=\(snapshot.inputElement != nil) buttons=\(snapshot.buttons.count)"
                    )
                }

                switch decision {
                case .becameWorking:
                    logger.info("Detected \(global.appName) is working...")
                case .stillWorking, .waitingIdle, .idleNoPriorWork:
                    break
                case .idleConfirmationStarted(let confirmSec):
                    logger.info("Detected \(global.appName) may have stopped; confirming for \(String(format: "%.1f", confirmSec))s...")
                case .maxSendCountReached(let max):
                    logger.info("Reached maximum auto-continue sends (\(max)). Exiting.")
                    exitCode = 0
                case .shouldSend(let sendNum):
                    if global.dryRun {
                        logger.info("[dry-run] Would send continue #\(sendNum): \"\(opts.autoContinue.message)\"")
                        state.recordMessageSent(now: Date(), postSendContentHash: snapshot.contentHash)
                    } else {
                        logger.success("Idle confirmed. Sending continue #\(sendNum): \"\(opts.autoContinue.message)\"")
                        guard MessageSender.send(
                            message: opts.autoContinue.message,
                            to: match,
                            inputElement: snapshot.inputElement,
                            restorePreviousApp: opts.restoreFocus,
                            inBackground: global.windowID != nil
                        ) else {
                            logger.warn("Continue was not sent: the target composer could not be used safely.")
                            return
                        }
                        if global.windowID != nil { logger.success("Sent continue #\(sendNum) via AXPress.") }
                        interruptibleSleep(0.3)
                        let afterSnapshot = WindowInspector.inspect(match: match, includeAllAppWindows: global.windowID == nil)
                        state.recordMessageSent(now: Date(), postSendContentHash: afterSnapshot.contentHash)
                    }
                }
            }

            if let exitCode {
                return exitCode
            }
            interruptibleSleep(sleepDuration)
        }

        logger.info("Stopped. Summary: \(approvalCount) approval(s) clicked, \(state.sentCount) continue message(s) sent.")
        return 0
    }


    // MARK: - Multi-Window & Event-Driven Run Mode

    private func executeMultiTaskRun(global: GlobalOptions, opts: RunOptions) -> Int32 {
        let logger = Logger(quiet: global.quiet, debugEnabled: global.debug, noColor: global.noColor)
        guard ensurePermission(global: global, logger: logger) else { return 3 }
        installSignalHandlers()

        let coordinatorConfig = MultiTaskConfig(
            enableApprove: opts.enableApprove,
            enableContinue: opts.enableContinue,
            enableSidebarFollow: opts.followSidebar,
            approvalAction: opts.approval.action,
            customApprovalLabels: opts.approval.customLabels,
            approvalContainsMatch: opts.approval.containsMatch,
            strictShortcutOnly: opts.approval.strictShortcutOnly,
            approvalCooldownSeconds: opts.approval.cooldown,
            continueMessage: opts.autoContinue.message,
            idleConfirmSeconds: opts.autoContinue.idleConfirmSeconds,
            continueCooldownSeconds: opts.autoContinue.cooldownSeconds,
            maxSendCountPerTask: opts.autoContinue.maxSendCount,
            sendIfInitiallyIdle: opts.autoContinue.sendIfInitiallyIdle,
            globalSendSpacingSeconds: opts.globalSendSpacingSeconds,
            missingGraceSeconds: max(5.0, opts.interval * 4.0),
            maxStaleSendsPerTask: opts.maxStaleSends,
            wakeGraceSeconds: opts.wakeGraceSeconds,
            stallTimeoutSeconds: opts.stallTimeoutSeconds,
            maxStallRecoveriesPerTask: opts.maxStallRecoveries
        )
        var coordinator = MultiTaskCoordinator(config: coordinatorConfig)
        var planner = EventTriggerPlanner(
            debounceSeconds: opts.debounceSeconds,
            heartbeatSeconds: opts.eventDriven ? opts.heartbeatSeconds : opts.interval,
            minScanIntervalSeconds: opts.eventDriven ? min(0.15, opts.interval) : opts.interval
        )

        var eventMonitor: AXEventMonitor?
        if opts.eventDriven {
            eventMonitor = AXEventMonitor { kind in
                planner.recordEvent(kind, at: Date())
            }
        }
        defer { eventMonitor?.detach() }

        var loggedMissingApp = false
        var loggedLocaleBanner = false

        var summaryParts: [String] = []
        if opts.allWindows { summaryParts.append("multi-window") }
        if opts.followSidebar { summaryParts.append("follow-sidebar") }
        if opts.stallTimeoutSeconds > 0 { summaryParts.append("stall-recovery=\(Int(opts.stallTimeoutSeconds))s") }
        if opts.eventDriven {
            summaryParts.append("event-driven(debounce=\(opts.debounceSeconds)s, heartbeat=\(opts.heartbeatSeconds)s)")
        }
        if opts.enableApprove {
            summaryParts.append("auto-approve(action=\(opts.approval.action.displayName))")
        }
        if opts.enableContinue {
            summaryParts.append("auto-continue(msg=\"\(opts.autoContinue.message)\", idle=\(opts.autoContinue.idleConfirmSeconds)s)")
        }
        if global.dryRun { summaryParts.append("dry-run") }

        logger.info("Starting \(AppInfo.name) run for \(global.appName) [\(summaryParts.joined(separator: ", "))]. Press Ctrl+C to stop.")

        while !isTerminationRequested() {
            let now = Date()
            let decision = planner.nextDecision(at: now)
            switch decision {
            case .wait(let deadline):
                let waitSec = max(0.01, min(0.1, deadline.timeIntervalSinceNow))
                if opts.eventDriven {
                    _ = CFRunLoopRunInMode(.defaultMode, waitSec, true)
                } else {
                    interruptibleSleep(waitSec)
                }
                continue
            case .scanNow(let reason):
                if global.debug {
                    logger.debug("Trigger scan: \(reason)")
                }
            }

            var exitCode: Int32?

            autoreleasepool {
                let resolution = TargetResolver.resolveAll(config: global.targetConfig)
                let activeEntries: [TargetWindowEntry]
                if opts.allWindows {
                    activeEntries = resolution.windows
                } else if let first = resolution.windows.first {
                    activeEntries = [first]
                } else {
                    activeEntries = []
                }

                guard !activeEntries.isEmpty, let primaryMatch = resolution.primaryMatch else {
                    if !resolution.hasRunningApp {
                        if !loggedMissingApp {
                            logger.warn("Waiting for \(global.appName) (\(global.bundleID)) to launch...")
                            loggedMissingApp = true
                        }
                        eventMonitor?.detach()
                    }
                    _ = coordinator.tick(
                        snapshots: [],
                        matcher: ButtonMatcher(catalog: catalogCache.catalog(for: nil, explicitLocales: global.locales, loadAllLocales: global.loadAllLocales)),
                        now: Date()
                    )
                    return
                }
                loggedMissingApp = false

                if opts.eventDriven, let monitor = eventMonitor {
                    let pid = primaryMatch.app.processIdentifier
                    if monitor.attachedPID != pid {
                        let count = monitor.attach(to: pid)
                        if global.debug {
                            logger.debug("Attached AXObserver to pid=\(pid) (\(count) notifications subscribed).")
                        }
                    }
                }

                let catalog = catalogCache.catalog(
                    for: primaryMatch,
                    explicitLocales: global.locales,
                    loadAllLocales: global.loadAllLocales
                )
                if !loggedLocaleBanner {
                    let localesDesc = catalog.loadedLocales.isEmpty ? "fallback-only" : catalog.loadedLocales.joined(separator: ", ")
                    logger.info("Connected to \(primaryMatch.app.localizedName ?? global.appName) (pid=\(primaryMatch.app.processIdentifier), windows=\(activeEntries.count), locales=[\(localesDesc)]).")
                    loggedLocaleBanner = true
                }

                let matcher = ButtonMatcher(catalog: catalog, customStopKeywords: opts.autoContinue.customStopKeywords)

                // Inspect each target window independently.
                var snapshots: [TaskSnapshot] = []
                var entryByID: [TaskTargetID: TargetWindowEntry] = [:]
                var rawSnapshotByID: [TaskTargetID: WindowSnapshot] = [:]

                for entry in activeEntries {
                    let winSnap = WindowInspector.inspectWindow(entry.window, in: entry.app)
                    entryByID[entry.id] = entry
                    rawSnapshotByID[entry.id] = winSnap
                    snapshots.append(TaskSnapshot(
                        id: entry.id,
                        title: entry.windowTitle,
                        buttons: winSnap.buttons.map(\.descriptor),
                        hasInput: winSnap.inputElement != nil,
                        contentHash: winSnap.contentHash
                    ))
                }

                let tickNow = Date()
                let result = coordinator.tick(
                    snapshots: snapshots, matcher: matcher, now: tickNow,
                    allowSidebarSwitching: !opts.followSidebar || global.dryRun || Self.userIsIdleForSidebarSwitch()
                )

                for event in result.events {
                    switch event {
                    case .becameWorking(let tid):
                        logger.info("[\(tid)] Detected working...")
                    case .idleConfirmationStarted(let tid, let sec):
                        logger.info("[\(tid)] May have stopped; confirming idle for \(String(format: "%.1f", sec))s...")
                    case .maxSendCountReached(let tid, let max):
                        logger.info("[\(tid)] Reached maximum auto-continue sends (\(max)).")
                    case .pausedStaleHash(let tid, let count):
                        logger.warn("[\(tid)] Paused after \(count) consecutive sends with unchanged content.")
                    case .stallRecoveryExhausted(let tid, let maxRec):
                        logger.warn("[\(tid)] Exhausted step-stall recovery budget (\(maxRec)).")
                    case .wakeGraceEntered(let gap, let grace):
                        logger.info("Detected sleep/freeze gap (\(String(format: "%.0f", gap))s); entering \(String(format: "%.1f", grace))s wake grace period.")
                    case .taskRemoved(let tid):
                        if global.debug { logger.debug("[\(tid)] Window closed; pruned task state.") }
                    }
                }

                for action in result.actions {
                    switch action {
                    case .approvePermission(let tid, let btnIdx, let match):
                        guard let entry = entryByID[tid],
                              let rawSnap = rawSnapshotByID[tid],
                              btnIdx < rawSnap.buttons.count
                        else { continue }
                        let button = rawSnap.buttons[btnIdx]
                        if global.dryRun {
                            coordinator.recordApprovalCompleted(taskID: tid, now: Date())
                            logger.info("[dry-run] [\(tid)] Would click permission button (\(match.reason)): \(button.descriptor.summary)")
                        } else {
                            let clickResult = ButtonClicker.click(
                                button,
                                in: entry.app,
                                mouseFallback: opts.approval.mouseFallback && global.windowID == nil
                            )
                            if clickResult.succeeded {
                                coordinator.recordApprovalCompleted(taskID: tid, now: Date())
                                let detailSuffix = clickResult.detail.map { " [\($0)]" } ?? ""
                                logger.success("[\(tid)] Approved #\(coordinator.totalApprovalCount) via \(clickResult.method)\(detailSuffix) (\(match.reason)): \(button.descriptor.summary)")
                            } else {
                                logger.error("[\(tid)] Failed to click permission button (\(clickResult.detail ?? clickResult.method)): \(button.descriptor.summary)")
                            }
                        }

                    case .stopStalledTask(let tid, let btnIdx, let recNum):
                        guard let entry = entryByID[tid],
                              let rawSnap = rawSnapshotByID[tid],
                              btnIdx < rawSnap.buttons.count
                        else { continue }
                        let button = rawSnap.buttons[btnIdx]
                        if global.dryRun {
                            coordinator.recordStallStopCompleted(taskID: tid, now: Date())
                            logger.info("[dry-run] [\(tid)] Would click Stop for stall recovery #\(recNum): \(button.descriptor.summary)")
                        } else {
                            let clickResult = ButtonClicker.click(
                                button, in: entry.app, mouseFallback: opts.approval.mouseFallback && global.windowID == nil
                            )
                            if clickResult.succeeded {
                                coordinator.recordStallStopCompleted(taskID: tid, now: Date())
                                logger.warn("[\(tid)] Clicked Stop for stall recovery #\(recNum) via \(clickResult.method); will send continue once stopped.")
                            } else {
                                logger.error("[\(tid)] Failed to click Stop for stall recovery #\(recNum): \(clickResult.detail ?? clickResult.method)")
                            }
                        }

                    case .focusSidebarConversation(let tid, let btnIdx, let convID):
                        guard let entry = entryByID[tid],
                              let rawSnap = rawSnapshotByID[tid],
                              btnIdx < rawSnap.buttons.count
                        else { continue }
                        let button = rawSnap.buttons[btnIdx]
                        if global.dryRun {
                            coordinator.recordSidebarSwitchCompleted(taskID: tid, now: Date())
                            logger.info("[dry-run] [\(tid)] Would focus sidebar needs-attention conversation \(convID): \(button.descriptor.summary)")
                        } else {
                            guard Self.userIsIdleForSidebarSwitch() else {
                                coordinator.recordSidebarSwitchDeferred(conversationID: convID)
                                continue
                            }
                            guard let sidebar = matcher.matchSidebarConversation(button.descriptor) else { continue }
                            let clickResult = ButtonClicker.click(
                                button, in: entry.app, mouseFallback: false
                            ) {
                                // A native sidebar AXPress can switch views while returning attributeUnsupported.
                                for _ in 0..<6 {
                                    self.interruptibleSleep(0.20)
                                    if let title = AXHelpers.copyString(entry.window, kAXTitleAttribute),
                                       sidebar.matchesWindowTitle(title)
                                    {
                                        return true
                                    }
                                }
                                return false
                            }
                            if clickResult.succeeded {
                                coordinator.recordSidebarSwitchCompleted(taskID: tid, now: Date())
                                let detail = clickResult.detail.map { " [\($0)]" } ?? ""
                                logger.info("[\(tid)] Focused sidebar needs-attention conversation \(convID) via \(clickResult.method).\(detail)")
                            } else {
                                logger.error("[\(tid)] Failed to focus sidebar conversation \(convID): \(clickResult.detail ?? clickResult.method)")
                            }
                        }

                    case .sendContinue(let tid, let message, let sendNum):
                        guard let entry = entryByID[tid],
                              let rawSnap = rawSnapshotByID[tid]
                        else { continue }
                        if global.dryRun {
                            logger.info("[dry-run] [\(tid)] Would send continue #\(sendNum): \"\(message)\"")
                            if let paused = coordinator.recordContinueSent(
                                taskID: tid,
                                now: Date(),
                                preSendContentHash: rawSnap.contentHash,
                                postSendContentHash: rawSnap.contentHash
                            ), case .pausedStaleHash(_, let count) = paused {
                                logger.warn("[dry-run] [\(tid)] Paused after \(count) stale sends.")
                            }
                        } else {
                            logger.success("[\(tid)] Idle confirmed. Sending continue #\(sendNum): \"\(message)\"")
                            guard MessageSender.send(
                                message: message,
                                to: entry.app,
                                window: entry.window,
                                inputElement: rawSnap.inputElement,
                                restorePreviousApp: opts.restoreFocus,
                                inBackground: global.windowID != nil
                            ) else {
                                logger.warn("[\(tid)] Continue was not sent: the target composer could not be used safely.")
                                continue
                            }
                            if global.windowID != nil { logger.success("[\(tid)] Sent continue #\(sendNum) via AXPress.") }
                            interruptibleSleep(0.3)
                            let afterSnap = WindowInspector.inspectWindow(entry.window, in: entry.app)
                            if let paused = coordinator.recordContinueSent(
                                taskID: tid,
                                now: Date(),
                                preSendContentHash: rawSnap.contentHash,
                                postSendContentHash: afterSnap.contentHash
                            ), case .pausedStaleHash(_, let count) = paused {
                                logger.warn("[\(tid)] Paused after \(count) consecutive sends with unchanged content.")
                            }
                        }
                    }
                }

                if coordinator.allTrackedTasksExhausted {
                    logger.info("All tracked tasks reached their send limit or paused. Exiting.")
                    exitCode = 0
                }
            }

            planner.recordScanCompleted(at: Date())
            if let exitCode {
                return exitCode
            }
        }

        logger.info("Stopped. Summary: \(coordinator.totalApprovalCount) approval(s) clicked, \(coordinator.totalContinueSendCount) continue message(s) sent across \(coordinator.tasks.count) active task(s).")
        return 0
    }

    // MARK: - Approve Mode

    private func executeApprove(global: GlobalOptions, opts: ApprovalOptions) -> Int32 {
        let logger = Logger(quiet: global.quiet, debugEnabled: global.debug, noColor: global.noColor)
        guard ensurePermission(global: global, logger: logger) else { return 3 }

        if !opts.watch {
            let clicked = runSingleApprovePass(global: global, opts: opts, logger: logger, clickNumber: 1)
            return clicked ? 0 : 1
        }

        installSignalHandlers()
        var totalClicked = 0
        let targetDesc = opts.customLabels.isEmpty ? "action=\(opts.action.displayName)" : "labels=\(opts.customLabels)"
        logger.info("Watching \(global.appName) for permission buttons (\(targetDesc), interval=\(opts.interval)s). Press Ctrl+C to stop.")

        while !isTerminationRequested() {
            var sleepDuration = opts.interval
            autoreleasepool {
                let clicked = runSingleApprovePass(
                    global: global,
                    opts: opts,
                    logger: logger,
                    clickNumber: totalClicked + 1
                )
                if clicked {
                    totalClicked += 1
                    sleepDuration = max(opts.interval, opts.cooldown)
                }
            }
            interruptibleSleep(sleepDuration)
        }

        logger.info("Stopped watching. Total approval(s) clicked: \(totalClicked).")
        return 0
    }

    private func runSingleApprovePass(
        global: GlobalOptions,
        opts: ApprovalOptions,
        logger: Logger,
        clickNumber: Int
    ) -> Bool {
        let resolution = TargetResolver.resolve(config: global.targetConfig)
        guard let match = resolution.match else {
            if !opts.watch {
                logger.error("Could not find a visible window for \(global.appName) (bundleID=\(global.bundleID)).")
            }
            return false
        }

        let catalog = catalogCache.catalog(
            for: match,
            explicitLocales: global.locales,
            loadAllLocales: global.loadAllLocales
        )
        let matcher = ButtonMatcher(catalog: catalog)
        let snapshot = WindowInspector.inspect(match: match, includeAllAppWindows: global.windowID == nil)

        guard let hit = findBestPermissionButton(in: snapshot.buttons, matcher: matcher, opts: opts) else {
            if !opts.watch {
                let targetDesc = opts.customLabels.isEmpty ? "action '\(opts.action.displayName)'" : "labels \(opts.customLabels)"
                logger.error("No matching button found for \(targetDesc) in \(match.app.localizedName ?? global.appName). Tip: run '\(AppInfo.name) inspect' to view all buttons.")
            }
            return false
        }

        if global.dryRun {
            logger.info("[dry-run] Matched permission button (\(hit.match.reason)): \(hit.button.descriptor.summary)")
            return true
        }

        let clickResult = ButtonClicker.click(
            hit.button,
            in: match.app,
            mouseFallback: opts.mouseFallback && global.windowID == nil
        )
        if clickResult.succeeded {
            let detailSuffix = clickResult.detail.map { " [\($0)]" } ?? ""
            logger.success("Clicked #\(clickNumber) via \(clickResult.method)\(detailSuffix) (\(hit.match.reason)): \(hit.button.descriptor.summary)")
            return true
        } else {
            logger.error("Failed to click button (\(clickResult.detail ?? clickResult.method)): \(hit.button.descriptor.summary)")
            return false
        }
    }

    // MARK: - Continue Mode

    private func executeContinue(global: GlobalOptions, opts: ContinueOptions) -> Int32 {
        var runOpts = RunOptions()
        runOpts.enableApprove = false
        runOpts.enableContinue = true
        runOpts.interval = opts.interval
        runOpts.autoContinue = opts
        return executeRun(global: global, opts: runOpts)
    }

    // MARK: - Inspect Mode

    private func executeInspect(global: GlobalOptions, opts: InspectOptions) -> Int32 {
        let logger = Logger(quiet: global.quiet, debugEnabled: global.debug, noColor: global.noColor)
        guard ensurePermission(global: global, logger: logger) else { return 3 }

        let resolution = TargetResolver.resolve(config: global.targetConfig)
        let catalog = catalogCache.catalog(
            for: resolution.match,
            explicitLocales: global.locales,
            loadAllLocales: global.loadAllLocales
        )
        let matcher = ButtonMatcher(catalog: catalog, customStopKeywords: opts.customStopKeywords)

        logger.plain("=== Localization Catalog ===")
        logger.plain("  Bundle: \(catalog.bundlePath ?? "<none (fallback-only)>")")
        logger.plain("  Loaded locales (\(catalog.loadedLocales.count)): \(catalog.loadedLocales.isEmpty ? "<none>" : catalog.loadedLocales.joined(separator: ", "))")
        logger.plain("  Stop labels: \(catalog.stopLabels.count), Excluded stop labels: \(catalog.excludedStopLabels.count)")

        if opts.showI18n {
            let axTemplates = catalog.permissionAccessibilityTemplates[opts.action] ?? []
            let helpTemplates = catalog.permissionHelpTemplates[opts.action] ?? []
            logger.plain("  Permission action '\(opts.action.displayName)' AX templates (\(axTemplates.count)):")
            for tmpl in axTemplates.prefix(12) {
                logger.plain("    - \(tmpl.raw)")
            }
            logger.plain("  Permission action '\(opts.action.displayName)' Help templates (\(helpTemplates.count)):")
            for tmpl in helpTemplates.prefix(12) {
                logger.plain("    - \(tmpl.raw)")
            }
        }

        guard let match = resolution.match else {
            logger.plain("")
            logger.error("No visible window found for \(global.appName) (bundleID=\(global.bundleID)).")
            if !resolution.debugNotes.isEmpty {
                logger.plain("Candidate processes:")
                for line in resolution.debugNotes {
                    logger.plain("  \(line)")
                }
            }
            return 1
        }

        let snapshot = WindowInspector.inspect(match: match, includeAllAppWindows: global.windowID == nil)

        logger.plain("")
        logger.plain("=== Target Window ===")
        logger.plain("  App: \(match.app.localizedName ?? global.appName) (pid=\(match.app.processIdentifier), bundle=\(match.app.bundleIdentifier ?? "nil"))")
        logger.plain("  Source: \(match.source) | Windows: \(match.allWindows.count) | Title: \"\(match.windowTitle)\"")
        logger.plain("  AX nodes visited: \(snapshot.visitedNodeCount) | Content hash: \(String(format: "0x%016llx", snapshot.contentHash))")
        if let frame = snapshot.inputFrame {
            logger.plain(String(format: "  Detected input: present frame=(%.0f,%.0f %.0fx%.0f)", frame.origin.x, frame.origin.y, frame.size.width, frame.size.height))
        } else {
            logger.plain("  Detected input: \(snapshot.inputElement != nil ? "present" : "none")")
        }

        logger.plain("")
        logger.plain("=== Visible Buttons (\(snapshot.buttons.count)) ===")
        for (idx, btn) in snapshot.buttons.enumerated() {
            var tags: [String] = []
            if let stop = matcher.matchStopButton(btn.descriptor) {
                tags.append("STOP:\(stop.reason)")
            }
            if let side = matcher.matchSidebarConversation(btn.descriptor) {
                tags.append("SIDEBAR:\(side.status.rawValue)")
            }
            if let perm = matcher.matchPermissionButton(
                btn.descriptor,
                action: opts.action,
                customLabels: opts.customLabels,
                containsMatch: opts.containsMatch,
                strictShortcutOnly: opts.strictShortcutOnly
            ) {
                tags.append("PERM(\(opts.action.displayName)):\(perm.reason)")
            }
            let tagPrefix = tags.isEmpty ? "" : "[\(tags.joined(separator: ", "))] "
            logger.plain("  \(idx + 1). \(tagPrefix)\(btn.descriptor.summary)")
        }

        return 0
    }

    // MARK: - Matching & Helpers

    private func findBestPermissionButton(
        in buttons: [DiscoveredButton],
        matcher: ButtonMatcher,
        opts: ApprovalOptions
    ) -> (button: DiscoveredButton, match: PermissionMatch)? {
        var best: (button: DiscoveredButton, match: PermissionMatch)?
        for btn in buttons {
            guard let m = matcher.matchPermissionButton(
                btn.descriptor,
                action: opts.action,
                customLabels: opts.customLabels,
                containsMatch: opts.containsMatch,
                strictShortcutOnly: opts.strictShortcutOnly
            ) else {
                continue
            }
            if best == nil || m.tier > best!.match.tier {
                best = (btn, m)
                if m.tier == .shortcutAnnotated {
                    // Highest-confidence match found in BFS priority order (sheets/focused window first).
                    return best
                }
            }
        }
        return best
    }

    private func findStopButton(
        in buttons: [DiscoveredButton],
        matcher: ButtonMatcher
    ) -> (button: DiscoveredButton, match: StopMatch)? {
        for btn in buttons {
            if let m = matcher.matchStopButton(btn.descriptor) {
                return (btn, m)
            }
        }
        return nil
    }

    private func ensurePermission(global: GlobalOptions, logger: Logger) -> Bool {
        guard AXHelpers.isProcessTrusted(prompt: global.promptPermission) else {
            logger.error(
                """
                macOS Accessibility permission is required.
                Open System Settings -> Privacy & Security -> Accessibility,
                enable your terminal app (Terminal / iTerm2 / Ghostty / VS Code, etc.), and try again.
                """
            )
            return false
        }
        return true
    }

    private func installSignalHandlers() {
        gTerminationRequested = 0
        signal(SIGINT, handleTerminationSignal)
        signal(SIGTERM, handleTerminationSignal)
    }

    private func isTerminationRequested() -> Bool {
        gTerminationRequested != 0
    }

    /// Sleeps in small increments so Ctrl+C / SIGTERM exits promptly.
    private func interruptibleSleep(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        let deadline = Date().addingTimeInterval(seconds)
        while !isTerminationRequested() {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }
            Thread.sleep(forTimeInterval: min(0.05, remaining))
        }
    }
}
