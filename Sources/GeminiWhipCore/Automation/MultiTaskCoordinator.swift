import Foundation

/// Stable, AXUIElement-independent identifier for an independent Gemini task window or tab.
public enum TaskTargetID: Hashable, Sendable, CustomStringConvertible {
    /// A specific macOS window identified by process ID and `CGWindowID`.
    case window(pid: pid_t, windowID: UInt32)
    /// Fallback identifier when `CGWindowID` is unavailable.
    case fallback(pid: pid_t, index: Int)

    public var description: String {
        switch self {
        case .window(let pid, let windowID):
            return "win:\(pid):\(windowID)"
        case .fallback(let pid, let index):
            return "win:\(pid)#\(index)"
        }
    }
}

/// Pure, AXUIElement-independent snapshot of a single Gemini task window.
public struct TaskSnapshot: Equatable, Sendable {
    public let id: TaskTargetID
    public let title: String
    public let buttons: [ButtonDescriptor]
    public let hasInput: Bool
    public let contentHash: UInt64

    public init(
        id: TaskTargetID,
        title: String = "",
        buttons: [ButtonDescriptor] = [],
        hasInput: Bool = true,
        contentHash: UInt64 = 0
    ) {
        self.id = id
        self.title = title
        self.buttons = buttons
        self.hasInput = hasInput
        self.contentHash = contentHash
    }
}

/// Configuration governing multi-task orchestration, sidebar follow, stall recovery, and sleep/wake guards.
public struct MultiTaskConfig: Equatable, Sendable {
    public var enableApprove: Bool
    public var enableContinue: Bool
    public var enableSidebarFollow: Bool
    public var approvalAction: PermissionAction
    public var customApprovalLabels: [String]
    public var approvalContainsMatch: Bool
    public var strictShortcutOnly: Bool
    public var approvalCooldownSeconds: TimeInterval
    public var continueMessage: String
    public var idleConfirmSeconds: TimeInterval
    public var continueCooldownSeconds: TimeInterval
    public var maxSendCountPerTask: Int
    public var sendIfInitiallyIdle: Bool
    /// Minimum spacing between global foreground continue sends across different tasks.
    public var globalSendSpacingSeconds: TimeInterval
    /// Grace period before pruning state for a task window that disappeared from snapshots.
    public var missingGraceSeconds: TimeInterval
    /// Consecutive sends with unchanged post-send hash before pausing that task (0 = disabled).
    public var maxStaleSendsPerTask: Int
    /// Sleep/freeze gap threshold; gaps larger than this trigger `wakeGraceSeconds` cooldown.
    public var sleepGapThresholdSeconds: TimeInterval
    /// Grace window after system wake before any automated clicks or sends resume.
    public var wakeGraceSeconds: TimeInterval
    /// Step stall recovery timeout (0 = disabled; e.g., 600s = 10 min): stops a stalled working step and sends continue.
    public var stallTimeoutSeconds: TimeInterval
    /// Maximum automatic stall recoveries per task before halting recovery.
    public var maxStallRecoveriesPerTask: Int
    /// Minimum cooldown between sidebar switches and time to confirm a badge has cleared.
    public var sidebarSwitchCooldownSeconds: TimeInterval
    /// Post-switch hydration wait before evaluating buttons/hashes in the newly focused conversation.
    public var postSwitchHydrationSeconds: TimeInterval

