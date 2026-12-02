import Foundation

/// High-level Accessibility event kinds mapped from macOS `AXObserver` notifications.
public enum AXTriggerEventKind: String, Equatable, Sendable {
    case sheetCreated = "AXSheetCreated"
    case windowCreated = "AXWindowCreated"
    case windowDestroyed = "AXUIElementDestroyed"
    case focusedChanged = "AXFocusedUIElementChanged"
    case mainWindowChanged = "AXMainWindowChanged"
    case layoutChanged = "AXLayoutChanged"
    case valueChanged = "AXValueChanged"

    /// High-priority structural events (modals/windows) bypass normal burst debouncing.
    public var isHighPriority: Bool {
        switch self {
        case .sheetCreated, .windowCreated, .windowDestroyed:
            return true
        case .focusedChanged, .mainWindowChanged, .layoutChanged, .valueChanged:
            return false
        }
    }
}

/// Reason a scan tick was triggered by `EventTriggerPlanner`.
public enum ScanTriggerReason: Equatable, Sendable {
    case initial
    case highPriorityEvent(AXTriggerEventKind)
    case debouncedEvents(count: Int, lastKind: AXTriggerEventKind)
    case heartbeat
}

/// Scheduling decision emitted by `EventTriggerPlanner`.
public enum TriggerDecision: Equatable, Sendable {
    case scanNow(reason: ScanTriggerReason)
    case wait(until: Date)
}

/// Pure, deterministic hybrid event + heartbeat scheduler.
///
/// Coalesces bursts of noisy `AXObserver` notifications (e.g., streaming `AXValueChanged` events)
/// via trailing debounce while fast-tracking structural modals (`AXSheetCreated`) and guaranteeing
/// periodic heartbeat scans so SwiftUI/WebView views that drop AX notifications are never missed.
public struct EventTriggerPlanner: Sendable {
    public let debounceSeconds: TimeInterval
    public let heartbeatSeconds: TimeInterval
    public let minScanIntervalSeconds: TimeInterval

    public private(set) var lastScanDate: Date?
    public private(set) var pendingEventCount: Int
    public private(set) var lastEventDate: Date?
    public private(set) var lastEventKind: AXTriggerEventKind?
    public private(set) var pendingHighPriorityKind: AXTriggerEventKind?

    public init(
        debounceSeconds: TimeInterval = 0.25,
        heartbeatSeconds: TimeInterval = 2.0,
        minScanIntervalSeconds: TimeInterval = 0.15
    ) {
        self.debounceSeconds = max(0, debounceSeconds)
        self.heartbeatSeconds = max(0.05, heartbeatSeconds)
        self.minScanIntervalSeconds = max(0, minScanIntervalSeconds)
        self.lastScanDate = nil
        self.pendingEventCount = 0
        self.lastEventDate = nil
        self.lastEventKind = nil
        self.pendingHighPriorityKind = nil
    }

    /// Records an incoming Accessibility notification at timestamp `at`.
    public mutating func recordEvent(_ kind: AXTriggerEventKind, at now: Date) {
        pendingEventCount += 1
        lastEventDate = now
        lastEventKind = kind
        if kind.isHighPriority && pendingHighPriorityKind == nil {
            pendingHighPriorityKind = kind
        }
    }

    /// Computes whether the runner should scan immediately or sleep until a concrete deadline.
    public func nextDecision(at now: Date) -> TriggerDecision {
        guard let lastScan = lastScanDate else {
            return .scanNow(reason: .initial)
        }

        let minAllowedScanTime = lastScan.addingTimeInterval(minScanIntervalSeconds)
        let heartbeatDeadline = lastScan.addingTimeInterval(heartbeatSeconds)

        // 1. High-priority event fast-path (e.g., AXSheetCreated), still honoring minScanInterval.
        if let highKind = pendingHighPriorityKind {
            if now >= minAllowedScanTime {
                return .scanNow(reason: .highPriorityEvent(highKind))
            }
            return .wait(until: min(minAllowedScanTime, heartbeatDeadline))
        }

        // 2. Normal debounced AX events.
        if pendingEventCount > 0, let lastEvent = lastEventDate, let kind = lastEventKind {
            let debounceDeadline = max(
                lastEvent.addingTimeInterval(debounceSeconds),
                minAllowedScanTime
            )
            let effectiveDeadline = min(debounceDeadline, heartbeatDeadline)
            if now >= effectiveDeadline {
                if now >= heartbeatDeadline && now < debounceDeadline {
                    return .scanNow(reason: .heartbeat)
                }
                return .scanNow(reason: .debouncedEvents(count: pendingEventCount, lastKind: kind))
            }
            return .wait(until: effectiveDeadline)
        }

        // 3. Low-frequency heartbeat fallback when no AX events have fired.
        if now >= heartbeatDeadline {
            return .scanNow(reason: .heartbeat)
        }
        return .wait(until: heartbeatDeadline)
    }

    /// Clears pending coalesced events and records when the scan completed.
    public mutating func recordScanCompleted(at now: Date) {
        lastScanDate = now
        pendingEventCount = 0
        lastEventDate = nil
        lastEventKind = nil
        pendingHighPriorityKind = nil
    }
}
