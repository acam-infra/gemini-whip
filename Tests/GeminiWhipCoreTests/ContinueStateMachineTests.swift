import XCTest
@testable import GeminiWhipCore

final class ContinueStateMachineTests: XCTestCase {
    func testWorkingToIdleToSendLifecycle() {
        var sm = ContinueStateMachine(
            idleConfirmSeconds: 4.0,
            cooldownSeconds: 10.0,
            maxSendCount: 2,
            sendIfInitiallyIdle: false
        )
        let t0 = Date(timeIntervalSince1970: 1_000)

        // Initially idle without prior work -> do nothing
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 100, now: t0), .idleNoPriorWork)

        // Stop button appears -> becameWorking
        XCTAssertEqual(sm.evaluate(hasStopButton: true, contentHash: 100, now: t0.addingTimeInterval(1)), .becameWorking)
        XCTAssertEqual(sm.evaluate(hasStopButton: true, contentHash: 101, now: t0.addingTimeInterval(2)), .stillWorking)

        // Stop button disappears, hash stabilizes -> idle confirmation starts
        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 101, now: t0.addingTimeInterval(3)),
            .idleConfirmationStarted(confirmSeconds: 4.0)
        )

        // Still within 4s confirmation window
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 101, now: t0.addingTimeInterval(6)), .waitingIdle)

        // 4s elapsed -> trigger send #1
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 101, now: t0.addingTimeInterval(7.1)), .shouldSend(nextSendNumber: 1))
        sm.recordMessageSent(now: t0.addingTimeInterval(7.1), postSendContentHash: 200)

        // Content changes (new streaming response) -> becameWorking
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 201, now: t0.addingTimeInterval(9)), .becameWorking)

        // Stops at t=10 -> idle confirmed at t=14, but cooldown (10s since 7.1 -> 17.1) holds it
        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 201, now: t0.addingTimeInterval(10)),
            .idleConfirmationStarted(confirmSeconds: 4.0)
        )
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 201, now: t0.addingTimeInterval(15)), .waitingIdle)

        // Past cooldown (t=17.5) -> trigger send #2
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 201, now: t0.addingTimeInterval(17.5)), .shouldSend(nextSendNumber: 2))
        sm.recordMessageSent(now: t0.addingTimeInterval(17.5), postSendContentHash: 300)

        // Third cycle hits maxSendCount = 2
        XCTAssertEqual(sm.evaluate(hasStopButton: true, contentHash: 300, now: t0.addingTimeInterval(20)), .becameWorking)
        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 300, now: t0.addingTimeInterval(22)),
            .idleConfirmationStarted(confirmSeconds: 4.0)
        )
        XCTAssertEqual(sm.evaluate(hasStopButton: false, contentHash: 300, now: t0.addingTimeInterval(30)), .maxSendCountReached(max: 2))
    }

    func testImmediateModeAndPermissionActivityReset() {
        var sm = ContinueStateMachine(
            idleConfirmSeconds: 2.0,
            cooldownSeconds: 5.0,
            maxSendCount: 0,
            sendIfInitiallyIdle: true
        )
        let t0 = Date(timeIntervalSince1970: 2_000)

        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 10, now: t0),
            .idleConfirmationStarted(confirmSeconds: 2.0)
        )

        // Permission prompt pops up and gets clicked -> resets idle timer and stays in working state
        sm.recordPermissionActivity(contentHash: 10)
        XCTAssertNil(sm.idleStartDate)
        XCTAssertTrue(sm.wasWorking)

        // Next idle tick restarts confirmation countdown instead of firing immediately
        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 10, now: t0.addingTimeInterval(3)),
            .idleConfirmationStarted(confirmSeconds: 2.0)
        )
        XCTAssertEqual(
            sm.evaluate(hasStopButton: false, contentHash: 10, now: t0.addingTimeInterval(5.1)),
            .shouldSend(nextSendNumber: 1)
        )
    }

    func testResetForMissingAppClearsTransientState() {
        var sm = ContinueStateMachine()
        let t0 = Date(timeIntervalSince1970: 3_000)
        _ = sm.evaluate(hasStopButton: true, contentHash: 42, now: t0)
        XCTAssertTrue(sm.wasWorking)

        sm.resetForMissingApp()
        XCTAssertFalse(sm.wasWorking)
        XCTAssertNil(sm.lastContentHash)
        XCTAssertNil(sm.idleStartDate)
    }
}
