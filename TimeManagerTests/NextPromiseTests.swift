import XCTest
@testable import TimeManager

/// ホームの「いま／次の約束」に出す回（詳細設計14-3）
final class NextPromiseTests: XCTestCase {
    private func occurrence(_ id: String, _ start: String, _ end: String, protected: Bool = true) throws -> ScheduleOccurrence {
        let schedule = Schedule(id: id, title: id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "c",
                                isProtectedTime: protected, preNotifyMinutesList: [], followUpMinutesList: [])
        return try XCTUnwrap(ScheduleOccurrence(schedule: schedule, startDate: XCTUnwrap(Date.mockDateFormatter.date(from: "2026-12-26"))))
    }

    private func time(_ value: String) throws -> Date {
        try XCTUnwrap(Date.mockDateFormatter.date(from: "2026-12-26"))
            .addingTimeInterval(TimeInterval(try XCTUnwrap(ScheduleTiming.minutes(value)) * 60))
    }

    private func find(_ occurrences: [ScheduleOccurrence], at now: String, _ statuses: [String: RecordStatus] = [:]) throws -> NextPromise? {
        NextPromise.find(in: occurrences, now: try time(now)) { statuses[$0.schedule.id] ?? .notStarted }
    }

    func testShowsTheEarliestPromiseThatHasNotStarted() throws {
        let list = [try occurrence("資料", "10:30", "11:30"), try occurrence("読書", "09:00", "10:00"), try occurrence("昼休み", "10:00", "10:20", protected: false)]
        let next = try XCTUnwrap(find(list, at: "09:48", ["読書": .inProgress]))
        XCTAssertEqual(next.occurrence.schedule.id, "資料", "計測中の回は下のパネルに出ている")
        XCTAssertEqual(next.phase, .next(minutes: 42))
    }

    func testMissedStartIsShownAsNowUntilItEnds() throws {
        let list = [try occurrence("読書", "09:00", "10:00"), try occurrence("資料", "10:30", "11:30")]
        XCTAssertEqual(try find(list, at: "09:20")?.phase, .waiting)
        XCTAssertEqual(try find(list, at: "09:20")?.occurrence.schedule.id, "読書")
        XCTAssertEqual(try find(list, at: "10:00")?.occurrence.schedule.id, "資料", "終わった回は出さない")
    }

    func testRunningPromiseIsShownOnlyWhenNothingElseIsLeft() throws {
        let list = [try occurrence("読書", "09:00", "10:00"), try occurrence("資料", "09:30", "11:30")]
        let next = try XCTUnwrap(find(list, at: "09:48", ["読書": .inProgress, "資料": .inProgress]))
        XCTAssertEqual(next.occurrence.schedule.id, "資料")
        XCTAssertEqual(next.phase, .running)
        XCTAssertNil(try find(list, at: "09:48", ["読書": .done, "資料": .done]))
    }
}
