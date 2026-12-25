import XCTest
@testable import TimeManager

/// 起動・復帰・日付変更の処理が、データのそろった後に決まった順で動くことを確かめる（詳細設計13-4）。
@MainActor
final class ForegroundRefreshTests: XCTestCase {
    private var log: [String] = []
    private var owner: String? = "test-owner"
    private var readiness = DataReadiness.waiting
    private var widgetDelay: UInt64 = 0

    private func makeRefresh(serverWait: TimeInterval = 60) -> ForegroundRefresh {
        ForegroundRefresh(actions: .init(
            ownerID: { self.owner },
            readiness: { self.readiness },
            dayMayHaveChanged: { self.log.append("day") },
            reconcileWidgetRecords: {
                if self.widgetDelay > 0 { try? await Task.sleep(nanoseconds: self.widgetDelay) }
                self.log.append("widget")
            },
            dataRefreshed: { self.log.append("data") },
            reconcileLiveActivities: { self.log.append("live") },
            updateNotificationsAndWidget: { self.log.append("notify") },
            updateScreenTime: { self.log.append("lock") }
        ), serverWait: serverWait)
    }

    private func settle(_ seconds: Double = 0.1) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testLaunchWaitsForDataAndThenRunsOnceInOrder() async throws {
        let refresh = makeRefresh()
        refresh.request()
        try await settle()
        XCTAssertEqual(log, ["day"], "空のデータで処理しない")
        readiness = .server
        refresh.readinessChanged()
        refresh.readinessChanged()
        try await settle()
        XCTAssertEqual(log, ["day", "widget", "data", "live", "notify", "lock"])
    }

    func testReasonsAreCheckedAfterSlowWidgetRecordsArrive() async throws {
        readiness = .server
        widgetDelay = 50_000_000
        makeRefreshAndKeep().request()
        try await settle(0.2)
        XCTAssertEqual(Array(log.dropFirst().prefix(2)), ["widget", "data"])
    }

    func testLockLimitWaitsForTheServerButOtherWorkUsesTheLocalCopy() async throws {
        let refresh = makeRefresh()
        readiness = .local
        refresh.request()
        try await settle()
        XCTAssertEqual(log, ["day", "widget", "data", "live", "notify"])
        readiness = .server
        refresh.readinessChanged()
        try await settle()
        XCTAssertEqual(log.last, "lock")
    }

    func testOfflineLockLimitIsDecidedAfterTheDeadline() async throws {
        let refresh = makeRefresh(serverWait: 0.05)
        readiness = .local
        refresh.request()
        try await settle(0.25)
        XCTAssertEqual(log.filter { $0 == "lock" }.count, 1)
    }

    func testRequestsDuringARunAreMergedIntoOneMoreRun() async throws {
        readiness = .server
        widgetDelay = 50_000_000
        let refresh = makeRefresh()
        refresh.request()
        try await settle(0.02)
        refresh.request()
        refresh.request()
        try await settle(0.3)
        XCTAssertEqual(log.filter { $0 == "widget" }.count, 2)
        XCTAssertEqual(log.filter { $0 == "data" }.count, 2)
    }

    func testSignOutDuringARunStopsTheRemainingWork() async throws {
        readiness = .server
        widgetDelay = 50_000_000
        let refresh = makeRefresh()
        refresh.request()
        try await settle(0.02)
        owner = nil
        refresh.readinessChanged()
        try await settle(0.2)
        XCTAssertFalse(log.contains("data"))
        XCTAssertFalse(log.contains("lock"))
    }

    private var kept: ForegroundRefresh?
    private func makeRefreshAndKeep() -> ForegroundRefresh {
        let refresh = makeRefresh()
        kept = refresh
        return refresh
    }

    // MARK: - ウィジェットの記録の重ね合わせ

    func testUnsentWidgetCompletionCountsAsDone() {
        let start = Date(timeIntervalSince1970: 1_795_126_400)
        let end = start.addingTimeInterval(600)
        let pending = WidgetPendingRecord(id: UUID(), ownerID: "o", scheduleId: "a", dateKey: "2026-11-20",
                                          actualStartAt: start, actualEndAt: end)
        let old = Record(scheduleId: "a", date: "2026-11-20", status: .notStarted, reason: .busy)
        let other = Record(scheduleId: "b", date: "2026-11-20", status: .notStarted)
        let merged = WidgetRecordSyncService.overlay(records: [old, other], pending: [pending])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first { $0.scheduleId == "a" }?.status, .done)
        XCTAssertEqual(merged.first { $0.scheduleId == "a" }?.actualEndAt, end)
        XCTAssertEqual(merged.first { $0.scheduleId == "a" }?.reason, .busy)
        XCTAssertEqual(merged.first { $0.scheduleId == "b" }, other)
        XCTAssertEqual(WidgetRecordSyncService.overlay(records: [], pending: [pending]).map(\.status), [.done])
    }

    // MARK: - 日付の変化

    func testDisplayedTodayMovesToTheNewDayButOtherDaysStay() throws {
        let calendar = Calendar.current
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 23, minute: 50)))
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 7)))
        let otherDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30)))

        var follower = TodayFollower(today: night)
        XCTAssertNil(follower.destination(displayed: night, now: night.addingTimeInterval(60)))
        XCTAssertEqual(follower.destination(displayed: night, now: morning), morning)
        XCTAssertNil(follower.destination(displayed: morning, now: morning.addingTimeInterval(60)))

        var browsing = TodayFollower(today: night)
        XCTAssertNil(browsing.destination(displayed: otherDay, now: morning), "別の日を見ていたら動かさない")
    }

    func testDayKeyFollowsTheTimeZoneOfTheCalendar() throws {
        let date = Date(timeIntervalSince1970: 1_798_300_800) // 2026-12-26 16:00 UTC
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        XCTAssertEqual(ScheduleTiming.dateKey(date, calendar: calendar), "2026-12-27")
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Honolulu"))
        XCTAssertEqual(ScheduleTiming.dateKey(date, calendar: calendar), "2026-12-26")
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = calendar.timeZone
        XCTAssertEqual(ScheduleTiming.dateKey(date, calendar: japanese), "2026-12-26")
    }

    // MARK: - 連続達成日数

    func testStreakScansOnlyDaysThatCanBeAchieved() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: today)! }
        let achieved: Set<String> = Set([1, 2, 3, 5, 6, 7, 8].map { day($0).dateKey })
        var visited = 0
        let result = StreakCalculator.calculate(today: today, calendar: calendar, earliestRecordedDay: day(8).dateKey) { date in
            visited += 1
            return calendar.isDate(date, inSameDayAs: day(6)) ? nil : achieved.contains(date.dateKey)
        }
        XCTAssertEqual(result.current, 3)
        XCTAssertEqual(result.best, 3, "予定のない日は数えず、記録も途切れない")
        XCTAssertEqual(visited, 8)
        XCTAssertEqual(StreakCalculator.calculate(today: today, calendar: calendar, earliestRecordedDay: nil) { _ in
            XCTFail("記録がなければ走査しない"); return nil
        }.best, 0)
    }
}