    public init(
        enableApprove: Bool = true,
        enableContinue: Bool = true,
        enableSidebarFollow: Bool = false,
        approvalAction: PermissionAction = .allow,
        customApprovalLabels: [String] = [],
        approvalContainsMatch: Bool = false,
        strictShortcutOnly: Bool = false,
        approvalCooldownSeconds: TimeInterval = 0.8,
        continueMessage: String = "Continue",
        idleConfirmSeconds: TimeInterval = 4.0,
        continueCooldownSeconds: TimeInterval = 10.0,
        maxSendCountPerTask: Int = 0,
        sendIfInitiallyIdle: Bool = false,
        globalSendSpacingSeconds: TimeInterval = 1.5,
        missingGraceSeconds: TimeInterval = 5.0,
        maxStaleSendsPerTask: Int = 0,
        sleepGapThresholdSeconds: TimeInterval = 60.0,
        wakeGraceSeconds: TimeInterval = 8.0,
        stallTimeoutSeconds: TimeInterval = 0,
        maxStallRecoveriesPerTask: Int = 3,
        sidebarSwitchCooldownSeconds: TimeInterval = 3.0,
        postSwitchHydrationSeconds: TimeInterval = 1.5
    ) {
        self.enableApprove = enableApprove
        self.enableContinue = enableContinue
        self.enableSidebarFollow = enableSidebarFollow
        self.approvalAction = approvalAction
        self.customApprovalLabels = customApprovalLabels
        self.approvalContainsMatch = approvalContainsMatch
        self.strictShortcutOnly = strictShortcutOnly
        self.approvalCooldownSeconds = approvalCooldownSeconds
        self.continueMessage = continueMessage
        self.idleConfirmSeconds = idleConfirmSeconds
        self.continueCooldownSeconds = continueCooldownSeconds
        self.maxSendCountPerTask = maxSendCountPerTask
        self.sendIfInitiallyIdle = sendIfInitiallyIdle
        self.globalSendSpacingSeconds = globalSendSpacingSeconds
        self.missingGraceSeconds = missingGraceSeconds
        self.maxStaleSendsPerTask = maxStaleSendsPerTask
        self.sleepGapThresholdSeconds = sleepGapThresholdSeconds
        self.wakeGraceSeconds = wakeGraceSeconds
        self.stallTimeoutSeconds = stallTimeoutSeconds
        self.maxStallRecoveriesPerTask = maxStallRecoveriesPerTask
        self.sidebarSwitchCooldownSeconds = sidebarSwitchCooldownSeconds
        self.postSwitchHydrationSeconds = postSwitchHydrationSeconds
    }
}

/// Pure automation action emitted by `MultiTaskCoordinator` for the runtime executor.
public enum PlannedAction: Equatable, Sendable {
    /// Background-friendly permission button click (can run across multiple tasks in one tick).
    case approvePermission(taskID: TaskTargetID, buttonIndex: Int, match: PermissionMatch)
    /// Click Stop button to interrupt a stalled step before sending a recovery continue message.
    case stopStalledTask(taskID: TaskTargetID, buttonIndex: Int, recoveryNumber: Int)
    /// Click a `sidebar.conversation.*` row marked "Needs attention" / "需要注意".
    case focusSidebarConversation(taskID: TaskTargetID, buttonIndex: Int, conversationID: String)
    /// Globally serialized foreground continue send (at most one emitted per tick).
    case sendContinue(taskID: TaskTargetID, message: String, nextSendNumber: Int)
}

/// Informational lifecycle events emitted during a coordinator tick.
public enum TaskLifecycleEvent: Equatable, Sendable {
    case becameWorking(taskID: TaskTargetID)
    case idleConfirmationStarted(taskID: TaskTargetID, confirmSeconds: TimeInterval)
    case maxSendCountReached(taskID: TaskTargetID, max: Int)
    case pausedStaleHash(taskID: TaskTargetID, consecutiveStaleSends: Int)
    case stallRecoveryExhausted(taskID: TaskTargetID, maxRecoveries: Int)
    case wakeGraceEntered(gapSeconds: TimeInterval, graceSeconds: TimeInterval)
    case taskRemoved(taskID: TaskTargetID)
}

/// Output of one deterministic multi-task evaluation tick.
public struct MultiTaskTickResult: Equatable, Sendable {
    public let actions: [PlannedAction]
    public let events: [TaskLifecycleEvent]

    public init(actions: [PlannedAction], events: [TaskLifecycleEvent]) {
        self.actions = actions
        self.events = events
    }
}

/// Per-task runtime state tracked inside `MultiTaskCoordinator`.
public struct ManagedTaskState: Sendable {
    public var stateMachine: ContinueStateMachine
    public var lastApprovalDate: Date
    public var approvalCount: Int
    public var lastSeenDate: Date
    public var lastContentChangeDate: Date
    public var lastObservedContentHash: UInt64?
    public var reachedMaxSends: Bool
    public var isPausedStale: Bool
    public var consecutiveStaleSends: Int
    public var preSendContentHash: UInt64?
    public var stallRecoveryCount: Int
    public var stallRecoveryExhaustedLogged: Bool
    public var pendingStallContinue: Bool
    public var lastSidebarSwitchDate: Date
    public var hydrationUntilDate: Date

    public init(stateMachine: ContinueStateMachine, now: Date) {
        self.stateMachine = stateMachine
        self.lastApprovalDate = .distantPast
        self.approvalCount = 0
        self.lastSeenDate = now
        self.lastContentChangeDate = now
        self.lastObservedContentHash = nil
        self.reachedMaxSends = false
        self.isPausedStale = false
        self.consecutiveStaleSends = 0
        self.preSendContentHash = nil
        self.stallRecoveryCount = 0
        self.stallRecoveryExhaustedLogged = false
        self.pendingStallContinue = false
        self.lastSidebarSwitchDate = .distantPast
        self.hydrationUntilDate = .distantPast
    }
}

