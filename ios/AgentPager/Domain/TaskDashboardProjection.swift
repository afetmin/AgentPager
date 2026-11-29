import Foundation

public struct TaskDashboardProjection: Equatable, Sendable {
    public var orderedTasks: [TaskSnapshot]
    public var focusedTaskID: String?
    public var visibleTaskIDs: [String]
    public var enteringVisibleTaskIDs: Set<String>
    public var urgentTaskID: String?
    public var automaticallyExpandedTaskID: String?
    public var dashboardVisible: Bool
    public var manualDashboardOverride: Bool?
    public var nextDashboardAt: Int64?
    var terminalStates: [String: Bool]

    public var focusedTask: TaskSnapshot? {
        orderedTasks.first { $0.id == focusedTaskID }
    }

    public var visibleTasks: [TaskSnapshot] {
        let visibleSet = Set(visibleTaskIDs)
        return orderedTasks.filter { visibleSet.contains($0.id) }
    }

    public func focusing(_ taskID: String) -> TaskDashboardProjection {
        guard orderedTasks.contains(where: { $0.id == taskID }) else {
            return self
        }
        var copy = self
        copy.focusedTaskID = taskID
        return copy
    }

    public func togglingDashboard() -> TaskDashboardProjection {
        let visible = !dashboardVisible
        var copy = self
        copy.dashboardVisible = visible
        copy.manualDashboardOverride = visible
        return copy
    }

    public static func empty() -> TaskDashboardProjection {
        TaskDashboardProjection(
            orderedTasks: [],
            focusedTaskID: nil,
            visibleTaskIDs: [],
            enteringVisibleTaskIDs: [],
            urgentTaskID: nil,
            automaticallyExpandedTaskID: nil,
            dashboardVisible: true,
            manualDashboardOverride: nil,
            nextDashboardAt: nil,
            terminalStates: [:]
        )
    }
}

public enum TaskDashboardProjector {
    public static let idleDelayMillis: Int64 = 90_000
    public static let visibleTaskLimit: Int = 5

    public static func project(
        snapshot: StateSnapshotPayload,
        previous: TaskDashboardProjection?,
        now: Int64
    ) -> TaskDashboardProjection {
        project(
            tasks: snapshot.tasks,
            preferredFocusedTaskID: snapshot.focusedTaskID,
            previous: previous,
            now: now
        )
    }

