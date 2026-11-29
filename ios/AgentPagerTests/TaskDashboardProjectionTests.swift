import Foundation
import XCTest
@testable import AgentPager

final class TaskDashboardProjectionTests: XCTestCase {
    private let now: Int64 = 1_000_000

    func testSortingGroupsStableAndReadChangeDoesNotMoveSucceededTask() {
        let approval = makeTask("approval", .waitingApproval, 10)
        let running = makeTask("running", .running, 30)
        let starting = makeTask("starting", .starting, 40)
        var succeededB = makeTask("b", .succeeded, 20, isUnread: true)
        let succeededA = makeTask("a", .succeeded, 20)

        let before = project([succeededB, starting, succeededA, running, approval]).orderedTasks.map(\.id)
        succeededB.isUnread = false
        let after = project([succeededB, starting, succeededA, running, approval]).orderedTasks.map(\.id)

        XCTAssertEqual(before, ["approval", "running", "starting", "a", "b"])
        XCTAssertEqual(before, after)
    }

    func testDuplicateIDsKeepLatestUpdatedAtThenLastOccurrence() {
        let old = makeTask("same", .running, 10)
        let newer = makeTask("same", .running, 20)
        var last = newer
        last.title = "最后一个"

        let projection = project([old, newer, last])
        XCTAssertEqual(projection.orderedTasks.count, 1)
        XCTAssertEqual(projection.orderedTasks.first?.title, "最后一个")
    }

    func testReorderNotMarkedEnteringWhileNewTopFiveIsMarked() {
        let original = (1...6).map { index in
            makeTask("task-\(index)", .running, Int64(100 - index))
        }
        let first = project(original)
        let reordered = project(
            original.map { task in
                var copy = task
                if copy.id == "task-2" { copy.updatedAt = 200 }
                return copy
            },
            previous: first
        )
        let entered = project(
            original.map { task in
                var copy = task
                if copy.id == "task-6" { copy.updatedAt = 300 }
                return copy
            },
            previous: first
        )

        XCTAssertTrue(reordered.enteringVisibleTaskIDs.isEmpty)
        XCTAssertEqual(entered.enteringVisibleTaskIDs, Set(["task-6"]))
    }

    func testFocusPrecedenceRemoteThenPreviousThenAutomatic() {
        let running = makeTask("running", .running, 30)
        let approval = makeTask("approval", .waitingApproval, 10)
        let automatic = project([running, approval])
        let userFocused = automatic.focusing("running")

        let retained = TaskDashboardProjector.project(
            snapshot: StateSnapshotPayload(tasks: [running, approval]),
            previous: userFocused,
            now: now
        )
        let remote = TaskDashboardProjector.project(
            snapshot: StateSnapshotPayload(tasks: [running, approval], focusedTaskID: "approval"),
            previous: userFocused,
            now: now
        )

        XCTAssertEqual(automatic.focusedTaskID, "approval")
        XCTAssertEqual(retained.focusedTaskID, "running")
        XCTAssertEqual(remote.focusedTaskID, "approval")
    }

    func testAutoExpandPrefersApprovalElseActiveSubagent() {
        var delegated = makeTask("delegated", .running, 30)
        delegated.subagents = [
            SubagentSnapshot(
                id: "subagent",
                path: "/root/subagent",
                displayName: "子代理",
                lifecycle: .running,
                startedAt: 1,
                updatedAt: 2
            ),
        ]
        let approval = makeTask("approval", .waitingApproval, 10)

        let delegatedOnly = project([delegated])
        let urgent = project([delegated, approval])

        XCTAssertEqual(delegatedOnly.automaticallyExpandedTaskID, "delegated")
        XCTAssertNil(delegatedOnly.urgentTaskID)
        XCTAssertEqual(urgent.automaticallyExpandedTaskID, "approval")
        XCTAssertEqual(urgent.urgentTaskID, "approval")
    }

    func testEmptyShowsDashboardActiveShowsTaskList() {
        XCTAssertTrue(project([]).dashboardVisible)
        XCTAssertFalse(project([makeTask("running", .running, now)]).dashboardVisible)
    }

    func testTerminalTasksTransitionAfterNinetySeconds() {
        let completedAt = now - 30_000
        let completed = makeTask("done", .succeeded, completedAt, completedAt: completedAt)

        let waiting = project([completed])
        let expired = TaskDashboardProjector.project(
            tasks: [completed],
            preferredFocusedTaskID: nil,
            previous: waiting,
            now: now + 60_000
        )

        XCTAssertFalse(waiting.dashboardVisible)
        XCTAssertEqual(waiting.nextDashboardAt, now + 60_000)
        XCTAssertTrue(expired.dashboardVisible)
        XCTAssertNil(expired.nextDashboardAt)
    }

