import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 「この1週間」と、直したほうがいい約束（基本設計14-5）
final class WeekReviewTests: XCTestCase {
    /// 2027-01-08（金）21:00
    private func now() throws -> Date { try day(8, 21) }
    private func day(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)))
    }

    private func promise(_ id: String, _ start: String = "20:00", _ end: String = "20:30", isPromise: Bool = true, title: String? = nil) -> Schedule {
        Schedule(id: id, title: title ?? id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "c", isProtectedTime: isPromise,
                 preNotifyMinutesList: [], followUpMinutesList: [])
    }

    /// - Parameter late: 日にちと、何分遅れて始めたか。書いていない日は、できなかった
    private func review(_ schedules: [Schedule], late: [String: [Int: Int]]) throws -> WeekReview {
        var records: [String: Record] = [:]
        for (id, days) in late {
            for (number, minutes) in days {
                let start = try day(number, 20).addingTimeInterval(Double(minutes) * 60)
                let record = Record(scheduleId: id, date: try day(number).dateKey, status: .done, actualStartAt: start, actualEndAt: start.addingTimeInterval(1800))
                records[record.id] = record
            }
        }
        return WeekReview(now: try now(), schedules: { _ in schedules }, record: { records["\($0)_\($1)"] })
    }

    func testSevenDaysUpToToday() throws {
        let review = try review([promise("a"), promise("昼食", isPromise: false)], late: ["a": [2: 0, 3: 0, 5: 0, 8: 0]])
        XCTAssertEqual(review.days.map { Calendar.current.component(.day, from: $0.date) }, [2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(review.days.map(\.isPerfect), [true, true, false, true, false, false, true])
        XCTAssertEqual(review.days.map(\.total), Array(repeating: 1, count: 7), "約束でない予定は数えない")
        XCTAssertEqual(review.days.map(\.isToday).filter { $0 }.count, 1)
        XCTAssertFalse(try self.review([], late: [:]).days.contains(where: \.isPerfect), "約束がない日を、できた日にしない")
    }

    func testSuggestsThePromiseThatIsOftenLate() throws {
        let review = try review([promise("寝る準備"), promise("英語")],
                                late: ["寝る準備": [2: 20, 3: 0, 4: 16, 5: 0, 6: 18, 7: 3, 8: 0], "英語": [2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 0, 8: 0]])
        XCTAssertTrue(review.suggestions.isEmpty, "7回のうち3回は、半分より少ない")
        let more = try XCTUnwrap(try self.review([promise("寝る準備")], late: ["寝る準備": [2: 20, 3: 0, 4: 16, 5: 30, 6: 18, 7: 3, 8: 0]]).suggestions.first)
        XCTAssertEqual(more, .init(scheduleIDs: ["寝る準備"], title: "寝る準備", start: "20:00", counted: 7, late: 4, missed: 0, averageDelay: 21))
        XCTAssertEqual(more.shift, 30)
        XCTAssertEqual(more.message, "この1週間の7回のうち、4回、始めるのが遅れました（平均21分）。")
    }

    func testMissedPromisesAreSuggestedWithoutAShift() throws {
        let suggestions = try review([promise("筋トレ"), promise("読書")], late: ["筋トレ": [2: 0, 3: 0], "読書": [2: 0, 3: 0, 4: 0]]).suggestions
        XCTAssertEqual(suggestions.map(\.title), ["筋トレ", "読書"], "多い順")
        XCTAssertEqual(suggestions.first?.missed, 5)
        XCTAssertNil(suggestions.first?.shift, "遅れて始めた回がなければ、遅くすることは勧めない")
    }

    /// いつもの日から毎週で入れた約束は、曜日ごとにIDが違う。別々に数えると、2回以上にならない
    func testSamePromiseOnDifferentWeekdaysIsCountedTogether() throws {
        let review = WeekReview(now: try now(), schedules: { [self.promise("applied_\($0.weekday.rawValue)", title: "朝の運動")] }, record: { _, _ in nil }, group: { _ in "元の行" })
        let suggestion = try XCTUnwrap(review.suggestions.first)
        XCTAssertEqual([suggestion.counted, suggestion.missed, suggestion.scheduleIDs.count], [7, 7, 7])
        let late = WeekReview.Suggestion(scheduleIDs: ["a", "b"], title: "", start: "07:00", counted: 2, late: 2, missed: 0, averageDelay: 20)
        XCTAssertNil(late.shift, "1つを直しても、その曜日しか変わらない")
    }

    func testTodaysUnfinishedPromiseIsNotCounted() throws {
        let review = try review([promise("夜", "22:00", "23:00")], late: [:])
        XCTAssertEqual(review.suggestions.first?.counted, 6)
        XCTAssertEqual(review.days.last?.done, 0)
        XCTAssertEqual(review.days.map(\.isOpen), [false, false, false, false, false, false, true])
    }

    func testLastNightsPromiseIsStillOpenAfterMidnight() throws {
        let review = WeekReview(now: try day(8, 0, 30), schedules: { _ in [self.promise("夜更かし", "23:00", "01:00")] }, record: { _, _ in nil })
        XCTAssertEqual(review.days.suffix(2).map(\.isOpen), [true, true], "昨日の23:00からの回は、まだ終わっていない")
        XCTAssertEqual(review.suggestions.first?.counted, 5)
    }

    func testShiftIsRoundedUpAndLimited() {
        func shift(_ delay: Int, start: String = "20:00") -> Int? {
            WeekReview.Suggestion(scheduleIDs: ["a"], title: "", start: start, counted: 2, late: 2, missed: 0, averageDelay: delay).shift
        }
        XCTAssertEqual([5, 15, 16, 30, 31, 200].map { shift($0) }, [15, 15, 30, 30, 45, 60])
        XCTAssertEqual(shift(20, start: "23:15"), 30)
        XCTAssertNil(shift(20, start: "23:30"), "0:00になると、1日早い予定になってしまう")
    }
}