/// Pure, deterministic coordinator managing multiple concurrent Gemini tasks/windows.
///
/// Key guarantees:
/// - **Per-task state isolation**: each `TaskTargetID` owns an independent `ContinueStateMachine`,
///   approval cooldown, stale-hash circuit breaker, and step-stall recovery budget.
/// - **Sleep/wake gap guard**: detects system sleep gaps (`> sleepGapThresholdSeconds`), enters a
///   `wakeGraceSeconds` grace period, and resets idle/stall timers so waking never causes false actions.
/// - **Permission-first priority**: a pending permission button resets that task's idle timer
///   and emits `.approvePermission` without triggering a premature `.sendContinue`.
/// - **Step-stall self-healing**: interrupts a stalled working step via Stop button, then enqueues
///   a recovery continue message once stopped, capped at `maxStallRecoveriesPerTask`.
/// - **Sidebar needs-attention follow**: clicks `sidebar.conversation.*` rows flagged with native
///   "Needs attention" / "需要注意" badges with cooldown and post-switch hydration grace.
/// - **Global serial send mutex**: at most one `.sendContinue` action is dispatched per tick
///   (and spaced by `globalSendSpacingSeconds`) so foreground activation and clipboard pasting
///   never collide across tasks.
public struct MultiTaskCoordinator: Sendable {
    public let config: MultiTaskConfig
    public private(set) var tasks: [TaskTargetID: ManagedTaskState]
    public private(set) var pendingSendQueue: [TaskTargetID]
    public private(set) var lastGlobalSendDate: Date
    public private(set) var lastTickDate: Date?
    public private(set) var wakeGraceUntilDate: Date
    public private(set) var totalApprovalCount: Int
    public private(set) var totalContinueSendCount: Int
    public private(set) var totalStallRecoveryCount: Int
    public private(set) var totalSidebarSwitchCount: Int
    private var handledSidebarBadges: Set<String> = []
    private var sidebarBadgeClearingSince: [String: Date] = [:]

    public init(config: MultiTaskConfig = MultiTaskConfig()) {
        self.config = config
        self.tasks = [:]
        self.pendingSendQueue = []
        self.lastGlobalSendDate = .distantPast
        self.lastTickDate = nil
        self.wakeGraceUntilDate = .distantPast
        self.totalApprovalCount = 0
        self.totalContinueSendCount = 0
        self.totalStallRecoveryCount = 0
        self.totalSidebarSwitchCount = 0
    }

