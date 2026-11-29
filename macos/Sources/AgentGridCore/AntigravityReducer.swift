import Foundation

/// 把 Antigravity 的 Hook 事件归约为 `TaskSnapshot`。
///
/// 与 `ClaudeEventReducer` 同构，处理 Antigravity 的 camelCase 载荷、
/// PascalCase 工具参数键以及 `Stop.terminationReason` 终态分类。
public enum AntigravityEventReducer {
    public static func task(
        from hook: AntigravityHookPayload,
        existing: TaskSnapshot?,
        now: Date = .now
    ) -> TaskSnapshot {
        var task = existing ?? TaskSnapshot(
            id: hook.conversationId,
            source: .antigravity,
            projectName: hook.projectName,
            lifecycle: .starting,
            startedAt: now,
            updatedAt: now
        )

        task.projectName = hook.projectName
        task.updatedAt = now
        applyUserInputIfAvailable(hook.lastUserInput, existing: existing, task: &task)

        switch hook.event {
        case .sessionStart:
            task.lifecycle = .starting
            task.activity = .thinking
            task.completedAt = nil
            task.capabilities = []
        case .preInvocation:
            task.lifecycle = .running
            task.activity = .thinking
            task.completedAt = nil
            task.capabilities = []
        case .preToolUse:
            let toolName = hook.toolCall?.name
            let detail = summary(from: hook.toolCall?.args)
            if isAnswerTool(toolName) {
                task.lifecycle = .waitingAnswer
                task.activity = .thinking
            } else {
                task.lifecycle = .running
                task.activity = activity(for: toolName, commandDetail: detail)
            }
            task.completedAt = nil
            task.latestStep = CodexEventReducer.latestStep(
                toolName: toolName,
                summary: detail
            )
            task.capabilities = []
        case .postToolUse:
            task.lifecycle = .running
            task.activity = .thinking
            task.completedAt = nil
            if task.latestStep == nil {
                task.latestStep = CodexEventReducer.latestStep(
                    toolName: hook.toolCall?.name,
                    summary: summary(from: hook.toolCall?.args)
                )
            }
            task.capabilities = []
        case .postInvocation:
            task.lifecycle = .running
            task.activity = .thinking
            task.completedAt = nil
            task.capabilities = []
        case .stop:
            task.lifecycle = stopLifecycle(for: hook, current: task.lifecycle)
            task.activity = nil
            task.completedAt = now
            task.isUnread = true
            task.capabilities = []
        case nil:
            task.updatedAt = now
        }
        return task
    }

    /// 是否属于等待用户回答的工具调用。
    public static func isAnswerTool(_ toolName: String?) -> Bool {
        guard let normalized = toolName?.lowercased() else { return false }
        return normalized == "ask_question" || normalized == "ask_user_question"
    }

    /// 从 Antigravity 工具参数中提取最具信息量的字段，优先 PascalCase 并兼容 MCP 小写键。
    public static func summary(from args: HookJSONValue?) -> String? {
        guard case let .object(obj) = args else {
            return CodexEventReducer.stringValue(for: args)
        }
        if case let .array(questions) = obj["questions"],
           case let .object(firstQuestion) = questions.first,
           let questionText = CodexEventReducer.stringValue(for: firstQuestion["question"]),
           !questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return questionText
        }
        let keyPriority = [
            "CommandLine", "toolSummary", "Path", "Query", "Role", "Prompt",
            "Url", "Target", "Description", "ToolName",
            "question", "command", "file_path", "path", "pattern",
            "query", "prompt", "description", "url",
        ]
        for key in keyPriority {
            if let value = obj[key],
               let text = CodexEventReducer.stringValue(for: value),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        return nil
    }

    public static func activity(
        for toolName: String?,
        commandDetail: String? = nil
    ) -> AgentActivity {
        let name = toolName?.lowercased() ?? ""
        if name == "run_command", let detail = commandDetail?.lowercased() {
            if detail.contains("test") || detail.contains("pytest")
                || detail.contains("gradlew") || detail.contains("xcodebuild") {
                return .testing
            }
            return .executing
        }
        if name == "invoke_subagent" || name == "send_message" || name == "swarm" {
            return .delegating
        }
        return CodexEventReducer.activity(for: toolName)
    }

    private static func applyUserInputIfAvailable(
        _ rawPrompt: String?,
        existing: TaskSnapshot?,
        task: inout TaskSnapshot
    ) {
        guard let prompt = CodexEventReducer.normalized(rawPrompt) else { return }
        task.userPrompt = prompt
        if existing == nil || task.title == task.projectName {
            task.title = CodexEventReducer.title(
                projectName: task.projectName,
                prompt: prompt
            )
        }
    }

    private static func stopLifecycle(
        for hook: AntigravityHookPayload,
        current: AgentLifecycle
    ) -> AgentLifecycle {
        if current == .interrupted {
            return .interrupted
        }
        let reason = hook.terminationReason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? ""
        if !reason.isEmpty {
            switch reason {
            case "NO_TOOL_CALL", "INJECTED_RESPONSE":
                return .succeeded
            case "USER_CANCELED", "ERROR", "MAX_INVOCATIONS",
                 "MAX_FORCED_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED",
                 "TERMINAL_CUSTOM_HOOK":
                return .interrupted
            default:
                break
            }
        }
        if let error = hook.error?.trimmingCharacters(in: .whitespacesAndNewlines),
           !error.isEmpty {
            return .interrupted
        }
        return .succeeded
    }
}
