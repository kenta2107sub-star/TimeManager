import XCTest
import DeviceActivity
import FamilyControls
@testable import TimeManager

@MainActor
final class ScheduledLockServiceTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testAddRegistersAndImmediatelyUpdatesActiveDraftAndShield() async {
        let now = date(2026, 8, 31, 22, 30)
        let store = MockSettingsStore(.default)
        let center = MockActivityCenter()
        let shield = MockShieldController()
        let service = makeService(store: store, center: center, shield: shield, now: now)
        let frame = makeFrame(start: "22:00", end: "23:00", weekdays: [.mon])

        let succeeded = await service.add(frame)

        XCTAssertTrue(succeeded)
        XCTAssertEqual(service.settings.active, [frame])
        XCTAssertEqual(service.settings.draft, [frame])
        XCTAssertEqual(service.settings.monitoringGeneration, 1)
        XCTAssertEqual(center.startCalls.map(\.name), [frame.activityName])
        XCTAssertEqual(shield.appliedIDs, [frame.id])
        XCTAssertNil(service.registrationError)
    }

    func testEditAndDeleteChangeOnlyDraftUntilNextDay() throws {
        let original = makeFrame()
        var initial = ScheduledLockSettings.default
        initial.active = [original]
        initial.draft = [original]
        initial.activeDateKey = "2026-08-31"
        let store = MockSettingsStore(initial)
        let service = makeService(store: store, now: date(2026, 8, 31, 12, 0))
        var edited = original
        edited.startTime = "10:00"
        edited.endTime = "11:00"

        try service.updateDraft(edited)

        XCTAssertEqual(service.settings.active, [original])
        XCTAssertEqual(service.settings.draft, [edited])

        try service.deleteDraft(id: original.id)

        XCTAssertEqual(service.settings.active, [original])
        XCTAssertTrue(service.settings.draft.isEmpty)
    }

    func testNextDayPromotesDraftAndReconcilesRemovedAndAddedActivities() async {
        let oldFrame = makeFrame()
        let newFrame = makeFrame(start: "12:00", end: "13:00")
        var initial = ScheduledLockSettings.default
        initial.active = [oldFrame]
        initial.draft = [newFrame]
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [oldFrame.activityName])
        let shield = MockShieldController()
        let service = makeService(
            store: store,
            center: center,
            shield: shield,
            now: date(2026, 8, 31, 12, 30)
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(service.settings.active, [newFrame])
        XCTAssertEqual(service.settings.draft, [newFrame])
        XCTAssertEqual(service.settings.activeDateKey, "2026-08-31")
        XCTAssertEqual(center.stoppedCalls, [[oldFrame.activityName]])
        XCTAssertEqual(center.startCalls.map(\.name), [newFrame.activityName])
        XCTAssertTrue(shield.clearedIDs.contains(oldFrame.id))
        XCTAssertTrue(shield.appliedIDs.contains(newFrame.id))
    }

    func testSameDayMatchingConfigurationDoesNotReregister() async {
        let frame = makeFrame(start: "09:00", end: "10:00", weekdays: [.mon])
        var initial = ScheduledLockSettings.default
        initial.active = [frame]
        initial.draft = [frame]
        initial.activeDateKey = "2026-08-31"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [frame.activityName])
        let shield = MockShieldController()
        let service = makeService(
            store: store,
            center: center,
            shield: shield,
            now: date(2026, 8, 31, 9, 30)
        )

        await service.reconcileOnForeground()

        XCTAssertTrue(center.startCalls.isEmpty)
        XCTAssertTrue(center.stoppedCalls.isEmpty)
        XCTAssertEqual(shield.appliedIDs, [frame.id])
        XCTAssertEqual(service.settings.monitoringGeneration, 0)
    }

    func testTimeZoneChangeReregistersEveryActiveFrame() async {
        let frame = makeFrame()
        var initial = ScheduledLockSettings.default
        initial.active = [frame]
        initial.draft = [frame]
        initial.activeDateKey = "2026-08-31"
        initial.registeredTimeZoneIdentifier = "Asia/Tokyo"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [frame.activityName])
        let service = makeService(
            store: store,
            center: center,
            now: date(2026, 8, 31, 12, 0),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(center.startCalls.map(\.name), [frame.activityName])
        XCTAssertEqual(service.settings.registeredTimeZoneIdentifier, "GMT")
        XCTAssertEqual(service.settings.monitoringGeneration, 1)
    }

    func testRegistrationErrorsAreMappedWithoutPublishingCandidate() async {
        let cases: [(Error, ScheduledLockRegistrationError)] = [
            (DeviceActivityCenter.MonitoringError.excessiveActivities, .maximumActivities),
            (DeviceActivityCenter.MonitoringError.intervalTooShort, .invalidInterval),
            (DeviceActivityCenter.MonitoringError.unauthorized, .authorizationRequired),
            (MockScheduledLockError.failed, .registrationFailed)
        ]

        for (thrownError, expectedError) in cases {
            let store = MockSettingsStore(.default)
            let center = MockActivityCenter()
            center.nextError = thrownError
            let shield = MockShieldController()
            let service = makeService(store: store, center: center, shield: shield)
            let frame = makeFrame()

            let succeeded = await service.add(frame)

            XCTAssertFalse(succeeded)
            XCTAssertEqual(service.registrationError, expectedError)
            XCTAssertTrue(service.settings.active.isEmpty)
            XCTAssertTrue(service.settings.draft.isEmpty)
            XCTAssertTrue(center.stoppedCalls.contains([frame.activityName]))
            XCTAssertTrue(shield.clearedIDs.contains(frame.id))
        }
    }

    func testInvalidTimeIsRejectedBeforeMonitoring() async {
        let store = MockSettingsStore(.default)
        let center = MockActivityCenter()
        let service = makeService(store: store, center: center) { frame in
            scheduledLockValidationError(
                hasTargets: true,
                activeWeekdays: frame.activeWeekdays,
                startTime: frame.startTime,
                endTime: frame.endTime
            )
        }
        let frame = makeFrame(start: "09:00", end: "09:00")

        let succeeded = await service.add(frame)

        XCTAssertFalse(succeeded)
        XCTAssertEqual(service.validationError, .invalidInterval)
        XCTAssertNil(service.registrationError)
        XCTAssertTrue(center.startCalls.isEmpty)
    }

    func testEleventhFrameIsRejectedAsERR23BeforeMonitoring() async {
        let frames = (0..<ScheduledLockFrame.maximumCount).map { index in
            makeFrame(start: String(format: "%02d:00", index), end: String(format: "%02d:30", index))
        }
        var initial = ScheduledLockSettings.default
        initial.active = frames
        initial.draft = frames
        initial.activeDateKey = "2026-08-31"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: frames.map(\.activityName))
        let service = makeService(store: store, center: center)

        let succeeded = await service.add(makeFrame(start: "12:00", end: "13:00"))

        XCTAssertFalse(succeeded)
        XCTAssertEqual(service.validationError, .maximumFrames)
        XCTAssertNil(service.registrationError)
        XCTAssertTrue(center.startCalls.isEmpty)
        XCTAssertEqual(service.settings.active.count, ScheduledLockFrame.maximumCount)
    }

    func testPendingDeletionDoesNotPermitEleventhActiveFrame() async throws {
        let frames = (0..<ScheduledLockFrame.maximumCount).map { index in
            makeFrame(start: String(format: "%02d:00", index), end: String(format: "%02d:30", index))
        }
        var initial = ScheduledLockSettings.default
        initial.active = frames
        initial.draft = frames
        initial.activeDateKey = "2026-08-31"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: frames.map(\.activityName))
        let service = makeService(store: store, center: center)
        try service.deleteDraft(id: frames[0].id)

        let succeeded = await service.add(makeFrame(start: "12:00", end: "13:00"))

        XCTAssertFalse(succeeded)
        XCTAssertEqual(service.validationError, .maximumFrames)
        XCTAssertEqual(service.settings.active.count, ScheduledLockFrame.maximumCount)
        XCTAssertEqual(service.settings.draft.count, ScheduledLockFrame.maximumCount - 1)
        XCTAssertTrue(center.startCalls.isEmpty)
    }

    func testDuplicateTargetsAreAllowedForDifferentFrameIDs() async {
        let existing = makeFrame()
        var initial = ScheduledLockSettings.default
        initial.active = [existing]
        initial.draft = [existing]
        initial.activeDateKey = "2026-08-31"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [existing.activityName])
        let service = makeService(store: store, center: center)
        let duplicateTarget = makeFrame(start: "12:00", end: "13:00")

        let succeeded = await service.add(duplicateTarget)

        XCTAssertTrue(succeeded)
        XCTAssertEqual(service.settings.active, [existing, duplicateTarget])
        XCTAssertEqual(center.startCalls.map(\.name), [duplicateTarget.activityName])
    }

    func testPromotionClearsDeletedStoreEvenWhenItsActivityIsAlreadyMissing() async {
        let deleted = makeFrame()
        var initial = ScheduledLockSettings.default
        initial.active = [deleted]
        initial.draft = []
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter()
        let shield = MockShieldController()
        let service = makeService(
            store: store,
            center: center,
            shield: shield,
            now: date(2026, 8, 31, 12, 0)
        )

        await service.reconcileOnForeground()

        XCTAssertTrue(service.settings.active.isEmpty)
        XCTAssertTrue(shield.clearedIDs.contains(deleted.id))
    }

    func testForegroundReconciliationClearsShieldOutsideInterval() async {
        let frame = makeFrame(start: "09:00", end: "10:00", weekdays: [.mon])
        var initial = ScheduledLockSettings.default
        initial.active = [frame]
        initial.draft = [frame]
        initial.activeDateKey = "2026-08-31"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [frame.activityName])
        let shield = MockShieldController()
        let service = makeService(
            store: store,
            center: center,
            shield: shield,
            now: date(2026, 8, 31, 10, 0)
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(shield.clearedIDs, [frame.id])
        XCTAssertTrue(shield.appliedIDs.isEmpty)
    }

    func testPartialPromotionFailureRestoresOldActiveAndMonitoring() async {
        let oldFrame = makeFrame()
        let newFrame1 = makeFrame(start: "12:00", end: "13:00")
        let newFrame2 = makeFrame(start: "14:00", end: "15:00")
        var initial = ScheduledLockSettings.default
        initial.active = [oldFrame]
        initial.draft = [newFrame1, newFrame2]
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [oldFrame.activityName])
        center.failOnStartCallNumber = 2
        let shield = MockShieldController()
        let service = makeService(
            store: store,
            center: center,
            shield: shield,
            now: date(2026, 8, 31, 12, 30)
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(service.settings, initial)
        XCTAssertEqual(service.registrationError, .registrationFailed)
        XCTAssertEqual(Set(center.activities), [oldFrame.activityName])
        XCTAssertTrue(center.stoppedCalls.contains([newFrame1.activityName, newFrame2.activityName]))
        XCTAssertTrue(shield.clearedIDs.contains(newFrame1.id))
        XCTAssertTrue(shield.clearedIDs.contains(newFrame2.id))
    }

    func testSaveFailureRollsBackNewMonitoring() async {
        let oldFrame = makeFrame()
        let newFrame = makeFrame(start: "12:00", end: "13:00")
        var initial = ScheduledLockSettings.default
        initial.active = [oldFrame]
        initial.draft = [newFrame]
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        store.failNextSave = true
        let center = MockActivityCenter(activities: [oldFrame.activityName])
        let service = makeService(
            store: store,
            center: center,
            now: date(2026, 8, 31, 12, 30)
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(service.settings, initial)
        XCTAssertEqual(service.registrationError, .registrationFailed)
        XCTAssertEqual(Set(center.activities), [oldFrame.activityName])
    }

    private func makeService(
        store: MockSettingsStore,
        center: MockActivityCenter = MockActivityCenter(),
        shield: MockShieldController = MockShieldController(),
        now: Date? = nil,
        timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!,
        validationError: @escaping (ScheduledLockFrame) -> ScheduledLockValidationError? = { _ in nil }
    ) -> ScheduledLockService {
        let currentDate = now ?? date(2026, 8, 31, 12, 0)
        return ScheduledLockService(
            settingsStore: store,
            activityCenter: center,
            shieldController: shield,
            calendar: calendar,
            now: { currentDate },
            timeZone: { timeZone },
            validationError: validationError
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

private final class MockSettingsStore: ScheduledLockSettingsStoring {
    private(set) var stored: ScheduledLockSettings
    var failNextSave = false

    init(_ settings: ScheduledLockSettings) {
        stored = settings
    }

    func load() -> ScheduledLockSettings {
        stored
    }

    func save(_ settings: ScheduledLockSettings) throws {
        if failNextSave {
            failNextSave = false
            throw MockStoreError.failed
        }
        stored = settings
    }

    private enum MockStoreError: Error {
        case failed
    }
}

private enum MockScheduledLockError: Error {
    case failed
}

private final class MockActivityCenter: DeviceActivityCenterControlling {
    struct StartCall {
        let name: DeviceActivityName
        let start: DateComponents
        let end: DateComponents
    }

    private(set) var activities: [DeviceActivityName]
    private(set) var startCalls: [StartCall] = []
    private(set) var stoppedCalls: [[DeviceActivityName]] = []
    var nextError: Error?
    var failOnStartCallNumber: Int?

    init(activities: [DeviceActivityName] = []) {
        self.activities = activities
    }

    func startMonitoring(
        _ activity: DeviceActivityName,
        during schedule: DeviceActivitySchedule,
        events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    ) throws {
        startCalls.append(
            StartCall(
                name: activity,
                start: schedule.intervalStart,
                end: schedule.intervalEnd
            )
        )
        if let failOnStartCallNumber, startCalls.count == failOnStartCallNumber {
            throw MockScheduledLockError.failed
        }
        if let nextError {
            self.nextError = nil
            throw nextError
        }
        if !activities.contains(activity) {
            activities.append(activity)
        }
    }

    func stopMonitoring(_ activities: [DeviceActivityName]) {
        stoppedCalls.append(activities)
        let stopped = Set(activities)
        self.activities.removeAll { stopped.contains($0) }
    }
}

private final class MockShieldController: ScheduledLockShieldControlling {
    private(set) var appliedIDs: [UUID] = []
    private(set) var clearedIDs: [UUID] = []

    func apply(frame: ScheduledLockFrame) {
        appliedIDs.append(frame.id)
    }

    func clear(frameID: UUID) {
        clearedIDs.append(frameID)
    }
}
