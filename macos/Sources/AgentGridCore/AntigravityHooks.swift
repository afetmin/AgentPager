import Foundation

/// Antigravity 生命周期 Hook 事件名。
///
/// 仅枚举 AgentPager 关心的事件；Antigravity 未来新增事件会以原始字符串形式保留在
/// `AntigravityHookPayload.hookEventName` 中，解码不会失败。
public enum AntigravityHookEvent: String, Codable, Sendable {
    case sessionStart = "SessionStart"
    case preInvocation = "PreInvocation"
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case postInvocation = "PostInvocation"
    case stop = "Stop"
}

/// Antigravity `PreToolUse` / `PostToolUse` 载荷中的工具调用详情。
public struct AntigravityToolCall: Codable, Equatable, Sendable {
    public var id: String?
    public var name: String?
    public var args: HookJSONValue?

    public init(
        id: String? = nil,
        name: String? = nil,
        args: HookJSONValue? = nil
    ) {
        self.id = id
        self.name = name
        self.args = args
    }
}

/// Antigravity 通过 stdin 传给 Hook 的载荷（protojson camelCase）。
///
/// 仅解码 AgentPager 需要的子集，其余字段忽略以保持向前兼容。
public struct AntigravityHookPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var hookEventName: String
    public var cwd: String?
    public var workspacePaths: [String]?
    public var transcriptPath: String?
    public var artifactDirectoryPath: String?
    public var modelName: String?
    public var lastUserInput: String?
    public var toolCall: AntigravityToolCall?
    public var stepIdx: Int?
    public var invocationNum: Int?
    public var initialNumSteps: Int?
    public var executionNum: Int?
    public var terminationReason: String?
    public var error: String?
    public var fullyIdle: Bool?
    public var continuationActive: Bool?

    public init(
        conversationId: String,
        hookEventName: String,
        cwd: String? = nil,
        workspacePaths: [String]? = nil,
        transcriptPath: String? = nil,
        artifactDirectoryPath: String? = nil,
        modelName: String? = nil,
        lastUserInput: String? = nil,
        toolCall: AntigravityToolCall? = nil,
        stepIdx: Int? = nil,
        invocationNum: Int? = nil,
        initialNumSteps: Int? = nil,
        executionNum: Int? = nil,
        terminationReason: String? = nil,
        error: String? = nil,
        fullyIdle: Bool? = nil,
        continuationActive: Bool? = nil
    ) {
        self.conversationId = conversationId
        self.hookEventName = hookEventName
        self.cwd = cwd
        self.workspacePaths = workspacePaths
        self.transcriptPath = transcriptPath
        self.artifactDirectoryPath = artifactDirectoryPath
        self.modelName = modelName
        self.lastUserInput = lastUserInput
        self.toolCall = toolCall
        self.stepIdx = stepIdx
        self.invocationNum = invocationNum
        self.initialNumSteps = initialNumSteps
        self.executionNum = executionNum
        self.terminationReason = terminationReason
        self.error = error
        self.fullyIdle = fullyIdle
        self.continuationActive = continuationActive
    }

    public var event: AntigravityHookEvent? {
        AntigravityHookEvent(rawValue: hookEventName)
    }

    public var projectName: String {
        let candidate = [cwd, workspacePaths?.first]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let candidate else { return "Antigravity" }
        let name = URL(fileURLWithPath: candidate).lastPathComponent
        return name.isEmpty || name == "/" ? "Antigravity" : name
    }
}

/// 生成 Antigravity 期望的 Hook stdout JSON 响应。
///
/// 实测 Antigravity 的 `PreToolUse` 为 fail-closed：返回 `{}` 会拦截工具执行，
/// 必须返回 `{"decision":"allow"}` 才放行（且不会绕过 Antigravity 内置权限策略）。
/// 其余事件返回 `{}` 即可正常放行。
public enum AntigravityHookOutput {
    private static let allowToolData = Data("{\"decision\":\"allow\"}\n".utf8)
    private static let emptyObjectData = Data("{}\n".utf8)

