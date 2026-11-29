import SwiftUI

struct AgentGridScreen: View {
    @Bindable var viewModel: AgentGridViewModel

    var body: some View {
        ZStack {
            AgentGridColors.background.ignoresSafeArea()

            if viewModel.pairing == nil {
                PairingScreen(
                    pairingError: viewModel.pairingError,
                    onPair: viewModel.pair
                )
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                TaskTerminalView(viewModel: viewModel)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: viewModel.pairing == nil)
        .preferredColorScheme(.dark)
        .statusBarHidden(viewModel.terminalMode)
        .persistentSystemOverlays(viewModel.terminalMode ? .hidden : .automatic)
    }
}

private struct TaskTerminalView: View {
    @Bindable var viewModel: AgentGridViewModel

    @State private var expandedTaskID: String?
    @State private var settingsVisible = false

    private var projection: TaskDashboardProjection {
        viewModel.taskProjection
    }

    private var automaticallyExpandedTask: TaskSnapshot? {
        projection.orderedTasks.first { $0.id == projection.automaticallyExpandedTaskID }
    }

    var body: some View {
        GeometryReader { proxy in
            let showDashboard = projection.dashboardVisible
            let visibleTasks = projection.visibleTasks
            let maxListHeight = min(306, max(220, proxy.size.height - 68))

            ZStack {
                AgentGridColors.background.ignoresSafeArea()

                // 中心区域：任务态与额度状态态切换
                Group {
                    if showDashboard {
                        UsageDashboardView(
                            usage: viewModel.usage,
                            connected: viewModel.linkState == .connected
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(visibleTasks.enumerated()), id: \.element.id) { index, task in
                                    let pending = viewModel.pendingRequests.first { $0.taskID == task.id }
                                    let isAutoExpanded = task.id == automaticallyExpandedTask?.id
                                    TaskRowView(
                                        task: task,
                                        pending: pending,
                                        expanded: expandedTaskID == task.id,
                                        dimmed: projection.urgentTaskID != nil && projection.urgentTaskID != task.id,
                                        showDivider: index < visibleTasks.count - 1,
                                        entersFromTop: projection.enteringVisibleTaskIDs.contains(task.id),
                                        onTap: {
                                            withAnimation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.26)) {
                                                let willExpand = expandedTaskID != task.id
                                                expandedTaskID = willExpand ? task.id : nil
                                            }
                                            if task.isUnread {
                                                viewModel.control(taskID: task.id, action: .markRead)
                                            }
                                            viewModel.focus(task.id)
                                        },
                                        onControl: { taskID, action, value in
                                            viewModel.control(taskID: taskID, action: action, value: value)
                                        }
                                    )
                                    .zIndex(isAutoExpanded ? 1 : 0)
                                    .transition(.opacity)
                                }
                            }
                            .animation(
                                .spring(response: 0.34, dampingFraction: 1.0),
                                value: visibleTasks.map(\.id)
                            )
                        }
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity)
                        .frame(maxHeight: maxListHeight)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: showDashboard)

                // 点击设置面板外区域收起面板
                if settingsVisible {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.14)) {
                                settingsVisible = false
                            }
                        }
                        .zIndex(1)
                }

                // 右上角顶部控制栏
                VStack {
                    HStack {
                        Spacer()
                        TopControlsView(
                            windows: showDashboard ? [] : (viewModel.usage?.windows ?? []),
                            settingsVisible: settingsVisible,
                            dashboardVisible: showDashboard,
                            onToggleDashboard: {
                                viewModel.toggleDashboard()
                                settingsVisible = false
                            },
                            onToggleSettings: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    settingsVisible.toggle()
                                }
                            }
                        )
                    }
                    Spacer()
                }
                .zIndex(3)

                // 右上角设置面板
                if settingsVisible {
                    VStack {
                        HStack {
                            Spacer()
                            SettingsPanelView(
                                linkState: viewModel.linkState,
                                taskCount: projection.orderedTasks.count,
                                soundEnabled: viewModel.soundEnabled,
                                terminalMode: viewModel.terminalMode,
                                onToggleSound: {
                                    viewModel.setSoundEnabled(!viewModel.soundEnabled)
                                },
                                onUnpair: {
                                    settingsVisible = false
                                    viewModel.unpair()
                                },
                                onToggleTerminalMode: {
                                    viewModel.setTerminalMode(!viewModel.terminalMode)
                                }
                            )
                            .padding(.top, 42)
                            .padding(.trailing, 18)
                        }
                        Spacer()
                    }
                    .transition(.opacity)
                    .zIndex(2)
                }

                // 底部离线重连横幅
                if viewModel.linkState != .connected {
                    VStack {
                        Spacer()
                        Text("BRIDGE OFFLINE · 正在重连")
                            .font(.pixel(10))
                            .tracking(1)
                            .foregroundStyle(AgentGridColors.dimmed)
                            .padding(.bottom, 10)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
                    .zIndex(2)
                }
            }
            .animation(.easeOut(duration: 0.14), value: viewModel.linkState != .connected)
        }
        .onChange(of: autoExpandTriggerKey) { _, _ in
            if let autoTask = automaticallyExpandedTask {
                withAnimation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.26)) {
                    expandedTaskID = autoTask.id
                }
            }
        }
        .onAppear {
            if let autoTask = automaticallyExpandedTask {
                expandedTaskID = autoTask.id
            }
        }
    }

    private var autoExpandTriggerKey: String {
        guard let task = automaticallyExpandedTask else { return "" }
        let subagentStates = task.subagents.map { "\($0.id):\($0.lifecycle.rawValue)" }.joined(separator: ",")
        return "\(task.id)|\(task.lifecycle.rawValue)|\(subagentStates)"
    }
}

