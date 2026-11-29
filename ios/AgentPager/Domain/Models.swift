import Foundation

public enum AgentSource: String, Codable, Equatable, Hashable, Sendable {
    case codexDesktop
    case codexCLI
    case claudeCode
}

public enum AgentLifecycle: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case offline
    case idle
    case starting
    case running
    case waitingApproval
    case waitingAnswer
    case succeeded
    case interrupted
}

public enum AgentActivity: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case thinking
    case reading
    case searching
    case editing
    case executing
    case testing
    case browsing
    case delegating
}

public enum TaskCapability: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case approve
    case deny
    case answer
    case interrupt
    case retry
}

public struct TokenUsage: Codable, Equatable, Sendable {
    public var input: Int
    public var cachedInput: Int
    public var output: Int
    public var reasoningOutput: Int
    public var total: Int

    public init(
        input: Int = 0,
        cachedInput: Int = 0,
        output: Int = 0,
        reasoningOutput: Int = 0,
        total: Int = 0
    ) {
        self.input = input
        self.cachedInput = cachedInput
        self.output = output
        self.reasoningOutput = reasoningOutput
        self.total = total
    }

    private enum CodingKeys: String, CodingKey {
        case input, cachedInput, output, reasoningOutput, total
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.input = try container.decodeIfPresent(Int.self, forKey: .input) ?? 0
        self.cachedInput = try container.decodeIfPresent(Int.self, forKey: .cachedInput) ?? 0
        self.output = try container.decodeIfPresent(Int.self, forKey: .output) ?? 0
        self.reasoningOutput = try container.decodeIfPresent(Int.self, forKey: .reasoningOutput) ?? 0
        self.total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

public struct SubagentSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var path: String
    public var displayName: String
    public var lifecycle: AgentLifecycle
    public var activity: AgentActivity?
    public var latestStep: String?
    public var tokenUsage: TokenUsage?
    public var startedAt: Int64
    public var updatedAt: Int64

    public init(
        id: String,
        path: String,
        displayName: String,
        lifecycle: AgentLifecycle = .running,
        activity: AgentActivity? = .thinking,
        latestStep: String? = nil,
        tokenUsage: TokenUsage? = nil,
        startedAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.lifecycle = lifecycle
        self.activity = activity
        self.latestStep = latestStep
        self.tokenUsage = tokenUsage
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, path, displayName, lifecycle, activity, latestStep, tokenUsage, startedAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.path = try container.decode(String.self, forKey: .path)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.lifecycle = try container.decodeIfPresent(AgentLifecycle.self, forKey: .lifecycle) ?? .running
        if container.contains(.activity) {
            self.activity = try container.decodeIfPresent(AgentActivity.self, forKey: .activity)
        } else {
            self.activity = .thinking
        }
        self.latestStep = try container.decodeIfPresent(String.self, forKey: .latestStep)
        self.tokenUsage = try container.decodeIfPresent(TokenUsage.self, forKey: .tokenUsage)
        self.startedAt = try container.decode(Int64.self, forKey: .startedAt)
        self.updatedAt = try container.decode(Int64.self, forKey: .updatedAt)
    }

    public var isTerminal: Bool {
        lifecycle == .succeeded || lifecycle == .interrupted
    }

    public func elapsedAt(now: Int64) -> Int64 {
        max(0, (isTerminal ? updatedAt : now) - startedAt)
    }
}

public struct TaskSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var source: AgentSource
    public var projectName: String
    public var title: String
    public var userPrompt: String?
    public var latestStep: String?
    public var tokenUsage: TokenUsage?
    public var subagents: [SubagentSnapshot]
    public var lifecycle: AgentLifecycle
    public var activity: AgentActivity?
    public var startedAt: Int64
    public var updatedAt: Int64
    public var completedAt: Int64?
    public var isUnread: Bool
    public var isPinned: Bool
    public var isMuted: Bool
    public var capabilities: Set<TaskCapability>

