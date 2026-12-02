import XCTest
@testable import GeminiWhipCore

final class EventTriggerPlannerTests: XCTestCase {
    func testInitialScanAndHeartbeatFallback() {
        var planner = EventTriggerPlanner(
            debounceSeconds: 0.25,
            heartbeatSeconds: 2.0,
            minScanIntervalSeconds: 0.15
        )
        let t0 = Date(timeIntervalSince1970: 1_000)

        // First call always scans immediately
        XCTAssertEqual(planner.nextDecision(at: t0), .scanNow(reason: .initial))
        planner.recordScanCompleted(at: t0)

        // With no AX events arriving, wait until t0 + 2.0s heartbeat
        XCTAssertEqual(planner.nextDecision(at: t0.addingTimeInterval(0.5)), .wait(until: t0.addingTimeInterval(2.0)))
        XCTAssertEqual(planner.nextDecision(at: t0.addingTimeInterval(2.0)), .scanNow(reason: .heartbeat))
    }

    func testEventBurstDebouncingCoalescesValueChanged() {
        var planner = EventTriggerPlanner(
            debounceSeconds: 0.25,
            heartbeatSeconds: 3.0,
            minScanIntervalSeconds: 0.10
        )
        let t0 = Date(timeIntervalSince1970: 2_000)
        planner.recordScanCompleted(at: t0)

        // Simulate 20 rapid AXValueChanged events over 0.19s (every 10ms)
        for i in 0..<20 {
            let ts = t0.addingTimeInterval(0.10 + Double(i) * 0.01)
            planner.recordEvent(.valueChanged, at: ts)
        }
        // Last event was at t0 + 0.29s -> debounce deadline is t0 + 0.54s
        let lastEventTime = t0.addingTimeInterval(0.29)
        let expectedDeadline = lastEventTime.addingTimeInterval(0.25)

        if case .wait(let until) = planner.nextDecision(at: t0.addingTimeInterval(0.35)) {
            XCTAssertEqual(until.timeIntervalSince1970, expectedDeadline.timeIntervalSince1970, accuracy: 0.001)
        } else {
            XCTFail("Expected planner to wait for debounce window")
        }

        // Once debounce settles, all 20 events coalesce into a single scan
        XCTAssertEqual(
            planner.nextDecision(at: expectedDeadline),
            .scanNow(reason: .debouncedEvents(count: 20, lastKind: .valueChanged))
        )

        planner.recordScanCompleted(at: expectedDeadline)
        XCTAssertEqual(planner.pendingEventCount, 0)
    }

    func testElementDestructionBurstWaitsForDebounce() {
        var planner = EventTriggerPlanner()
        let t0 = Date(timeIntervalSince1970: 2_500)
        planner.recordScanCompleted(at: t0)

        let firstEvent = t0.addingTimeInterval(0.30)
        let lastEvent = t0.addingTimeInterval(0.40)
        planner.recordEvent(.windowDestroyed, at: firstEvent)
        planner.recordEvent(.windowDestroyed, at: lastEvent)
        let deadline = lastEvent.addingTimeInterval(0.25)

        XCTAssertEqual(planner.nextDecision(at: lastEvent), .wait(until: deadline))
        XCTAssertEqual(
            planner.nextDecision(at: deadline),
            .scanNow(reason: .debouncedEvents(count: 2, lastKind: .windowDestroyed))
        )
    }

    func testHighPrioritySheetCreatedFastTracksScan() {
        var planner = EventTriggerPlanner(
            debounceSeconds: 0.50,
            heartbeatSeconds: 3.0,
            minScanIntervalSeconds: 0.15
        )
        let t0 = Date(timeIntervalSince1970: 3_000)
        planner.recordScanCompleted(at: t0)

        // Sheet created at t0 + 0.20s (> minScanInterval 0.15s) -> scans immediately without 0.50s debounce
        let tEvent = t0.addingTimeInterval(0.20)
        planner.recordEvent(.sheetCreated, at: tEvent)
        XCTAssertEqual(planner.nextDecision(at: tEvent), .scanNow(reason: .highPriorityEvent(.sheetCreated)))
    }

    func testMinScanIntervalRateLimitsRapidHighPriorityEvents() {
        var planner = EventTriggerPlanner(
            debounceSeconds: 0.25,
            heartbeatSeconds: 2.0,
            minScanIntervalSeconds: 0.20
        )
        let t0 = Date(timeIntervalSince1970: 4_000)
        planner.recordScanCompleted(at: t0)

        // Sheet created just 0.05s after last scan -> waits until t0 + 0.20s
        planner.recordEvent(.sheetCreated, at: t0.addingTimeInterval(0.05))
        XCTAssertEqual(
            planner.nextDecision(at: t0.addingTimeInterval(0.05)),
            .wait(until: t0.addingTimeInterval(0.20))
        )
        XCTAssertEqual(
            planner.nextDecision(at: t0.addingTimeInterval(0.20)),
            .scanNow(reason: .highPriorityEvent(.sheetCreated))
        )
    }
}