private struct TopControlsView: View {
    let windows: [UsageWindow]
    let settingsVisible: Bool
    let dashboardVisible: Bool
    let onToggleDashboard: () -> Void
    let onToggleSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(windows.prefix(2))) { window in
                UsagePillView(window: window)
            }

            Button(action: onToggleDashboard) {
                ViewSwitchIcon(showTaskIcon: dashboardVisible)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dashboardVisible ? "切换到任务列表" : "切换到状态显示栏")
            .accessibilityIdentifier("top-switch-view-button")

            Button(action: onToggleSettings) {
                Text(settingsVisible ? "×" : "⚙")
                    .font(.pixel(13, weight: .bold))
                    .foregroundStyle(settingsVisible ? AgentGridColors.amber : AgentGridColors.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settingsVisible ? "关闭设置" : "打开设置")
            .accessibilityIdentifier("top-settings-button")
        }
        .padding(.top, 10)
        .padding(.trailing, 18)
    }
}

private struct ViewSwitchIcon: View {
    let showTaskIcon: Bool

    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 16.0
            func pixelRect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
                context.fill(
                    Path(CGRect(x: x * unit, y: y * unit, width: width * unit, height: height * unit)),
                    with: .color(AgentGridColors.muted)
                )
            }

            if showTaskIcon {
                for y in [CGFloat(1), CGFloat(7), CGFloat(13)] {
                    pixelRect(x: 0, y: y, width: 3, height: 3)
                    pixelRect(x: 5, y: y, width: 11, height: 3)
                }
            } else {
                pixelRect(x: 0, y: 10, width: 4, height: 6)
                pixelRect(x: 6, y: 6, width: 4, height: 10)
                pixelRect(x: 12, y: 1, width: 4, height: 15)
            }
        }
        .frame(width: 12, height: 12)
    }
}

private struct UsagePillView: View {
    let window: UsageWindow

    private var pillColor: Color {
        if window.remainingPercentage < 10 { return AgentGridColors.red }
        if window.remainingPercentage < 20 { return AgentGridColors.orange }
        return AgentGridColors.cyan
    }

    var body: some View {
        HStack(spacing: 7) {
            Text("\(window.label) \(Int(window.remainingPercentage))%")
                .font(.pixel(9))
                .foregroundStyle(AgentGridColors.muted)
            PixelProgressBar(
                progress: window.remainingPercentage / 100.0,
                color: pillColor,
                height: 3
            )
            .frame(width: 56)
        }
    }
}

private struct TaskRowView: View {
    let task: TaskSnapshot
    let pending: PendingRequest?
    let expanded: Bool
    let dimmed: Bool
    let showDivider: Bool
    let entersFromTop: Bool
    let onTap: () -> Void
    let onControl: (String, ControlAction, String?) -> Void

    @State private var entranceSettled: Bool

    init(
        task: TaskSnapshot,
        pending: PendingRequest?,
        expanded: Bool,
        dimmed: Bool,
        showDivider: Bool,
        entersFromTop: Bool,
        onTap: @escaping () -> Void,
        onControl: @escaping (String, ControlAction, String?) -> Void
    ) {
        self.task = task
        self.pending = pending
        self.expanded = expanded
        self.dimmed = dimmed
        self.showDivider = showDivider
        self.entersFromTop = entersFromTop
        self.onTap = onTap
        self.onControl = onControl
        self._entranceSettled = State(initialValue: !entersFromTop)
    }

