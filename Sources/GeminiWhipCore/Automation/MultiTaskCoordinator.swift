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

/// Configuration governing multi-task orchestration and global serialization.
public struct MultiTaskConfig: Equatable, Sendable {
    public var enableApprove: Bool
    public var enableContinue: Bool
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

    public init(
        enableApprove: Bool = true,
        enableContinue: Bool = true,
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
        maxStaleSendsPerTask: Int = 0
    ) {
        self.enableApprove = enableApprove
        self.enableContinue = enableContinue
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
    }
}

/// Pure automation action emitted by `MultiTaskCoordinator` for the runtime executor.
public enum PlannedAction: Equatable, Sendable {
    /// Background-friendly permission button click (can run across multiple tasks in one tick).
    case approvePermission(taskID: TaskTargetID, buttonIndex: Int, match: PermissionMatch)
    /// Globally serialized foreground continue send (at most one emitted per tick).
    case sendContinue(taskID: TaskTargetID, message: String, nextSendNumber: Int)
}

/// Informational lifecycle events emitted during a coordinator tick.
public enum TaskLifecycleEvent: Equatable, Sendable {
    case becameWorking(taskID: TaskTargetID)
    case idleConfirmationStarted(taskID: TaskTargetID, confirmSeconds: TimeInterval)
    case maxSendCountReached(taskID: TaskTargetID, max: Int)
    case pausedStaleHash(taskID: TaskTargetID, consecutiveStaleSends: Int)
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
    public var reachedMaxSends: Bool
    public var isPausedStale: Bool
    public var consecutiveStaleSends: Int
    public var preSendContentHash: UInt64?

    public init(stateMachine: ContinueStateMachine, now: Date) {
        self.stateMachine = stateMachine
        self.lastApprovalDate = .distantPast
        self.approvalCount = 0
        self.lastSeenDate = now
        self.reachedMaxSends = false
        self.isPausedStale = false
        self.consecutiveStaleSends = 0
        self.preSendContentHash = nil
    }
}

/// Pure, deterministic coordinator managing multiple concurrent Gemini tasks/windows.
///
/// Key guarantees:
/// - **Per-task state isolation**: each `TaskTargetID` owns an independent `ContinueStateMachine`,
///   approval cooldown, and stale-hash circuit breaker.
/// - **Permission-first priority**: a pending permission button resets that task's idle timer
///   and emits `.approvePermission` without triggering a premature `.sendContinue`.
/// - **Global serial send mutex**: at most one `.sendContinue` action is dispatched per tick
///   (and spaced by `globalSendSpacingSeconds`) so foreground activation and clipboard pasting
///   never collide across tasks.
/// - **Graceful pruning**: closed task windows are cleaned up after `missingGraceSeconds`.
public struct MultiTaskCoordinator: Sendable {
    public let config: MultiTaskConfig
    public private(set) var tasks: [TaskTargetID: ManagedTaskState]
    public private(set) var pendingSendQueue: [TaskTargetID]
    public private(set) var lastGlobalSendDate: Date
    public private(set) var totalApprovalCount: Int
    public private(set) var totalContinueSendCount: Int

    public init(config: MultiTaskConfig = MultiTaskConfig()) {
        self.config = config
        self.tasks = [:]
        self.pendingSendQueue = []
        self.lastGlobalSendDate = .distantPast
        self.totalApprovalCount = 0
        self.totalContinueSendCount = 0
    }

    /// Evaluates one observation tick across all visible task snapshots.
    public mutating func tick(
        snapshots: [TaskSnapshot],
        matcher: ButtonMatcher,
        now: Date
    ) -> MultiTaskTickResult {
        var actions: [PlannedAction] = []
        var events: [TaskLifecycleEvent] = []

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
        var readySnapshotsByID: [TaskTargetID: TaskSnapshot] = [:]
        for snapshot in snapshots {
            readySnapshotsByID[snapshot.id] = snapshot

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

            // Check stale-hash recovery: if content finally changed, unpause stale counter.
            if let preHash = taskState.preSendContentHash, snapshot.contentHash != preHash {
                taskState.consecutiveStaleSends = 0
                taskState.preSendContentHash = nil
            }

            // Priority 1: Permission button check.
            if config.enableApprove,
               let bestPerm = findBestPermissionButton(in: snapshot.buttons, matcher: matcher)
            {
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

            // Priority 2: Auto-continue state machine evaluation.
            if config.enableContinue && !taskState.isPausedStale {
                let hasStop = snapshot.buttons.contains { matcher.matchStopButton($0) != nil }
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
}