    /// Evaluates one observation tick across all visible task snapshots.
    public mutating func tick(
        snapshots: [TaskSnapshot],
        matcher: ButtonMatcher,
        now: Date,
        allowSidebarSwitching: Bool = true
    ) -> MultiTaskTickResult {
        var actions: [PlannedAction] = []
        var events: [TaskLifecycleEvent] = []

        // 0. Sleep / freeze gap protection (prevents false idle/stall triggers immediately after system wake).
        if let prevTick = lastTickDate, config.sleepGapThresholdSeconds > 0 {
            let gap = now.timeIntervalSince(prevTick)
            if gap > config.sleepGapThresholdSeconds {
                wakeGraceUntilDate = now.addingTimeInterval(config.wakeGraceSeconds)
                for id in tasks.keys {
                    tasks[id]?.lastSeenDate = now
                    tasks[id]?.lastContentChangeDate = now
                    tasks[id]?.stateMachine.resetForMissingApp()
                }
                pendingSendQueue.removeAll()
                lastTickDate = now
                events.append(.wakeGraceEntered(gapSeconds: gap, graceSeconds: config.wakeGraceSeconds))
                return MultiTaskTickResult(actions: [], events: events)
            }
        }
        lastTickDate = now

        if now < wakeGraceUntilDate {
            for snap in snapshots {
                tasks[snap.id]?.lastSeenDate = now
                tasks[snap.id]?.lastContentChangeDate = now
            }
            return MultiTaskTickResult(actions: [], events: events)
        }

        if config.enableSidebarFollow {
            updateSidebarBadges(in: snapshots, matcher: matcher, now: now)
        }
        var sidebarSwitchPlanned = false
        let visibleIDs = Set(snapshots.map(\.id))

        // 1. Prune disappeared tasks after the configured missing grace period.
        var removedIDs: [TaskTargetID] = []
        for (id, state) in tasks where !visibleIDs.contains(id) {
            if now.timeIntervalSince(state.lastSeenDate) >= config.missingGraceSeconds {
                removedIDs.append(id)
            }
        }
        for id in removedIDs {
            tasks.removeValue(forKey: id)
            pendingSendQueue.removeAll { $0 == id }
            events.append(.taskRemoved(taskID: id))
        }

        // 2. Evaluate each visible task independently.
        for snapshot in snapshots {
            var taskState = tasks[snapshot.id] ?? ManagedTaskState(
                stateMachine: ContinueStateMachine(
                    idleConfirmSeconds: config.idleConfirmSeconds,
                    cooldownSeconds: config.continueCooldownSeconds,
                    maxSendCount: config.maxSendCountPerTask,
                    sendIfInitiallyIdle: config.sendIfInitiallyIdle
                ),
                now: now
            )
            taskState.lastSeenDate = now

            if taskState.lastObservedContentHash != snapshot.contentHash {
                taskState.lastObservedContentHash = snapshot.contentHash
                taskState.lastContentChangeDate = now
            }

            // Check stale-hash recovery: if content finally changed, unpause stale counter.
            if let preHash = taskState.preSendContentHash, snapshot.contentHash != preHash {
                taskState.consecutiveStaleSends = 0
                taskState.preSendContentHash = nil
            }

            // Hold actions while a newly switched sidebar conversation finishes hydrating.
            if now < taskState.hydrationUntilDate {
                tasks[snapshot.id] = taskState
                continue
            }

            // Priority 1: Permission button check.
            if config.enableApprove,
               let bestPerm = findBestPermissionButton(in: snapshot.buttons, matcher: matcher)
            {
                taskState.lastContentChangeDate = now
                if config.enableContinue {
                    taskState.stateMachine.recordPermissionActivity(contentHash: snapshot.contentHash)
                    pendingSendQueue.removeAll { $0 == snapshot.id }
                }

                if now.timeIntervalSince(taskState.lastApprovalDate) >= config.approvalCooldownSeconds {
                    actions.append(.approvePermission(
                        taskID: snapshot.id,
                        buttonIndex: bestPerm.index,
                        match: bestPerm.match
                    ))
                }
                tasks[snapshot.id] = taskState
                continue
            }

            let stopHit = findStopButton(in: snapshot.buttons, matcher: matcher)
            let hasStop = (stopHit != nil)

            // Priority 2: Step-stall recovery (working with Stop button visible, but content hash frozen >= stallTimeoutSeconds).
            if config.stallTimeoutSeconds > 0, let stopHit {
                let stalledFor = now.timeIntervalSince(taskState.lastContentChangeDate)
                if stalledFor >= config.stallTimeoutSeconds {
                    if taskState.stallRecoveryCount < config.maxStallRecoveriesPerTask {
                        actions.append(.stopStalledTask(
                            taskID: snapshot.id,
                            buttonIndex: stopHit.index,
                            recoveryNumber: taskState.stallRecoveryCount + 1
                        ))
                        tasks[snapshot.id] = taskState
                        continue
                    } else if !taskState.stallRecoveryExhaustedLogged {
                        taskState.stallRecoveryExhaustedLogged = true
                        events.append(.stallRecoveryExhausted(
                            taskID: snapshot.id,
                            maxRecoveries: config.maxStallRecoveriesPerTask
                        ))
                    }
                }
            }

            // Complete phase 2 of stall recovery: once Stop button disappears, enqueue continue immediately.
            if taskState.pendingStallContinue && !hasStop {
                taskState.pendingStallContinue = false
                if config.enableContinue && !taskState.isPausedStale && !taskState.reachedMaxSends {
                    if !pendingSendQueue.contains(snapshot.id) {
                        pendingSendQueue.append(snapshot.id)
                    }
                }
                tasks[snapshot.id] = taskState
                continue
            }

            // Priority 3: Auto-continue state machine evaluation.
            if config.enableContinue && !taskState.isPausedStale {
                let decision = taskState.stateMachine.evaluate(
                    hasStopButton: hasStop,
                    contentHash: snapshot.contentHash,
                    now: now
                )

                switch decision {
                case .becameWorking:
                    pendingSendQueue.removeAll { $0 == snapshot.id }
                    events.append(.becameWorking(taskID: snapshot.id))
                case .stillWorking:
                    pendingSendQueue.removeAll { $0 == snapshot.id }
                case .idleNoPriorWork, .waitingIdle:
                    break
                case .idleConfirmationStarted(let confirmSec):
                    events.append(.idleConfirmationStarted(taskID: snapshot.id, confirmSeconds: confirmSec))
                case .maxSendCountReached(let max):
                    pendingSendQueue.removeAll { $0 == snapshot.id }
                    if !taskState.reachedMaxSends {
                        taskState.reachedMaxSends = true
                        events.append(.maxSendCountReached(taskID: snapshot.id, max: max))
                    }
                case .shouldSend:
                    if !pendingSendQueue.contains(snapshot.id) {
                        pendingSendQueue.append(snapshot.id)
                    }
                }
            }

            // Priority 4: Sidebar needs-attention follow (only when current view has no permission button and no active generation).
            if config.enableSidebarFollow,
               allowSidebarSwitching,
               !sidebarSwitchPlanned,
               !hasStop,
               !pendingSendQueue.contains(snapshot.id),
               now.timeIntervalSince(taskState.lastSidebarSwitchDate) >= config.sidebarSwitchCooldownSeconds,
               let attentionRow = findFirstNeedsAttentionSidebarRow(in: snapshot, matcher: matcher)
            {
                sidebarSwitchPlanned = true
                handledSidebarBadges.insert(attentionRow.match.conversationID)
                taskState.lastSidebarSwitchDate = now
                actions.append(.focusSidebarConversation(
                    taskID: snapshot.id,
                    buttonIndex: attentionRow.index,
                    conversationID: attentionRow.match.conversationID
                ))
            }

            tasks[snapshot.id] = taskState
        }

        // 3. Dispatch at most ONE queued continue send per tick, honoring global send spacing.
        if config.enableContinue,
           !pendingSendQueue.isEmpty,
           now.timeIntervalSince(lastGlobalSendDate) >= config.globalSendSpacingSeconds
        {
            while !pendingSendQueue.isEmpty {
                let candidateID = pendingSendQueue[0]
                guard let candidateState = tasks[candidateID],
                      !candidateState.isPausedStale,
                      !candidateState.reachedMaxSends,
                      visibleIDs.contains(candidateID)
                else {
                    pendingSendQueue.removeFirst()
                    continue
                }

                let nextNum = candidateState.stateMachine.sentCount + 1
                actions.append(.sendContinue(
                    taskID: candidateID,
                    message: config.continueMessage,
                    nextSendNumber: nextNum
                ))
                break
            }
        }

        return MultiTaskTickResult(actions: actions, events: events)
    }

