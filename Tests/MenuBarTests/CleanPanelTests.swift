import XCTest
import CLIProxyBarCore
@testable import MenuBar

@MainActor
final class CleanPanelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_551_660) // 2026-12-29 22:41 KST
    private var seoul: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func metric(_ name: String, _ remaining: Double, in seconds: TimeInterval = 3600, label: String? = nil) -> QuotaMetric {
        QuotaMetric(name: name, percentage: remaining,
            resetTime: ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds)), label: label)
    }

    func testTightestLimitComesFirstAndGeneralWinsTies() {
        let group = PanelMetricGroup.groups(from: [metric("five-hour-session", 100), metric("seven-day-fable", 0),
            metric("seven-day-weekly", 0)])[0]
        XCTAssertEqual(group.metrics.map(\.name), ["seven-day-weekly", "seven-day-fable", "five-hour-session"])
    }

    func testExhaustedGeneralLimitLocksUntilLatestReset() {
        let soon = PanelMetricGroup.groups(from: [metric("codex-session", 0, in: 47 * 60), metric("codex-weekly", 69, in: 500_000)])[0]
        XCTAssertEqual(soon.unlockText(now: now, calendar: seoul), "47분 뒤 풀림")
        let both = PanelMetricGroup.groups(from: [metric("five-hour-session", 0, in: 3600), metric("seven-day-weekly", 0, in: 249_540)])[0]
        XCTAssertEqual(both.unlockText(now: now, calendar: seoul), "금 20:00에 풀림")
    }

    func testExhaustedModelLimitDoesNotLockAccount() {
        let group = PanelMetricGroup.groups(from: [metric("seven-day-weekly", 40), metric("seven-day-fable", 0)])[0]
        XCTAssertFalse(group.isLocked)
        XCTAssertNil(group.unlockText(now: now))
    }

    func testGroupsLockIndependently() {
        let groups = PanelMetricGroup.groups(from: [metric("plugin:a", 0, label: "Gemini Models · 5H"),
            metric("plugin:b", 100, label: "Claude and GPT models · 5H")])
        XCTAssertEqual(groups.map(\.isLocked), [true, false])
    }

    func testLevelsMatchManagementPage() {
        XCTAssertEqual([-1, 0, 20, 21, 69, 70, 100].map { PanelTheme.level(remaining: $0) },
            [.unknown, .low, .low, .middle, .middle, .high, .high])
    }
}
