import DeviceActivity
import FamilyControls
import XCTest
@testable import TimeManager

/// 利用上限の監視を、ロックを外したり使用時間を数え直したりせずに引き継ぐことを確かめる（詳細設計13-5）。
final class AppLockMonitoringTests: XCTestCase {
    private let today = "2026-12-26"
    private let yesterday = "2026-12-25"

    private func action(_ allowance: Int, _ registration: AppLockRegistration?, reached: AppLockReached? = nil,
                        monitored: Bool = true, sameSelection: Bool = true) -> AppLockMonitoring.Action {
        AppLockMonitoring.action(allowanceMinutes: allowance, registration: registration, isMonitored: monitored,
                                 isSameSelection: sameSelection, reached: reached, today: today)
    }

    private func registered(_ threshold: Int, consumed: Int = 0, on day: String? = nil) -> AppLockRegistration {
        AppLockRegistration(thresholdMinutes: threshold, consumedMinutes: consumed, dateKey: day ?? yesterday)
    }

    func testOpeningTheAppDoesNotUnlockOrRestartTheCount() {
        let used = AppLockReached(dateKey: today, usedMinutes: 60)
        XCTAssertEqual(action(60, registered(60), reached: used), .keepLocked, "使い切った後に開いても外さない")
        XCTAssertEqual(action(60, registered(60)), .keep, "上限が同じなら数え直さない")
        XCTAssertEqual(action(60, registered(60), reached: AppLockReached(dateKey: yesterday, usedMinutes: 60)), .keep)
    }

    func testChangedLimitSubtractsWhatWasAlreadyUsed() {
        let used = AppLockReached(dateKey: today, usedMinutes: 30)
        XCTAssertEqual(action(120, registered(30), reached: used), .register(thresholdMinutes: 90, consumedMinutes: 30))
        XCTAssertEqual(action(20, registered(30), reached: used), .keepLocked)
        XCTAssertEqual(action(120, registered(30)), .register(thresholdMinutes: 120, consumedMinutes: 0))
    }

    func testRemainderRegisteredYesterdayIsReplacedByTheFullLimit() {
        XCTAssertEqual(action(120, registered(90, consumed: 30)), .register(thresholdMinutes: 120, consumedMinutes: 0))
        XCTAssertEqual(action(90, registered(90, consumed: 30)), .register(thresholdMinutes: 90, consumedMinutes: 0))
        XCTAssertEqual(AppLockMonitoring.reached(registration: registered(90, consumed: 30, on: today), today: today).usedMinutes, 120)
        XCTAssertEqual(AppLockMonitoring.reached(registration: registered(90, consumed: 30), today: today).usedMinutes, 90)
    }

    func testZeroMinutesLocksWithoutWaitingForTheThreshold() {
        XCTAssertEqual(action(0, registered(60)), .lockAllDay)
        XCTAssertEqual(action(0, registered(0)), .keep)
        XCTAssertTrue(AppLockMonitoring.shouldLockAtStart(registration: registered(0), reached: nil, today: today, isActiveDay: true))
        XCTAssertEqual(action(60, registered(0), reached: AppLockReached(dateKey: today, usedMinutes: 0)),
                       .register(thresholdMinutes: 60, consumedMinutes: 0))
    }

    func testBackupEventsLockEvenIfTheFirstCallbackIsLost() {
        let offsets = AppLockMonitoring.eventOffsets(thresholdMinutes: 60)
        XCTAssertEqual(offsets.first, 0)
        XCTAssertTrue(offsets.contains(5))
        XCTAssertEqual(offsets.map { AppLockMonitoring.eventOffset(name: AppLockMonitoring.eventName(offset: $0)) }, offsets)
        XCTAssertNil(AppLockMonitoring.eventOffset(name: "other"))
        XCTAssertEqual(AppLockMonitoring.reached(registration: registered(60), offset: 5, today: today).usedMinutes, 65)
        XCTAssertTrue(AppLockMonitoring.eventOffsets(thresholdMinutes: 0).isEmpty)
        XCTAssertEqual(AppLockMonitoring.eventOffsets(thresholdMinutes: 24 * 60 - 1), [0], "1日を超えるしきい値は登録しない")
    }

