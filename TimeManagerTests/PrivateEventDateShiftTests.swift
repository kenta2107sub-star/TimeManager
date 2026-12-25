import XCTest
@testable import TimeManager

/// 私用の繰返しで日付だけを動かしたとき、回が消えたり、削除した回が復活したりしないことを確かめる
/// （要件定義書「2026-12-26 バグ修正に伴う仕様変更」2、詳細設計13-6）。
final class PrivateEventDateShiftTests: XCTestCase {
    private func day(_ raw: String) throws -> PrivateEventDay { try PrivateEventDay(raw) }

    private func series(_ start: String, _ rule: PrivateEventRule) throws -> PrivateEvent {
        var event = PrivateEvent(id: "p", title: "買い物", date: start)
        event.privateRecurrence = PrivateEventRecurrence(rule: rule, originAnchor: try day(start))
        return event
    }

    private func days(_ event: PrivateEvent, _ from: String, _ through: String) throws -> [String] {
        try event.occurrences(from: day(from), through: day(through)).map(\.content.start.raw).sorted()
    }

    private func move(_ event: PrivateEvent, _ original: String, to destination: String,
                      _ scope: PrivateEventEditScope) throws -> PrivateEvent {
        let opened = try XCTUnwrap(event.resolve(day(original)))
        var change = PrivateEventChange()
        change.start = try day(destination)
        return try event.editing(opened, with: change, scope: scope)
    }

    // 2026-12-02は水曜
    func testMovingTheDateOfAWeeklySeriesMovesTheWeekday() throws {
        let weekly = try series("2026-12-02", .init(frequency: .weekly, weekdays: [4]))
        let future = try move(weekly, "2026-12-23", to: "2026-12-24", .future)
        XCTAssertEqual(try days(future, "2026-12-01", "2027-01-08"),
                       ["2026-12-02", "2026-12-09", "2026-12-16", "2026-12-24", "2026-12-31", "2027-01-07"])
        let all = try move(weekly, "2026-12-23", to: "2026-12-24", .all)
        XCTAssertEqual(try days(all, "2026-12-01", "2026-12-31"),
                       ["2026-12-03", "2026-12-10", "2026-12-17", "2026-12-24", "2026-12-31"])
        XCTAssertEqual(all.privateRecurrence?.rule.weekdays, [5])
    }

    func testDeletedOccurrenceStaysDeletedAfterMovingAWeeklySeries() throws {
        let weekly = try series("2026-12-02", .init(frequency: .weekly, weekdays: [4]))
        let deleted = try XCTUnwrap(weekly.deleting(XCTUnwrap(weekly.resolve(day("2026-12-30"))), scope: .thisOnly))
        let moved = try move(deleted, "2026-12-23", to: "2026-12-24", .all)
        XCTAssertFalse(try days(moved, "2026-12-25", "2027-01-05").contains { $0 >= "2026-12-29" }, "削除した回を復活させない")
        XCTAssertTrue(try days(moved, "2027-01-06", "2027-01-08").contains("2027-01-07"))
    }

    func testMovingBackAcrossSundayWrapsAround() throws {
        // 2026-12-06は日曜
        let weekly = try series("2026-12-06", .init(frequency: .weekly, weekdays: [1]))
        let moved = try move(weekly, "2026-12-13", to: "2026-12-12", .all)
        XCTAssertEqual(moved.privateRecurrence?.rule.weekdays, [7])
        XCTAssertEqual(try days(moved, "2026-12-01", "2026-12-20"), ["2026-12-05", "2026-12-12", "2026-12-19"])
    }

    func testBusinessDayRuleIsNotMovedOntoAWeekend() throws {
        let weekly = try series("2026-12-04", .init(frequency: .weekly, weekdays: [6], weekdayCondition: .businessDaysOnly))
        XCTAssertThrowsError(try move(weekly, "2026-12-11", to: "2026-12-12", .all)) {
            guard case PrivateEventRecurrenceError.dateShiftToWeekend = $0 else { return XCTFail("\($0)") }
        }
    }

    func testMonthlySeriesWithIndividualChangesRefusesADateShift() throws {
        let monthly = try series("2026-03-30", .init(frequency: .monthly))
        XCTAssertEqual(try days(move(monthly, "2026-04-30", to: "2026-04-29", .all), "2026-04-01", "2026-05-31"), ["2026-04-29", "2026-05-29"])
        let deleted = try XCTUnwrap(monthly.deleting(XCTUnwrap(monthly.resolve(day("2026-04-30"))), scope: .thisOnly))
        XCTAssertThrowsError(try move(deleted, "2026-03-30", to: "2026-04-01", .all)) {
            guard case PrivateEventRecurrenceError.dateShiftWithIndividualChanges = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNoThrow(try move(deleted, "2026-05-30", to: "2026-05-31", .thisOnly))
    }

    func testMovingPastTheEndLeavesNoFutureOccurrence() throws {
        let daily = try series("2026-12-20", .init(frequency: .daily, until: day("2026-12-31")))
        let moved = try move(daily, "2026-12-30", to: "2027-01-02", .future)
        XCTAssertTrue(try moved.hasOccurrence())
        XCTAssertFalse(try moved.hasOccurrence(from: day("2026-12-30")), "過去の回だけが残る変更を見分ける")
        XCTAssertTrue(try daily.hasOccurrence(from: day("2026-12-30")))
    }
}
