import SwiftUI

struct UsageDashboardView: View {
    let usage: UsageSnapshot?
    let connected: Bool

    @State private var selectedRange: UsageRange = .sevenDays

    var body: some View {
        GeometryReader { proxy in
            let horizontalPadding: CGFloat = proxy.size.width < 700 ? 18 : 36
            let availableWidth = max(320, proxy.size.width - horizontalPadding * 2)
            let quotaWidth: CGFloat = availableWidth < 700 ? 226 : 270
            let dashboardHeight = min(310, max(236, proxy.size.height - 44))

            HStack(alignment: .center, spacing: 0) {
                QuotaPanel(usage: usage, connected: connected)
                    .frame(width: quotaWidth)
                    .frame(maxHeight: .infinity)

                Rectangle()
                    .fill(AgentGridColors.divider)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .padding(.horizontal, 24)

                HistoryPanel(
                    allPoints: usage?.dailyUsage ?? [],
                    selectedRange: selectedRange,
                    onRangeSelected: { range in
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedRange = range
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
            .frame(height: dashboardHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
}

private struct QuotaPanel: View {
    let usage: UsageSnapshot?
    let connected: Bool

    private var primaryWindow: UsageWindow? {
        let windows = usage?.windows ?? []
        return windows.first(where: { $0.key == "primary" }) ?? windows.first
    }

    private var secondaryWindow: UsageWindow? {
        (usage?.windows ?? []).first(where: { $0.key == "secondary" })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PixelCoreView(
                    lifecycle: connected ? .idle : .offline,
                    compact: false,
                    accessibilityLabelText: connected ? "Codex 空闲" : "Codex 离线"
                )
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text("CODEX 额度")
                        .font(.pixel(14, weight: .bold))
                        .foregroundStyle(AgentGridColors.text)
                    Text(
                        usage?.planType.map { "\($0.uppercased()) 计划" } ?? "订阅计划"
                    )
                    .font(.pixel(9))
                    .foregroundStyle(AgentGridColors.muted)
                }
            }

            Spacer(minLength: 8)

            PrimaryQuota(window: primaryWindow)

            Spacer(minLength: 8)

            SecondaryQuota(window: secondaryWindow)

            Spacer(minLength: 8)

            TimelineView(.periodic(from: .now, by: 30)) { context in
                let nowMillis = Int64(context.date.timeIntervalSince1970 * 1_000)
                let base = UsagePresentation.freshnessText(capturedAt: usage?.capturedAt, now: nowMillis)
                Text(connected ? base : "\(base) · Bridge 离线")
                    .font(.pixel(9))
                    .foregroundStyle(connected ? AgentGridColors.dimmed : AgentGridColors.red)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct PrimaryQuota: View {
    let window: UsageWindow?

    private var remaining: Int? {
        window.map { min(100, max(0, Int($0.remainingPercentage.rounded()))) }
    }

    private var color: Color {
        quotaColor(remaining)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: 8) {
                Text(remaining.map { "\($0)%" } ?? "--%")
                    .font(.pixel(42, weight: .bold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(window?.label.uppercased() ?? "5H") 剩余")
                    .font(.pixel(10))
                    .foregroundStyle(AgentGridColors.muted)
                    .padding(.bottom, 5)
            }

            PixelProgressBar(
                progress: Double(remaining ?? 0) / 100.0,
                color: color,
                height: 5
            )
            .accessibilityLabel("主要额度剩余 \(remaining ?? 0)%")

            Text(UsagePresentation.resetText(resetsAt: window?.resetsAt))
                .font(.pixel(10))
                .foregroundStyle(AgentGridColors.muted)
                .lineLimit(1)
        }
    }
}

private struct SecondaryQuota: View {
    let window: UsageWindow?

    private var remaining: Int? {
        window.map { min(100, max(0, Int($0.remainingPercentage.rounded()))) }
    }

    private var color: Color {
        quotaColor(remaining)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(window?.label.uppercased() ?? "7D") 额度")
                    .font(.pixel(9))
                    .foregroundStyle(AgentGridColors.muted)
                Spacer()
                Text(remaining.map { "\($0)% 剩余" } ?? "--% 剩余")
                    .font(.pixel(12, weight: .bold))
                    .foregroundStyle(color)
            }

            PixelProgressBar(
                progress: Double(remaining ?? 0) / 100.0,
                color: color,
                height: 3
            )
            .accessibilityLabel("次要额度剩余 \(remaining ?? 0)%")

            Text(UsagePresentation.resetText(resetsAt: window?.resetsAt))
                .font(.pixel(9))
                .foregroundStyle(AgentGridColors.dimmed)
                .lineLimit(1)
        }
    }
}

private struct HistoryPanel: View {
    let allPoints: [DailyUsagePoint]
    let selectedRange: UsageRange
    let onRangeSelected: (UsageRange) -> Void

    private var visiblePoints: [DailyUsagePoint] {
        UsagePresentation.pointsForRange(allPoints, range: selectedRange)
    }

    private var totalTokens: Int64 {
        UsagePresentation.totalTokens(visiblePoints)
    }

    private var estimatedCostUSD: Double? {
        UsagePresentation.totalEstimatedCostUSD(visiblePoints)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("近期用量")
                        .font(.pixel(13, weight: .bold))
                        .foregroundStyle(AgentGridColors.text)
                    Text(
                        estimatedCostUSD == nil
                            ? "\(selectedRange.days) 天合计"
                            : "\(selectedRange.days) 天 · API 价预估"
                    )
                    .font(.pixel(9))
                    .foregroundStyle(AgentGridColors.muted)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(
                        estimatedCostUSD == nil
                            ? UsagePresentation.compactTokens(totalTokens)
                            : UsagePresentation.estimatedCostUSD(estimatedCostUSD)
                    )
                    .font(.pixel(24, weight: .bold))
                    .foregroundStyle(AgentGridColors.cyan)
                    Text(
                        estimatedCostUSD == nil
                            ? "TOKEN"
                            : "\(UsagePresentation.compactTokens(totalTokens)) TOKEN"
                    )
                    .font(.pixel(8))
                    .tracking(1)
                    .foregroundStyle(AgentGridColors.dimmed)
                }
            }

            Spacer(minLength: 8)

            UsageRangeSelector(
                selectedRange: selectedRange,
                onRangeSelected: onRangeSelected
            )

            Spacer(minLength: 8)

            UsageBarsView(points: visiblePoints)
                .id(selectedRange)
                .transition(.opacity)
                .frame(maxWidth: .infinity)
                .frame(height: 124)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct UsageRangeSelector: View {
    let selectedRange: UsageRange
    let onRangeSelected: (UsageRange) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(UsageRange.allCases, id: \.self) { range in
                let selected = range == selectedRange
                Button {
                    onRangeSelected(range)
                } label: {
                    Text(range.label)
                        .font(.pixel(9, weight: selected ? .bold : .regular))
                        .foregroundStyle(selected ? AgentGridColors.cyan : AgentGridColors.muted)
                        .frame(minWidth: 48, minHeight: 38)
                        .background(selected ? AgentGridColors.surfaceRaised : Color.clear)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("显示最近 \(range.label)用量")
            }
        }
        .background(AgentGridColors.surface)
    }
}

private struct UsageBarsView: View {
    let points: [DailyUsagePoint]

    private var hasUsage: Bool {
        points.contains { $0.totalTokens > 0 }
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Canvas { context, size in
                    let dividerHeight: CGFloat = 1
                    let baselineY = size.height - dividerHeight
                    context.fill(
                        Path(CGRect(x: 0, y: baselineY, width: size.width, height: dividerHeight)),
                        with: .color(AgentGridColors.divider)
                    )

                    guard hasUsage, !points.isEmpty else { return }

                    let maximum = max(Int64(1), points.map(\.totalTokens).max() ?? 1)
                    let slotWidth = size.width / CGFloat(points.count)
                    let gap: CGFloat = if points.count <= 7 {
                        6
                    } else if points.count <= 30 {
                        2
                    } else {
                        1
                    }
                    let barWidth = max(1, slotWidth - gap)

                    for (index, point) in points.enumerated() where point.totalTokens > 0 {
                        let ratio = CGFloat(point.totalTokens) / CGFloat(maximum)
                        let barHeight = max(dividerHeight, baselineY * ratio)
                        let barColor: Color = if index == points.count - 1 {
                            AgentGridColors.cyan
                        } else if ratio >= 0.5 {
                            AgentGridColors.usageBar
                        } else {
                            AgentGridColors.usageBarDimmed
                        }
                        let rect = CGRect(
                            x: CGFloat(index) * slotWidth + (slotWidth - barWidth) / 2,
                            y: baselineY - barHeight,
                            width: barWidth,
                            height: barHeight
                        )
                        context.fill(Path(rect), with: .color(barColor))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    hasUsage
                        ? "近期 Token 用量柱状图，共 \(points.count) 天"
                        : "暂无近期 Token 用量"
                )

                if !hasUsage {
                    Text("暂无近 \(max(7, points.count)) 天用量")
                        .font(.pixel(9))
                        .foregroundStyle(AgentGridColors.dimmed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                let first = points.first?.date
                let middle = points.isEmpty ? nil : points[max(0, points.count - 1) / 2].date
                let last = points.last?.date
                Text(first.map(UsagePresentation.dateLabel) ?? "--/--")
                Spacer()
                Text(middle.map(UsagePresentation.dateLabel) ?? "--/--")
                Spacer()
                Text(last.map(UsagePresentation.dateLabel) ?? "--/--")
            }
            .font(.pixel(8))
            .foregroundStyle(AgentGridColors.dimmed)
        }
    }
}

private func quotaColor(_ remaining: Int?) -> Color {
    guard let remaining else { return AgentGridColors.dimmed }
    if remaining < 10 { return AgentGridColors.red }
    if remaining < 20 { return AgentGridColors.orange }
    return AgentGridColors.cyan
}
