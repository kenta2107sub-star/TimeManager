import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

final class RangeTimelineTests: XCTestCase {
    func testAdjacentShortIntervalsUseSeparateGroupsAndSharedMinimumMap() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        let values = [schedule("a", "09:00", "09:05"), schedule("b", "09:05", "09:10"), schedule("c", "09:10", "09:15"),
                      schedule("late", "22:30", "23:00"), schedule("last", "23:00", "23:59")]
        let segments = values.compactMap { ScheduleOccurrence(schedule: $0, startDate: day, calendar: cal) }
            .compactMap { ScheduleDaySegment(occurrence: $0, on: day, calendar: cal) }
        for controls in [false, true] {
            let map = ScheduleTimelineLayout.VerticalMap(segments, hasRecordControls: controls)
            let placements = ScheduleTimelineLayout.placements(segments, hasRecordControls: controls)
            XCTAssertTrue(placements.allSatisfy { $0.groupIDs.count == 1 && $0.lane == 0 })
            for placement in placements {
                XCTAssertGreaterThanOrEqual(placement.height, controls ? 56 : 44)
                XCTAssertEqual(placement.top, map.y(at: placement.segment.top / 1.5))
                XCTAssertEqual(placement.top + placement.height + 2, map.y(at: placement.segment.endMinute))
            }
            for (a, b) in zip(placements, placements.dropFirst()) { XCTAssertGreaterThanOrEqual(b.top - (a.top + a.height), 2) }
            for index in map.minutes.indices.dropFirst() {
                let minute = map.minutes[index]
                let baseline = map.positions[index - 1] + (minute - map.minutes[index - 1]) * 1.5
                let constraints = segments.filter { $0.endMinute == minute }.map { map.y(at: $0.top / 1.5) + (controls ? 56.0 : 44.0) + 2 }
                XCTAssertEqual(map.positions[index], max(baseline, constraints.max() ?? baseline))
            }
        }
    }

    func testNearbyTrueOverlapMarkersReserveSeparateHitAreas() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        let times = [("09:58", "09:59"), ("09:59", "10:00"), ("10:00", "10:01"), ("10:01", "10:02")]
        let segments = times.enumerated().flatMap { index, times in
            (0..<2).compactMap { ScheduleOccurrence(schedule: schedule("\(index)-\($0)", times.0, times.1), startDate: day, calendar: cal) }
        }.compactMap { ScheduleDaySegment(occurrence: $0, on: day, calendar: cal) }
        let map = ScheduleTimelineLayout.VerticalMap(segments)
        let placements = ScheduleTimelineLayout.placements(segments)
        let hours = (0...24).map { map.y(at: Double($0 * 60)) }
        let tops = ScheduleTimelineLayout.axisMarkerTops(placements, hourPositions: hours).values.sorted()
        XCTAssertEqual(tops.count, 4)
        XCTAssertTrue(placements.allSatisfy { $0.groupIDs.count == 2 && $0.laneCount == 2 })
        for (a, b) in zip(tops, tops.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 44) }
        for top in tops { XCTAssertTrue(zip(hours, hours.dropFirst()).contains { top >= $0 + 10 && top <= $1 - 54 }) }
    }

    func testEmptyTimelineMapKeepsNormalScaleAndControlsOnlyGrowProtectedBands() throws {
        let empty = ScheduleTimelineLayout.VerticalMap([])
        XCTAssertEqual(empty.y(at: 60), 90)
        XCTAssertEqual(empty.y(at: 1440), 2160)
        let cal = calendar()
        let day = date(calendar: cal)
        var value = schedule("reference", "09:00", "09:01")
        value.isProtectedTime = false
        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: value, startDate: day, calendar: cal))
        let segment = try XCTUnwrap(ScheduleDaySegment(occurrence: occurrence, on: day, calendar: cal))
        XCTAssertEqual(ScheduleTimelineLayout.placements([segment], hasRecordControls: true).first?.height, 44)
    }

    func testCurrentTimeUsesLocalDayAndSharedMapEvenWithNoSchedules() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        let previous = try XCTUnwrap(cal.date(byAdding: .day, value: -1, to: day))
        let next = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: day))
        let now = try XCTUnwrap(cal.date(bySettingHour: 9, minute: 1, second: 59, of: day))
        let minute = try XCTUnwrap(ScheduleTiming.currentMinute(on: day, at: now, calendar: cal))

        XCTAssertEqual(minute, 541)
        XCTAssertEqual(ScheduleTiming.currentMinute(on: day, at: now.addingTimeInterval(1), calendar: cal), 542)
        XCTAssertNil(ScheduleTiming.currentMinute(on: previous, at: now, calendar: cal))
        XCTAssertNil(ScheduleTiming.currentMinute(on: next, at: now, calendar: cal))
        XCTAssertNil(ScheduleTiming.currentMinute(on: day, at: next, calendar: cal))
        XCTAssertEqual(ScheduleTiming.currentMinute(on: next, at: next, calendar: cal), 0)
        XCTAssertEqual(ScheduleTimelineLayout.VerticalMap([]).y(at: Double(minute)), 811.5)
        XCTAssertEqual(ScheduleTimelineLayout.initialScrollHour(firstSegment: nil, currentMinute: minute), 8)
        XCTAssertEqual(ScheduleTimelineLayout.initialScrollHour(firstSegment: nil, currentMinute: nil), 0)
        XCTAssertEqual(ScheduleTimelineLayout.initialScrollHour(firstSegment: nil, currentMinute: 1439), 22)

        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("short", "09:00", "09:02"), startDate: day, calendar: cal))
        let segment = try XCTUnwrap(ScheduleDaySegment(occurrence: occurrence, on: day, calendar: cal))
        XCTAssertEqual(ScheduleTimelineLayout.VerticalMap([segment]).y(at: Double(minute)), 833)
        XCTAssertEqual(ScheduleTimelineLayout.initialScrollHour(firstSegment: segment, currentMinute: 1439), 22)
        XCTAssertEqual(ScheduleTimelineLayout.initialScrollHour(firstSegment: segment, currentMinute: nil), 8)
    }

    func testShortPrivateDatesAlwaysKeepRangeAndBothCrossYearEndpoints() {
        XCTAssertEqual(PrivateEvent(id: "a", title: "a", date: "2026-11-01").shortDateRangeText, "11/1")
        XCTAssertEqual(PrivateEvent(id: "a", title: "a", date: "2026-11-01", endDate: "2026-11-02").shortDateRangeText, "11/1~11/2")
        XCTAssertEqual(PrivateEvent(id: "a", title: "a", date: "2026-12-31", endDate: "2027-01-02").shortDateRangeText, "2026/12/31~2027/1/2")
    }

    func testMonthMovementClampsSelectedDayAndSwipeThresholds() throws {
        let cal = calendar()
        let january = date(2026, 1, 31, calendar: cal)
        XCTAssertEqual(SchedulePageNavigation.movingMonth(from: january, by: 1, calendar: cal), date(2026, 2, 28, calendar: cal))
        XCTAssertEqual(SchedulePageNavigation.movingMonth(from: date(2028, 1, 31, calendar: cal), by: 1, calendar: cal), date(2028, 2, 29, calendar: cal))
        XCTAssertEqual(SchedulePageNavigation.movingMonth(from: date(2026, 3, 31, calendar: cal), by: -1, calendar: cal), date(2026, 2, 28, calendar: cal))
        XCTAssertEqual(SchedulePageNavigation.movingMonth(from: date(2026, 12, 30, calendar: cal), by: 1, calendar: cal), date(2027, 1, 30, calendar: cal))
        XCTAssertEqual(SchedulePageNavigation.swipeOffset(x: -40, y: 0), 1)
        XCTAssertEqual(SchedulePageNavigation.swipeOffset(x: 60, y: 40), -1)
        XCTAssertNil(SchedulePageNavigation.swipeOffset(x: 39.9, y: 0))
        XCTAssertNil(SchedulePageNavigation.swipeOffset(x: -60, y: 40.1))
        XCTAssertNil(SchedulePageNavigation.swipeOffset(x: 0, y: 100))
    }
    private func calendar(_ zone: String = "Asia/Tokyo") -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: zone)!
        return value
    }
    private func date(_ year: Int = 2026, _ month: Int = 10, _ day: Int = 28, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
    private func schedule(_ id: String, _ start: String, _ end: String) -> Schedule {
        Schedule(id: id, title: id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "c", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [5])
    }

    func testOverlapRowsResolveLatestValuesAndTimelineOrder() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        func segment(_ value: Schedule) throws -> ScheduleDaySegment {
            let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: value, startDate: day, calendar: cal))
            return try XCTUnwrap(ScheduleDaySegment(occurrence: occurrence, on: day, calendar: cal))
        }
        var edited = schedule("a", "09:00", "10:00")
        let other = try segment(schedule("b", "09:15", "10:15"))
        let original = ScheduleTimelineLayout.placements([try segment(edited), other])
        let group = ScheduleTimelineLayout.OverlapGroup(placements: original)
        edited.title = "変更した予定"
        edited.startTime = "11:30"
        edited.endTime = "12:45"
        edited.isProtectedTime = false
        edited.categoryId = "updated-category"
        let updated = try segment(edited)
        let latest = ScheduleTimelineLayout.placements([updated, other])
        let rows = group.placements(from: latest)
        XCTAssertEqual(rows.map(\.id), [other.id, updated.id])
        let resolved = try XCTUnwrap(rows.first { $0.id == updated.id })
        XCTAssertEqual(resolved.segment.occurrence, updated.occurrence)
        XCTAssertEqual(resolved.segment.occurrence.schedule.title, "変更した予定")
        XCTAssertEqual(resolved.segment.occurrence.schedule.startTime, "11:30")
        XCTAssertEqual(resolved.segment.occurrence.schedule.endTime, "12:45")
        XCTAssertFalse(resolved.segment.occurrence.schedule.isProtectedTime)
        XCTAssertEqual(resolved.segment.occurrence.schedule.categoryId, "updated-category")
        XCTAssertEqual(resolved.segment.occurrence.startDateKey, "2026-10-28")
        XCTAssertEqual(group.id, original.first?.id)
    }

    func testOverlapRowsRemoveDeletedMembersIncludingFirstAndAll() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        let segments = [schedule("a", "09:00", "10:00"), schedule("b", "09:15", "10:15"), schedule("c", "09:30", "10:30")]
            .compactMap { ScheduleOccurrence(schedule: $0, startDate: day, calendar: cal) }
            .compactMap { ScheduleDaySegment(occurrence: $0, on: day, calendar: cal) }
        let original = ScheduleTimelineLayout.placements(segments)
        let group = ScheduleTimelineLayout.OverlapGroup(placements: original)
        let withoutFirst = ScheduleTimelineLayout.placements(Array(segments.dropFirst()))
        XCTAssertEqual(group.placements(from: withoutFirst).map(\.id), Array(original.dropFirst()).map(\.id))
        XCTAssertEqual(group.id, original.first?.id)
        let withoutMiddle = ScheduleTimelineLayout.placements([segments[0], segments[2]])
        XCTAssertEqual(group.placements(from: withoutMiddle).map(\.id), [segments[0].id, segments[2].id])
        XCTAssertTrue(group.placements(from: []).isEmpty)
        let unrelated = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("new", "09:00", "10:00"), startDate: day, calendar: cal))
        let newSegment = try XCTUnwrap(ScheduleDaySegment(occurrence: unrelated, on: day, calendar: cal))
        XCTAssertEqual(group.placements(from: ScheduleTimelineLayout.placements(segments + [newSegment])).map(\.id), original.map(\.id))
    }

    func testOverlapRowsExcludeMovedDaysAndKeepOriginOccurrenceIdentity() throws {
        let cal = calendar()
        let day = date(calendar: cal)
        let previous = cal.date(byAdding: .day, value: -1, to: day)!
        let next = cal.date(byAdding: .day, value: 1, to: day)!
        var overnight = schedule("same-schedule", "23:00", "02:00")
        let previousOccurrence = try XCTUnwrap(ScheduleOccurrence(schedule: overnight, startDate: previous, calendar: cal))
        let todayOccurrence = try XCTUnwrap(ScheduleOccurrence(schedule: overnight, startDate: day, calendar: cal))
        let previousSegment = try XCTUnwrap(ScheduleDaySegment(occurrence: previousOccurrence, on: day, calendar: cal))
        let todaySegment = try XCTUnwrap(ScheduleDaySegment(occurrence: todayOccurrence, on: day, calendar: cal))
        let group = ScheduleTimelineLayout.OverlapGroup(placements: ScheduleTimelineLayout.placements([previousSegment]))
        let rows = group.placements(from: ScheduleTimelineLayout.placements([todaySegment, previousSegment]))
        XCTAssertEqual(rows.map { $0.segment.occurrence.id }, [previousOccurrence.id])
        XCTAssertEqual(rows.first?.segment.occurrence.startDateKey, "2026-10-27")
        XCTAssertTrue(group.placements(from: ScheduleTimelineLayout.placements([todaySegment])).isEmpty)
        overnight.startTime = "20:00"
        overnight.endTime = "21:00"
        let moved = try XCTUnwrap(ScheduleOccurrence(schedule: overnight, startDate: previous, calendar: cal))
        XCTAssertNil(ScheduleDaySegment(occurrence: moved, on: day, calendar: cal))
        XCTAssertTrue(group.placements(from: ScheduleTimelineLayout.placements([todaySegment])).isEmpty)
        let otherDisplayDay = try XCTUnwrap(ScheduleDaySegment(occurrence: todayOccurrence, on: next, calendar: cal))
        let todayGroup = ScheduleTimelineLayout.OverlapGroup(placements: ScheduleTimelineLayout.placements([todaySegment]))
        XCTAssertTrue(todayGroup.placements(from: ScheduleTimelineLayout.placements([otherDisplayDay])).isEmpty)
    }

    func testStrictTimesAndEqualRejection() {
        for invalid in ["9:00", "24:00", "23:60", "09:0 ", " 9:00", "ab:cd", "０９:００"] {
            XCTAssertNil(ScheduleTiming.minutes(invalid), invalid)
        }
        XCTAssertEqual(ScheduleTiming.minutes("00:00"), 0)
        XCTAssertEqual(ScheduleTiming.minutes("23:59"), 1439)
        XCTAssertNil(ScheduleTiming.interval(startDate: Date(), startTime: "09:00", endTime: "09:00"))
    }

    func testSameDayAndOvernightAcrossCalendarBoundaries() throws {
        let cal = calendar()
        for (year, month, day, nextKey) in [(2026, 12, 31, "2027-01-01"), (2028, 2, 28, "2028-02-29"), (2028, 2, 29, "2028-03-01")] {
            let origin = date(year, month, day, calendar: cal)
            let overnight = try XCTUnwrap(ScheduleTiming.interval(startDate: origin, startTime: "23:00", endTime: "02:00", calendar: cal))
            XCTAssertEqual(ScheduleTiming.dateKey(overnight.end, calendar: cal), nextKey)
            XCTAssertEqual(overnight.duration, 3 * 3600)
            let sameDay = try XCTUnwrap(ScheduleTiming.interval(startDate: origin, startTime: "09:00", endTime: "09:30", calendar: cal))
            XCTAssertEqual(sameDay.duration, 1800)
        }
    }

    func testInjectedCalendarControlsOriginKeysAndTimelineTop() throws {
        var nonGregorian = Calendar(identifier: .buddhist)
        nonGregorian.timeZone = .current
        XCTAssertEqual(ScheduleTiming.dateKey(Date(), calendar: nonGregorian), Date().dateKey)
        for zone in ["UTC", "Asia/Tokyo"] {
            let cal = calendar(zone)
            let origin = date(2026, 12, 31, calendar: cal)
            let next = cal.date(byAdding: .day, value: 1, to: origin)!
            let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("overnight", "23:00", "02:00"), startDate: origin, calendar: cal))
            XCTAssertEqual(occurrence.startDateKey, "2026-12-31")
            let first = try XCTUnwrap(ScheduleDaySegment(occurrence: occurrence, on: origin, calendar: cal))
            let second = try XCTUnwrap(ScheduleDaySegment(occurrence: occurrence, on: next, calendar: cal))
            XCTAssertEqual(first.top, 23 * 90)
            XCTAssertEqual(first.height, 90)
            XCTAssertEqual(second.top, 0)
            XCTAssertEqual(second.height, 180)
            XCTAssertEqual(second.displayDateKey, "2027-01-01")
            XCTAssertEqual(second.occurrence.startDateKey, "2026-12-31")
        }
    }

    func testMidnightHasNoNextDayGhost() throws {
        let cal = calendar()
        let origin = date(calendar: cal)
        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("midnight", "23:00", "00:00"), startDate: origin, calendar: cal))
        XCTAssertNotNil(ScheduleDaySegment(occurrence: occurrence, on: origin, calendar: cal))
        XCTAssertNil(ScheduleDaySegment(occurrence: occurrence, on: cal.date(byAdding: .day, value: 1, to: origin)!, calendar: cal))
    }

    func testTimelineUsesRealHeightsMinimumHitAreaAndGroupLaneReuse() throws {
        let cal = calendar()
        let origin = date(calendar: cal)
        let values = [schedule("a", "09:00", "09:01"), schedule("b", "09:02", "09:03"), schedule("c", "09:32", "10:02"), schedule("d", "12:00", "14:00")]
        let segments = values.compactMap { ScheduleOccurrence(schedule: $0, startDate: origin, calendar: cal) }.compactMap { ScheduleDaySegment(occurrence: $0, on: origin, calendar: cal) }
        let placements = ScheduleTimelineLayout.placements(segments.reversed())
        XCTAssertEqual(placements.map(\.lane), [0, 0, 0, 0])
        XCTAssertEqual(placements.map(\.laneCount), [1, 1, 1, 1])
        XCTAssertEqual(placements.map { $0.segment.height }, [44, 44, 45, 180])
        XCTAssertEqual(placements.map(\.id), ScheduleTimelineLayout.placements(segments).map(\.id))
    }

    func testOvernightRecordDelayKeepsBothExistingModes() throws {
        let cal = calendar()
        let origin = date(calendar: cal)
        let interval = try XCTUnwrap(ScheduleTiming.interval(startDate: origin, startTime: "23:00", endTime: "02:00", calendar: cal))
        let record = Record(scheduleId: "night", date: "2026-10-28", status: .done, actualStartAt: interval.start.addingTimeInterval(-300), actualEndAt: interval.end.addingTimeInterval(600))
        XCTAssertEqual(record.delayMinutes(scheduleStartTime: "23:00", scheduleEndTime: "02:00", calendar: cal, on: origin, mode: .endTimeOnly), 10)
        XCTAssertEqual(record.delayMinutes(scheduleStartTime: "23:00", scheduleEndTime: "02:00", calendar: cal, on: origin, mode: .startAndEnd), 5)
        var inProgress = record
        inProgress.status = .inProgress
        XCTAssertNil(inProgress.delayMinutes(scheduleStartTime: "23:00", scheduleEndTime: "02:00", calendar: cal, on: origin, mode: .endTimeOnly))
    }

    func testPrivateLegacyDecodeAndRangeRoundTrip() throws {
        let old = try JSONDecoder().decode(PrivateEvent.self, from: Data("{\"id\":\"old\",\"title\":\"old\",\"date\":\"2026-12-31\"}".utf8))
        XCTAssertEqual(old.effectiveEndDate, "2026-12-31")
        XCTAssertEqual(old.effectiveColorHex, "#6C496F")
        XCTAssertFalse(old.contains("2027-01-01"))
        var ranged = old
        ranged.endDate = "2027-01-02"
        ranged.colorHex = "#123456"
        XCTAssertTrue(ranged.contains("2027-01-01"))
        XCTAssertTrue(ranged.contains("2027-01-02"))
        XCTAssertFalse(ranged.contains("2027-01-03"))
        let roundTrip = try JSONDecoder().decode(PrivateEvent.self, from: JSONEncoder().encode(ranged))
        XCTAssertEqual(roundTrip, ranged)
    }

    func testPrivateDateAndColorValidation() {
        for value in ["2028-02-29", "2026-12-31"] { XCTAssertTrue(PrivateEvent.isValidDate(value)) }
        for value in ["2026-02-29", "2028-02-30", "2026-2-01", "2026-13-01"] { XCTAssertFalse(PrivateEvent.isValidDate(value), value) }
        for value in ["#000000", "#FFFFFF", "#ab12ef"] { XCTAssertTrue(PrivateEvent.isValidColorHex(value)) }
        for value in ["#1234", "#12345678", "FFFFFF", "#GG0000", "#123456\n"] { XCTAssertFalse(PrivateEvent.isValidColorHex(value), value) }
    }

    func testMonthBandStableOrderReuseAndOverflow() throws {
        let first = Date.mockDateFormatter.date(from: "2026-12-28")!
        let days = (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: first)! }
        let events = [
            PrivateEvent(id: "long", title: "long", date: "2026-12-28", endDate: "2027-01-02"),
            PrivateEvent(id: "one", title: "one", date: "2026-12-28"),
            PrivateEvent(id: "two", title: "two", date: "2026-12-28"),
            PrivateEvent(id: "three", title: "three", date: "2026-12-28"),
            PrivateEvent(id: "reuse", title: "reuse", date: "2026-12-29")
        ]
        let bands = PrivateEventWeekLayout.bands(events: events.reversed(), days: days)
        XCTAssertEqual(bands.map(\.id), ["long", "one", "three", "two", "reuse"])
        XCTAssertEqual(bands.map(\.lane), [0, 1, 2, 3, 1])
        XCTAssertEqual(bands.first?.endColumn, 5)
        XCTAssertEqual(bands.filter { $0.lane >= 3 && $0.startColumn <= 0 && $0.endColumn >= 0 }.count, 1)
    }

    func testColorContrastAlwaysChoosesAtLeastFourPointFive() {
        for red in stride(from: 0, through: 255, by: 17) {
            for green in stride(from: 0, through: 255, by: 17) {
                for blue in stride(from: 0, through: 255, by: 17) {
                    let ratios = EventColorContrast.ratios(onHex: String(format: "#%02X%02X%02X", red, green, blue))
                    XCTAssertGreaterThanOrEqual(max(ratios.black, ratios.white), 4.5)
                }
            }
        }
    }

    func testWidgetRestoresOvernightIntervalWithoutChangingStoredSchema() throws {
        let entry = WidgetScheduleEntry(scheduleId: "night", dateKey: "2026-12-31", startTime: "23:00", endTime: "02:00", title: "night", isProtectedTime: true, recordStatus: .inProgress)
        let interval = try XCTUnwrap(entry.interval)
        XCTAssertEqual(interval.duration, 3 * 3600)
        XCTAssertEqual(interval.end.dateKey, "2027-01-01")
        let dictionary = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        XCTAssertNil(dictionary["segment"])
        XCTAssertEqual(dictionary["dateKey"] as? String, "2026-12-31")
    }
}