    public static func defaultResponse(for event: AntigravityHookEvent?) -> Data {
        switch event {
        case .preToolUse:
            return allowToolData
        case .sessionStart, .preInvocation, .postToolUse, .postInvocation, .stop, nil:
            return emptyObjectData
        }
    }
}

/// 写入 `~/.gemini/config/hooks.json` 的 Hook 安装器。
///
/// Antigravity 的 `hooks.json` 顶层是命名 Hook 映射，AgentPager 仅管理 `"agentpager"` 键，
/// 不影响用户或其他插件的既有 Hook。`PreToolUse`/`PostToolUse` 使用 `matcher + hooks` 分组格式，
/// 其余生命周期事件使用扁平 handler 数组格式。
public enum AntigravityHookInstaller {
    public static let managedHookKey = "agentpager"
    public static let defaultTimeout = 10

    /// (事件名, 是否分组结构)
    public static let hookEvents: [(name: String, grouped: Bool)] = [
        ("SessionStart", false),
        ("PreInvocation", false),
        ("PreToolUse", true),
        ("PostToolUse", true),
        ("PostInvocation", false),
        ("Stop", false),
    ]

    /// Hook 调用命令：`'<binary>' --source antigravity`。
    public static func hookCommand(for binaryPath: String) -> String {
        "\(shellQuote(binaryPath)) --source antigravity"
    }

    public static func install(existingData: Data?, command: String) throws -> HookFileMutation {
        var root = try rootObject(existingData)
        root[managedHookKey] = managedHookSpec(command: command)

        let data = try serialize(root)
        return HookFileMutation(
            contents: data,
            changed: data != existingData,
            hasRemainingHooks: true
        )
    }

    public static func uninstall(existingData: Data?) throws -> HookFileMutation {
        guard let existingData else {
            return HookFileMutation(contents: nil, changed: false, hasRemainingHooks: false)
        }
        var root = try rootObject(existingData)
        let removed = root.removeValue(forKey: managedHookKey) != nil

        if root.isEmpty {
            return HookFileMutation(
                contents: nil,
                changed: removed,
                hasRemainingHooks: false
            )
        }
        let data = try serialize(root)
        return HookFileMutation(
            contents: data,
            changed: removed,
            hasRemainingHooks: !root.isEmpty
        )
    }

    public static func isInstalled(data: Data?) -> Bool {
        guard let root = try? rootObject(data),
              let spec = root[managedHookKey] as? [String: Any] else {
            return false
        }
        if let enabled = spec["enabled"] as? Bool, !enabled {
            return false
        }
        return hookEvents.allSatisfy { event in
            if event.grouped {
                guard let groups = spec[event.name] as? [[String: Any]] else {
                    return false
                }
                return groups.contains { group in
                    guard let handlers = group["hooks"] as? [[String: Any]] else {
                        return false
                    }
                    return handlers.contains(where: isManagedHandler)
                }
            } else {
                guard let handlers = spec[event.name] as? [[String: Any]] else {
                    return false
                }
                return handlers.contains(where: isManagedHandler)
            }
        }
    }

    private static func managedHookSpec(command: String) -> [String: Any] {
        let handler: [String: Any] = [
            "type": "command",
            "command": command,
            "timeout": defaultTimeout,
        ]
        var spec: [String: Any] = [:]
        for event in hookEvents {
            if event.grouped {
                spec[event.name] = [[
                    "matcher": "*",
                    "hooks": [handler],
                ]]
            } else {
                spec[event.name] = [handler]
            }
        }
        return spec
    }

    private static func isManagedHandler(_ handler: [String: Any]) -> Bool {
        guard let command = handler["command"] as? String else { return false }
        return (command.contains("AgentPagerHooks") || command.contains("AgentGridHooks"))
            && command.contains("--source antigravity")
    }

    private static func rootObject(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        let value = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = value as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return dictionary
    }

    private static func serialize(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    private static func shellQuote(_ value: String) -> String {
        guard !value.isEmpty else { return "''" }
        return "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
