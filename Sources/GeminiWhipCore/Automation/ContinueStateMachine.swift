import Foundation

/// Output event emitted by `ContinueStateMachine` on each polling tick.
public enum ContinueTickDecision: Equatable, Sendable {
    /// Target is actively generating or responding (first transition into working state).
    case becameWorking
    /// Target remains working.
    case stillWorking
    /// Target appears to have stopped; confirmation countdown started.
    case idleConfirmationStarted(confirmSeconds: TimeInterval)
    /// Target is idle and still waiting for confirmation or cooldown.
    case waitingIdle
    /// Idle confirmed and cooldown satisfied: send the continue prompt now.
    case shouldSend(nextSendNumber: Int)
    /// Maximum number of automatic sends has been reached.
    case maxSendCountReached(max: Int)
    /// Idle before any observed work (waiting for Gemini to start working).
    case idleNoPriorWork
}

/// Pure, deterministic state machine governing when to send automatic "continue" messages.
public struct ContinueStateMachine: Sendable {
    public let idleConfirmSeconds: TimeInterval
    public let cooldownSeconds: TimeInterval
    public let maxSendCount: Int

    public private(set) var wasWorking: Bool
    public private(set) var lastContentHash: UInt64?
    public private(set) var idleStartDate: Date?
    public private(set) var lastSentDate: Date
    public private(set) var sentCount: Int

    public init(
        idleConfirmSeconds: TimeInterval = 4.0,
        cooldownSeconds: TimeInterval = 10.0,
        maxSendCount: Int = 0,
        sendIfInitiallyIdle: Bool = false
    ) {
        self.idleConfirmSeconds = idleConfirmSeconds
        self.cooldownSeconds = cooldownSeconds
        self.maxSendCount = maxSendCount
        self.wasWorking = sendIfInitiallyIdle
        self.lastContentHash = nil
        self.idleStartDate = nil
        self.lastSentDate = .distantPast
        self.sentCount = 0
    }

    /// Resets transient observation state when the target app closes or disappears.
    public mutating func resetForMissingApp() {
        wasWorking = false
        lastContentHash = nil
        idleStartDate = nil
    }

    /// Records that a permission button was seen or clicked so the state machine treats
    /// Gemini as actively working and does not prematurely send a continue message.
    public mutating func recordPermissionActivity(contentHash: UInt64) {
        wasWorking = true
        idleStartDate = nil
        lastContentHash = contentHash
    }

    /// Evaluates one polling observation against the current state.
    public mutating func evaluate(
        hasStopButton: Bool,
        contentHash: UInt64,
        now: Date
    ) -> ContinueTickDecision {
        let contentChanged: Bool
        if let prev = lastContentHash {
            contentChanged = (contentHash != prev)
        } else {
            contentChanged = false
        }
        lastContentHash = contentHash

        let isWorkingNow = hasStopButton || contentChanged
        if isWorkingNow {
            let transitioned = !wasWorking
            wasWorking = true
            idleStartDate = nil
            return transitioned ? .becameWorking : .stillWorking
        }

        guard wasWorking else {
            return .idleNoPriorWork
        }

        if idleStartDate == nil {
            idleStartDate = now
            return .idleConfirmationStarted(confirmSeconds: idleConfirmSeconds)
        }

        let idleDuration = now.timeIntervalSince(idleStartDate!)
        let sinceLastSent = now.timeIntervalSince(lastSentDate)

        guard idleDuration >= idleConfirmSeconds && sinceLastSent >= cooldownSeconds else {
            return .waitingIdle
        }

        if maxSendCount > 0 && sentCount >= maxSendCount {
            return .maxSendCountReached(max: maxSendCount)
        }

        return .shouldSend(nextSendNumber: sentCount + 1)
    }

    /// Records that a continue message was successfully sent (or simulated in dry-run).
    public mutating func recordMessageSent(now: Date, postSendContentHash: UInt64?) {
        sentCount += 1
        lastSentDate = now
        wasWorking = false
        idleStartDate = nil
        if let postSendContentHash {
            lastContentHash = postSendContentHash
        }
    }
}
