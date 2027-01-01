import XCTest
@testable import TimeManager

/// 計測中の残り時間、ウィジェットに出す回、時刻を動かしたときの予定の長さ（詳細設計14-1）
final class RecordGuidanceTests: XCTestCase {
    private let end = Date(timeIntervalSince1970: 1_798_000_000)

    private func remaining(_ secondsBeforeEnd: TimeInterval) -> RemainingTime {
        RemainingTime(end: end, now: end.addingTimeInterval(-secondsBeforeEnd))
    }

    // MARK: - 残り時間

    func testRemainingTimeRoundsUpSoItNeverPromisesTooLittle() {
        XCTAssertEqual(remaining(11 * 60 + 48).text, "あと12分")
        XCTAssertEqual(remaining(60).text, "あと1分")
        XCTAssertFalse(remaining(60).isOver)
    }

    func testRemainingTimeOverAnHourShowsHours() {
        XCTAssertEqual(remaining(80 * 60).text, "あと1時間20分")
        XCTAssertEqual(remaining(120 * 60).text, "あと2時間")
        XCTAssertEqual(remaining(-(65 * 60)).text, "1時間5分すぎた")
    }

    func testLastMinuteAndFirstMinuteAfterTheEnd() {
        XCTAssertEqual(remaining(59).text, "まもなく終了")
        XCTAssertEqual(remaining(0).text, "終わりの時刻です")
        XCTAssertEqual(remaining(-29).text, "終わりの時刻です")
        XCTAssertFalse(remaining(-29).isOver)
        XCTAssertEqual(remaining(-60).text, "1分すぎた")
    }

    /// 止める直前の超過と、記録後のバッジの分数が食い違わない
    func testOvertimeMatchesTheDelayRecordedAtTheSameMoment() throws {
        let day = try XCTUnwrap(Date.mockDateFormatter.date(from: "2026-12-26"))
        let end = day.addingTimeInterval(10 * 3600)
        for seconds in [30, 60, 89, 90, 525, 539, 3900] {
            let stop = end.addingTimeInterval(TimeInterval(seconds))
            var record = Record(scheduleId: "s", date: "2026-12-26", status: .done)
            record.actualStartAt = day.addingTimeInterval(9 * 3600)
            record.actualEndAt = stop
            let delay = try XCTUnwrap(record.delayMinutes(scheduleStartTime: "09:00", scheduleEndTime: "10:00", mode: .endTimeOnly))
            XCTAssertEqual(RemainingTime(end: end, now: stop).text, RemainingTime.duration(minutes: delay) + "すぎた", "\(seconds)秒")
        }
    }

    // MARK: - ウィジェット

    private func entry(_ id: String, _ start: String, _ end: String, _ status: RecordStatus = .notStarted) -> WidgetScheduleEntry {
        WidgetScheduleEntry(scheduleId: id, dateKey: "2026-12-26", startTime: start, endTime: end, title: id,
                            isProtectedTime: true, recordStatus: status, actualStartAt: nil, actualEndAt: nil)
    }

    private func time(_ value: String) throws -> Date {
        let day = try XCTUnwrap(Date.mockDateFormatter.date(from: "2026-12-26"))
        return day.addingTimeInterval(TimeInterval(try XCTUnwrap(ScheduleTiming.minutes(value)) * 60))
    }

