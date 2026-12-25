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

    func testAddingRightAfterMidnightDoesNotPostponeYesterdaysDeletion() async throws {
        let deleted = makeFrame()
        let added = makeFrame(start: "12:00", end: "13:00")
        var initial = ScheduledLockSettings.default
        initial.active = [deleted]
        initial.draft = []
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let center = MockActivityCenter(activities: [deleted.activityName])
        let service = makeService(store: MockSettingsStore(initial), center: center, now: date(2026, 8, 31, 0, 5))

        let wasAdded = await service.add(added)
        XCTAssertTrue(wasAdded)
        XCTAssertEqual(service.settings.activeDateKey, "2026-08-30")
        await service.reconcileOnForeground()
        XCTAssertEqual(service.settings.active, [added], "前日に削除した枠を、もう1日残さない")
    }

    func testMissingAuthorizationOnForegroundKeepsItsOwnMessage() async {
        let old = makeFrame()
        let new = makeFrame(start: "12:00", end: "13:00")
        var initial = ScheduledLockSettings.default
        initial.active = [old]
        initial.draft = [new]
        initial.activeDateKey = "2026-08-30"
        initial.registeredTimeZoneIdentifier = "GMT"
        let center = MockActivityCenter(activities: [old.activityName])
        center.startError = DeviceActivityCenter.MonitoringError.unauthorized
        let service = makeService(store: MockSettingsStore(initial), center: center, now: date(2026, 8, 31, 12, 30))

        await service.reconcileOnForeground()
        XCTAssertEqual(service.registrationError, .authorizationRequired)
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
        let frames = (0..<(ScheduledLockFrame.maximumCount - 1)).map { index in
            makeFrame(start: String(format: "%02d:00", index), end: String(format: "%02d:30", index))
        } + [makeDatedFrame()]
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

    func testDatedReservationRegistersOneUTCIntervalAcrossMidnight() async throws {
        let store = MockSettingsStore(.default)
        let center = MockActivityCenter()
        let shield = MockShieldController()
        let service = makeService(
            store: store, center: center, shield: shield,
            timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        )
        let frame = makeDatedFrame()

        let succeeded = await service.add(frame)

        XCTAssertTrue(succeeded)
        XCTAssertEqual(store.stored.active, [frame])
        XCTAssertEqual(store.stored.draft, [frame])
        XCTAssertEqual(store.stored.activeDateKey, "")
        XCTAssertTrue(shield.appliedIDs.isEmpty)
        XCTAssertEqual(center.startCalls.count, 1)
        let call = try XCTUnwrap(center.startCalls.first)
        XCTAssertEqual(call.name, frame.activityName)
        XCTAssertFalse(call.repeats)
        XCTAssertEqual(call.start.calendar?.identifier, .gregorian)
        XCTAssertEqual(call.start.calendar?.timeZone.secondsFromGMT(), 0)
        XCTAssertEqual(call.start.timeZone?.secondsFromGMT(), 0)
        XCTAssertEqual(call.end.timeZone?.secondsFromGMT(), 0)
        XCTAssertEqual(call.start.year, 2026)
        XCTAssertEqual(call.start.month, 8)
        XCTAssertEqual(call.start.day, 31)
        XCTAssertEqual(call.start.hour, 23)
        XCTAssertEqual(call.start.minute, 55)
        XCTAssertEqual(call.start.second, 0)
        XCTAssertEqual(call.end.month, 9)
        XCTAssertEqual(call.end.day, 1)
        XCTAssertEqual(call.end.hour, 0)
        XCTAssertEqual(call.end.minute, 10)
        XCTAssertEqual(call.end.second, 0)
    }

    func testDatedReservationRejectsPastStartAndBothMismatchedEndpoints() async throws {
        let store = MockSettingsStore(.default)
        let center = MockActivityCenter()
        let frame = makeDatedFrame()
        let range = try XCTUnwrap(frame.dateRange)
        let lateService = makeService(store: store, center: center, now: range.start)

        let lateResult = await lateService.add(frame)

        XCTAssertFalse(lateResult)
        XCTAssertEqual(lateService.validationError, .startNotFuture)

        let service = makeService(store: store, center: center)
        let mismatches: [DateInterval?] = [
            nil,
            DateInterval(start: range.start.addingTimeInterval(1), end: range.end),
            DateInterval(start: range.start, end: range.end.addingTimeInterval(1))
        ]
        for mismatch in mismatches {
            center.intervalResult = { _ in mismatch }
            let succeeded = await service.add(frame)
            XCTAssertFalse(succeeded)
            XCTAssertEqual(service.registrationError, .invalidInterval)
        }
        XCTAssertTrue(center.startCalls.isEmpty)
        XCTAssertEqual(store.stored, .default)
    }

    func testDatedRegistrationAndSaveFailuresRollBackOnlyTheirOwnActivity() async {
        let store = MockSettingsStore(.default)
        let usage = DeviceActivityName("appLockFrame_other")
        let center = MockActivityCenter(activities: [usage])
        let shield = MockShieldController()
        let service = makeService(store: store, center: center, shield: shield)
        let frame = makeDatedFrame()

        center.nextError = MockScheduledLockError.failed
        let registrationSucceeded = await service.add(frame)

        store.failNextSave = true
        let saveSucceeded = await service.add(frame)

        XCTAssertFalse(registrationSucceeded)
        XCTAssertFalse(saveSucceeded)
        XCTAssertEqual(center.startCalls.map(\.name), [frame.activityName, frame.activityName])
        XCTAssertEqual(center.stoppedCalls, [[frame.activityName], [frame.activityName]])
        XCTAssertEqual(center.activities, [usage])
        XCTAssertEqual(shield.clearedIDs, [frame.id, frame.id])
        XCTAssertEqual(service.settings, .default)
        XCTAssertEqual(store.stored, .default)
        XCTAssertEqual(service.registrationError, .registrationFailed)
    }

    func testDatedCancellationIsImmediateAndSavingFailureLeavesReservationIntact() throws {
        let frame = makeDatedFrame()
        let start = try XCTUnwrap(frame.dateRange?.start)
        let recurring = makeFrame()
        let usage = DeviceActivityName("appLockFrame_other")
        var initial = ScheduledLockSettings.default
        initial.active = [frame, recurring]
        initial.draft = [frame]
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [usage, frame.activityName, recurring.activityName])
        let shield = MockShieldController()
        let service = makeService(store: store, center: center, shield: shield, now: start)
        store.failNextSave = true

        service.cancelReservation(id: frame.id)

        XCTAssertEqual(service.settings, initial)
        XCTAssertEqual(service.registrationError, .registrationFailed)
        XCTAssertTrue(center.stoppedCalls.isEmpty)
        XCTAssertTrue(shield.clearedIDs.isEmpty)

        service.cancelReservation(id: frame.id)

        XCTAssertEqual(store.stored.active, [recurring])
        XCTAssertTrue(store.stored.draft.isEmpty)
        XCTAssertEqual(center.stoppedCalls, [[frame.activityName]])
        XCTAssertEqual(center.activities, [usage, recurring.activityName])
        XCTAssertEqual(shield.clearedIDs, [frame.id])
        XCTAssertNil(service.registrationError)
    }

    func testOngoingReservationUsesRegisteredActivityAndExpiresAtEnd() async throws {
        let reservation = makeDatedFrame()
        let range = try XCTUnwrap(reservation.dateRange)
        let usage = DeviceActivityName("appLockFrame_other")
        var initial = ScheduledLockSettings.default
        initial.active = [reservation]
        initial.draft = [reservation]
        initial.activeDateKey = "2026-08-31"

        for isRegistered in [true, false] {
            let store = MockSettingsStore(initial)
            let center = MockActivityCenter(activities: isRegistered ? [usage, reservation.activityName] : [usage])
            center.intervalResult = { _ in nil }
            let shield = MockShieldController()
            let ongoingService = makeService(
                store: store, center: center, shield: shield, now: range.start.addingTimeInterval(600)
            )
            await ongoingService.reconcileOnForeground()

            XCTAssertEqual(shield.appliedIDs, isRegistered ? [reservation.id] : [])
            XCTAssertEqual(shield.clearedIDs, isRegistered ? [] : [reservation.id])
            XCTAssertTrue(center.startCalls.isEmpty)
            XCTAssertEqual(store.stored.active, [reservation])
            XCTAssertEqual(store.stored.draft, [reservation])

            let expiredService = makeService(store: store, center: center, shield: shield, now: range.end)
            await expiredService.reconcileOnForeground()

            XCTAssertTrue(store.stored.active.isEmpty)
            XCTAssertTrue(store.stored.draft.isEmpty)
            XCTAssertEqual(center.activities, [usage])
            XCTAssertEqual(center.stoppedCalls, isRegistered ? [[reservation.activityName]] : [])
            XCTAssertEqual(shield.clearedIDs.last, reservation.id)
        }
    }

    func testReconcileReappliesReservationWhenClearCrossesStart() async throws {
        let reservation = makeDatedFrame()
        let range = try XCTUnwrap(reservation.dateRange)
        var currentDate = range.start.addingTimeInterval(-1)
        var initial = ScheduledLockSettings.default
        initial.active = [reservation]
        initial.draft = [reservation]
        initial.activeDateKey = "2026-08-31"
        let shield = MockShieldController()
        shield.onClear = { currentDate = range.start }
        let service = ScheduledLockService(
            settingsStore: MockSettingsStore(initial),
            activityCenter: MockActivityCenter(activities: [reservation.activityName]),
            shieldController: shield,
            calendar: calendar,
            now: { currentDate },
            timeZone: { TimeZone(secondsFromGMT: 0)! },
            validationError: { _ in nil }
        )

        await service.reconcileOnForeground()

        XCTAssertEqual(shield.clearedIDs, [reservation.id])
        XCTAssertEqual(shield.appliedIDs, [reservation.id])
    }

    func testFailedSaveDuringFutureRepairRestoresPreviouslyMissingMonitor() async {
        let reservation = makeDatedFrame()
        let usage = DeviceActivityName("appLockFrame_other")
        var initial = ScheduledLockSettings.default
        initial.active = [reservation]
        initial.draft = [reservation]
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: [usage])
        let service = makeService(store: store, center: center)
        store.failNextSave = true

        await service.reconcileOnForeground()

        XCTAssertEqual(service.settings, initial)
        XCTAssertEqual(center.activities, [usage])
        XCTAssertEqual(center.stoppedCalls, [[reservation.activityName]])
        XCTAssertEqual(service.registrationError, .registrationFailed)

        await service.reconcileOnForeground()

        XCTAssertEqual(center.activities, [usage, reservation.activityName])
        XCTAssertNil(service.registrationError)
    }

    func testExpiredReservationFreesSharedSlotEvenWhenAnotherMonitorCannotBeRepaired() async {
        var expired = makeDatedFrame()
        expired.dateRange = ScheduledLockDateRange(
            start: date(2026, 8, 31, 11, 45), end: date(2026, 8, 31, 12, 0)
        )
        let future = makeDatedFrame()
        let recurring = (0..<(ScheduledLockFrame.maximumCount - 2)).map { _ in makeFrame() }
        var initial = ScheduledLockSettings.default
        initial.active = recurring + [expired, future]
        initial.draft = initial.active
        initial.activeDateKey = "2026-08-31"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: (recurring + [expired]).map(\.activityName))
        let service = makeService(store: store, center: center)
        center.nextError = MockScheduledLockError.failed

        await service.reconcileOnForeground()

        XCTAssertEqual(store.stored.active, recurring + [future])
        XCTAssertEqual(store.stored.draft, recurring + [future])
        XCTAssertEqual(center.stoppedCalls, [[expired.activityName]])
        XCTAssertEqual(center.startCalls.first?.name, future.activityName)
        XCTAssertEqual(service.registrationError, .registrationFailed)

        let added = await service.add(makeFrame())
        XCTAssertTrue(added)
        XCTAssertEqual(store.stored.active.count, ScheduledLockFrame.maximumCount)
    }

    func testReservationEndFreesSharedSlotWithoutPromotingWeekdayDraft() async throws {
        let reservation = makeDatedFrame()
        let end = try XCTUnwrap(reservation.dateRange?.end)
        let recurring = (0..<(ScheduledLockFrame.maximumCount - 1)).map { _ in makeFrame() }
        var draft = recurring
        draft[0].startTime = "21:00"
        var initial = ScheduledLockSettings.default
        initial.active = recurring + [reservation]
        initial.draft = draft + [reservation]
        initial.activeDateKey = "2026-08-31"
        initial.registeredTimeZoneIdentifier = "GMT"
        let store = MockSettingsStore(initial)
        let center = MockActivityCenter(activities: initial.active.map(\.activityName))
        let shield = MockShieldController()
        let service = makeService(store: store, center: center, shield: shield, now: end)

        await service.reconcileWhenReservationEnds(at: end)

        XCTAssertEqual(service.settings, store.stored)
        XCTAssertEqual(service.settings.active, recurring)
        XCTAssertEqual(service.settings.draft, draft)
        XCTAssertEqual(service.settings.activeDateKey, initial.activeDateKey)
        XCTAssertEqual(center.activities, recurring.map(\.activityName))
        XCTAssertEqual(center.stoppedCalls, [[reservation.activityName]])
        XCTAssertTrue(center.startCalls.isEmpty)
        XCTAssertEqual(shield.clearedIDs, [reservation.id])
        XCTAssertTrue(shield.appliedIDs.isEmpty)
    }

    private func makeDatedFrame() -> ScheduledLockFrame {
        var frame = makeFrame(weekdays: [])
        frame.dateRange = ScheduledLockDateRange(
            start: date(2026, 8, 31, 23, 55),
            end: date(2026, 9, 1, 0, 10)
        )
        return frame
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
        let repeats: Bool
    }

    private(set) var activities: [DeviceActivityName]
    private(set) var startCalls: [StartCall] = []
    private(set) var stoppedCalls: [[DeviceActivityName]] = []
    var nextError: Error?
    /// 権限がない場合のように、呼ぶたびに失敗させる
    var startError: Error?
    var failOnStartCallNumber: Int?
    var intervalResult: (DeviceActivitySchedule) -> DateInterval? = { schedule in
        guard let start = schedule.intervalStart.date, let end = schedule.intervalEnd.date else { return nil }
        return DateInterval(start: start, end: end)
    }

    init(activities: [DeviceActivityName] = []) {
        self.activities = activities
    }

    func nextInterval(for schedule: DeviceActivitySchedule) -> DateInterval? {
        intervalResult(schedule)
    }

    func startMonitoring(
        _ activity: DeviceActivityName,
        during schedule: DeviceActivitySchedule,
        events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    ) throws {
        if let startError { throw startError }
        startCalls.append(
            StartCall(
                name: activity,
                start: schedule.intervalStart,
                end: schedule.intervalEnd,
                repeats: schedule.repeats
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
        XCTAssertFalse(activities.isEmpty)
        stoppedCalls.append(activities)
        let stopped = Set(activities)
        self.activities.removeAll { stopped.contains($0) }
    }
}

private final class MockShieldController: ScheduledLockShieldControlling {
    private(set) var appliedIDs: [UUID] = []
    private(set) var clearedIDs: [UUID] = []
    var onClear: (() -> Void)?

    func apply(frame: ScheduledLockFrame) {
        appliedIDs.append(frame.id)
    }

    func clear(frameID: UUID) {
        onClear?()
        clearedIDs.append(frameID)
    }
}