    func testMissingOrDifferentMonitoringIsRegistered() {
        let expected = AppLockMonitoring.Action.register(thresholdMinutes: 60, consumedMinutes: 0)
        let used = AppLockReached(dateKey: today, usedMinutes: 60)
        XCTAssertEqual(action(60, nil), expected)
        XCTAssertEqual(action(60, registered(60), monitored: false), expected)
        XCTAssertEqual(action(60, registered(60), sameSelection: false), expected)
        XCTAssertEqual(action(60, registered(60), reached: used, sameSelection: false), .lockForToday(thresholdMinutes: 60),
                       "対象を変えても、今日使い切った枠はロックする")
        XCTAssertEqual(action(90, registered(60), reached: used, sameSelection: false), .register(thresholdMinutes: 30, consumedMinutes: 60))
        XCTAssertEqual(action(60, registered(60), reached: used, monitored: false), .lockForToday(thresholdMinutes: 60),
                       "許可を外して戻しても、使い切った上限は元に戻らない")
    }

    func testDayStartUnlocksOnlyWhenTodayWasNotUsedUp() {
        func locks(_ reached: AppLockReached?) -> Bool {
            AppLockMonitoring.shouldLockAtStart(registration: registered(60), reached: reached, today: today, isActiveDay: true)
        }
        XCTAssertFalse(locks(nil))
        XCTAssertFalse(locks(AppLockReached(dateKey: yesterday, usedMinutes: 60)))
        XCTAssertTrue(locks(AppLockReached(dateKey: today, usedMinutes: 60)))
    }

    /// 監視は毎日くり返す。金曜に登録した0分の枠を、アプリを開かない土曜にも掛けない
    func testOtherWeekdaysAreNeverLocked() {
        XCTAssertFalse(AppLockMonitoring.shouldLockAtStart(registration: registered(0), reached: nil, today: today, isActiveDay: false))
        XCTAssertFalse(AppLockMonitoring.shouldLockAtStart(registration: registered(60), reached: AppLockReached(dateKey: today, usedMinutes: 60),
                                                           today: today, isActiveDay: false))
    }

    func testUsageIsSummedInSecondsForBothAppAndCategoryFrames() {
        let app = UUID(), category = UUID()
        let used = AppLockMonitoring.usedMinutes(seconds:
            Array(repeating: (frameIDs: [category], duration: 50), count: 10) + [(frameIDs: [app, category], duration: 610)])
        XCTAssertEqual(used[category], 18)
        XCTAssertEqual(used[app], 10)
    }

    /// 本体の行と、拡張が描く残り時間の行が、1つもずれないこと
    func testRowsKeepTheSavedOrderWithoutDroppingAny() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        func arranged(_ ids: [UUID], by order: [UUID]) -> [UUID] { AppLockMonitoring.arranged(ids, by: order, id: { $0 }) }
        XCTAssertEqual(arranged([a, b, c], by: [c, a, b]), [c, a, b])
        XCTAssertEqual(arranged([a, b, c, d], by: [c, a]), [c, a, b, d], "足したばかりの枠は、元の順で後ろに置く")
        XCTAssertEqual(arranged([a, b], by: [c, b, a]), [b, a], "消した枠の順番が残っていても、件数は変わらない")
        XCTAssertEqual(arranged([a, b], by: []), [a, b])
    }
}

/// サービスを通して、監視の登録・ロック・失敗後の再試行を確かめる。OSの監視とロックは代役にする。
@MainActor
final class ScreenTimeServiceMonitoringTests: XCTestCase {
    private final class Center: DeviceActivityCenterControlling {
        var activities: [DeviceActivityName] = []
        var started: [(name: DeviceActivityName, minutes: Int?)] = []
        var failure: Error?
        var onStart: (DeviceActivityName) -> Void = { _ in }
        func nextInterval(for schedule: DeviceActivitySchedule) -> DateInterval? { nil }
        func startMonitoring(_ activity: DeviceActivityName, during schedule: DeviceActivitySchedule,
                             events: [DeviceActivityEvent.Name: DeviceActivityEvent]) throws {
            if let failure { throw failure }
            activities.append(activity)
            started.append((activity, events[.budgetExceeded]?.threshold.minute))
            onStart(activity)
        }
        func stopMonitoring(_ names: [DeviceActivityName]) { activities.removeAll { names.contains($0) } }
    }

