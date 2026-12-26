import XCTest
import DeviceActivity
import FamilyControls
import ManagedSettings
@testable import TimeManager

final class ScheduledLockSettingsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testStatusTextForOvernightAndDatedLocks() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
        }
        var night = ScheduledLockFrame.makeNew()
        XCTAssertEqual(night.statusText(at: try at(26, 15), calendar: calendar), "22:00〜翌07:00にロックします")
        XCTAssertEqual(night.statusText(at: try at(26, 23), calendar: calendar), "07:00までロック中です")
        night.activeWeekdays = [.mon]
        XCTAssertNil(night.statusText(at: try at(26, 15), calendar: calendar), "対象の曜日でない日は出さない")

        var dated = ScheduledLockFrame.makeNew()
        dated.dateRange = ScheduledLockDateRange(start: try at(26, 15), end: try at(27, 9))
        XCTAssertEqual(dated.statusText(at: try at(26, 10), calendar: calendar), "15:00〜12月27日 09:00にロックします")
        XCTAssertEqual(dated.statusText(at: try at(26, 16), calendar: calendar), "12月27日 09:00までロック中です")
        XCTAssertNil(dated.statusText(at: try at(25, 16), calendar: calendar))
        XCTAssertNil(dated.statusText(at: try at(27, 9), calendar: calendar))
    }

    func testDefaultIsIndependentAndEmpty() {
        let settings = ScheduledLockSettings.default

        XCTAssertTrue(settings.active.isEmpty)
        XCTAssertTrue(settings.draft.isEmpty)
        XCTAssertEqual(settings.activeDateKey, "")
        XCTAssertEqual(settings.monitoringGeneration, 0)
    }

    func testMakeNewUsesApprovedDefaults() {
        let frame = ScheduledLockFrame.makeNew()

        XCTAssertTrue(frame.restrictedSelection.applicationTokens.isEmpty)
        XCTAssertTrue(frame.restrictedSelection.categoryTokens.isEmpty)
        XCTAssertEqual(frame.startTime, "22:00")
        XCTAssertEqual(frame.endTime, "07:00")
        XCTAssertEqual(frame.activeWeekdays, Set(Weekday.allCases))
    }

    func testScheduledLockTimeAcceptsOnlyStrictHHmm() {
        XCTAssertEqual(ScheduledLockTime(hhmm: "00:00")?.minutesFromMidnight, 0)
        XCTAssertEqual(ScheduledLockTime(hhmm: "23:59")?.hhmm, "23:59")
        XCTAssertNil(ScheduledLockTime(hhmm: "9:00"))
        XCTAssertNil(ScheduledLockTime(hhmm: "24:00"))
        XCTAssertNil(ScheduledLockTime(hhmm: "12:60"))
        XCTAssertNil(ScheduledLockTime(hhmm: "12-00"))
    }

    func testDurationSupportsSameDayAndOvernight() {
        XCTAssertEqual(duration("09:00", "09:15"), 15)
        XCTAssertEqual(duration("09:00", "09:14"), 14)
        XCTAssertEqual(duration("22:00", "07:00"), 540)
        XCTAssertEqual(duration("09:00", "09:00"), 0)
    }

    func testValidationReturnsApprovedErrorsAndAllowsFifteenMinutes() {
        XCTAssertEqual(
            scheduledLockValidationError(
                hasTargets: false,
                activeWeekdays: [.mon],
                startTime: "09:00",
                endTime: "10:00"
            ),
            .missingTargets
        )
        XCTAssertEqual(
            scheduledLockValidationError(
                hasTargets: true,
                activeWeekdays: [],
                startTime: "09:00",
                endTime: "10:00"
            ),
            .missingWeekdays
        )
        XCTAssertEqual(validation(start: "09:00", end: "09:00"), .invalidInterval)
        XCTAssertEqual(validation(start: "09:00", end: "09:14"), .invalidInterval)
        XCTAssertEqual(validation(start: "invalid", end: "10:00"), .invalidInterval)
        XCTAssertNil(validation(start: "09:00", end: "09:15"))
        XCTAssertNil(validation(start: "23:55", end: "00:10"))
    }

    func testSameDayIntervalIncludesStartAndExcludesEnd() {
        let frame = makeFrame(start: "09:00", end: "10:00", weekdays: [.mon])

        XCTAssertFalse(intervalState(for: frame, now: date(2026, 8, 31, 8, 59), calendar: calendar).isWithinInterval)
        XCTAssertTrue(intervalState(for: frame, now: date(2026, 8, 31, 9, 0), calendar: calendar).isWithinInterval)
        XCTAssertTrue(intervalState(for: frame, now: date(2026, 8, 31, 9, 59), calendar: calendar).isWithinInterval)
        XCTAssertFalse(intervalState(for: frame, now: date(2026, 8, 31, 10, 0), calendar: calendar).isWithinInterval)
    }

    func testDatedIntervalAcrossMidnightUsesAbsoluteTimeAndHalfOpenEndpoints() throws {
        var frame = makeFrame(start: "09:00", end: "10:00", weekdays: [])
        let range = ScheduledLockDateRange(
            start: date(2026, 8, 31, 23, 55),
            end: date(2026, 9, 1, 0, 10)
        )
        frame.dateRange = range
        var localCalendar = calendar
        localCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))

        XCTAssertTrue(range.hasValidDuration)
        XCTAssertFalse(shouldShield(frame: frame, now: range.start.addingTimeInterval(-1), calendar: localCalendar))
        XCTAssertTrue(shouldShield(frame: frame, now: range.start, calendar: localCalendar))
        XCTAssertTrue(shouldShield(frame: frame, now: range.end.addingTimeInterval(-1), calendar: localCalendar))
        XCTAssertFalse(shouldShield(frame: frame, now: range.end, calendar: localCalendar))

        for (duration, valid) in [(0.0, false), (899, false), (900, true), (604_800, true), (604_801, false)] {
            XCTAssertEqual(
                ScheduledLockDateRange(start: range.start, end: range.start.addingTimeInterval(duration))
                    .hasValidDuration,
                valid
            )
        }
    }

    func testLegacyFrameDecodesWithoutDateRangeAndDatedFrameRoundTrips() throws {
        var frame = makeFrame(start: "22:00", end: "07:00", weekdays: [.mon])
        let legacy = try JSONEncoder().encode(frame)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["id", "restrictedSelection", "startTime", "endTime", "activeWeekdays"])
        let decoded = try JSONDecoder().decode(ScheduledLockFrame.self, from: legacy)
        XCTAssertNil(decoded.dateRange)
        XCTAssertEqual(decoded, frame)

        let start = date(2026, 8, 31, 23, 55)
        frame.dateRange = ScheduledLockDateRange(start: start, end: start.addingTimeInterval(900))
        XCTAssertEqual(try JSONDecoder().decode(ScheduledLockFrame.self, from: JSONEncoder().encode(frame)), frame)
    }

    func testOvernightIntervalUsesLogicalStartWeekday() {
        let frame = makeFrame(start: "22:00", end: "07:00", weekdays: [.mon])
        let mondayNight = intervalState(
            for: frame,
            now: date(2026, 8, 31, 23, 30),
            calendar: calendar
        )
        let tuesdayMorning = intervalState(
            for: frame,
            now: date(2026, 9, 1, 1, 0),
            calendar: calendar
        )

        XCTAssertEqual(mondayNight.logicalStartWeekday, .mon)
        XCTAssertEqual(tuesdayMorning.logicalStartWeekday, .mon)
        XCTAssertTrue(shouldShield(frame: frame, now: date(2026, 9, 1, 1, 0), calendar: calendar))
        XCTAssertFalse(shouldShield(frame: frame, now: date(2026, 9, 1, 7, 0), calendar: calendar))
    }

    func testOvernightIntervalRejectsWrongStartWeekday() {
        let frame = makeFrame(start: "22:00", end: "07:00", weekdays: [.tue])

        XCTAssertFalse(shouldShield(frame: frame, now: date(2026, 9, 1, 1, 0), calendar: calendar))
        XCTAssertTrue(shouldShield(frame: frame, now: date(2026, 9, 1, 22, 0), calendar: calendar))
    }

    func testActivityAndStoreNamesRoundTripWithoutAcceptingFR22Prefix() {
        let id = UUID()
        let frame = makeFrame(id: id)

        XCTAssertEqual(frame.activityName.rawValue, "scheduledLockFrame_\(id.uuidString)")
        XCTAssertEqual(frame.storeName.rawValue, "scheduledLockFrame_\(id.uuidString)")
        XCTAssertEqual(ScheduledLockFrame.id(from: frame.activityName), id)
        XCTAssertNil(ScheduledLockFrame.id(from: DeviceActivityName("appLockFrame_\(id.uuidString)")))
    }

    func testStorageUsesSeparateKeyAndPreservesScreenTimeSettings() throws {
        let suiteName = "ScheduledLockSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let screenTimeSentinel = Data([0x01, 0x02, 0x03])
        defaults.set(screenTimeSentinel, forKey: "screenTimeSettings")
        let store = AppGroupScheduledLockSettingsStore(defaults: defaults)
        var settings = ScheduledLockSettings.default
        settings.activeDateKey = "2026-08-31"

        try store.save(settings)

        XCTAssertEqual(store.load(), settings)
        XCTAssertEqual(defaults.data(forKey: "screenTimeSettings"), screenTimeSentinel)
        XCTAssertNotNil(defaults.data(forKey: AppGroupScheduledLockSettingsStore.userDefaultsKey))
    }

    private func validation(start: String, end: String) -> ScheduledLockValidationError? {
        scheduledLockValidationError(
            hasTargets: true,
            activeWeekdays: [.mon],
            startTime: start,
            endTime: end
        )
    }

    private func duration(_ start: String, _ end: String) -> Int {
        durationMinutes(
            start: ScheduledLockTime(hhmm: start)!,
            end: ScheduledLockTime(hhmm: end)!
        )
    }

    private func makeFrame(
        id: UUID = UUID(),
        start: String = "09:00",
        end: String = "10:00",
        weekdays: Set<Weekday> = Set(Weekday.allCases)
    ) -> ScheduledLockFrame {
        ScheduledLockFrame(
            id: id,
            restrictedSelection: FamilyActivitySelection(),
            startTime: start,
            endTime: end,
            activeWeekdays: weekdays
        )
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int
    ) -> Date {
        calendar.date(
            from: DateComponents(
                timeZone: calendar.timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            )
        )!
    }
}
