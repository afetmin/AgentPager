import Foundation
import XCTest
@testable import AgentPager

final class UsagePresentationTests: XCTestCase {
    func testPointsForRangeKeepsLastNDays() {
        let points = (1...90).map { index in
            DailyUsagePoint(
                date: String(format: "2026-07-%02d", index),
                totalTokens: Int64(index)
            )
        }

        let sevenDays = UsagePresentation.pointsForRange(points, range: .sevenDays)
        let thirtyDays = UsagePresentation.pointsForRange(points, range: .thirtyDays)

        XCTAssertEqual(sevenDays.count, 7)
        XCTAssertEqual(sevenDays.first?.totalTokens, 84)
        XCTAssertEqual(thirtyDays.count, 30)
        XCTAssertEqual(thirtyDays.first?.totalTokens, 61)
    }

    func testCompactTokensHandlesBillions() {
        let points = [
            DailyUsagePoint(date: "2026-07-25", totalTokens: 900_000_000),
            DailyUsagePoint(date: "2026-07-26", totalTokens: 600_000_000),
        ]

        let total = UsagePresentation.totalTokens(points)
        XCTAssertEqual(total, 1_500_000_000)
        XCTAssertEqual(UsagePresentation.compactTokens(total), "1.5B")
    }

    func testEstimatedCostAggregationAndFormatting() throws {
        let points = [
            DailyUsagePoint(date: "2026-07-25", estimatedCostUSD: 120.2),
            DailyUsagePoint(date: "2026-07-26", estimatedCostUSD: 271.7),
        ]

        let total = try XCTUnwrap(UsagePresentation.totalEstimatedCostUSD(points))
        XCTAssertEqual(total, 391.9, accuracy: 0.0001)
        XCTAssertEqual(UsagePresentation.estimatedCostUSD(total), "$392")
        XCTAssertEqual(UsagePresentation.estimatedCostUSD(1_249.0), "$1.2K")
        XCTAssertNil(UsagePresentation.totalEstimatedCostUSD([DailyUsagePoint(date: "2026-07-26")]))
    }

    func testResetTextCountdownAndAbsoluteDate() throws {
        let formatter = ISO8601DateFormatter()
        let nowDate = try XCTUnwrap(formatter.date(from: "2026-07-26T12:00:00Z"))
        let now = Int64(nowDate.timeIntervalSince1970 * 1_000)
        let utc = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(
            UsagePresentation.resetText(
                resetsAt: now + (2 * 60 + 15) * 60_000,
                now: now,
                timeZone: utc
            ),
            "2 小时 15 分后重置"
        )
        XCTAssertEqual(
            UsagePresentation.resetText(
                resetsAt: now + 3 * 24 * 60 * 60_000,
                now: now,
                timeZone: utc
            ),
            "07月29日 12:00 重置"
        )
        XCTAssertEqual(UsagePresentation.dateLabel("2026-07-26"), "07/26")
        XCTAssertEqual(UsagePresentation.freshnessText(capturedAt: now - 30_000, now: now), "刚刚更新")
        XCTAssertEqual(UsagePresentation.freshnessText(capturedAt: now - 5 * 60_000, now: now), "5 分钟前更新")
    }
}
