import FamilyControls
import XCTest
#if os(iOS)
import ManagedSettings
#endif
@testable import TimeManager

/// 約束のアプリ休みの登録と、予定の設定からの保存（FR-31・詳細設計15-5）
@MainActor
final class PromiseLockServiceTests: XCTestCase {
    private final class FakeSystem: PromiseLockSystem {
        var monitored: [String] = []
        var shields: [String: FamilyActivitySelection] = [:]
        var started: [String] = []
        var error: PromiseLockProblem?
        var reservedPlaces = 0
        var onStart: () -> Void = {}
        var onStop: () -> Void = {}

        func start(_ group: PromiseLockGroup) throws {
            onStart()
            if let error { throw error }
            started.append(group.name)
            if !monitored.contains(group.name) { monitored.append(group.name) }
        }
        func stop(_ names: [String]) {
            onStop()
            monitored.removeAll(where: names.contains)
        }
        func shield(_ selection: FamilyActivitySelection, named name: String) { shields[name] = selection }
        func unshield(_ name: String) { shields[name] = nil }
    }

    private let calendar = Calendar.current
    private let system = FakeSystem()
    private let suite = "promise-lock-tests-" + UUID().uuidString
    private var clock = Date()

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date())))
        return try XCTUnwrap(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day))
    }

    private func makeService() -> PromiseLockService {
        PromiseLockService(system: system, store: PromiseLockSettingsStore(defaults: UserDefaults(suiteName: suite)), now: { self.clock })
    }

    private func apps(_ names: String...) throws -> FamilyActivitySelection {
        var selection = FamilyActivitySelection()
        #if os(iOS)
        selection.applicationTokens = Set(try names.map {
            try JSONDecoder().decode(ApplicationToken.self, from: Data(#"{"data":"\#(Data($0.utf8).base64EncodedString())"}"#.utf8))
        })
        #else
        selection.applicationTokens = Set(names)
        #endif
        return selection
    }

    private func promise(_ id: String = "s", _ start: String = "22:30", _ end: String = "23:30", until: String? = "06:00") throws -> Schedule {
        Schedule(id: id, title: "寝る準備", startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "sleep",
                 isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [], createdAt: try at(-30, 12),
                 support: PromiseSupport(nag: .standard, lock: PromiseLock(until: until)))
    }

    private func update(_ service: PromiseLockService, _ schedules: [Schedule], owner: String = "a") {
        service.update(ownerID: owner, schedules: schedules, on: { _ in schedules })
    }

    private let sleepLock = "promiseLock_s_2230_0600"

    /// 計測中のパネルに、ロックするアプリと、効いていないことを出す
    func testPanelNoticeShowsTheAppsOfThatDay() throws {
        clock = try at(0, 22)
        let service = makeService(), today = clock.dateKey, chosen = try apps("video")
        XCTAssertNil(service.notice(for: "s", on: today, at: clock, isDenied: false), "休みのない約束")
        update(service, [try promise()])
        XCTAssertEqual(service.notice(for: "s", on: today, at: clock, isDenied: false)?.isStopped, true, "アプリを選んでいない")
        service.setSelection(chosen, for: "s", keepsToday: false)
        update(service, [try promise()])
        let before = try XCTUnwrap(service.notice(for: "s", on: today, at: clock, isDenied: false))
        XCTAssertEqual([before.text, "\(before.isStopped)"], ["22:30からロック", "false"])
        XCTAssertEqual(before.selection, chosen)
        XCTAssertEqual(service.notice(for: "s", on: today, at: try at(0, 23), isDenied: false)?.text, "翌06:00までロック中")
        XCTAssertEqual(service.notice(for: "s", on: today, at: clock, isDenied: true)?.text, "まだロックされません")
        XCTAssertNil(service.notice(for: "other", on: today, at: clock, isDenied: false))
    }

    // MARK: - 0時をまたぐ休み（本物の予定の計算を通す）

    private func realStore(_ schedule: Schedule) -> FirestoreService {
        FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: "a")
    }

    private func update(_ service: PromiseLockService, from store: FirestoreService) {
        service.update(ownerID: "a", schedules: store.schedules, on: store.scheduleLookup(calendar: calendar))
    }

    func testChangesAfterMidnightDoNotReleaseTheRunningLock() async throws {
        let evening = try at(0, 12), night = try at(1, 0, 30), day = evening.dateKey
        var weekly = try promise(), once = try promise()
        weekly.repeatType = .weekly
        weekly.repeatDays = [evening.weekday]
        once.repeatType = .once
        once.date = day
        func exception(_ fields: [String: String]) -> ScheduleException {
            ScheduleException(originalScheduleId: "s", date: day, overrideFields: fields)
        }
        func withoutLock(_ schedule: Schedule) -> Schedule {
            var result = schedule
            result.support = .standard
            return result
        }
        let cases: [(String, Schedule, (FirestoreService) async throws -> Void)] = [
            ("この回だけ削除", try promise(), { try await $0.addScheduleException(exception(["isDeleted": "true"]), now: night) }),
            ("この回だけ時刻を変える", try promise(), { try await $0.addScheduleException(exception(["startTime": "20:00", "endTime": "21:00"]), now: night) }),
            ("毎日の約束で休みを切る", try promise(), { try await $0.updateSchedule(withoutLock($0.schedules[0]), now: night) }),
            ("毎週の約束で休みを切る", weekly, { try await $0.updateSchedule(withoutLock($0.schedules[0]), now: night) }),
            ("1回だけの約束を削除", once, { try await $0.deleteSchedule(id: "s", now: night) })
        ]
        for (name, schedule, change) in cases {
            system.monitored = []
            system.shields = [:]
            UserDefaults().removePersistentDomain(forName: suite)
            clock = try at(0, 23)
            let store = realStore(schedule), service = makeService()
            service.setSelection(try apps("x"), for: "s", keepsToday: false)
            update(service, from: store)
            XCTAssertNotNil(system.shields[sleepLock], name)
            clock = night
            try await change(store)
            update(service, from: store)
            XCTAssertNotNil(system.shields[sleepLock], name)
            clock = try at(1, 6)
            update(service, from: store)
            XCTAssertNil(system.shields[sleepLock], name + "：終わりの時刻には外れる")
        }
    }

    func testLockAddedAfterMidnightStartsThatEvening() async throws {
        let night = try at(1, 0, 30)
        var plain = try promise()
        plain.support = .standard
        let store = realStore(plain), service = makeService()
        clock = night
        try await store.updateSchedule(try promise(), now: night)
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        update(service, from: store)
        XCTAssertTrue(system.shields.isEmpty, "前の日の分として、その場で掛けない")
        XCTAssertEqual(service.entries.first?.group.days.first, night.dateKey)
        clock = try at(1, 22, 30)
        update(service, from: store)
        XCTAssertNotNil(system.shields[sleepLock])
    }

    /// 前の日と今日で時刻が違っても、続いている休みは残り、今日の分は別に登録する
    func testRunningLockAndTheNewTimeAreSeparate() async throws {
        let store = realStore(try promise()), service = makeService()
        clock = try at(0, 23)
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        update(service, from: store)
        clock = try at(1, 0, 30)
        var moved = try promise()
        moved.startTime = "21:00"
        moved.endTime = "22:00"
        try await store.updateSchedule(moved, now: clock)
        update(service, from: store)
        XCTAssertNotNil(system.shields[sleepLock])
        XCTAssertTrue(system.monitored.contains("promiseLock_s_2100_0600"))
        XCTAssertNil(system.shields["promiseLock_s_2100_0600"])
    }

    func testAppsRemovedAfterMidnightStayInTheRunningLock() throws {
        clock = try at(0, 23)
        let service = makeService()
        service.setSelection(try apps("x", "y"), for: "s", keepsToday: false)
        update(service, [try promise()])
        clock = try at(1, 0, 30)
        service.setSelection(try apps("y"), for: "s", keepsToday: true)
        update(service, [try promise()])
        XCTAssertEqual(system.shields[sleepLock], try apps("x", "y"))
    }

    /// 「使える時間」と「時間帯ロック」を上限まで増やしても、掛かっている休みは外れない
    func testFillingThePlacesDoesNotReleaseTheRunningLock() throws {
        clock = try at(0, 23)
        let service = makeService()
        for id in ["s", "t"] { service.setSelection(try apps("x"), for: id, keepsToday: false) }
        let schedules = [try promise(), try promise("t", "08:00", "09:00", until: nil)]
        update(service, schedules)
        system.reservedPlaces = 20
        update(service, schedules)
        XCTAssertNotNil(system.shields[sleepLock])
        XCTAssertEqual(system.monitored, [sleepLock])
        XCTAssertEqual(service.entries.map(\.problem), [nil, .overLimit], "まだ始まっていない分は、場所を空ける")
    }

    /// 見直しの間に開始の時刻が来ても、拡張が掛けた休みを外したままにしない
    func testLockThatStartsDuringARefreshIsKept() throws {
        clock = try at(0, 22, 30).addingTimeInterval(-30)
        let service = makeService(), started = try at(0, 22, 30).addingTimeInterval(1)
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        system.onStart = { self.clock = started }
        update(service, [try promise()])
        XCTAssertNotNil(system.shields[sleepLock])
    }

    // MARK: - 登録

    func testLockIsRegisteredOnceAndShieldsOnlyWhileRunning() throws {
        clock = try at(0, 12)
        let service = makeService()
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        var savedBeforeStart = 0
        system.onStart = { savedBeforeStart = PromiseLockSettingsStore(defaults: UserDefaults(suiteName: self.suite)).load().groups.count }
        update(service, [try promise()])
        XCTAssertEqual(system.started, [sleepLock])
        XCTAssertEqual(savedBeforeStart, 1, "登録するとすぐ拡張が呼ばれるので、先に書く")
        XCTAssertTrue(system.shields.isEmpty)
        XCTAssertEqual(service.entries.first?.group.days.count, PromiseLockPlan.horizonDays + 1)

        clock = try at(0, 23)
        update(service, [try promise()])
        XCTAssertEqual(system.shields[sleepLock], try apps("x"))
        clock = try at(1, 7)
        update(makeService(), [try promise()])
        XCTAssertTrue(system.shields.isEmpty)
        XCTAssertEqual(system.started, [sleepLock], "内容が同じ監視は登録し直さない")
    }

    func testRemovedPromiseStopsAndEmptyPlanTouchesNothing() throws {
        clock = try at(0, 23)
        let service = makeService()
        update(service, [])
        XCTAssertTrue(system.monitored.isEmpty)
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        update(service, [try promise()])
        XCTAssertNotNil(system.shields[sleepLock])
        system.monitored.append("appLockFrame_1")
        update(service, [])
        XCTAssertEqual(system.monitored, ["appLockFrame_1"], "ほかの監視には触らない")
        XCTAssertTrue(system.shields.isEmpty)
    }

    func testLockWithoutAppsOnThisDeviceIsShownButNotRegistered() throws {
        clock = try at(0, 12)
        let service = makeService()
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [.missingApps])
        XCTAssertTrue(system.monitored.isEmpty)
    }

    func testNearestLocksAreRegisteredWhenPlacesRunOut() throws {
        clock = try at(0, 12)
        system.monitored = (0..<19).map { "scheduledLockFrame_\($0)" }
        let service = makeService()
        for id in ["s", "t"] { service.setSelection(try apps("x"), for: id, keepsToday: false) }
        XCTAssertTrue(service.hasRoom(for: "s"))
        update(service, [try promise(), try promise("t", "20:00", "21:00")])
        XCTAssertEqual(service.entries.map(\.group.scheduleID), ["t", "s"])
        XCTAssertEqual(service.entries.map(\.problem), [nil, .overLimit])
        XCTAssertEqual(system.monitored.count, 20)
        XCTAssertFalse(service.hasRoom(for: "new"))
        XCTAssertTrue(service.hasRoom(for: "t"))
    }

    func testFailedRegistrationIsNotShieldedAndIsRetried() throws {
        clock = try at(0, 23)
        let service = makeService()
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        system.error = .unauthorized
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [.unauthorized])
        XCTAssertTrue(system.shields.isEmpty, "終わりに外す人がいないロックを掛けない")
        system.error = nil
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [nil])
        XCTAssertNotNil(system.shields[sleepLock])
    }

    func testExtensionCannotRestoreALockWhileItIsBeingRemoved() throws {
        clock = try at(0, 23)
        let service = makeService()
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        update(service, [try promise()])
        let selection = try apps("x")
        var groupsWhileStopping: [PromiseLockGroup]?
        system.onStop = {
            groupsWhileStopping = PromiseLockSettingsStore(defaults: UserDefaults(suiteName: self.suite)).load().groups
            self.system.shields[self.sleepLock] = selection   // 監視を止める直前に、拡張が掛け直した
        }
        update(service, [])
        XCTAssertEqual(groupsWhileStopping, [], "先に一覧から消す")
        XCTAssertTrue(system.shields.isEmpty)
    }

    func testFailedTimeZoneChangeIsRetried() throws {
        clock = try at(0, 12)
        var zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let service = PromiseLockService(system: system, store: PromiseLockSettingsStore(defaults: UserDefaults(suiteName: suite)),
                                         now: { self.clock }, timeZone: { zone })
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        update(service, [try promise()])
        zone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        system.error = .failed
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [.failed])
        system.error = nil
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [nil])
        XCTAssertEqual(system.started.count, 2)
    }

    func testPlacesForOtherLocksAreKeptEvenOnDaysTheyDoNotRun() throws {
        clock = try at(0, 12)
        system.reservedPlaces = 20
        let service = makeService()
        service.setSelection(try apps("x"), for: "s", keepsToday: false)
        XCTAssertFalse(service.hasRoom(for: "s"))
        update(service, [try promise()])
        XCTAssertEqual(service.entries.map(\.problem), [.overLimit])
    }

    func testNothingIsUpdatedUntilTheSchedulesAreKnown() {
        XCTAssertFalse(PromiseLockService.canUpdate(readiness: .waiting, hasSchedules: true))
        XCTAssertFalse(PromiseLockService.canUpdate(readiness: .local, hasSchedules: false), "控えが空のときは、サーバーを待つ")
        XCTAssertTrue(PromiseLockService.canUpdate(readiness: .local, hasSchedules: true))
        XCTAssertTrue(PromiseLockService.canUpdate(readiness: .server, hasSchedules: false))
    }

    func testSigningOutKeepsTheRunningLockUntilItsEnd() throws {
        clock = try at(0, 23)
        let service = makeService()
        for id in ["s", "t"] { service.setSelection(try apps("x"), for: id, keepsToday: false) }
        update(service, [try promise(), try promise("t", "08:00", "09:00", until: nil)])
        service.signOut()
        XCTAssertEqual(system.monitored, [sleepLock])
        XCTAssertNotNil(system.shields[sleepLock])
        // 別の利用者でサインインしても、終わるまで残る
        clock = try at(1, 5)
        update(service, [], owner: "b")
        XCTAssertNotNil(system.shields[sleepLock])
        clock = try at(1, 6)
        update(service, [], owner: "b")
        XCTAssertTrue(system.monitored.isEmpty)
        XCTAssertTrue(system.shields.isEmpty)
        XCTAssertEqual(service.selection(for: "s"), try apps("x"), "戻ってきたときに、選び直さずに済む")
    }

    func testAppsRemovedDuringTheLockStayUntilTomorrow() throws {
        clock = try at(0, 23)
        let service = makeService()
        service.setSelection(try apps("x", "y"), for: "s", keepsToday: false)
        service.setSelection(try apps("y", "z"), for: "s", keepsToday: true)
        update(service, [try promise()])
        XCTAssertEqual(system.shields[sleepLock], try apps("x", "y", "z"))
        clock = try at(1, 1)
        update(service, [try promise()])
        XCTAssertEqual(system.shields[sleepLock], try apps("x", "y", "z"), "0時を過ぎても、続いている休みは緩まない")
        clock = try at(1, 23)
        update(service, [try promise()])
        XCTAssertEqual(system.shields[sleepLock], try apps("y", "z"))
    }

    // MARK: - 予定の設定

    private func form(_ store: FirestoreService, _ service: PromiseLockService, editing schedule: Schedule? = nil) -> ScheduleFormViewModel {
        ScheduleFormViewModel(editing: schedule, firestoreService: store, lockService: service)
    }

    func testFormNeedsAppsLengthAndRoomForANewLock() throws {
        let service = makeService()
        let model = form(FirestoreService(schedules: [], categories: [], records: []), service)
        model.title = "寝る準備"
        model.categoryId = "sleep"
        model.isProtectedTime = true
        model.startTime = ScheduleFormViewModel.date(fromHHmm: "22:30")
        model.endTime = ScheduleFormViewModel.date(fromHHmm: "22:40")
        model.lock = PromiseLock()
        XCTAssertFalse(model.validate())
        XCTAssertTrue(try XCTUnwrap(model.validationErrors[.lock]).contains("15分以上"))
        model.lock?.until = "06:00"
        XCTAssertFalse(model.validate())
        XCTAssertEqual(model.validationErrors[.lock], "休みにするアプリを選んでください")
        model.lockApps = try apps("x")
        XCTAssertNil(model.validationErrors[.lock], "選んだら、知らせを消す")
        XCTAssertTrue(model.validate())
        system.monitored = (0..<20).map { "scheduledLockFrame_\($0)" }
        XCTAssertFalse(model.validate())
        XCTAssertEqual(model.validationErrors[.lock], "アプリ休みは合計20件までです。ほかの休みを減らしてください")
        model.isProtectedTime = false
        XCTAssertTrue(model.validate())
    }

    /// 1回だけなら15分より短くできる。その回は休みにしない
    func testOneOccurrenceCanBeShorterThanTheLockMinimum() async throws {
        let schedule = try promise(until: nil), tomorrow = try at(1, 12)
        let store = realStore(schedule)
        let model = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: tomorrow, lockService: makeService())
        model.endTime = ScheduleFormViewModel.date(fromHHmm: "22:40")
        XCTAssertTrue(model.validate())
        XCTAssertTrue(model.singleOccurrenceSkipsLock, "その日は休みにならないことを知らせる")
        let savedAll = await model.save(scope: .all)
        XCTAssertFalse(savedAll)
        XCTAssertEqual(model.validationErrors[.lock], ScheduleFormViewModel.shortLockMessage)
        let savedOnce = await model.save(scope: .thisOnly)
        XCTAssertTrue(savedOnce)
        let changed = try XCTUnwrap(store.schedules(on: tomorrow).first)
        XCTAssertEqual(changed.endTime, "22:40")
        XCTAssertNil(changed.lockTimes)

        // 短くした回を開いて、名前だけを「今後すべて」で直せる
        let renaming = ScheduleFormViewModel(editing: changed, firestoreService: store, targetDate: tomorrow, lockService: makeService())
        renaming.title = "寝る"
        let renamed = await renaming.save(scope: .all)
        XCTAssertTrue(renamed)
        XCTAssertEqual(store.schedules.first?.endTime, "23:30")
    }

    func testSavingKeepsTheAppsOnTheDeviceAndExplainsRemoval() async throws {
        let schedule = try promise()
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: "a")
        let service = makeService()
        clock = Date()
        // 入れ直した後は、アプリを選んでいなくても、ほかの変更は保存できる
        let renaming = form(store, service, editing: schedule)
        renaming.title = "寝る"
        XCTAssertTrue(renaming.validate())
        XCTAssertFalse(renaming.changesLockApps)

        let choosing = form(store, service, editing: schedule)
        choosing.lockApps = try apps("x", "y")
        XCTAssertTrue(choosing.changesLockApps)
        XCTAssertFalse(choosing.allowsSingleOccurrenceEdit, "1回だけの変更には含めない")
        XCTAssertFalse(choosing.changesPromiseFromTomorrow, "足すのは今日から")
        let saved = await choosing.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(service.selection(for: "s"), try apps("x", "y"))

        let removing = form(store, service, editing: schedule)
        XCTAssertEqual(removing.lockApps, try apps("x", "y"))
        removing.lockApps = try apps("y")
        XCTAssertTrue(removing.changesPromiseFromTomorrow)
        let removed = await removing.save(scope: .all)
        XCTAssertTrue(removed)
        XCTAssertEqual(service.selection(for: "s", on: Date().dateKey), try apps("x", "y"))
        XCTAssertEqual(service.selection(for: "s"), try apps("y"))
        removing.lockApps = FamilyActivitySelection()
        XCTAssertFalse(removing.validate())
    }
}