    private final class Shield: AppLockShieldControlling {
        var locked: Set<UUID> = []
        func apply(_ selection: FamilyActivitySelection, frameID: UUID) { locked.insert(frameID) }
        func clear(frameID: UUID) { locked.remove(frameID) }
    }

    private struct Failure: Error {}
    private let center = Center()
    private let shield = Shield()
    private var now = Date(timeIntervalSince1970: 1_798_243_200)
    private var today: String { now.dateKey }

    private func makeStore() throws -> AppLockMonitoringStore {
        let name = "app-lock-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return AppLockMonitoringStore(defaults: defaults)
    }

    private var systemStatus: AuthorizationStatus?

    private func makeService(_ frames: [AppLockFrame], store: AppLockMonitoringStore,
                             status: AuthorizationStatus = .approved) -> ScreenTimeService {
        var settings = ScreenTimeSettings.default
        settings.active = frames
        settings.draft = frames
        // 実際の拡張と同じく、登録の直後に区間の開始を受け取る
        center.onStart = { [shield] name in
            guard let id = name.frameId else { return }
            if AppLockMonitoring.shouldLockAtStart(registration: store.registration(id), reached: store.reached(id), today: self.today, isActiveDay: true) {
                shield.locked.insert(id)
            } else {
                shield.locked.remove(id)
            }
        }
        return ScreenTimeService(settings: settings, authorizationStatus: status, activityCenter: center, shieldController: shield,
                                 monitoringStore: store, hasTargets: { _ in true }, now: { self.now },
                                 readAuthorizationStatus: { self.systemStatus ?? status })
    }

    private func refresh(_ service: ScreenTimeService) async throws {
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        await service.recalculateAndReschedule(yesterdaysProtectedSchedules: [], yesterday: yesterday, records: [], now: now)
    }

    func testOpeningOnTheNextDayKeepsAnAlreadyLockedApp() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let store = try makeStore()
        let service = makeService([frame], store: store)
        try await refresh(service)
        XCTAssertEqual(center.started.map(\.minutes), [60])

