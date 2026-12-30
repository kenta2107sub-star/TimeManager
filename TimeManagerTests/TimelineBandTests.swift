import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 重なる予定のうち、名前を出す回と開く位置（詳細設計16-2）
final class TimelineBandTests: XCTestCase {
    private var calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }()

    private func segments(_ values: [(id: String, start: String, end: String, isProtected: Bool)]) -> [ScheduleDaySegment] {
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30))!
        return values.compactMap { value in
            let schedule = Schedule(id: value.id, title: value.id, startTime: value.start, endTime: value.end, repeatType: .daily, repeatDays: [],
                                    categoryId: "c", isProtectedTime: value.isProtected, preNotifyMinutesList: [], followUpMinutesList: [])
            return ScheduleOccurrence(schedule: schedule, startDate: day, calendar: calendar)
                .flatMap { ScheduleDaySegment(occurrence: $0, on: day, calendar: calendar) }
        }
    }

    private func bands(_ values: [(id: String, start: String, end: String, isProtected: Bool)],
                       _ statuses: [String: RecordStatus] = [:]) -> [String: ScheduleTimelineLayout.Band] {
        let placements = ScheduleTimelineLayout.placements(segments(values), hasRecordControls: true)
        let bands = ScheduleTimelineLayout.bands(placements) { statuses[$0.schedule.id] ?? .notStarted }
        return Dictionary(uniqueKeysWithValues: bands.map { ($0.placement.segment.occurrence.schedule.id, $0) })
    }

    private let evening: [(id: String, start: String, end: String, isProtected: Bool)] = [
        ("ご飯", "20:00", "21:30", false), ("読書", "21:21", "22:21", true), ("歯磨き", "21:30", "22:00", true), ("起床", "21:31", "22:31", true)
    ]

    func testOnlyTheFrontEventKeepsItsNameWhenLabelsWouldCollide() {
        let result = bands(evening)
        XCTAssertEqual(result.filter { $0.value.isFront }.map(\.key), ["読書"])
        XCTAssertEqual(Set(result.filter { $0.value.showsLabel }.map(\.key)), ["ご飯", "読書"])
    }

    func testRunningEventComesToTheFront() {
        let result = bands(evening, ["起床": .inProgress])
        XCTAssertEqual(result.filter { $0.value.isFront }.map(\.key), ["起床"])
        XCTAssertEqual(result["起床"]?.showsLabel, true)
        XCTAssertEqual(result["読書"]?.showsLabel, false)
    }

    func testFinishedPromiseGivesWayToTheNextOne() {
        XCTAssertEqual(bands(evening, ["読書": .done])["歯磨き"]?.isFront, true)
    }

    /// 手前の回が、後ろの回の色の線を隠さない
    func testFrontEventNeverHidesAnotherColorLine() {
        for statuses in [[:], ["ご飯": RecordStatus.inProgress], ["歯磨き": .inProgress]] {
            let all = Array(bands(evening, statuses).values)
            let front = all.first { $0.isFront }
            XCTAssertEqual(front?.lane, all.map(\.lane).max())
            for (index, one) in all.enumerated() {
                for other in all.dropFirst(index + 1) where one.placement.segment.occurrence.interval.start < other.placement.segment.occurrence.interval.end
                    && other.placement.segment.occurrence.interval.start < one.placement.segment.occurrence.interval.end {
                    XCTAssertNotEqual(one.lane, other.lane)
                }
            }
            XCTAssertEqual(all.map(\.lane).min(), 0)
        }
    }

    func testSeparateEventsAllKeepTheirNamesWithoutIndent() {
        let result = bands([("a", "09:00", "10:00", true), ("b", "10:00", "11:00", false)])
        XCTAssertTrue(result.values.allSatisfy { $0.showsLabel && $0.isFront && $0.lane == 0 })
    }

    /// つながった組でも、互いに離れた回は名前を出す
    func testEventsFarApartInOneChainKeepTheirNames() {
        let result = bands([("長い", "09:00", "15:00", false), ("朝", "10:30", "11:30", true), ("昼", "13:00", "14:00", true)])
        XCTAssertTrue(result.values.allSatisfy(\.showsLabel))
    }

    /// 今日は現在時刻の赤い線が一番上、ほかの日は最初の予定の1時間前が一番上に来る（要件「ホームの時間の予定」）
    func testTodayOpensAtTheRedLineAndOtherDaysAnHourBeforeTheFirstEvent() throws {
        let values = segments([("朝", "07:00", "07:30", true)]), map = ScheduleTimelineLayout.VerticalMap(values)
        func top(_ first: ScheduleDaySegment?, _ minute: Int?) -> Double {
            ScheduleTimelineLayout.focusTop(firstSegment: first, currentMinute: minute, map: map)
        }
        let night = 23 * 60 + 18
        XCTAssertEqual(top(values.first, night), map.y(at: Double(night)) - 10, "線の札の上端")
        XCTAssertEqual(top(nil, night), map.y(at: Double(night)) - 10)
        XCTAssertEqual(top(values.first, 0), 0)
        XCTAssertEqual(top(values.first, nil), map.y(at: 360))
        XCTAssertEqual(top(nil, nil), 0)
    }

    /// 夜でも線を一番上まで動かせるように、今日だけ枠の高さと同じ余白を下に足す
    func testTodayHasRoomBelowTheLastHour() {
        XCTAssertEqual(ScheduleTimelineLayout.bottomSpace(isToday: true), ScheduleTimelineLayout.viewportHeight)
        XCTAssertEqual(ScheduleTimelineLayout.bottomSpace(isToday: false), 54)
    }

    /// 5件以上が同時に重なっても、すべての回の色の線が別の位置に出る
    func testManyOverlapsKeepEveryColorLineVisible() {
        let result = bands((0..<7).map { ("予定\($0)", String(format: "09:%02d", $0), "12:00", true) })
        let offsets = Set(result.values.map(\.horizontalOffset))
        XCTAssertEqual(offsets.count, 7)
        XCTAssertLessThanOrEqual(offsets.max() ?? 0, 48)
    }

    /// 日付・予定の日・頼まれた回数が変わったときだけ動かす
    func testTimelineMovesOnlyForANewDayOrRequest() {
        func target(_ day: String, _ segmentsDay: String?, _ request: Int) -> ScheduleTimelineLayout.FocusTarget {
            .init(day: day, segmentsDay: segmentsDay, request: request)
        }
        let base = target("2026-12-30", "2026-12-30", 0)
        XCTAssertEqual(base, target("2026-12-30", "2026-12-30", 0))
        XCTAssertNotEqual(target("2026-12-30", nil, 0), base, "起動した後に予定が届いたら、合わせ直す")
        XCTAssertNotEqual(base, target("2026-12-31", "2026-12-30", 0))
        XCTAssertNotEqual(base, target("2026-12-30", "2026-12-31", 0))
        XCTAssertNotEqual(base, target("2026-12-30", "2026-12-30", 1))
    }
}