    public init(
        id: String,
        source: AgentSource,
        projectName: String,
        title: String? = nil,
        userPrompt: String? = nil,
        latestStep: String? = nil,
        tokenUsage: TokenUsage? = nil,
        subagents: [SubagentSnapshot] = [],
        lifecycle: AgentLifecycle,
        activity: AgentActivity? = nil,
        startedAt: Int64,
        updatedAt: Int64,
        completedAt: Int64? = nil,
        isUnread: Bool = false,
        isPinned: Bool = false,
        isMuted: Bool = false,
        capabilities: Set<TaskCapability> = []
    ) {
        self.id = id
        self.source = source
        self.projectName = projectName
        self.title = title ?? projectName
        self.userPrompt = userPrompt
        self.latestStep = latestStep
        self.tokenUsage = tokenUsage
        self.subagents = subagents
        self.lifecycle = lifecycle
        self.activity = activity
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
        self.isUnread = isUnread
        self.isPinned = isPinned
        self.isMuted = isMuted
        self.capabilities = capabilities
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, projectName, title, userPrompt, latestStep, tokenUsage, subagents
        case lifecycle, activity, startedAt, updatedAt, completedAt
        case isUnread, isPinned, isMuted, capabilities
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.source = try container.decode(AgentSource.self, forKey: .source)
        let projectName = try container.decode(String.self, forKey: .projectName)
        self.projectName = projectName
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? projectName
        self.userPrompt = try container.decodeIfPresent(String.self, forKey: .userPrompt)
        self.latestStep = try container.decodeIfPresent(String.self, forKey: .latestStep)
        self.tokenUsage = try container.decodeIfPresent(TokenUsage.self, forKey: .tokenUsage)
        self.subagents = try container.decodeIfPresent([SubagentSnapshot].self, forKey: .subagents) ?? []
        self.lifecycle = try container.decode(AgentLifecycle.self, forKey: .lifecycle)
        self.activity = try container.decodeIfPresent(AgentActivity.self, forKey: .activity)
        self.startedAt = try container.decode(Int64.self, forKey: .startedAt)
        self.updatedAt = try container.decode(Int64.self, forKey: .updatedAt)
        self.completedAt = try container.decodeIfPresent(Int64.self, forKey: .completedAt)
        self.isUnread = try container.decodeIfPresent(Bool.self, forKey: .isUnread) ?? false
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.capabilities = try container.decodeIfPresent(Set<TaskCapability>.self, forKey: .capabilities) ?? []
    }

    public var isTerminal: Bool {
        lifecycle == .succeeded || lifecycle == .interrupted
    }

    public func elapsedAt(now: Int64) -> Int64 {
        let endAt = isTerminal ? (completedAt ?? updatedAt) : now
        return max(0, endAt - startedAt)
    }

    public var attentionPriority: Int {
        let lifecycleValue: Int = switch lifecycle {
        case .waitingApproval: 600
        case .waitingAnswer: 500
        case .succeeded: 300
        case .starting, .running: 200
        case .offline, .idle, .interrupted: 100
        }
        let unreadValue = (isUnread && lifecycle == .succeeded) ? 50 : 0
        let pinnedValue = isPinned ? 25 : 0
        return lifecycleValue + unreadValue + pinnedValue
    }
}

public struct UsageWindow: Identifiable, Codable, Equatable, Sendable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var usedPercentage: Double
    public var remainingPercentage: Double
    public var windowMinutes: Int
    public var resetsAt: Int64?

    public init(
        key: String,
        label: String,
        usedPercentage: Double,
        remainingPercentage: Double,
        windowMinutes: Int,
        resetsAt: Int64? = nil
    ) {
        self.key = key
        self.label = label
        self.usedPercentage = usedPercentage
        self.remainingPercentage = remainingPercentage
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }
}

public struct DailyUsagePoint: Identifiable, Codable, Equatable, Sendable {
    public var id: String { date }
    public var date: String
    public var inputTokens: Int64
    public var cachedInputTokens: Int64
    public var outputTokens: Int64
    public var reasoningOutputTokens: Int64
    public var totalTokens: Int64
    public var estimatedCostUSD: Double?

    public init(
        date: String,
        inputTokens: Int64 = 0,
        cachedInputTokens: Int64 = 0,
        outputTokens: Int64 = 0,
        reasoningOutputTokens: Int64 = 0,
        totalTokens: Int64 = 0,
        estimatedCostUSD: Double? = nil
    ) {
        self.date = date
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningOutputTokens = reasoningOutputTokens
        self.totalTokens = totalTokens
        self.estimatedCostUSD = estimatedCostUSD
    }

    private enum CodingKeys: String, CodingKey {
        case date, inputTokens, cachedInputTokens, outputTokens
        case reasoningOutputTokens, totalTokens, estimatedCostUSD
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.date = try container.decode(String.self, forKey: .date)
        self.inputTokens = try container.decodeIfPresent(Int64.self, forKey: .inputTokens) ?? 0
        self.cachedInputTokens = try container.decodeIfPresent(Int64.self, forKey: .cachedInputTokens) ?? 0
        self.outputTokens = try container.decodeIfPresent(Int64.self, forKey: .outputTokens) ?? 0
        self.reasoningOutputTokens = try container.decodeIfPresent(Int64.self, forKey: .reasoningOutputTokens) ?? 0
        self.totalTokens = try container.decodeIfPresent(Int64.self, forKey: .totalTokens) ?? 0
        self.estimatedCostUSD = try container.decodeIfPresent(Double.self, forKey: .estimatedCostUSD)
    }
}

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var capturedAt: Int64?
    public var planType: String?
    public var limitID: String?
    public var windows: [UsageWindow]
    public var dailyUsage: [DailyUsagePoint]

    public init(
        capturedAt: Int64? = nil,
        planType: String? = nil,
        limitID: String? = nil,
        windows: [UsageWindow] = [],
        dailyUsage: [DailyUsagePoint] = []
    ) {
        self.capturedAt = capturedAt
        self.planType = planType
        self.limitID = limitID
        self.windows = windows
        self.dailyUsage = dailyUsage
    }

    private enum CodingKeys: String, CodingKey {
        case capturedAt, planType, limitID, windows, dailyUsage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.capturedAt = try container.decodeIfPresent(Int64.self, forKey: .capturedAt)
        self.planType = try container.decodeIfPresent(String.self, forKey: .planType)
        self.limitID = try container.decodeIfPresent(String.self, forKey: .limitID)
        self.windows = try container.decodeIfPresent([UsageWindow].self, forKey: .windows) ?? []
        self.dailyUsage = try container.decodeIfPresent([DailyUsagePoint].self, forKey: .dailyUsage) ?? []
    }
}