    /// Records that a permission button click succeeded (or was simulated in dry-run).
    public mutating func recordApprovalCompleted(taskID: TaskTargetID, now: Date) {
        guard var state = tasks[taskID] else { return }
        state.lastApprovalDate = now
        state.approvalCount += 1
        tasks[taskID] = state
        totalApprovalCount += 1
    }

    /// Records that a stalled step's Stop button was clicked; queues recovery continue once stopped.
    public mutating func recordStallStopCompleted(taskID: TaskTargetID, now: Date) {
        guard var state = tasks[taskID] else { return }
        state.stallRecoveryCount += 1
        state.pendingStallContinue = true
        state.lastContentChangeDate = now
        tasks[taskID] = state
        totalStallRecoveryCount += 1
    }

    /// Records that a sidebar needs-attention conversation was clicked; starts post-switch hydration grace.
    public mutating func recordSidebarSwitchCompleted(taskID: TaskTargetID, now: Date) {
        guard var state = tasks[taskID] else { return }
        state.lastSidebarSwitchDate = now
        state.hydrationUntilDate = now.addingTimeInterval(config.postSwitchHydrationSeconds)
        state.lastContentChangeDate = now
        state.stateMachine.resetForMissingApp()
        tasks[taskID] = state
        totalSidebarSwitchCount += 1
    }

    /// User input arrived after planning but before the click. Leave the badge eligible next time.
    public mutating func recordSidebarSwitchDeferred(conversationID: String) {
        handledSidebarBadges.remove(conversationID)
    }

