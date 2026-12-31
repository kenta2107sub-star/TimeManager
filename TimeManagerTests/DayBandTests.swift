import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 1日の帯と、日を選ぶアプリ休みの時刻（基本設計12-1「アプリ休み」）
final class DayBandTests: XCTestCase {
    /// 2026-12-30は水曜日
    private func day(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
    }

    func testBandCrossingMidnightIsSplitByTheDayItStarted() throws {
        // 火曜の夜からの分は水曜の朝に、水曜の夜からの分は24時までに出る
        let every = LockDay.repeating(start: "22:00", end: "07:00", weekdays: Set(Weekday.allCases), around: try day(30, 12))
        XCTAssertEqual(LockDay.bands(every, on: try day(30, 12)), [DayBand(start: 0, end: 420), DayBand(start: 1320, end: 1440)])

        let onlyTuesday = LockDay.repeating(start: "22:00", end: "07:00", weekdays: [.tue], around: try day(30, 12))
        XCTAssertEqual(LockDay.bands(onlyTuesday, on: try day(30)), [DayBand(start: 0, end: 420)], "前の日に始まった分は、朝まで続く")

        let onlyWednesday = LockDay.repeating(start: "22:00", end: "07:00", weekdays: [.wed], around: try day(30, 12))
        XCTAssertEqual(LockDay.bands(onlyWednesday, on: try day(30)), [DayBand(start: 1320, end: 1440)])
    }

    func testOverlappingBandsAreJoinedAndOtherDaysAreLeftOut() throws {
        let intervals = [DateInterval(start: try day(30, 13), end: try day(30, 15)), DateInterval(start: try day(30, 9), end: try day(30, 12)),
                         DateInterval(start: try day(30, 11), end: try day(30, 13)), DateInterval(start: try day(31, 9), end: try day(31, 10))]
        XCTAssertEqual(LockDay.bands(intervals, on: try day(30, 20)), [DayBand(start: 540, end: 900)])
        XCTAssertEqual(LockDay.bands([DateInterval(start: try day(29, 9), end: try day(31, 9))], on: try day(30)), [DayBand(start: 0, end: 1440)])
        XCTAssertEqual(LockDay.bands([], on: try day(30)), [])
    }

    func testChosenDayAndExtraDays() throws {
        let sameDay = try XCTUnwrap(LockDay.interval(start: "09:00", end: "12:00", on: try day(30, 20)))
        XCTAssertEqual(sameDay, DateInterval(start: try day(30, 9), end: try day(30, 12)))
        let overnight = try XCTUnwrap(LockDay.interval(start: "22:00", end: "07:00", on: try day(30)))
        XCTAssertEqual(overnight.end, try day(31, 7))
        let longer = try XCTUnwrap(LockDay.interval(start: "09:00", end: "12:00", on: try day(28), addingDays: 2))
        XCTAssertEqual(longer.end, try day(30, 12))
        XCTAssertNil(LockDay.interval(start: "", end: "12:00", on: try day(30)))
    }

    /// 曜日を外して日を選ぶとき、過ぎた時刻の日を最初に出さない
    func testFirstSelectableDaySkipsAStartThatHasPassed() throws {
        XCTAssertEqual(LockDay.firstDay(start: "22:00", after: try day(30, 20)), try day(30))
        XCTAssertEqual(LockDay.firstDay(start: "09:00", after: try day(30, 20)), try day(31))
        XCTAssertEqual(LockDay.firstDay(start: "20:00", after: try day(30, 20)), try day(31))
    }
}
