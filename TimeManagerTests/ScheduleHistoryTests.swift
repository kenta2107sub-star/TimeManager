import XCTest
@testable import TimeManager

/// 「今後すべて」の変更・削除が、過去の回とほかの日の内容を書き換えないことを確かめる
/// （要件定義書「2026-12-26 バグ修正に伴う仕様変更」3、詳細設計13-1・13-2）。
final class ScheduleHistoryTests: XCTestCase {
    private let calendar = Calendar.current

    private func date(_ key: String, _ hour: Int = 6, _ minute: Int = 0) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute))!
    }

    private func make(_ type: RepeatType = .daily, days: [Weekday] = [], on day: String? = nil,
                      created: String = "2026-11-26") -> Schedule {
        Schedule(id: "s", title: "朝活", startTime: "07:00", endTime: "07:30", repeatType: type, repeatDays: days, date: day,
                 categoryId: "study", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [15],
                 createdAt: date(created))
    }

    private func occurrence(_ schedule: Schedule?, on day: String, exceptions: [ScheduleException] = [],
                            records: [Record] = []) throws -> Schedule? {
        let inputs = ScheduleOccurrenceInputs(manual: schedule.map { [$0] } ?? [], applied: [], exceptions: exceptions, records: records)
        return inputs.occurrences(on: try PrivateEventDay(day), calendar: calendar).first?.schedule
    }

    private func change(_ schedule: Schedule, now: Date, exceptions: [ScheduleException] = [], records: [Record] = [],
                        restoring: Set<Weekday> = [], _ edit: (inout Schedule) -> Void) -> Schedule {
        var edited = schedule
        edit(&edited)
        let inputs = ScheduleOccurrenceInputs(manual: [schedule], applied: [], exceptions: exceptions, records: records)
        return schedule.changingFuture(
            to: edited, from: inputs.changeBoundary(for: schedule, now: now, calendar: calendar),
            createdDay: schedule.createdAt.map { ScheduleTiming.dateKey($0, calendar: calendar) }, restoring: restoring
        )
    }

    func testChangingTheTimeKeepsEarlierDays() throws {
        let changed = change(make(), now: date("2026-12-26", 5)) { $0.startTime = "06:00"; $0.endTime = "06:30" }
        XCTAssertEqual(try occurrence(changed, on: "2026-11-26")?.endTime, "07:30")
        XCTAssertEqual(try occurrence(changed, on: "2026-12-25")?.endTime, "07:30")
        XCTAssertEqual(try occurrence(changed, on: "2026-12-26")?.endTime, "06:30")
        XCTAssertNil(try occurrence(changed, on: "2026-11-25"))
        let twice = change(changed, now: date("2027-01-05", 5)) { $0.startTime = "08:00"; $0.endTime = "08:30" }
        XCTAssertEqual(try ["2026-12-25", "2027-01-04", "2027-01-05"].map { try occurrence(twice, on: $0)?.endTime },
                       ["07:30", "06:30", "08:30"])
    }

    func testStartedOrRecordedTodayKeepsTodayAndChangesTomorrow() throws {
        let started = change(make(), now: date("2026-12-26", 7, 10)) { $0.startTime = "06:00" }
        XCTAssertEqual(try occurrence(started, on: "2026-12-26")?.startTime, "07:00")
        XCTAssertEqual(try occurrence(started, on: "2026-12-27")?.startTime, "06:00")
        let record = Record(scheduleId: "s", date: "2026-12-26", status: .inProgress, actualStartAt: date("2026-12-26", 5))
        let recorded = change(make(), now: date("2026-12-26", 6), records: [record]) { $0.startTime = "06:30" }
        XCTAssertEqual(try occurrence(recorded, on: "2026-12-26")?.startTime, "07:00")
    }

    func testSecondChangeOnTheSameDayDoesNotAddAnotherVersion() throws {
        let first = change(make(), now: date("2026-12-26", 5)) { $0.startTime = "06:30" }
        let second = change(first, now: date("2026-12-26", 5, 5)) { $0.startTime = "06:45" }
        XCTAssertEqual(second.pastVersions?.count, 1)
        XCTAssertEqual(try occurrence(second, on: "2026-12-26")?.startTime, "06:45")
        XCTAssertEqual(try occurrence(second, on: "2026-12-25")?.startTime, "07:00")
    }

    func testRenamingDoesNotSplitThePeriod() throws {
        let renamed = change(make(), now: date("2026-12-26", 5)) { $0.title = "読書" }
        XCTAssertNil(renamed.pastVersions)
        XCTAssertEqual(try occurrence(renamed, on: "2026-12-01")?.title, "読書")
    }

    func testTurningASingleEventIntoARepeatDoesNotReachBack() throws {
        let once = make(.once, on: "2026-12-26", created: "2026-12-10")
        let today = change(once, now: date("2026-12-26", 5)) { $0.repeatType = .daily; $0.date = nil }
        XCTAssertNil(try occurrence(today, on: "2026-12-25"))
        XCTAssertNotNil(try occurrence(today, on: "2026-12-26"))
        let early = change(once, now: date("2026-12-12", 5)) { $0.repeatType = .daily; $0.date = nil }
        XCTAssertNil(try occurrence(early, on: "2026-12-12"), "元の対象日より前には始めない")
        XCTAssertNotNil(try occurrence(early, on: "2026-12-27"))
    }

    func testAddedWeekdaysStartFromTheChange() throws {
        // 2026-12-26は土曜。22日は火曜、29日は次の火曜
        let weekly = make(.weekly, days: [.mon])
        let changed = change(weekly, now: date("2026-12-26", 5)) { $0.repeatDays = [.mon, .tue] }
        XCTAssertNil(try occurrence(changed, on: "2026-12-22"))
        XCTAssertNotNil(try occurrence(changed, on: "2026-12-21"))
        XCTAssertNotNil(try occurrence(changed, on: "2026-12-29"))
    }

    func testDeletingKeepsPastResultsAndRemovesUnusedDocuments() throws {
        let boundary = "2026-12-26"
        let ended = make().endingFuture(from: boundary, createdDay: "2026-11-26")
        XCTAssertNotNil(try occurrence(ended, on: "2026-12-25"))
        XCTAssertNil(try occurrence(ended, on: "2026-12-26"))
        XCTAssertNil(make().endingFuture(from: boundary, createdDay: boundary), "過去の回がなければ文書ごと消す")
        XCTAssertNil(make(.once, on: "2026-12-20").endingFuture(from: boundary, createdDay: "2026-12-10"))
    }

    func testDeletingAgainFromAPastDayDoesNotBringDaysBack() throws {
        let ended = try XCTUnwrap(make().endingFuture(from: "2026-12-01", createdDay: "2026-11-26"))
        let again = try XCTUnwrap(ended.endingFuture(from: "2026-12-26", createdDay: "2026-11-26"))
        XCTAssertEqual(again.endedFrom, "2026-12-01")
        XCTAssertNil(try occurrence(again, on: "2026-12-10"))
        XCTAssertNotNil(try occurrence(again, on: "2026-11-30"))
        let changed = change(ended, now: date("2026-12-26", 5)) { $0.startTime = "06:00" }
        XCTAssertNil(try occurrence(changed, on: "2026-12-10"), "版を足しても、終わった期間を復活させない")
    }

    func testWeeklyScheduleDeletedBeforeItsFirstDayLeavesNothing() {
        // 2026-12-23は水曜、28日は最初の月曜
        let weekly = make(.weekly, days: [.mon], created: "2026-12-23")
        XCTAssertNil(weekly.endingFuture(from: "2026-12-24", createdDay: "2026-12-23"))
        XCTAssertNotNil(weekly.endingFuture(from: "2026-12-29", createdDay: "2026-12-23"))
    }

    func testOnlyChangedFieldsReachOtherDays() throws {
        let stored = make()
        let exception = ScheduleException(originalScheduleId: "s", date: "2026-12-28",
                                          overrideFields: ["startTime": "10:00", "endTime": "10:30", "title": "朝活"])
        let opened = try XCTUnwrap(occurrence(stored, on: "2026-12-28", exceptions: [exception]))
        XCTAssertEqual(opened.startTime, "10:00")
        var draft = opened
        draft.title = "読書"
        let edit = ScheduleEdit(stored: stored, opened: opened, draft: draft)
        XCTAssertEqual(edit.schedule.title, "読書")
        XCTAssertEqual(edit.schedule.startTime, "07:00", "その日だけの時刻を広げない")
        XCTAssertEqual(edit.changedKeys, ["title"])
        XCTAssertFalse(edit.changesRecurrence)
    }

    func testReselectedWeekdayReturnsFromTheChangeOnly() throws {
        var weekly = make(.weekly, days: [.mon, .tue])
        weekly.occurrenceExclusions = [
            ScheduleOccurrenceExclusion(from: "2026-12-07", until: nil, weekday: .mon, holidayScope: .any),
            ScheduleOccurrenceExclusion(from: "2026-12-07", until: nil, weekday: .tue, holidayScope: .any)
        ]
        let changed = change(weekly, now: date("2026-12-26", 5), restoring: [.mon]) { $0.startTime = "06:00" }
        XCTAssertNotNil(try occurrence(changed, on: "2026-12-28"))
        XCTAssertNil(try occurrence(changed, on: "2026-12-21"))
        XCTAssertNil(try occurrence(changed, on: "2026-12-29"), "選び直していない曜日は外れたまま")
    }

    func testOldDocumentsAndNewDocumentsAreMutuallyReadable() throws {
        let old = make()
        let json = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("pastVersions"))
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: json), old)
        let changed = change(old, now: date("2026-12-26", 5)) { $0.startTime = "06:00" }
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(changed)), changed)
    }

    func testSavedScheduleDuplicateIgnoresSurroundingSpaces() throws {
        var spaced = make(.weekly, days: [.mon])
        spaced.title = "朝活 "
        let row = try SavedScheduleRow(spaced, rowID: UUID().uuidString).validated()
        let command = SavedScheduleApplyCommand(
            operationID: UUID().uuidString, sourceID: UUID().uuidString, rows: [row], weekdays: [.mon],
            weekdayCondition: .includeHolidays, confirmedAt: date("2026-12-26", 5), targetDay: "2026-12-28", mode: .keep
        )
        let inputs = ScheduleOccurrenceInputs(manual: [spaced], applied: [], exceptions: [], records: [])
        let plan = try SavedSchedulePlanner.occurrencePlan(command, revision: 0, inputs: inputs)
        XCTAssertEqual(plan.result.added, 0)
        XCTAssertEqual(plan.result.skippedDuplicates, 1)
    }
}