    private var rowAlpha: Double {
        dimmed ? 0.34 : 1.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                PixelCoreView(
                    lifecycle: task.lifecycle,
                    activity: task.activity,
                    revision: task.id == "agentgrid-simulator" ? task.updatedAt : 0,
                    compact: false
                )
                .frame(width: 70, height: 70)
                .opacity(rowAlpha)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.pixel(15, weight: .bold))
                        .foregroundStyle(AgentGridColors.text.opacity(rowAlpha))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if shouldShowTokenSummary(task) {
                        Text("TOKEN  \(TaskPresentation.tokenDetailsText(task))")
                            .font(.pixel(10))
                            .foregroundStyle(AgentGridColors.cyan.opacity(rowAlpha))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .offset(y: -1)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(task.userPrompt.map { "你：\($0)" } ?? "你：—")
                                .font(.pixel(11))
                                .foregroundStyle(AgentGridColors.muted.opacity(rowAlpha))
                                .lineLimit(1)
                                .truncationMode(.tail)

                            CommandTickerView(
                                text: task.latestStep ?? task.lifecycle.displayTitle,
                                color: TaskPresentation.statusColor(for: task).opacity(rowAlpha)
                            )
                        }
                        .offset(y: -2)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, alignment: .leading)

                TaskMetaView(task: task, alpha: rowAlpha)
            }
            .frame(height: 78)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            if expanded {
                TaskDetailsView(
                    task: task,
                    pending: pending,
                    onControl: onControl
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if showDivider {
                Rectangle()
                    .fill(AgentGridColors.divider.opacity(0.85))
                    .frame(height: 1)
                    .padding(.leading, 78)
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 4)
        .background(expanded ? AgentGridColors.surface : Color.clear)
        .offset(y: entranceSettled ? 0 : -8)
        .animation(.easeOut(duration: 0.18), value: dimmed)
        .onAppear {
            if entersFromTop && !entranceSettled {
                withAnimation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.18)) {
                    entranceSettled = true
                }
            }
        }
        .accessibilityIdentifier("task-row-\(task.id)")
    }
}

private struct CommandTickerView: View {
    let text: String
    let color: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .id(text)
                .font(.pixel(10))
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    )
                )
        }
        .frame(maxWidth: .infinity, minHeight: 19, alignment: .leading)
        .clipped()
        .offset(y: -2)
        .animation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.22), value: text)
    }
}

private struct TaskMetaView: View {
    let task: TaskSnapshot
    let alpha: Double

    var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            HStack(spacing: 6) {
                MetaTagView(
                    text: task.source.badgeTitle,
                    color: task.source.badgeColor,
                    alpha: alpha
                )
                MetaTagView(
                    text: task.source.originLabel,
                    color: AgentGridColors.muted,
                    alpha: alpha
                )
            }

            HStack(spacing: 10) {
                Text(TaskPresentation.formatTokens(task.tokenUsage?.total))
                    .font(.pixel(9))
                    .foregroundStyle(AgentGridColors.muted.opacity(alpha))

                if task.isTerminal {
                    Text(TaskPresentation.formatElapsed(task.elapsedAt(now: Clock.nowMillis())))
                        .font(.pixel(9))
                        .foregroundStyle(AgentGridColors.muted.opacity(alpha))
                } else {
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let nowMillis = Int64(context.date.timeIntervalSince1970 * 1_000)
                        Text(TaskPresentation.formatElapsed(task.elapsedAt(now: nowMillis)))
                            .font(.pixel(9))
                            .foregroundStyle(AgentGridColors.muted.opacity(alpha))
                    }
                }

                Rectangle()
                    .fill(TaskPresentation.statusColor(for: task).opacity(alpha))
                    .frame(width: 7, height: 7)
            }
        }
        .frame(minWidth: 166, maxWidth: 210, alignment: .trailing)
    }
}

private struct MetaTagView: View {
    let text: String
    let color: Color
    let alpha: Double

    var body: some View {
        Text(text)
            .font(.pixel(9))
            .foregroundStyle(color.opacity(alpha))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(AgentGridColors.surfaceRaised.opacity(alpha))
    }
}

private struct TaskDetailsView: View {
    let task: TaskSnapshot
    let pending: PendingRequest?
    let onControl: (String, ControlAction, String?) -> Void

    @State private var answer = ""

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                if !task.subagents.isEmpty {
                    SubagentPanelView(subagents: task.subagents)
                }

                if task.tokenUsage != nil {
                    DetailLineView(
                        label: "TOKEN",
                        value: TaskPresentation.tokenDetailsText(task),
                        color: AgentGridColors.cyan
                    )
                }

