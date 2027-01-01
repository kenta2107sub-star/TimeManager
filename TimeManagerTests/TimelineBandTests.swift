import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 重なる予定のうち、名前を出す回と、時間軸の高さ（詳細設計16-2）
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

    /// 中だけが動くスクロールはないので、24:00の行も、下にずれた「重なりN件」も、高さに入れる
    func testTheWholeDayFitsInTheHeight() {
        let values = segments([("夜", "23:00", "23:59", true), ("寝る", "23:30", "23:59", true)])
        let end = ScheduleTimelineLayout.VerticalMap(values).y(at: 1440)
        XCTAssertGreaterThanOrEqual(end, 2160)
        XCTAssertEqual(ScheduleTimelineLayout.contentHeight(endOfDay: end, markerTops: []), end + 44)
        XCTAssertEqual(ScheduleTimelineLayout.contentHeight(endOfDay: end, markerTops: [100, end + 20]), end + 64)
        for placement in ScheduleTimelineLayout.placements(values) {
            XCTAssertLessThanOrEqual(placement.top + placement.height, end)
        }
    }

    /// 5件以上が同時に重なっても、すべての回の色の線が別の位置に出る
    func testManyOverlapsKeepEveryColorLineVisible() {
        let result = bands((0..<7).map { ("予定\($0)", String(format: "09:%02d", $0), "12:00", true) })
        let offsets = Set(result.values.map(\.horizontalOffset))
        XCTAssertEqual(offsets.count, 7)
        XCTAssertLessThanOrEqual(offsets.max() ?? 0, 48)
    }
}