    func testRunningEntryStaysVisibleAfterItsEndTime() throws {
        let entries = [entry("朝の読書", "09:00", "10:00", .inProgress), entry("資料", "10:30", "11:30"),
                       entry("買い物", "13:00", "14:00"), entry("ジム", "19:00", "20:00")]
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 3).map(\.scheduleId), ["朝の読書", "資料", "買い物"])
    }

    func testFinishedEntriesBetweenTheRunningOneAndNowAreSkipped() throws {
        let entries = [entry("計測中", "07:00", "07:30", .inProgress), entry("済1", "08:00", "08:30", .done),
                       entry("済2", "09:00", "09:30", .done), entry("次", "11:00", "12:00"), entry("その次", "13:00", "14:00")]
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 3).map(\.scheduleId), ["計測中", "次", "その次"])
    }

    func testRunningEntryPastTheLimitIsMovedToTheTop() throws {
        let entries = [entry("a", "09:00", "11:00"), entry("b", "09:30", "11:00"), entry("c", "10:00", "11:00"),
                       entry("計測中", "10:10", "11:00", .inProgress)]
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 3).map(\.scheduleId), ["計測中", "a", "b"])
    }

    func testEveryRunningEntryIsKept() throws {
        let entries = [entry("計測1", "06:00", "06:30", .inProgress), entry("a", "09:00", "11:00"), entry("b", "09:30", "11:00"),
                       entry("計測2", "10:00", "11:00", .inProgress), entry("c", "12:00", "13:00")]
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 3).map(\.scheduleId), ["計測1", "計測2", "a"])
    }

    func testOldNoticeCannotRestartAFinishedPromise() throws {
        let now = try time("09:30")
        XCTAssertFalse(WidgetScheduleEntry.canStart(entry("a", "09:00", "10:00", .done), dateKey: "2026-12-26", now: now))
        XCTAssertFalse(WidgetScheduleEntry.canStart(entry("a", "09:00", "10:00", .inProgress), dateKey: "2026-12-26", now: now))
        XCTAssertTrue(WidgetScheduleEntry.canStart(entry("a", "09:00", "10:00"), dateKey: "2026-12-26", now: now))
    }

    func testNoticeJustBeforeMidnightCanStartTheNextDaysPromise() throws {
        let next = DateInterval(start: try time("00:05").addingTimeInterval(86400), duration: 1800)
        XCTAssertTrue(WidgetScheduleEntry.canStart(dateKey: "2026-12-27", interval: next, now: try time("23:55")))
        XCTAssertFalse(WidgetScheduleEntry.canStart(dateKey: "2026-12-27", interval: next, now: try time("20:00")))
        XCTAssertFalse(WidgetScheduleEntry.canStart(dateKey: "2026-12-25", interval: nil, now: try time("10:00")))
    }

    func testVisibleEntriesWithoutARunningOneKeepTheOldOrder() throws {
        let entries = [entry("a", "07:00", "07:30"), entry("b", "08:00", "08:30"), entry("c", "11:00", "12:00"), entry("d", "13:00", "14:00")]
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 3).map(\.scheduleId), ["c", "d"])
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("23:00"), limit: 3).map(\.scheduleId), ["b", "c", "d"], "すべて終わった後は最後の分")
        XCTAssertEqual(WidgetScheduleEntry.visible(entries, now: try time("10:15"), limit: 4).map(\.scheduleId), ["a", "b", "c", "d"])
    }

    func testHiddenCountLeavesOutFinishedEntries() throws {
        let entries = [entry("済1", "07:00", "07:30", .done), entry("過ぎた", "08:00", "08:30"), entry("a", "11:00", "12:00"), entry("b", "13:00", "14:00"),
                       entry("c", "15:00", "16:00")]
        let now = try time("10:15"), shown = WidgetScheduleEntry.visible(entries, now: now, limit: 2)
        XCTAssertEqual(shown.map(\.scheduleId), ["a", "b"])
        XCTAssertEqual(WidgetScheduleEntry.hiddenCount(entries, shown: shown, now: now), 1)
        XCTAssertEqual(WidgetScheduleEntry.hiddenCount(entries, shown: entries, now: now), 0)
    }

    // MARK: - 予定の長さ

    func testMovingTheStartKeepsTheLength() {
        XCTAssertEqual(ScheduleTiming.end(afterMovingStartFrom: "19:00", end: "20:00", to: "19:30"), "20:30")
        XCTAssertEqual(ScheduleTiming.end(afterMovingStartFrom: "19:00", end: "20:00", to: "07:15"), "08:15")
        XCTAssertEqual(ScheduleTiming.end(afterMovingStartFrom: "22:00", end: "06:00", to: "23:30"), "07:30", "日をまたぐ予定も同じ長さ")
        XCTAssertEqual(ScheduleTiming.end(afterMovingStartFrom: "19:00", end: "20:00", to: "23:30"), "00:30")
        XCTAssertNil(ScheduleTiming.end(afterMovingStartFrom: "19:00", end: "19:00", to: "20:00"), "長さのない予定は動かせない")
    }
}
