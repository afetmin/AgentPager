import Foundation

public enum UsageRange: CaseIterable, Equatable, Hashable, Sendable {
    case sevenDays
    case thirtyDays
    case ninetyDays

    public var days: Int {
        switch self {
        case .sevenDays: 7
        case .thirtyDays: 30
        case .ninetyDays: 90
        }
    }

    public var label: String {
        switch self {
        case .sevenDays: "7 天"
        case .thirtyDays: "30 天"
        case .ninetyDays: "90 天"
        }
    }
}

public enum UsagePresentation {
    public static func pointsForRange(
        _ points: [DailyUsagePoint],
        range: UsageRange
    ) -> [DailyUsagePoint] {
        Array(points.suffix(range.days))
    }

    public static func totalTokens(_ points: [DailyUsagePoint]) -> Int64 {
        points.reduce(into: Int64(0)) { $0 += $1.totalTokens }
    }

    public static func totalEstimatedCostUSD(_ points: [DailyUsagePoint]) -> Double? {
        let costs = points.compactMap(\.estimatedCostUSD)
        guard !costs.isEmpty else { return nil }
        return costs.reduce(0, +)
    }

    public static func compactTokens(_ value: Int64) -> String {
        if value >= 1_000_000_000 {
            return decimal(Double(value) / 1_000_000_000.0) + "B"
        }
        if value >= 1_000_000 {
            return decimal(Double(value) / 1_000_000.0) + "M"
        }
        if value >= 1_000 {
            return decimal(Double(value) / 1_000.0) + "K"
        }
        return String(max(0, value))
    }

    public static func estimatedCostUSD(_ value: Double?) -> String {
        guard let value else { return "--" }
        let safeValue = max(0, value)
        if safeValue >= 1_000 {
            return "$" + decimal(safeValue / 1_000.0) + "K"
        }
        if safeValue >= 100 {
            return String(format: "$%.0f", locale: Locale(identifier: "en_US_POSIX"), safeValue)
        }
        if safeValue >= 10 {
            return String(format: "$%.1f", locale: Locale(identifier: "en_US_POSIX"), safeValue)
        }
        return String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), safeValue)
    }

    public static func resetText(
        resetsAt: Int64?,
        now: Int64 = Clock.nowMillis(),
        timeZone: TimeZone = .current
    ) -> String {
        guard let resetsAt else { return "重置时间未知" }
        let remaining = resetsAt - now
        if remaining <= 0 { return "即将重置" }

        let minutes = max(Int64(1), Int64(ceil(Double(remaining) / 60_000.0)))
        if minutes < 60 { return "\(minutes) 分后重置" }

        let hours = minutes / 60
        let restMinutes = minutes % 60
        if hours < 24 {
            if restMinutes == 0 {
                return "\(hours) 小时后重置"
            }
            return "\(hours) 小时 \(restMinutes) 分后重置"
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM月dd日 HH:mm"
        let date = Date(timeIntervalSince1970: Double(resetsAt) / 1_000.0)
        return formatter.string(from: date) + " 重置"
    }

    public static func freshnessText(
        capturedAt: Int64?,
        now: Int64 = Clock.nowMillis()
    ) -> String {
        guard let capturedAt else { return "等待用量数据" }
        let elapsedMinutes = max(Int64(0), now - capturedAt) / 60_000
        if elapsedMinutes < 1 { return "刚刚更新" }
        if elapsedMinutes < 60 { return "\(elapsedMinutes) 分钟前更新" }
        if elapsedMinutes < 24 * 60 { return "\(elapsedMinutes / 60) 小时前更新" }
        return "\(elapsedMinutes / (24 * 60)) 天前更新"
    }

    public static func dateLabel(_ date: String) -> String {
        let parts = date.split(separator: "-")
        guard parts.count == 3 else { return date }
        return "\(parts[1])/\(parts[2])"
    }

    private static func decimal(_ value: Double) -> String {
        let rounded = (value * 10.0).rounded() / 10.0
        if rounded.truncatingRemainder(dividingBy: 1.0) == 0 {
            return String(Int64(rounded))
        }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }
}