    func testManualOverridePersistsUntilNewOrRestartedTask() {
        let running = makeTask("existing", .running, 10)
        let hidden = project([running]).togglingDashboard()
        var updatedRunning = running
        updatedRunning.updatedAt = 20
        let ordinaryUpdate = project([updatedRunning], previous: hidden)

        var updatedRunning2 = running
        updatedRunning2.updatedAt = 30
        let newTask = project([updatedRunning2, makeTask("new", .starting, 40)], previous: ordinaryUpdate)

        let completed = project([makeTask("existing", .succeeded, 50, completedAt: 50)]).togglingDashboard()
        let restarted = project([makeTask("existing", .starting, 60)], previous: completed)

        XCTAssertEqual(ordinaryUpdate.manualDashboardOverride, true)
        XCTAssertNil(newTask.manualDashboardOverride)
        XCTAssertFalse(newTask.dashboardVisible)
        XCTAssertNil(restarted.manualDashboardOverride)
        XCTAssertFalse(restarted.dashboardVisible)
    }

    func testTerminalMissingCompletedAtFallsBackToUpdatedAt() {
        let completed = makeTask("done", .interrupted, now + 10_000)
        let projection = project([completed])

        XCTAssertEqual(projection.nextDashboardAt, now + 100_000)
        XCTAssertFalse(projection.dashboardVisible)
    }

    func testTaskAndSubagentElapsedFreezesWhenTerminal() {
        let running = TaskSnapshot(
            id: "task-1",
            source: .codexCLI,
            projectName: "AgentGrid",
            lifecycle: .running,
            startedAt: 1_000,
            updatedAt: 2_000
        )
        let succeeded = TaskSnapshot(
            id: "task-1",
            source: .codexCLI,
            projectName: "AgentGrid",
            lifecycle: .succeeded,
            startedAt: 1_000,
            updatedAt: 3_000,
            completedAt: 2_500
        )
        XCTAssertEqual(running.elapsedAt(now: 5_000), 4_000)
        XCTAssertEqual(succeeded.elapsedAt(now: 9_000), 1_500)
        XCTAssertFalse(shouldShowTokenSummary(running))
        XCTAssertTrue(shouldShowTokenSummary(succeeded))

        let runningSub = SubagentSnapshot(
            id: "child-1",
            path: "/root/protocol_v2",
            displayName: "Protocol v2",
            lifecycle: .running,
            startedAt: 1_000,
            updatedAt: 2_000
        )
        let doneSub = SubagentSnapshot(
            id: "child-1",
            path: "/root/protocol_v2",
            displayName: "Protocol v2",
            lifecycle: .succeeded,
            startedAt: 1_000,
            updatedAt: 2_500
        )
        XCTAssertEqual(runningSub.elapsedAt(now: 5_000), 4_000)
        XCTAssertEqual(doneSub.elapsedAt(now: 9_000), 1_500)
    }

    func testDecodesMinimalProtocolSnapshotFixtureWithDefaults() throws {
        let json = """
        {
          "version": 1,
          "messageId": "5de0ee90-56c1-4383-81a6-ef0f741932a0",
          "type": "state.snapshot",
          "sentAt": 1785067200000,
          "payload": {
            "tasks": [
              {
                "id": "task-fixture",
                "source": "codexCLI",
                "projectName": "AgentPager",
                "lifecycle": "running",
                "activity": "editing",
                "startedAt": 1785067140000,
                "updatedAt": 1785067200000,
                "isUnread": false,
                "isPinned": false,
                "isMuted": false,
                "capabilities": ["interrupt"]
              }
            ]
          }
        }
        """
        let envelope = try JSONDecoder().decode(StateEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(envelope.version, 1)
        XCTAssertEqual(envelope.payload.tasks.count, 1)
        XCTAssertEqual(envelope.payload.tasks[0].title, "AgentPager")
        XCTAssertEqual(envelope.payload.tasks[0].capabilities, Set([.interrupt]))
        XCTAssertTrue(envelope.payload.pendingRequests.isEmpty)
    }

    private func project(
        _ tasks: [TaskSnapshot],
        previous: TaskDashboardProjection? = nil
    ) -> TaskDashboardProjection {
        TaskDashboardProjector.project(
            tasks: tasks,
            preferredFocusedTaskID: nil,
            previous: previous,
            now: now
        )
    }

    private func makeTask(
        _ id: String,
        _ lifecycle: AgentLifecycle,
        _ updatedAt: Int64,
        completedAt: Int64? = nil,
        isUnread: Bool = false
    ) -> TaskSnapshot {
        TaskSnapshot(
            id: id,
            source: .codexCLI,
            projectName: id,
            title: id,
            lifecycle: lifecycle,
            startedAt: 0,
            updatedAt: updatedAt,
            completedAt: completedAt,
            isUnread: isUnread
        )
    }
}