        now = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        store.setReached(AppLockMonitoring.reached(registration: store.registration(frame.id), today: today), for: frame.id)
        shield.locked.insert(frame.id)
        try await refresh(service)
        XCTAssertEqual(center.started.count, 1, "同じ上限なら登録し直さない")
        XCTAssertTrue(shield.locked.contains(frame.id), "開いただけでロックを外さない")
    }

    func testYesterdaysLockIsRemovedEvenIfTheDayStartWasNotDelivered() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let store = try makeStore()
        let service = makeService([frame], store: store)
        try await refresh(service)
        store.setReached(AppLockReached(dateKey: today, usedMinutes: 60), for: frame.id)
        shield.locked.insert(frame.id)
        now = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        try await refresh(service)
        XCTAssertFalse(shield.locked.contains(frame.id))
        XCTAssertEqual(center.started.count, 1, "数え直しは起こさない")
    }

    func testFailedRegistrationIsReportedAndRetried() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let service = makeService([frame], store: try makeStore())
        center.failure = DeviceActivityCenter.MonitoringError.excessiveActivities
        try await refresh(service)
        XCTAssertEqual(service.registrationErrors[frame.id], .maximumActivities)
        XCTAssertNil(service.settings.monitoringRegisteredDateKey)
        center.failure = nil
        try await refresh(service)
        XCTAssertTrue(service.registrationErrors.isEmpty)
        XCTAssertEqual(center.activities, [.forFrame(frame.id)])
    }

    func testNewFrameFailureIsNotTreatedAsSaved() throws {
        let service = makeService([], store: try makeStore())
        center.failure = Failure()
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        XCTAssertFalse(service.addFrameImmediately(frame))
        XCTAssertEqual(service.registrationErrors[frame.id], .registrationFailed)
    }

    func testZeroMinuteFrameIsLockedImmediately() async throws {
        var frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        frame.baseBudgetMinutes = 0
        let service = makeService([frame], store: try makeStore())
        try await refresh(service)
        XCTAssertTrue(shield.locked.contains(frame.id))
        XCTAssertEqual(center.started.map(\.minutes), [nil])
    }

    func testLimitIsNotRegisteredBeforeAuthorization() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let service = makeService([frame], store: try makeStore(), status: .notDetermined)
        try await refresh(service)
        XCTAssertTrue(center.started.isEmpty)
        XCTAssertNil(service.settings.monitoringRegisteredDateKey)
    }

    // MARK: - 許可を外したとき（詳細設計14-5）

    private func refresh(_ service: ScreenTimeService, schedules: [Schedule], records: [Record]) async throws {
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        await service.recalculateAndReschedule(yesterdaysProtectedSchedules: schedules, yesterday: yesterday, records: records, now: now)
        await service.refreshAuthorizationStatusIfNeeded()
    }

    func testRestoringAccessLocksAUsedUpFrameAgainAndCostsOnePenaltyTheNextDay() async throws {
        var frame = AppLockFrame.makeNew(mode: .timeLimitWithDelay)
        frame.baseBudgetMinutes = 120
        let store = try makeStore()
        let service = makeService([frame], store: store)
        try await refresh(service, schedules: [], records: [])
        store.setReached(AppLockReached(dateKey: today, usedMinutes: 120), for: frame.id)

        systemStatus = .denied
        center.activities = []
        shield.locked = []
        try await refresh(service, schedules: [], records: [])
        XCTAssertTrue(service.revocationLog.isRevoked)
        XCTAssertEqual(service.revocationLog.days, [today])

        systemStatus = .approved
        try await refresh(service, schedules: [], records: [])
        XCTAssertFalse(service.revocationLog.isRevoked)
        XCTAssertTrue(shield.locked.contains(frame.id), "戻しただけで、使い切った上限を使い直せない")
        XCTAssertEqual(service.settings.todayAllowanceByFrameId.map(\.todayAllowanceMinutes), [120], "戻した日の上限は変えない")

        now = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        try await refresh(service, schedules: [], records: [])
        XCTAssertEqual(service.settings.todayAllowanceByFrameId.map(\.todayAllowanceMinutes), [60])
        XCTAssertEqual(service.yesterdayDelayBreakdownByFrameId[frame.id]?.map(\.label), ["60分"])

        now = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        try await refresh(service, schedules: [], records: [])
        XCTAssertEqual(service.settings.todayAllowanceByFrameId.map(\.todayAllowanceMinutes), [120], "引くのは1日だけ")
    }

    func testRestoringAccessReappliesTheLockEvenIfTheMonitoringSurvived() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let store = try makeStore()
        let service = makeService([frame], store: store)
        try await refresh(service, schedules: [], records: [])
        store.setReached(AppLockReached(dateKey: today, usedMinutes: 60), for: frame.id)
        systemStatus = .denied
        shield.locked = []
        try await refresh(service, schedules: [], records: [])
        systemStatus = .approved
        try await refresh(service, schedules: [], records: [])
        XCTAssertTrue(shield.locked.contains(frame.id))
    }

    func testFailedReregistrationKeepsWhatWasUsedToday() async throws {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let store = try makeStore()
        let service = makeService([frame], store: store)
        try await refresh(service, schedules: [], records: [])
        store.setReached(AppLockReached(dateKey: today, usedMinutes: 60), for: frame.id)
        systemStatus = .denied
        center.activities = []
        try await refresh(service, schedules: [], records: [])
        systemStatus = .approved
        center.failure = DeviceActivityCenter.MonitoringError.excessiveActivities
        try await refresh(service, schedules: [], records: [])
        center.failure = nil
        try await refresh(service, schedules: [], records: [])
        XCTAssertTrue(shield.locked.contains(frame.id), "登録に1回失敗しても、使い切った上限は元に戻らない")
    }

    func testMissedPromiseCostsAtLeastTheLargestDelay() async throws {
        var frame = AppLockFrame.makeNew(mode: .timeLimitWithDelay)
        frame.baseBudgetMinutes = 300
        let service = makeService([frame], store: try makeStore())
        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: now)))
        func schedule(_ id: String) -> Schedule {
            Schedule(id: id, title: id, startTime: "07:00", endTime: "08:00", repeatType: .daily, repeatDays: [], categoryId: "c",
                     isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
        }
        let late = Record(scheduleId: "late", date: day.dateKey, status: .done, actualStartAt: day.addingTimeInterval(7 * 3600),
                          actualEndAt: day.addingTimeInterval(9.5 * 3600))
        try await refresh(service, schedules: [schedule("late"), schedule("missed")], records: [late])
        let items = try XCTUnwrap(service.yesterdayDelayBreakdownByFrameId[frame.id])
        XCTAssertEqual(items.map(\.label), ["90分の遅れ", "できなかった 90分"])
        XCTAssertEqual(service.settings.todayAllowanceByFrameId.map(\.todayAllowanceMinutes), [120])
    }

    /// 並べ替えた順番は、残り時間の拡張が読む所にも同じ形で残す（詳細設計17-1）
    func testSortedLimitsAreSavedForTheReportInTheSameOrder() async throws {
        var long = AppLockFrame.makeNew(mode: .timeLimitOnly), used = long, short = long
        long.baseBudgetMinutes = 120
        used.id = UUID()
        used.baseBudgetMinutes = 240
        short.id = UUID()
        short.baseBudgetMinutes = 30
        let store = try makeStore(), service = makeService([long, used, short], store: store)
        try await refresh(service)
        store.setReached(AppLockReached(dateKey: today, usedMinutes: 240), for: used.id)
        let viewModel = AppLockViewModel(screenTimeService: service, monitoringStore: store)
        XCTAssertEqual(viewModel.arrangedFrames.map(\.id), [long.id, used.id, short.id], "並べる前は、作った順")

        viewModel.arrangeLimits(.soon, at: now)
        XCTAssertEqual(viewModel.arrangedFrames.map(\.id), [used.id, short.id, long.id])
        XCTAssertEqual(AppLockMonitoring.arranged(service.settings.active, by: store.displayOrder, id: \.id).map(\.id), viewModel.arrangedFrames.map(\.id))
        XCTAssertEqual(AppLockViewModel(screenTimeService: service, monitoringStore: store).arrangedFrames.map(\.id), [used.id, short.id, long.id], "開き直しても同じ順から始める")

        viewModel.arrangeLimits(.made, at: now)
        XCTAssertEqual(store.displayOrder, [long.id, used.id, short.id])
    }

    /// 一番上の状態は、効いていない休みを休み中より先に知らせる（詳細設計15-7-2）
    func testStatusPutsBrokenLocksBeforeRunningOnes() {
        typealias Lock = AppLockViewModel.NowLock
        let limit = Lock(id: UUID(), selection: FamilyActivitySelection(), text: "今日は40分まで使えます", isLocked: false)
        let broken = Lock(id: UUID(), selection: FamilyActivitySelection(), text: "まだロックされません。監視が外れています", isLocked: false, isBroken: true)
        let upcoming = Lock(id: UUID(), selection: FamilyActivitySelection(), text: "22:00〜翌07:00にロックします", isLocked: false)
        let locked = Lock(id: UUID(), selection: FamilyActivitySelection(), text: "07:00までロック中です", isLocked: true)
        XCTAssertEqual(AppLockViewModel.ordered([limit, upcoming, locked, broken]).map(\.id), [broken.id, locked.id, limit.id, upcoming.id])

        let free = AppLockViewModel.status([limit, upcoming])
        XCTAssertEqual(free.status, .available)
        XCTAssertNil(free.reason, "まだ先のロックは知らせない")
        let checking = Lock(id: UUID(), selection: FamilyActivitySelection(), text: "今日の上限を確認しています", isLocked: false, isChecking: true)
        XCTAssertEqual(AppLockViewModel.status([limit, checking]).reason, checking.text, "日付が変わった直後は、まだ決まっていないと知らせる")
        let resting = AppLockViewModel.status([limit, locked])
        XCTAssertEqual(resting.status, .locked)
        XCTAssertNil(resting.reason, "休み中のアプリは、絵と時刻で別に並べる")
        let stopped = AppLockViewModel.status([limit, locked, broken])
        XCTAssertEqual(stopped.status, .stopped)
        XCTAssertEqual(stopped.reason, broken.text)
        XCTAssertEqual(AppLockViewModel.status([broken, locked, broken]).reason, broken.text + "（ほか1件）")
    }

    /// 曜日を1つも選ばない新しい時間帯は、日を選ぶ1回だけの休みになる（詳細設計15-7-2）
    @MainActor
    func testNewTimeBandWithoutWeekdaysBecomesAReservation() throws {
        let viewModel = AppLockViewModel(scheduledLockService: ScheduledLockService(settingsStore: EmptyScheduledLockStore()))
        viewModel.beginAddingScheduledLockFrame()
        XCTAssertFalse(viewModel.isReservation)
        viewModel.changeScheduledLockStartTime("22:00")
        viewModel.changeScheduledLockEndTime("07:00")
        viewModel.changeScheduledLockWeekdays([])
        XCTAssertTrue(viewModel.isReservation)
        XCTAssertEqual(viewModel.scheduledLockInputError, .missingTargets, "曜日がないことは誤りにしない")
        let interval = try XCTUnwrap(viewModel.reservationInterval)
        XCTAssertGreaterThan(interval.start, Date())
        XCTAssertEqual(interval.duration, 9 * 3600, accuracy: 3600)

        XCTAssertFalse(viewModel.canMoveReservationEnd(by: -1), "終わりを始まりより前にしない")
        viewModel.moveReservationEnd(by: 1)
        XCTAssertEqual(viewModel.reservationExtraDays, 1)
        for _ in 0..<20 { viewModel.moveReservationEnd(by: 1) }
        XCTAssertEqual(viewModel.reservationExtraDays, 6, "9時間＋6日まで。7日延ばすと1週間を超える")
        XCTAssertFalse(viewModel.canMoveReservationEnd(by: 1))

        let saved = try XCTUnwrap(viewModel.scheduledLockFrameToSave)
        XCTAssertEqual(saved.dateRange?.start, interval.start)
        XCTAssertEqual(saved.dateRange?.end, viewModel.reservationInterval?.end)
        XCTAssertEqual(saved.activeWeekdays, Set(Weekday.allCases))

        viewModel.changeScheduledLockWeekdays([.mon])
        XCTAssertFalse(viewModel.isReservation)
        XCTAssertNil(viewModel.scheduledLockFrameToSave?.dateRange)
    }

    func testReservationRefusesPastStartsAndWrongLengths() {
        func error(_ start: TimeInterval, _ end: TimeInterval) -> ScheduledLockValidationError? {
            ScheduledLockDateRange(start: now.addingTimeInterval(start), end: now.addingTimeInterval(end)).inputError(at: now)
        }
        XCTAssertNil(error(60, 3660))
        XCTAssertEqual(error(0, 3600), .startNotFuture)
        XCTAssertEqual(error(60, 660), .invalidDateRange, "15分より短い")
        XCTAssertEqual(error(60, 60 + 604_801), .invalidDateRange, "1週間より長い")
    }

    /// 自分で0分に決めた枠を、遅れのせいにしない
    func testZeroLimitIsNotBlamedOnDelay() {
        var frame = AppLockFrame.makeNew(mode: .timeLimitWithDelay)
        XCTAssertTrue(frame.losesTimeToDelay)
        frame.baseBudgetMinutes = 0
        XCTAssertFalse(frame.losesTimeToDelay)
        XCTAssertFalse(AppLockFrame.makeNew(mode: .timeLimitOnly).losesTimeToDelay)
    }

    private struct EmptyScheduledLockStore: ScheduledLockSettingsStoring {
        func load() -> ScheduledLockSettings { .default }
        func save(_ settings: ScheduledLockSettings) throws {}
    }
}