public enum PendingRequestKind: String, Codable, Equatable, Sendable {
    case approval
    case question
}

public struct PendingRequest: Codable, Equatable, Sendable {
    public var taskID: String
    public var kind: PendingRequestKind
    public var summary: String?
    public var options: [String]

    public init(
        taskID: String,
        kind: PendingRequestKind,
        summary: String? = nil,
        options: [String] = []
    ) {
        self.taskID = taskID
        self.kind = kind
        self.summary = summary
        self.options = options
    }

    private enum CodingKeys: String, CodingKey {
        case taskID, kind, summary, options
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.taskID = try container.decode(String.self, forKey: .taskID)
        self.kind = try container.decode(PendingRequestKind.self, forKey: .kind)
        self.summary = try container.decodeIfPresent(String.self, forKey: .summary)
        self.options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
    }
}

public struct StateSnapshotPayload: Codable, Equatable, Sendable {
    public var tasks: [TaskSnapshot]
    public var usage: UsageSnapshot?
    public var focusedTaskID: String?
    public var pendingRequests: [PendingRequest]

    public init(
        tasks: [TaskSnapshot] = [],
        usage: UsageSnapshot? = nil,
        focusedTaskID: String? = nil,
        pendingRequests: [PendingRequest] = []
    ) {
        self.tasks = tasks
        self.usage = usage
        self.focusedTaskID = focusedTaskID
        self.pendingRequests = pendingRequests
    }

    private enum CodingKeys: String, CodingKey {
        case tasks, usage, focusedTaskID, pendingRequests
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tasks = try container.decodeIfPresent([TaskSnapshot].self, forKey: .tasks) ?? []
        self.usage = try container.decodeIfPresent(UsageSnapshot.self, forKey: .usage)
        self.focusedTaskID = try container.decodeIfPresent(String.self, forKey: .focusedTaskID)
        self.pendingRequests = try container.decodeIfPresent([PendingRequest].self, forKey: .pendingRequests) ?? []
    }
}

public struct StateEnvelope: Codable, Equatable, Sendable {
    public var version: Int
    public var messageId: String
    public var type: String
    public var sentAt: Int64
    public var payload: StateSnapshotPayload

    public init(
        version: Int = 1,
        messageId: String,
        type: String = "state.snapshot",
        sentAt: Int64,
        payload: StateSnapshotPayload
    ) {
        self.version = version
        self.messageId = messageId
        self.type = type
        self.sentAt = sentAt
        self.payload = payload
    }
}

public enum ControlResult: String, Codable, Equatable, Sendable {
    case accepted
    case rejected
    case stale
    case unsupported
}

public struct ControlAckPayload: Codable, Equatable, Sendable {
    public var requestID: String
    public var result: ControlResult
    public var reason: String?

    public init(
        requestID: String,
        result: ControlResult,
        reason: String? = nil
    ) {
        self.requestID = requestID
        self.result = result
        self.reason = reason
    }
}

public enum ControlAction: String, Codable, Equatable, Sendable {
    case approve
    case deny
    case answer
    case interrupt
    case retry
    case mute
    case markRead
    case pin
}

public struct ControlPayload: Codable, Equatable, Sendable {
    public var taskID: String
    public var action: ControlAction
    public var value: String?

    public init(
        taskID: String,
        action: ControlAction,
        value: String? = nil
    ) {
        self.taskID = taskID
        self.action = action
        self.value = value
    }
}

public struct SignedControlEnvelope: Codable, Equatable, Sendable {
    public var version: Int
    public var messageId: String
    public var type: String
    public var sentAt: Int64
    public var deviceId: String
    public var sequence: UInt64
    public var nonce: String
    public var payload: ControlPayload
    public var signature: String

    public init(
        version: Int = 1,
        messageId: String,
        type: String = "control.request",
        sentAt: Int64,
        deviceId: String,
        sequence: UInt64,
        nonce: String,
        payload: ControlPayload,
        signature: String = ""
    ) {
        self.version = version
        self.messageId = messageId
        self.type = type
        self.sentAt = sentAt
        self.deviceId = deviceId
        self.sequence = sequence
        self.nonce = nonce
        self.payload = payload
        self.signature = signature
    }
}

public struct PairingPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var serviceID: String
    public var host: String
    public var port: Int
    public var secret: String

    public init(
        version: Int = 1,
        serviceID: String,
        host: String,
        port: Int,
        secret: String
    ) {
        self.version = version
        self.serviceID = serviceID
        self.host = host
        self.port = port
        self.secret = secret
    }
}

public enum Clock {
    public static func nowMillis() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1_000)
    }
}
