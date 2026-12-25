import XCTest
@testable import TimeManager

final class CompactStopwatchTests: XCTestCase {
    private func schedule(_ id: String, start: String = "09:00", end: String = "10:00") -> Schedule {
        Schedule(id: id, title: id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [],
                 categoryId: "c", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
    }
    private func day(_ key: String) -> Date { Date.mockDateFormatter.date(from: key)! }

    func testSelectionKeepsTargetThroughTickTabDayAndNonselectedRemoval() {
        var selection = RunningRecordSelection()
        selection.update(["a", "b", "c"])
        XCTAssertEqual(selection.id, "a")
        selection.select("b")
        for _ in 0..<3 { selection.update(["a", "b", "c"]) }
        XCTAssertEqual(selection.id, "b")
        selection.update(["b", "c"])
        XCTAssertEqual(selection.id, "b")
        selection.select("unknown")
        XCTAssertEqual(selection.id, "b")
    }

    func testSelectedRemovalUsesSameIndexThenPreviousThenHides() {
        for (selected, expected) in [("a", "b"), ("b", "c"), ("c", "b")] {
            var selection = RunningRecordSelection()
            selection.update(["a", "b", "c"])
            selection.select(selected)
            selection.update(["a", "b", "c"].filter { $0 != selected })
            XCTAssertEqual(selection.id, expected)
        }
        var selection = RunningRecordSelection()
        selection.update(["a"])
        selection.update([])
        XCTAssertNil(selection.id)
        selection.update(["new"])
        XCTAssertEqual(selection.id, "new")
    }

    func testSuccessfulStartAndRestartCanSelectOnlyAnExistingTarget() {
        var selection = RunningRecordSelection()
        selection.update(["a", "b"])
        selection.select("new")
        XCTAssertEqual(selection.id, "a")
        selection.update(["a", "b", "new"])
        selection.select("new")
        XCTAssertEqual(selection.id, "new")
        selection.select("b")
        selection.update(["a", "b", "new"])
        XCTAssertEqual(selection.id, "b")
    }

    func testRunningTargetsComeFromRecordOriginsAndSkipMissingSchedules() {
        let a = schedule("a", start: "23:00", end: "02:00")
        let b = schedule("b")
        let records = [Record(scheduleId: "b", date: "2026-10-31", status: .inProgress),
                       Record(scheduleId: "a", date: "2026-10-29", status: .inProgress),
                       Record(scheduleId: "deleted", date: "2026-10-30", status: .inProgress),
                       Record(scheduleId: "done", date: "2026-10-31", status: .done)]
        var queried: [String] = []
        let targets = RunningRecordOccurrences.resolve(records: records) { origin in
            queried.append(origin.dateKey)
            return origin.dateKey == "2026-10-29" ? [a] : [b]
        }
        XCTAssertEqual(targets.map(\.id), ["a_2026-10-29", "b_2026-10-31"])
        XCTAssertEqual(Set(queried), Set(["2026-10-29", "2026-10-30", "2026-10-31"]))
        XCTAssertEqual(records.count, 4)
        XCTAssertEqual(targets.first?.interval.end.dateKey, "2026-10-30")
        XCTAssertEqual(RunningRecordOccurrences.resolve(records: records.reversed()) { _ in [a, b] }.map(\.id), targets.map(\.id))
    }

    func testStartTodayAndStopCancelOriginalKeyHaveDifferentGuards() throws {
        let origin = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("a"), startDate: day("2026-10-29")))
        let record = Record(scheduleId: "a", date: "2026-10-29", status: .inProgress)
        XCTAssertFalse(RecordOperationPolicy.allows(.inProgress, occurrence: origin, record: record, isDisplayingToday: false, isMemoryOnly: false))
        XCTAssertTrue(RecordOperationPolicy.allows(.inProgress, occurrence: origin, record: record, isDisplayingToday: true, isMemoryOnly: false))
        for operation in [RecordStatus.done, .notStarted] {
            XCTAssertTrue(RecordOperationPolicy.allows(operation, occurrence: origin, record: record, isDisplayingToday: false, isMemoryOnly: false))
            for invalid in [nil, Record(scheduleId: "a", date: "2026-10-30", status: .inProgress),
                            Record(scheduleId: "other", date: "2026-10-29", status: .inProgress),
                            Record(scheduleId: "a", date: "2026-10-29", status: .done)] {
                XCTAssertFalse(RecordOperationPolicy.allows(operation, occurrence: origin, record: invalid, isDisplayingToday: true, isMemoryOnly: false))
            }
        }
    }

    func testEveryOperationKeepsMemoryAndProtectionGuards() throws {
        let protected = schedule("a")
        var unprotected = protected
        unprotected.isProtectedTime = false
        let record = Record(scheduleId: "a", date: "2026-10-31", status: .inProgress)
        for operation in [RecordStatus.inProgress, .done, .notStarted] {
            for value in [protected, unprotected] {
                let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: value, startDate: day("2026-10-31")))
                XCTAssertFalse(RecordOperationPolicy.allows(operation, occurrence: occurrence, record: record, isDisplayingToday: true, isMemoryOnly: true))
                if !value.isProtectedTime {
                    // 計測中に「約束の時間」を外しても、停止と取消はできる
                    XCTAssertEqual(RecordOperationPolicy.allows(operation, occurrence: occurrence, record: record, isDisplayingToday: true, isMemoryOnly: false),
                                   operation != .inProgress)
                }
            }
        }
    }

    func testOverlapHasAllMembersAndOffsetsCapInsideAvailableWidth() {
        let origin = day("2026-10-31")
        let segments = (0..<6).compactMap { ScheduleOccurrence(schedule: schedule("\($0)"), startDate: origin) }
            .compactMap { ScheduleDaySegment(occurrence: $0, on: origin) }
        let placements = ScheduleTimelineLayout.placements(segments.reversed(), hasRecordControls: true)
        XCTAssertEqual(placements.map(\.horizontalOffset), [0, 16, 32, 48, 48, 48])
        for placement in placements {
            XCTAssertEqual(Set(placement.groupIDs), Set(segments.map(\.id)))
            for width in [248.0, 303, 356] {
                let bandWidth = width - 48 - placement.horizontalOffset
                XCTAssertTrue(bandWidth > 0)
                XCTAssertEqual(48 + placement.horizontalOffset + bandWidth, width)
            }
        }
    }

    func testShortControlBandsUseRealIntervalsAndMinimumHeights() {
        let origin = day("2026-10-31")
        let values = [schedule("a", start: "09:00", end: "09:01"),
                      schedule("b", start: "09:30", end: "09:31"),
                      schedule("c", start: "10:08", end: "10:09")]
        let segments = values.compactMap { ScheduleOccurrence(schedule: $0, startDate: origin) }
            .compactMap { ScheduleDaySegment(occurrence: $0, on: origin) }
        let home = ScheduleTimelineLayout.placements(segments, hasRecordControls: true)
        let calendar = ScheduleTimelineLayout.placements(segments)
        XCTAssertEqual(home.map(\.height), [56, 56, 56])
        XCTAssertEqual(home.map(\.lane), [0, 0, 0])
        XCTAssertEqual(home.map { $0.groupIDs.count }, [1, 1, 1])
        XCTAssertEqual(calendar.map(\.height), [44, 44, 44])
        XCTAssertEqual(calendar.map { $0.groupIDs.count }, [1, 1, 1])
    }

    func testAxisMarksMatchExactAndHalfHourWithoutChangingOriginSegments() throws {
        XCTAssertEqual(ScheduleTimelineLayout.axisMarkerTop(9 * 90), 9 * 90 + 10)
        XCTAssertEqual(ScheduleTimelineLayout.axisMarkerTop(22.5 * 90) + 22, 22.5 * 90)
        let origin = day("2026-10-30")
        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("night", start: "23:00", end: "00:00"), startDate: origin))
        XCTAssertNil(ScheduleDaySegment(occurrence: occurrence, on: day("2026-10-31")))
        XCTAssertEqual(occurrence.startDateKey, "2026-10-30")
    }
}
