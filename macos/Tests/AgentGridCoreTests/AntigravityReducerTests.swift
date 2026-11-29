import Foundation
import Testing
@testable import AgentGridCore

@Test("Antigravity 生命周期事件完整归约")
func antigravityReducerFullLifecycle() throws {
    let start = Date(timeIntervalSince1970: 1_000)

    let sessionStart = AntigravityHookPayload(
        conversationId: "agy-conv-1",
        hookEventName: "SessionStart",
        cwd: "/Users/dev/AgentPager",
        lastUserInput: "为项目增加 Antigravity 支持"
    )
    let started = AntigravityEventReducer.task(from: sessionStart, existing: nil, now: start)
    #expect(started.id == "agy-conv-1")
    #expect(started.source == .antigravity)
    #expect(started.projectName == "AgentPager")
    #expect(started.lifecycle == .starting)
    #expect(started.activity == .thinking)
    #expect(started.title == "AgentPager · 为项目增加 Antigravity 支持")

    let preTool = AntigravityHookPayload(
        conversationId: "agy-conv-1",
        hookEventName: "PreToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(
            id: "call_1",
            name: "run_command",
            args: .object(["CommandLine": .string("swift test")])
        )
    )
    let running = AntigravityEventReducer.task(
        from: preTool,
        existing: started,
        now: start.addingTimeInterval(5)
    )
    #expect(running.lifecycle == .running)
    #expect(running.activity == .testing)
    #expect(running.latestStep == "swift test")

    let askQuestion = AntigravityHookPayload(
        conversationId: "agy-conv-1",
        hookEventName: "PreToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(
            id: "call_2",
            name: "ask_question",
            args: .object([
                "questions": .array([
                    .object(["question": .string("请选择目标平台")]),
                ]),
            ])
        )
    )
    let waiting = AntigravityEventReducer.task(
        from: askQuestion,
        existing: running,
        now: start.addingTimeInterval(10)
    )
    #expect(waiting.lifecycle == .waitingAnswer)
    #expect(waiting.latestStep == "ask_question 请选择目标平台")

    let stopOK = AntigravityHookPayload(
        conversationId: "agy-conv-1",
        hookEventName: "Stop",
        cwd: "/Users/dev/AgentPager",
        terminationReason: "NO_TOOL_CALL",
        error: "",
        fullyIdle: true
    )
    let finished = AntigravityEventReducer.task(
        from: stopOK,
        existing: waiting,
        now: start.addingTimeInterval(20)
    )
    #expect(finished.lifecycle == .succeeded)
    #expect(finished.activity == nil)
    #expect(finished.completedAt == start.addingTimeInterval(20))
    #expect(finished.isUnread)
}

@Test("Antigravity Stop 按 terminationReason 区分完成与中断")
func antigravityReducerStopInterruption() {
    let now = Date(timeIntervalSince1970: 2_000)
    let canceled = AntigravityHookPayload(
        conversationId: "agy-conv-2",
        hookEventName: "Stop",
        workspacePaths: ["/Users/dev/MyRepo"],
        terminationReason: "USER_CANCELED"
    )
    let task = AntigravityEventReducer.task(from: canceled, existing: nil, now: now)
    #expect(task.projectName == "MyRepo")
    #expect(task.lifecycle == .interrupted)
    #expect(task.completedAt == now)
    #expect(task.isUnread)
}

@Test("Antigravity 子代理与文件编辑工具归类正确")
func antigravityReducerToolActivityClassification() {
    let now = Date(timeIntervalSince1970: 3_000)

    let subagent = AntigravityHookPayload(
        conversationId: "agy-conv-3",
        hookEventName: "PreToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(
            name: "invoke_subagent",
            args: .object(["Role": .string("Codebase Researcher")])
        )
    )
    let delegating = AntigravityEventReducer.task(from: subagent, existing: nil, now: now)
    #expect(delegating.activity == .delegating)
    #expect(delegating.latestStep == "invoke_subagent Codebase Researcher")

    let edit = AntigravityHookPayload(
        conversationId: "agy-conv-3",
        hookEventName: "PreToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(
            name: "edit_file",
            args: .object(["Path": .string("/Users/dev/AgentPager/README.md")])
        )
    )
    let editing = AntigravityEventReducer.task(from: edit, existing: delegating, now: now)
    #expect(editing.activity == .editing)
}

@Test("TaskCatalog 接受 Antigravity ask_question 登记 PendingRequest 并在后续事件清除")
func antigravityTaskCatalogPendingQuestionLifecycle() {
    let start = Date(timeIntervalSince1970: 4_000)
    var catalog = TaskCatalog()

    let ask = AntigravityHookPayload(
        conversationId: "agy-q-1",
        hookEventName: "PreToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(
            id: "call_q1",
            name: "ask_question",
            args: .object([
                "questions": .array([
                    .object(["question": .string("是否同步支持 iOS？")]),
                ]),
            ])
        )
    )
    catalog.accept(.antigravityHook(ask, receivedAt: start))

    let waitingProjection = catalog.projection()
    #expect(waitingProjection.tasks.count == 1)
    #expect(waitingProjection.tasks[0].source == .antigravity)
    #expect(waitingProjection.tasks[0].lifecycle == .waitingAnswer)
    #expect(waitingProjection.pendingRequests == [
        PendingRequest(
            taskID: "agy-q-1",
            kind: .question,
            summary: "是否同步支持 iOS？"
        ),
    ])

    let postAsk = AntigravityHookPayload(
        conversationId: "agy-q-1",
        hookEventName: "PostToolUse",
        cwd: "/Users/dev/AgentPager",
        toolCall: AntigravityToolCall(id: "call_q1", name: "ask_question")
    )
    catalog.accept(.antigravityHook(postAsk, receivedAt: start.addingTimeInterval(5)))
    #expect(catalog.projection().tasks[0].lifecycle == .running)
    #expect(catalog.projection().pendingRequests.isEmpty)
}