                if let pending {
                    VStack(alignment: .leading, spacing: 8) {
                        if let summary = pending.summary {
                            DetailLineView(
                                label: pending.kind == .approval ? "APPROVAL" : "QUESTION",
                                value: summary,
                                color: pending.kind == .approval
                                    ? AgentGridColors.amber
                                    : AgentGridColors.yellow
                            )
                        }

                        if pending.kind == .approval && task.capabilities.contains(.approve) {
                            HStack(spacing: 8) {
                                PixelButton("允许", color: AgentGridColors.green) {
                                    onControl(task.id, .approve, nil)
                                }
                                .accessibilityIdentifier("approve-button-\(task.id)")

                                PixelButton("拒绝", color: AgentGridColors.red) {
                                    onControl(task.id, .deny, nil)
                                }
                                .accessibilityIdentifier("deny-button-\(task.id)")
                            }
                        } else if pending.kind == .question && task.capabilities.contains(.answer) {
                            TextField("输入回答...", text: $answer, axis: .vertical)
                                .lineLimit(1...3)
                                .font(.pixel(10))
                                .foregroundStyle(AgentGridColors.text)
                                .padding(8)
                                .background(AgentGridColors.background)
                                .overlay(
                                    Rectangle()
                                        .stroke(AgentGridColors.divider, lineWidth: 1)
                                )
                            PixelButton("发送回答", color: AgentGridColors.yellow) {
                                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    onControl(task.id, .answer, trimmed)
                                    answer = ""
                                }
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
            }
            .padding(.leading, 82)
            .padding(.trailing, 18)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 250)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SubagentPanelView: View {
    let subagents: [SubagentSnapshot]

    private var hasActiveSubagent: Bool {
        subagents.contains { !$0.isTerminal }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: hasActiveSubagent ? 1.0 : 60.0)) { context in
            let nowMillis = Int64(context.date.timeIntervalSince1970 * 1_000)
            VStack(alignment: .leading, spacing: 9) {
                Text("CODEX (\(subagents.count))")
                    .font(.pixel(10, weight: .bold))
                    .foregroundStyle(AgentGridColors.muted)

                ForEach(subagents) { subagent in
                    SubagentRowView(subagent: subagent, nowMillis: nowMillis)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AgentGridColors.surfaceRaised)
        }
    }
}

private struct SubagentRowView: View {
    let subagent: SubagentSnapshot
    let nowMillis: Int64

    private var color: Color {
        TaskPresentation.lifecycleColor(subagent.lifecycle, activity: subagent.activity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(color)
                    .frame(width: 6, height: 6)

                Text(subagent.displayName)
                    .font(.pixel(11, weight: .bold))
                    .foregroundStyle(AgentGridColors.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let tokens = subagent.tokenUsage, tokens.total > 0 {
                    Text(TaskPresentation.formatTokens(tokens.total))
                        .font(.pixel(8))
                        .foregroundStyle(AgentGridColors.muted)
                }

                Text(
                    "\(subagent.lifecycle.displayTitle) · \(TaskPresentation.formatElapsed(subagent.elapsedAt(now: nowMillis)))"
                )
                .font(.pixel(9))
                .foregroundStyle(color)
            }

            Text("└ \(subagent.latestStep ?? TaskPresentation.activityText(subagent.activity))")
                .font(.pixel(9))
                .foregroundStyle(AgentGridColors.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 14)
        }
    }
}

private struct DetailLineView: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.pixel(9))
                .foregroundStyle(color)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.pixel(10))
                .foregroundStyle(AgentGridColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SettingsPanelView: View {
    let linkState: LinkState
    let taskCount: Int
    let soundEnabled: Bool
    let terminalMode: Bool
    let onToggleSound: () -> Void
    let onUnpair: () -> Void
    let onToggleTerminalMode: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("设置")
                .font(.pixel(13, weight: .bold))
                .foregroundStyle(AgentGridColors.text)

            DetailLineView(
                label: "LINK",
                value: linkState == .connected ? "已连接" : "正在重连",
                color: linkState == .connected ? AgentGridColors.green : AgentGridColors.red
            )

            DetailLineView(
                label: "TASK",
                value: "\(taskCount)",
                color: AgentGridColors.cyan
            )

            PixelButton(
                soundEnabled ? "提示音：开" : "提示音：关",
                color: soundEnabled ? AgentGridColors.green : AgentGridColors.muted,
                action: onToggleSound
            )

            PixelButton("解除配对", color: AgentGridColors.red, action: onUnpair)
                .accessibilityIdentifier("settings-unpair-button")

            PixelButton(
                terminalMode ? "退出专用模式" : "进入专用模式",
                color: AgentGridColors.muted,
                action: onToggleTerminalMode
            )
        }
        .padding(14)
        .frame(width: 206, alignment: .leading)
        .background(AgentGridColors.surface)
        .overlay(
            Rectangle()
                .stroke(AgentGridColors.divider, lineWidth: 1)
        )
    }
}