    public static func project(
        tasks: [TaskSnapshot],
        preferredFocusedTaskID: String?,
        previous: TaskDashboardProjection?,
        manualDashboardOverride: Bool? = nil,
        now: Int64,
        idleDelayMillis: Int64 = idleDelayMillis,
        visibleLimit: Int = visibleTaskLimit
    ) -> TaskDashboardProjection {
        precondition(idleDelayMillis >= 0, "任务结束等待时间不能为负数")
        precondition(visibleLimit > 0, "可见任务数量必须大于零")

        let overrideValue = manualDashboardOverride ?? previous?.manualDashboardOverride
        let orderedTasks = normalize(tasks).sorted(by: comesBefore)
        let visibleTaskIDs = Array(orderedTasks.prefix(visibleLimit)).map(\.id)

        let enteringVisibleTaskIDs: Set<String>
        if let previousVisible = previous?.visibleTaskIDs, !previousVisible.isEmpty {
            let previousSet = Set(previousVisible)
            enteringVisibleTaskIDs = Set(visibleTaskIDs.filter { !previousSet.contains($0) })
        } else {
            enteringVisibleTaskIDs = []
        }

        let terminalStates = Dictionary(uniqueKeysWithValues: orderedTasks.map { ($0.id, $0.isTerminal) })
        let hasNewTask: Bool
        if let previous {
            hasNewTask = orderedTasks.contains { task in
                guard let wasTerminal = previous.terminalStates[task.id] else {
                    return true
                }
                return wasTerminal && !task.isTerminal
            }
        } else {
            hasNewTask = false
        }

        let effectiveManualOverride = hasNewTask ? nil : overrideValue
        let nextAt = nextDashboardAt(
            tasks: orderedTasks,
            now: now,
            idleDelayMillis: idleDelayMillis
        )
        let automaticDashboardVisible = nextAt == nil && orderedTasks.allSatisfy(\.isTerminal)

        let focusedTaskID: String?
        if let preferred = preferredFocusedTaskID,
           orderedTasks.contains(where: { $0.id == preferred }) {
            focusedTaskID = preferred
        } else if let prevID = previous?.focusedTaskID,
                  orderedTasks.contains(where: { $0.id == prevID }) {
            focusedTaskID = prevID
        } else {
            focusedTaskID = orderedTasks.max(by: focusLessThan)?.id
        }

        let urgentTaskID = orderedTasks.first {
            $0.lifecycle == .waitingApproval || $0.lifecycle == .waitingAnswer
        }?.id

        let automaticallyExpandedTaskID = urgentTaskID ?? orderedTasks.first { task in
            task.subagents.contains { !$0.isTerminal }
        }?.id

        return TaskDashboardProjection(
            orderedTasks: orderedTasks,
            focusedTaskID: focusedTaskID,
            visibleTaskIDs: visibleTaskIDs,
            enteringVisibleTaskIDs: enteringVisibleTaskIDs,
            urgentTaskID: urgentTaskID,
            automaticallyExpandedTaskID: automaticallyExpandedTaskID,
            dashboardVisible: effectiveManualOverride ?? automaticDashboardVisible,
            manualDashboardOverride: effectiveManualOverride,
            nextDashboardAt: nextAt,
            terminalStates: terminalStates
        )
    }

    private static func normalize(_ tasks: [TaskSnapshot]) -> [TaskSnapshot] {
        var latestByID: [String: (index: Int, task: TaskSnapshot)] = [:]
        for (index, task) in tasks.enumerated() {
            if let existing = latestByID[task.id] {
                if task.updatedAt > existing.task.updatedAt
                    || (task.updatedAt == existing.task.updatedAt && index > existing.index) {
                    latestByID[task.id] = (index, task)
                }
            } else {
                latestByID[task.id] = (index, task)
            }
        }
        return latestByID.values.map(\.task)
    }

    private static func nextDashboardAt(
        tasks: [TaskSnapshot],
        now: Int64,
        idleDelayMillis: Int64
    ) -> Int64? {
        if tasks.contains(where: { !$0.isTerminal }) {
            return nil
        }
        guard let lastFinishedAt = tasks.map({ $0.completedAt ?? $0.updatedAt }).max() else {
            return nil
        }
        let transitionAt = lastFinishedAt + idleDelayMillis
        return transitionAt > now ? transitionAt : nil
    }

    private static func comesBefore(_ lhs: TaskSnapshot, _ rhs: TaskSnapshot) -> Bool {
        if lhs.sortGroup != rhs.sortGroup {
            return lhs.sortGroup > rhs.sortGroup
        }
        if lhs.listPriority != rhs.listPriority {
            return lhs.listPriority > rhs.listPriority
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id < rhs.id
    }

    private static func focusLessThan(_ lhs: TaskSnapshot, _ rhs: TaskSnapshot) -> Bool {
        if lhs.attentionPriority != rhs.attentionPriority {
            return lhs.attentionPriority < rhs.attentionPriority
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt < rhs.updatedAt
        }
        return lhs.id > rhs.id
    }
}

private extension TaskSnapshot {
    var listPriority: Int {
        switch lifecycle {
        case .succeeded:
            isPinned ? 1 : 0
        default:
            attentionPriority
        }
    }

    var sortGroup: Int {
        switch lifecycle {
        case .waitingApproval: 3
        case .running: 2
        case .succeeded: 0
        default: 1
        }
    }
}
