import XCTest
@testable import GeminiWhipCore

final class MultiTaskCoordinatorTests: XCTestCase {
    private let fallbackCatalog = LocalizationCatalog.load(bundleURL: nil, preferredLanguages: ["en"])

    private var matcher: ButtonMatcher {
        ButtonMatcher(catalog: fallbackCatalog)
    }

    func testThreeTasksStateIsolation() {
        var coordinator = MultiTaskCoordinator(config: MultiTaskConfig(
            idleConfirmSeconds: 4.0,
            continueCooldownSeconds: 10.0,
            maxSendCountPerTask: 3,
            sendIfInitiallyIdle: false,
            globalSendSpacingSeconds: 1.5
        ))
        let taskA = TaskTargetID.window(pid: 100, windowID: 1)
        let taskB = TaskTargetID.window(pid: 100, windowID: 2)
        let taskC = TaskTargetID.window(pid: 100, windowID: 3)
        let t0 = Date(timeIntervalSince1970: 10_000)

        let stopBtn = ButtonDescriptor(descriptionText: "Stop response")

        // t=0: Task A working (stop button), Task B working (stop button), Task C idle with no prior work
        let r0 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, title: "Task A", buttons: [stopBtn], contentHash: 10),
                TaskSnapshot(id: taskB, title: "Task B", buttons: [stopBtn], contentHash: 20),
                TaskSnapshot(id: taskC, title: "Task C", buttons: [], contentHash: 30),
            ],
            matcher: matcher,
            now: t0
        )
        XCTAssertTrue(r0.actions.isEmpty)
        XCTAssertTrue(r0.events.contains(.becameWorking(taskID: taskA)))
        XCTAssertTrue(r0.events.contains(.becameWorking(taskID: taskB)))
        XCTAssertFalse(r0.events.contains(.becameWorking(taskID: taskC)))

        // t=2: Task A still streaming (hash changes), Task B stops (no stop button, hash stable), Task C still idle
        let r1 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, title: "Task A", buttons: [stopBtn], contentHash: 11),
                TaskSnapshot(id: taskB, title: "Task B", buttons: [], contentHash: 20),
                TaskSnapshot(id: taskC, title: "Task C", buttons: [], contentHash: 30),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(2)
        )
        XCTAssertTrue(r1.actions.isEmpty)
        XCTAssertEqual(r1.events, [.idleConfirmationStarted(taskID: taskB, confirmSeconds: 4.0)])

        // t=6.5: Task B idle confirmed (>4s); Task A still working; Task C never worked
        let r2 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, title: "Task A", buttons: [stopBtn], contentHash: 12),
                TaskSnapshot(id: taskB, title: "Task B", buttons: [], contentHash: 20),
                TaskSnapshot(id: taskC, title: "Task C", buttons: [], contentHash: 30),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(6.5)
        )
        XCTAssertEqual(r2.actions, [.sendContinue(taskID: taskB, message: "Continue", nextSendNumber: 1)])
    }

    func testGlobalSerialSendQueuePreventsConcurrentFocusCollision() {
        var coordinator = MultiTaskCoordinator(config: MultiTaskConfig(
            idleConfirmSeconds: 2.0,
            continueCooldownSeconds: 10.0,
            maxSendCountPerTask: 0,
            sendIfInitiallyIdle: true,
            globalSendSpacingSeconds: 2.0
        ))
        let taskA = TaskTargetID.window(pid: 200, windowID: 10)
        let taskB = TaskTargetID.window(pid: 200, windowID: 20)
        let t0 = Date(timeIntervalSince1970: 20_000)

        let snaps = [
            TaskSnapshot(id: taskA, title: "A", buttons: [], contentHash: 100),
            TaskSnapshot(id: taskB, title: "B", buttons: [], contentHash: 200),
        ]

        // t=0: Both start idle confirmation simultaneously
        _ = coordinator.tick(snapshots: snaps, matcher: matcher, now: t0)

        // t=2.5: Both are ready to send at the exact same tick -> MUST serialize (only Task A dispatched first)
        let r1 = coordinator.tick(snapshots: snaps, matcher: matcher, now: t0.addingTimeInterval(2.5))
        XCTAssertEqual(r1.actions, [.sendContinue(taskID: taskA, message: "Continue", nextSendNumber: 1)])
        XCTAssertEqual(coordinator.pendingSendQueue, [taskA, taskB])

        coordinator.recordContinueSent(
            taskID: taskA,
            now: t0.addingTimeInterval(2.5),
            preSendContentHash: 100,
            postSendContentHash: 101
        )
        XCTAssertEqual(coordinator.pendingSendQueue, [taskB])

        // t=3.5: Only 1.0s elapsed since global send (< 2.0s globalSendSpacingSeconds) -> Task B waits
        let r2 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, title: "A", buttons: [], contentHash: 101),
                TaskSnapshot(id: taskB, title: "B", buttons: [], contentHash: 200),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(3.5)
        )
        XCTAssertTrue(r2.actions.isEmpty)

        // t=4.6: Global spacing satisfied (>= 2.0s) -> Task B is dispatched cleanly
        let r3 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, title: "A", buttons: [], contentHash: 101),
                TaskSnapshot(id: taskB, title: "B", buttons: [], contentHash: 200),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(4.6)
        )
        XCTAssertEqual(r3.actions, [.sendContinue(taskID: taskB, message: "Continue", nextSendNumber: 1)])
    }

    func testPermissionPriorityResetsOwnIdleWithoutBlockingOtherTasks() {
        var coordinator = MultiTaskCoordinator(config: MultiTaskConfig(
            approvalCooldownSeconds: 0.8,
            idleConfirmSeconds: 2.0,
            continueCooldownSeconds: 5.0,
            sendIfInitiallyIdle: true,
            globalSendSpacingSeconds: 1.0
        ))
        let taskA = TaskTargetID.window(pid: 300, windowID: 1)
        let taskB = TaskTargetID.window(pid: 300, windowID: 2)
        let t0 = Date(timeIntervalSince1970: 30_000)

        let allowBtn = ButtonDescriptor(descriptionText: "Allow, keyboard shortcut Command Return")

        // t=0: Both start idle countdown
        _ = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, buttons: [], contentHash: 1),
                TaskSnapshot(id: taskB, buttons: [], contentHash: 2),
            ],
            matcher: matcher,
            now: t0
        )

        // t=2.5: Task A pops an Allow button, while Task B reaches idle confirmation.
        // Both actions can be planned in the same tick: Task A gets background approve (and its idle timer resets),
        // while Task B gets serialized continue.
        let r1 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, buttons: [allowBtn], contentHash: 1),
                TaskSnapshot(id: taskB, buttons: [], contentHash: 2),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(2.5)
        )

        XCTAssertEqual(r1.actions.count, 2)
        if case .approvePermission(let tid, let btnIdx, let match) = r1.actions[0] {
            XCTAssertEqual(tid, taskA)
            XCTAssertEqual(btnIdx, 0)
            XCTAssertEqual(match.tier, .shortcutAnnotated)
        } else {
            XCTFail("Expected approvePermission for taskA first")
        }
        XCTAssertEqual(r1.actions[1], .sendContinue(taskID: taskB, message: "Continue", nextSendNumber: 1))

        coordinator.recordApprovalCompleted(taskID: taskA, now: t0.addingTimeInterval(2.5))
        XCTAssertNil(coordinator.tasks[taskA]?.stateMachine.idleStartDate)
        XCTAssertTrue(coordinator.tasks[taskA]?.stateMachine.wasWorking == true)
    }

    func testDynamicTaskAdditionAndRemovalGracePeriod() {
        var coordinator = MultiTaskCoordinator(config: MultiTaskConfig(
            idleConfirmSeconds: 2.0,
            missingGraceSeconds: 5.0
        ))
        let taskA = TaskTargetID.window(pid: 400, windowID: 1)
        let taskB = TaskTargetID.window(pid: 400, windowID: 2)
        let taskC = TaskTargetID.window(pid: 400, windowID: 3)
        let t0 = Date(timeIntervalSince1970: 40_000)

        let stopBtn = ButtonDescriptor(descriptionText: "Stop response")

        // t=0: A and B exist
        _ = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, buttons: [stopBtn], contentHash: 1),
                TaskSnapshot(id: taskB, buttons: [stopBtn], contentHash: 2),
            ],
            matcher: matcher,
            now: t0
        )
        XCTAssertEqual(coordinator.tasks.count, 2)

        // t=3: B disappears temporarily (< 5s grace), C appears
        let r1 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, buttons: [stopBtn], contentHash: 1),
                TaskSnapshot(id: taskC, buttons: [stopBtn], contentHash: 3),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(3)
        )
        XCTAssertEqual(coordinator.tasks.count, 3)
        XCTAssertFalse(r1.events.contains(.taskRemoved(taskID: taskB)))

        // t=5.5: B still missing (>= 5s since t=0) -> B pruned, A & C intact
        let r2 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, buttons: [stopBtn], contentHash: 1),
                TaskSnapshot(id: taskC, buttons: [stopBtn], contentHash: 3),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(5.5)
        )
        XCTAssertTrue(r2.events.contains(.taskRemoved(taskID: taskB)))
        XCTAssertNil(coordinator.tasks[taskB])
        XCTAssertNotNil(coordinator.tasks[taskA])
        XCTAssertNotNil(coordinator.tasks[taskC])
    }

    func testIndependentMaxSendCountAndStaleHashCircuitBreaker() {
        var coordinator = MultiTaskCoordinator(config: MultiTaskConfig(
            idleConfirmSeconds: 1.0,
            continueCooldownSeconds: 2.0,
            maxSendCountPerTask: 3,
            sendIfInitiallyIdle: true,
            globalSendSpacingSeconds: 0.5,
            maxStaleSendsPerTask: 2
        ))
        let taskA = TaskTargetID.window(pid: 500, windowID: 1)
        let taskB = TaskTargetID.window(pid: 500, windowID: 2)
        let t0 = Date(timeIntervalSince1970: 50_000)

        // Send #1 to Task A with UNCHANGED post-send hash (stale count -> 1)
        _ = coordinator.tick(snapshots: [TaskSnapshot(id: taskA, contentHash: 777)], matcher: matcher, now: t0)
        let r1 = coordinator.tick(snapshots: [TaskSnapshot(id: taskA, contentHash: 777)], matcher: matcher, now: t0.addingTimeInterval(1.5))
        XCTAssertEqual(r1.actions, [.sendContinue(taskID: taskA, message: "Continue", nextSendNumber: 1)])
        let ev1 = coordinator.recordContinueSent(taskID: taskA, now: t0.addingTimeInterval(1.5), preSendContentHash: 777, postSendContentHash: 777)
        XCTAssertNil(ev1)

        // Simulate Task A briefly showing stop button then returning to same hash 777
        let stopBtn = ButtonDescriptor(descriptionText: "停止回答")
        _ = coordinator.tick(snapshots: [TaskSnapshot(id: taskA, buttons: [stopBtn], contentHash: 777)], matcher: matcher, now: t0.addingTimeInterval(2.0))
        _ = coordinator.tick(snapshots: [TaskSnapshot(id: taskA, contentHash: 777)], matcher: matcher, now: t0.addingTimeInterval(2.5))

        // Send #2 to Task A with UNCHANGED post-send hash -> stale count hits 2 -> trips circuit breaker!
        let r2 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, contentHash: 777),
                TaskSnapshot(id: taskB, contentHash: 888),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(4.0)
        )
        XCTAssertEqual(r2.actions, [.sendContinue(taskID: taskA, message: "Continue", nextSendNumber: 2)])
        let ev2 = coordinator.recordContinueSent(taskID: taskA, now: t0.addingTimeInterval(4.0), preSendContentHash: 777, postSendContentHash: 777)
        XCTAssertEqual(ev2, .pausedStaleHash(taskID: taskA, consecutiveStaleSends: 2))
        XCTAssertTrue(coordinator.tasks[taskA]?.isPausedStale == true)

        // Task B is unaffected and still dispatches its continue send!
        let r3 = coordinator.tick(
            snapshots: [
                TaskSnapshot(id: taskA, contentHash: 777),
                TaskSnapshot(id: taskB, contentHash: 888),
            ],
            matcher: matcher,
            now: t0.addingTimeInterval(5.5)
        )
        XCTAssertEqual(r3.actions, [.sendContinue(taskID: taskB, message: "Continue", nextSendNumber: 1)])
        XCTAssertFalse(coordinator.allTrackedTasksExhausted)
    }
}
