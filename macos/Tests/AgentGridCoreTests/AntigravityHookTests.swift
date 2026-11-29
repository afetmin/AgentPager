import Foundation
import Network
import Testing
@testable import AgentGridCore

@Test("Antigravity Hook 安装写入命名键并区分扁平与分组事件")
func antigravityHookInstallerInstallsAllEvents() throws {
    let existing = Data(
        """
        {
          "lint-checker": {
            "PostToolUse": [
              {
                "matcher": "run_command",
                "hooks": [
                  {"type": "command", "command": "./scripts/lint.sh", "timeout": 10}
                ]
              }
            ]
          }
        }
        """.utf8
    )

    let mutation = try AntigravityHookInstaller.install(
        existingData: existing,
        command: "'/Applications/AgentPager Bridge.app/Contents/MacOS/AgentPagerHooks' --source antigravity"
    )
    let installedContents = try #require(mutation.contents)
    let root = try #require(
        JSONSerialization.jsonObject(with: installedContents) as? [String: Any]
    )

    // 保留用户既有命名 Hook
    #expect(root["lint-checker"] != nil)
    let managed = try #require(root["agentpager"] as? [String: Any])

    // 扁平事件直接是 handler 数组
    let sessionStart = try #require(managed["SessionStart"] as? [[String: Any]])
    #expect(sessionStart.count == 1)
    #expect(sessionStart.first?["type"] as? String == "command")
    #expect(sessionStart.first?["matcher"] == nil)

    // 分组事件包含 matcher 与 hooks
    let preToolUse = try #require(managed["PreToolUse"] as? [[String: Any]])
    #expect(preToolUse.count == 1)
    #expect(preToolUse.first?["matcher"] as? String == "*")
    let preToolHandlers = try #require(preToolUse.first?["hooks"] as? [[String: Any]])
    #expect(preToolHandlers.count == 1)
    #expect(preToolHandlers.first?["timeout"] as? Int == 10)

    #expect(AntigravityHookInstaller.isInstalled(data: installedContents))
}

@Test("Antigravity Hook 安装幂等且卸载只移除 agentpager 键")
func antigravityHookInstallerIdempotentAndCleanUninstall() throws {
    let command = "'/tmp/AgentPagerHooks' --source antigravity"
    let existing = Data(
        """
        {
          "user-hook": {
            "Stop": [
              {"type": "command", "command": "/tmp/custom.sh"}
            ]
          }
        }
        """.utf8
    )

    let first = try AntigravityHookInstaller.install(existingData: existing, command: command)
    let second = try AntigravityHookInstaller.install(existingData: first.contents, command: command)
    #expect(!second.changed)
    #expect(AntigravityHookInstaller.isInstalled(data: second.contents))

    let uninstalled = try AntigravityHookInstaller.uninstall(existingData: second.contents)
    #expect(uninstalled.changed)
    let remaining = try #require(uninstalled.contents)
    let root = try #require(
        JSONSerialization.jsonObject(with: remaining) as? [String: Any]
    )
    #expect(root["agentpager"] == nil)
    #expect(root["user-hook"] != nil)
    #expect(!AntigravityHookInstaller.isInstalled(data: remaining))
}

@Test("Antigravity 卸载后无剩余 Hook 时清空内容")
func antigravityHookUninstallReturnsNilWhenEmpty() throws {
    let command = "'/tmp/AgentPagerHooks' --source antigravity"
    let installed = try AntigravityHookInstaller.install(existingData: nil, command: command)
    let uninstalled = try AntigravityHookInstaller.uninstall(existingData: installed.contents)
    #expect(uninstalled.changed)
    #expect(uninstalled.contents == nil)
    #expect(!uninstalled.hasRemainingHooks)
}

@Test("Antigravity hookCommand 带上 --source antigravity")
func antigravityHookCommandIncludesSource() {
    let command = AntigravityHookInstaller.hookCommand(for: "/tmp/AgentPagerHooks")
    #expect(command == "'/tmp/AgentPagerHooks' --source antigravity")
}

@Test("Antigravity stdout 响应：PreToolUse 返回 decision=allow，其余返回空 JSON 对象")
func antigravityHookOutputContract() throws {
    let preToolData = AntigravityHookOutput.defaultResponse(for: .preToolUse)
    let preToolObj = try #require(
        JSONSerialization.jsonObject(with: preToolData) as? [String: Any]
    )
    #expect(preToolObj["decision"] as? String == "allow")

    for event: AntigravityHookEvent in [.sessionStart, .preInvocation, .postToolUse, .postInvocation, .stop] {
        let data = AntigravityHookOutput.defaultResponse(for: event)
        let obj = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        #expect(obj.isEmpty)
    }
}

private final class ThreadSafeBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

@Test("HookBridgeServer 解码 Antigravity 信封并回写对应放行 JSON")
func hookBridgeServerHandlesAntigravityEnvelopeOverTCP() async throws {
    let receivedEvents = ThreadSafeBox<[AntigravityHookPayload]>([])
    let server = HookBridgeServer { envelope in
        if case let .antigravity(payload) = envelope {
            receivedEvents.withValue { $0.append(payload) }
        }
    }
    let testPort: UInt16 = 49_461
    try server.start(port: testPort)
    defer { server.stop() }
    try await Task.sleep(for: .milliseconds(50))

    func sendEnvelope(_ payload: [String: Any]) throws -> [String: Any] {
        let envelope: [String: Any] = [
            "hook_source": "antigravity",
            "payload": payload,
        ]
        var line = try JSONSerialization.data(withJSONObject: envelope)
        line.append(UInt8(ascii: "\n"))
        let payloadLine = line

        let connection = NWConnection(
            host: "127.0.0.1",
            port: NWEndpoint.Port(rawValue: testPort)!,
            using: .tcp
        )
        let semaphore = DispatchSemaphore(value: 0)
        let responseBox = ThreadSafeBox<Data>(Data())
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: payloadLine, completion: .contentProcessed { _ in
                    connection.receiveMessage { data, _, _, _ in
                        if let data {
                            responseBox.withValue { $0.append(data) }
                        }
                        semaphore.signal()
                    }
                })
            case .failed, .cancelled:
                semaphore.signal()
            default:
                break
            }
        }
        connection.start(queue: DispatchQueue(label: "com.agentgrid.agy-test-client"))
        _ = semaphore.wait(timeout: .now() + 3)
        connection.cancel()

        let data = responseBox.withValue { $0 }
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    let preToolResp = try sendEnvelope([
        "conversationId": "agy-tcp-1",
        "cwd": "/tmp/AgentPager",
        "hookEventName": "PreToolUse",
        "toolCall": [
            "id": "call_1",
            "name": "edit_file",
            "args": ["Path": "/tmp/AgentPager/README.md"],
        ],
    ])
    #expect(preToolResp["decision"] as? String == "allow")

    let stopResp = try sendEnvelope([
        "conversationId": "agy-tcp-1",
        "cwd": "/tmp/AgentPager",
        "hookEventName": "Stop",
        "terminationReason": "NO_TOOL_CALL",
        "error": "",
        "fullyIdle": true,
    ])
    #expect(stopResp.isEmpty)

    let captured = receivedEvents.withValue { $0 }
    #expect(captured.count == 2)
    #expect(captured[0].event == .preToolUse)
    #expect(captured[1].event == .stop)
}
