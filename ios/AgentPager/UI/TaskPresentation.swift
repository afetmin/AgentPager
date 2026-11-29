import Foundation
import SwiftUI

func shouldShowTokenSummary(_ task: TaskSnapshot) -> Bool {
    task.lifecycle == .succeeded
}

extension AgentLifecycle {
    var displayTitle: String {
        switch self {
        case .offline: "离线"
        case .idle: "空闲"
        case .starting: "正在启动"
        case .running: "正在运行"
        case .waitingApproval: "等待批准"
        case .waitingAnswer: "等待回答"
        case .succeeded: "任务完成"
        case .interrupted: "已中断"
        }
    }
}

extension AgentActivity {
    var displayTitle: String {
        switch self {
        case .thinking: "正在思考"
        case .reading: "正在读取"
        case .searching: "正在搜索"
        case .editing: "正在编辑"
        case .executing: "正在执行"
        case .testing: "正在测试"
        case .browsing: "正在浏览"
        case .delegating: "正在协作"
        }
    }
}

extension AgentSource {
    var badgeTitle: String {
        switch self {
        case .codexDesktop, .codexCLI: "Codex"
        case .claudeCode: "Claude"
        }
    }

    var badgeColor: Color {
        switch self {
        case .claudeCode: AgentGridColors.violet
        case .codexDesktop, .codexCLI: AgentGridColors.blue
        }
    }

    var originLabel: String {
        switch self {
        case .codexDesktop: "ChatGPT.app"
        case .codexCLI: "Terminal"
        case .claudeCode: "Claude Code"
        }
    }
}

enum TaskPresentation {
    static func lifecycleColor(
        _ lifecycle: AgentLifecycle,
        activity: AgentActivity?
    ) -> Color {
        switch lifecycle {
        case .waitingApproval: AgentGridColors.amber
        case .waitingAnswer: AgentGridColors.yellow
        case .succeeded: AgentGridColors.green
        case .interrupted, .offline: AgentGridColors.muted
        case .idle: AgentGridColors.cyan
        case .starting: AgentGridColors.violet
        case .running:
            switch activity {
            case .reading, .searching, .browsing: AgentGridColors.cyan
            case .editing: AgentGridColors.indigo
            case .executing: AgentGridColors.orange
            case .testing: AgentGridColors.blue
            case .thinking, .delegating, nil: AgentGridColors.violet
            }
        }
    }

    static func statusColor(for task: TaskSnapshot) -> Color {
        lifecycleColor(task.lifecycle, activity: task.activity)
    }

    static func activityText(_ activity: AgentActivity?) -> String {
        activity?.displayTitle ?? "等待新步骤"
    }

    static func formatElapsed(_ milliseconds: Int64) -> String {
        let totalSeconds = max(0, milliseconds) / 1_000
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func formatTokens(_ value: Int?) -> String {
        guard let tokens = value else { return "— tok" }
        if tokens >= 1_000_000 {
            return String(format: "%.1fm tok", Double(tokens) / 1_000_000.0)
        }
        if tokens >= 1_000 {
            return String(format: "%.1fk tok", Double(tokens) / 1_000.0)
        }
        return "\(tokens) tok"
    }

    static func tokenDetailsText(_ task: TaskSnapshot) -> String {
        guard let usage = task.tokenUsage else { return "—" }
        return "IN \(formatTokens(usage.input)) · CACHE \(formatTokens(usage.cachedInput)) · "
            + "OUT \(formatTokens(usage.output)) · TOTAL \(formatTokens(usage.total))"
    }
}