    /// Records that a continue message was sent (or simulated in dry-run) for a specific task.
    /// Returns a `.pausedStaleHash` event if the stale-hash circuit breaker trips.
    @discardableResult
    public mutating func recordContinueSent(
        taskID: TaskTargetID,
        now: Date,
        preSendContentHash: UInt64,
        postSendContentHash: UInt64?
    ) -> TaskLifecycleEvent? {
        pendingSendQueue.removeAll { $0 == taskID }
        lastGlobalSendDate = now
        totalContinueSendCount += 1

        guard var state = tasks[taskID] else { return nil }
        state.stateMachine.recordMessageSent(now: now, postSendContentHash: postSendContentHash)
        state.lastContentChangeDate = now

        var emittedEvent: TaskLifecycleEvent?
        if config.maxStaleSendsPerTask > 0 {
            if let postHash = postSendContentHash, postHash == preSendContentHash {
                state.consecutiveStaleSends += 1
                state.preSendContentHash = preSendContentHash
                if state.consecutiveStaleSends >= config.maxStaleSendsPerTask {
                    state.isPausedStale = true
                    emittedEvent = .pausedStaleHash(
                        taskID: taskID,
                        consecutiveStaleSends: state.consecutiveStaleSends
                    )
                }
            } else {
                state.consecutiveStaleSends = 0
                state.preSendContentHash = nil
            }
        }

        tasks[taskID] = state
        return emittedEvent
    }

    /// Returns true when at least one task is tracked and every tracked task has reached its send limit or paused.
    public var allTrackedTasksExhausted: Bool {
        guard config.enableContinue, config.maxSendCountPerTask > 0, !tasks.isEmpty else {
            return false
        }
        return tasks.values.allSatisfy { $0.reachedMaxSends || $0.isPausedStale }
    }

    private func findBestPermissionButton(
        in buttons: [ButtonDescriptor],
        matcher: ButtonMatcher
    ) -> (index: Int, match: PermissionMatch)? {
        var best: (index: Int, match: PermissionMatch)?
        for (idx, desc) in buttons.enumerated() {
            guard let match = matcher.matchPermissionButton(
                desc,
                action: config.approvalAction,
                customLabels: config.customApprovalLabels,
                containsMatch: config.approvalContainsMatch,
                strictShortcutOnly: config.strictShortcutOnly
            ) else {
                continue
            }
            if best == nil || match.tier > best!.match.tier {
                best = (idx, match)
                if match.tier == .shortcutAnnotated {
                    return best
                }
            }
        }
        return best
    }

    private func findStopButton(
        in buttons: [ButtonDescriptor],
        matcher: ButtonMatcher
    ) -> (index: Int, match: StopMatch)? {
        for (idx, desc) in buttons.enumerated() {
            if let m = matcher.matchStopButton(desc) {
                return (idx, m)
            }
        }
        return nil
    }

    private func findFirstNeedsAttentionSidebarRow(
        in snapshot: TaskSnapshot,
        matcher: ButtonMatcher
    ) -> (index: Int, match: SidebarConversationMatch)? {
        for (idx, desc) in snapshot.buttons.enumerated() {
            if let m = matcher.matchSidebarConversation(desc), m.status == .needsAttention,
               !handledSidebarBadges.contains(m.conversationID),
               !m.matchesWindowTitle(snapshot.title)
            {
                return (idx, m)
            }
        }
        return nil
    }

    /// A row disappearing may just mean the native sidebar scrolled or reloaded.
    /// Only a visible, non-empty row confirming a cleared badge rearms the conversation.
    private mutating func updateSidebarBadges(in snapshots: [TaskSnapshot], matcher: ButtonMatcher, now: Date) {
        guard !handledSidebarBadges.isEmpty else { return }
        var stillMarked: Set<String> = []
        var visiblyCleared: Set<String> = []
        for snapshot in snapshots {
            for button in snapshot.buttons {
                guard button.enabled, !button.primaryTexts.isEmpty,
                      let id = matcher.sidebarConversationID(button), handledSidebarBadges.contains(id)
                else { continue }
                if matcher.matchSidebarConversation(button)?.status == .needsAttention {
                    stillMarked.insert(id)
                } else {
                    visiblyCleared.insert(id)
                }
            }
        }
        visiblyCleared.subtract(stillMarked)
        sidebarBadgeClearingSince = sidebarBadgeClearingSince.filter { visiblyCleared.contains($0.key) }
        for id in visiblyCleared {
            if let since = sidebarBadgeClearingSince[id] {
                if now.timeIntervalSince(since) >= config.sidebarSwitchCooldownSeconds {
                    handledSidebarBadges.remove(id)
                    sidebarBadgeClearingSince.removeValue(forKey: id)
                }
            } else {
                sidebarBadgeClearingSince[id] = now
            }
        }
    }
}
