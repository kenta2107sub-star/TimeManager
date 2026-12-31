import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 約束のアプリ休みをまとめる計算と、選んだアプリの日付ごとの内容（FR-31・詳細設計15-5）
final class PromiseLockPlanTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Tokyo")!

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func groups(_ items: [(String, Int, String, String)], now: Date) -> [PromiseLockGroup] {
        PromiseLockPlan.groups(items.map { .init(scheduleID: $0.0, day: String(format: "2026-12-%02d", $0.1), startTime: $0.2, endTime: $0.3) },
                               ownerID: "o", now: now, timeZone: zone)
    }

    func testSameTimesOfOneScheduleBecomeOneGroup() {
        let result = groups([("sleep", 28, "22:30", "06:00"), ("sleep", 29, "22:30", "06:00"), ("sleep", 30, "23:00", "06:00"),
                             ("read", 28, "22:30", "06:00")], now: date(28, 12))
        XCTAssertEqual(result.map(\.id), ["read_2230_0600", "sleep_2230_0600", "sleep_2300_0600"])
        XCTAssertEqual(result[1].days, ["2026-12-28", "2026-12-29"])
    }

    func testOvernightLockBelongsToTheDayItStarted() throws {
        let result = groups([("sleep", 28, "22:30", "06:00"), ("sleep", 29, "22:30", "06:00")], now: date(29, 5, 59))
        let group = try XCTUnwrap(result.first)
        XCTAssertEqual(group.runningDay(at: date(29, 5, 59), timeZone: zone), "2026-12-28")
        XCTAssertNil(group.runningDay(at: date(29, 6), timeZone: zone))
        XCTAssertEqual(group.runningDay(at: date(29, 22, 30), timeZone: zone), "2026-12-29")
        XCTAssertNil(group.runningDay(at: date(30, 22, 30), timeZone: zone), "約束のない日は休みにしない")
        XCTAssertEqual(group.upcomingDay(after: date(29, 5, 59), timeZone: zone), "2026-12-29", "最中は、その次の回")
        XCTAssertNil(group.upcomingDay(after: date(29, 22, 30), timeZone: zone))
        XCTAssertEqual(group.trimmed(at: date(29, 6), timeZone: zone)?.days, ["2026-12-29"])
        XCTAssertNil(group.trimmed(at: date(30, 6), timeZone: zone))
    }

    func testRunningLockComesFirstWhenPlacesAreLimited() {
        let result = groups([("a", 29, "05:30", "07:00"), ("sleep", 28, "22:30", "06:00")], now: date(29, 5))
        XCTAssertEqual(result.map(\.scheduleID), ["sleep", "a"])
    }

    func testStatusTextFollowsTheClock() throws {
        let group = try XCTUnwrap(groups([("sleep", 28, "22:30", "06:00")], now: date(28, 12)).first)
        XCTAssertEqual(group.statusText(at: date(28, 12), timeZone: zone), "22:30〜翌06:00にロックします")
        XCTAssertEqual(group.statusText(at: date(29, 1), timeZone: zone), "06:00までロック中です")
        XCTAssertNil(group.statusText(at: date(29, 7), timeZone: zone))
        XCTAssertNil(group.statusText(at: date(27, 12), timeZone: zone), "明日の分は、今日の知らせにしない")
    }

    /// 早めに始めたとき、いつからロックされるかをパネルで伝える
    func testPanelTextTellsWhenTheLockStartsAndEnds() throws {
        let night = try XCTUnwrap(groups([("sleep", 28, "22:30", "06:00")], now: date(28, 12)).first), day = "2026-12-28"
        XCTAssertEqual(night.panelText(on: day, at: date(28, 22, 29), timeZone: zone), "22:30からロック")
        XCTAssertEqual(night.panelText(on: day, at: date(28, 22, 30), timeZone: zone), "翌06:00までロック中")
        XCTAssertEqual(night.panelText(on: day, at: date(29, 1), timeZone: zone), "06:00までロック中", "0時を過ぎたら「翌」を付けない")
        XCTAssertNil(night.panelText(on: day, at: date(29, 6), timeZone: zone))
        XCTAssertNil(night.panelText(on: "2026-12-29", at: date(29, 22, 40), timeZone: zone), "休みのない回")
        let noon = try XCTUnwrap(groups([("read", 28, "13:00", "13:15")], now: date(28, 12)).first)
        XCTAssertEqual(noon.panelText(on: day, at: date(28, 13, 5), timeZone: zone), "13:15までロック中")
    }

    // MARK: - 選んだアプリ

    private let today = "2026-12-30", tomorrow = "2026-12-31"

    func testRemovingAppsStartsTomorrowAndAddingStartsToday() {
        var apps = DatedValue<Set<String>>(["x", "y"])
        apps.change(to: ["y", "z"], today: today, tomorrow: tomorrow) { $0.union($1) }
        XCTAssertEqual(apps.value(on: "2026-12-29"), ["x", "y"], "前の日から続いている回は変えない")
        XCTAssertEqual(apps.value(on: today), ["x", "y", "z"])
        XCTAssertEqual(apps.value(on: tomorrow), ["y", "z"])
        // 同じ日にもう一度減らしても、今日の分は減らない
        apps.change(to: [], today: today, tomorrow: tomorrow) { $0.union($1) }
        XCTAssertEqual(apps.value(on: "2026-12-29"), ["x", "y"])
        XCTAssertEqual(apps.value(on: today), ["x", "y", "z"])
        XCTAssertEqual(apps.value(on: tomorrow), [])
    }

    func testFreeChangeAppliesTodayButNotToTheRunningNight() {
        var apps = DatedValue<Set<String>>(["x"])
        apps.change(to: ["y"], today: today, tomorrow: tomorrow, union: nil)
        XCTAssertEqual(apps.value(on: "2026-12-29"), ["x"])
        XCTAssertEqual(apps.value(on: today), ["y"])
        XCTAssertEqual(apps.past.count, 1)
    }

    func testDatedValueSurvivesSaving() throws {
        var apps = DatedValue<Set<String>>(["x"])
        apps.change(to: [], today: today, tomorrow: tomorrow) { $0.union($1) }
        XCTAssertEqual(try JSONDecoder().decode(DatedValue<Set<String>>.self, from: JSONEncoder().encode(apps)), apps)
    }
}
