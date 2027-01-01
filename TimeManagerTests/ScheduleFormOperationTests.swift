import Combine
import Foundation
import XCTest
@testable import TimeManager

@MainActor
final class ScheduleFormOperationTests: XCTestCase {
    private let owner = "isolated-form-operations"
    private enum WriteFailure: Error { case rejected }

    // MARK: - 「今後すべて」と「この回のみ」（詳細設計13-1・13-2）

    private func dailySchedule() throws -> Schedule {
        var schedule = Schedule(
            id: "daily", title: "朝活", startTime: "07:00", endTime: "07:30", repeatType: .daily, repeatDays: [],
            categoryId: "study", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: []
        )
        schedule.createdAt = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -30, to: Date()))
        return schedule
    }

    private func day(_ offset: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: Date()))
    }

    /// 開始を動かしても、長さを保つ（詳細設計14-1）
    func testMovingTheStartKeepsTheLength() {
        let schedule = Schedule(id: "gym", title: "ジム", startTime: "19:00", endTime: "20:00", repeatType: .weekly, repeatDays: [.tue],
                                categoryId: "exercise", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
        let store = FirestoreService(schedules: [schedule], categories: [], records: [])
        let edit = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        edit.startTime = ScheduleFormViewModel.date(fromHHmm: "19:30")
        edit.startTimeDidChange()
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: edit.endTime), "20:30")
        edit.endTime = ScheduleFormViewModel.date(fromHHmm: "21:00")
        edit.startTime = ScheduleFormViewModel.date(fromHHmm: "20:00")
        edit.startTimeDidChange()
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: edit.endTime), "21:30", "終了を直した後は、その長さを保つ")

        let untouched = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        let opened = untouched.input
        XCTAssertEqual(untouched.input, opened, "開いただけでは、変更ありとしない")
        untouched.title = "ジムと風呂"
        XCTAssertNotEqual(untouched.input, opened)
        untouched.title = "ジム"
        XCTAssertEqual(untouched.input, opened, "元に戻したら、捨てる確認は要らない")

        let new = ScheduleFormViewModel(firestoreService: store)
        new.startTime = ScheduleFormViewModel.date(fromHHmm: "19:30")
        new.startTimeDidChange()
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: new.endTime), "20:00")
        new.setLength(90)
        new.moveStart(by: 15)
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: new.startTime), "19:45")
        XCTAssertEqual(new.lengthMinutes, 90, "選んだ長さを30分に戻さない")
        new.moveStart(by: 240)
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: new.startTime), "23:45")
        XCTAssertEqual(ScheduleFormViewModel.hhmm(from: new.endTime), "01:15", "日をまたいでも長さは同じ")
        new.setLength(5)
        new.moveEnd(by: -5)
        XCTAssertEqual(new.lengthMinutes, 5, "長さを0にしない")
    }

    /// 「設定」の初期値は新しい予定だけに使う。「約束と連動」から開いたら、アプリ休みを入れておく
    func testStartingValuesApplyOnlyToNewSchedules() throws {
        let store = FirestoreService(schedules: [], categories: [], records: [])
        let starting = PromiseDefaults(lengthMinutes: 60, nag: PromiseNag(everyMinutes: 3, times: 3))
        let new = ScheduleFormViewModel(firestoreService: store, starting: starting, startsWithLock: true)
        XCTAssertEqual(new.lengthMinutes, 60)
        XCTAssertEqual(new.nag, starting.nag)
        XCTAssertEqual(new.lock, PromiseLock())
        XCTAssertNil(ScheduleFormViewModel(firestoreService: store, starting: starting).lock)

        let saved = Schedule(id: "old", title: "読書", startTime: "21:00", endTime: "21:30", repeatType: .daily, repeatDays: [], categoryId: "c",
                             isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
        let edit = ScheduleFormViewModel(editing: saved, firestoreService: store, starting: starting, startsWithLock: true)
        XCTAssertEqual(edit.lengthMinutes, 30)
        XCTAssertEqual(edit.nag, .standard)
        XCTAssertNil(edit.lock)
    }

    func testStartingValuesAreKeptAndBrokenOnesAreIgnored() throws {
        let name = "promise-defaults-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(PromiseDefaults.load(from: defaults), PromiseDefaults(lengthMinutes: 30, nag: .standard))
        let chosen = PromiseDefaults(lengthMinutes: 15, nag: PromiseNag(everyMinutes: 10, times: 3))
        chosen.save(to: defaults)
        XCTAssertEqual(PromiseDefaults.load(from: defaults), chosen)
        PromiseDefaults(lengthMinutes: 0, nag: .standard).save(to: defaults)
        XCTAssertEqual(PromiseDefaults.load(from: defaults), PromiseDefaults(), "長さ0分の予定を作らせない")
    }

    // MARK: - 曜日を押す操作（基本設計12-1）

    func testTappedDaysDecideTheRepeat() {
        let form = ScheduleFormViewModel(firestoreService: FirestoreService(schedules: [], categories: [], records: []))
        XCTAssertTrue(form.selectedDays.isEmpty)
        XCTAssertEqual(form.input.repeatType, .once)
        form.toggleDay(.mon)
        XCTAssertEqual(form.input.repeatType, .weekly)
        XCTAssertEqual(form.input.repeatDays, [.mon])
        XCTAssertTrue(form.canRestOnHolidays)
        form.setWeekdayCondition(.businessDaysOnly)
        form.toggleDay(.sat)
        XCTAssertEqual(form.input.repeatDays, [.mon, .sat], "土曜を選べるように、「祝日は休み」を外す")
        XCTAssertEqual(form.weekdayCondition, .includeHolidays)
        XCTAssertFalse(form.canRestOnHolidays)
        for day in [Weekday.tue, .wed, .thu, .fri, .sun] { form.toggleDay(day) }
        XCTAssertEqual(form.input.repeatType, .daily)
        XCTAssertEqual(form.selectedDays.count, 7)
        form.toggleDay(.wed)
        XCTAssertEqual(form.input.repeatType, .weekly)
        XCTAssertFalse(form.input.repeatDays.contains(.wed))
        for day in form.selectedDays { form.toggleDay(day) }
        XCTAssertEqual(form.input.repeatType, .once, "1つも選ばなければ1回だけ")
        XCTAssertNotNil(form.input.date)
    }

    func testChoosingHowItRepeats() throws {
        let new = ScheduleFormViewModel(firestoreService: FirestoreService(schedules: [], categories: [], records: []), targetDate: try day(1))
        XCTAssertEqual(new.repeatChoice, .once)
        new.chooseRepeat(.weekly)
        XCTAssertEqual(new.input.repeatDays, [try day(1).weekday], "開いている日の曜日から始める")
        new.chooseRepeat(.daily)
        XCTAssertEqual(new.input.repeatType, .daily)
        new.chooseRepeat(.once)
        XCTAssertEqual(new.input.repeatType, .once)

        var schedule = try dailySchedule()
        schedule.repeatType = .weekly
        schedule.repeatDays = [.mon, .tue]
        schedule.weekdayCondition = .businessDaysOnly
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        let opened = form.input
        for choice in [RepeatType.daily, .once] {
            form.chooseRepeat(choice)
            XCTAssertEqual(form.repeatChoice, choice)
            form.chooseRepeat(.weekly)
            XCTAssertEqual(form.input, opened, "「曜日」に戻すと、開いたときの曜日と「祝日は休み」に戻る")
        }
        form.toggleDay(.wed)
        form.chooseRepeat(.daily)
        form.chooseRepeat(.weekly)
        XCTAssertEqual(form.selectedDays, [.mon, .tue, .wed], "途中で足した曜日も覚えておく")
    }

    /// いつもの日の上書きで全部の曜日が外れていても、「1回だけ」に見せない。見せると、「1回だけ」を押しても変わらない
    func testScheduleWithoutRemainingWeekdaysStillLooksRepeating() throws {
        func exclusion(_ day: Weekday) throws -> ScheduleOccurrenceExclusion {
            ScheduleOccurrenceExclusion(from: try self.day(-7).dateKey, until: nil, weekday: day, holidayScope: .any)
        }
        var daily = try dailySchedule()
        daily.occurrenceExclusions = try Weekday.allCases.map(exclusion)
        var weekly = try dailySchedule()
        weekly.repeatType = .weekly
        weekly.repeatDays = []
        for schedule in [daily, weekly] {
            let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
            let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
            XCTAssertTrue(form.selectedDays.isEmpty)
            XCTAssertEqual(form.repeatChoice, .weekly)
            form.chooseRepeat(.once)
            XCTAssertEqual(form.repeatChoice, .once)
            XCTAssertEqual(form.input.repeatType, .once)
        }
    }

    func testTappingAnExcludedDayOfADailyScheduleBringsItBack() async throws {
        var schedule = try dailySchedule()
        let excluded = try day(2)
        schedule.occurrenceExclusions = [
            ScheduleOccurrenceExclusion(from: try day(-7).dateKey, until: nil, weekday: excluded.weekday, holidayScope: .any)
        ]
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        XCTAssertEqual(form.selectedDays.count, 6)
        form.toggleDay(excluded.weekday)
        XCTAssertEqual(form.input.repeatType, .daily)
        XCTAssertTrue(form.stillExcludedWeekdays.isEmpty)
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertNotNil(store.schedules(on: excluded).first)
    }

    /// 開いただけ、または押して元に戻しただけでは、変更ありにしない
    func testOpeningAndTappingBackLeavesEveryKindOfScheduleUnchanged() throws {
        let base = try dailySchedule()
        func make(_ edit: (inout Schedule) -> Void) -> Schedule { var value = base; edit(&value); return value }
        let excluded = ScheduleOccurrenceExclusion(from: try day(-7).dateKey, until: nil, weekday: .sun, holidayScope: .any)
        let kinds: [(String, Schedule)] = [
            ("毎日", base),
            ("外れた曜日がある毎日", make { $0.occurrenceExclusions = [excluded] }),
            ("曜日", make { $0.repeatType = .weekly; $0.repeatDays = [.mon, .wed] }),
            ("7日すべての毎週", make { $0.repeatType = .weekly; $0.repeatDays = Weekday.allCases }),
            ("祝日は休み", make { $0.repeatType = .weekly; $0.repeatDays = [.mon, .tue]; $0.weekdayCondition = .businessDaysOnly }),
            ("日をまたぐ", make { $0.startTime = "23:30"; $0.endTime = "00:30" }),
            ("約束でない", make { $0.isProtectedTime = false }),
            ("重なった通知", make { $0.preNotifyMinutesList = [10, 10]; $0.followUpMinutesList = [5] }),
            ("催促なし", make { $0.support = PromiseSupport(nag: nil) })
        ]
        for (name, schedule) in kinds {
            let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
            let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
            let opened = form.input
            XCTAssertEqual(opened.startTime, schedule.startTime, name)
            XCTAssertEqual(opened.preNotifyMinutesList, schedule.preNotifyMinutesList, name)
            XCTAssertEqual(opened.support, schedule.support, name)
            XCTAssertTrue(form.allowsSingleOccurrenceEdit, name)
            for day in [Weekday.sat, .mon] {
                form.toggleDay(day)
                form.toggleDay(day)
                XCTAssertEqual(form.input, opened, "\(name)：\(day.shortLabel)曜を押して戻した")
            }
            form.toggleNotifies()
            form.toggleNotifies()
            form.moveStart(by: 15)
            form.moveStart(by: -15)
            XCTAssertEqual(form.input, opened, name)
            form.toggleDay(.fri)
            form.title = "別の名前"
            form.lock = PromiseLock()
            form.revert()
            XCTAssertEqual(form.input, opened, "\(name)：元に戻す")
        }
    }

    /// 土日が外れている「毎日」で「祝日は休み」を選んだら、曜日を押し直しても黙って消えない
    func testHolidayRestIsNotDroppedSilently() throws {
        var schedule = try dailySchedule()
        schedule.occurrenceExclusions = try [Weekday.sat, .sun].map {
            ScheduleOccurrenceExclusion(from: try day(-7).dateKey, until: nil, weekday: $0, holidayScope: .any)
        }
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        form.toggleDay(.mon)
        form.setWeekdayCondition(.businessDaysOnly)
        form.toggleDay(.mon)
        XCTAssertEqual(form.input.repeatType, .weekly)
        XCTAssertEqual(form.input.weekdayCondition, .businessDaysOnly)
        XCTAssertEqual(form.input.repeatDays.count, 5)
    }

    func testNoticesComeBackAsTheyWere() {
        let form = ScheduleFormViewModel(firestoreService: FirestoreService(schedules: [], categories: [], records: []))
        form.nag = PromiseNag(everyMinutes: 3, times: 3)
        form.preNotifyMinutesList = [30]
        XCTAssertTrue(form.notifies)
        form.toggleNotifies()
        XCTAssertFalse(form.notifies)
        XCTAssertTrue(form.input.preNotifyMinutesList.isEmpty && form.input.followUpMinutesList.isEmpty)
        form.toggleNotifies()
        XCTAssertEqual(form.nag, PromiseNag(everyMinutes: 3, times: 3))
        XCTAssertEqual(form.preNotifyMinutesList, [30])
        XCTAssertEqual(form.followUpMinutesList, [5])
    }

    func testFutureEditFromAnIndividuallyMovedDayChangesOnlyTheEditedField() async throws {
        let schedule = try dailySchedule()
        let moved = try day(3)
        let exception = ScheduleException(
            originalScheduleId: schedule.id, date: moved.dateKey,
            overrideFields: ["title": "朝活", "startTime": "10:00", "endTime": "10:30", "repeatType": "daily", "repeatDays": ""]
        )
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner,
                                     scheduleExceptions: [exception])
        let opened = try XCTUnwrap(store.schedules(on: moved).first)
        let form = ScheduleFormViewModel(editing: opened, firestoreService: store, targetDate: moved)
        form.title = "読書"
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.schedules(on: try day(4)).first?.title, "読書")
        XCTAssertEqual(store.schedules(on: try day(4)).first?.startTime, "07:00")
        XCTAssertEqual(store.schedules(on: moved).first?.title, "読書", "開いた日にも変えた項目を反映する")
        XCTAssertEqual(store.schedules(on: moved).first?.startTime, "10:00", "その日だけの時刻は残す")
    }

    func testFutureEditAndDeleteKeepEarlierDays() async throws {
        let schedule = try dailySchedule()
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        form.startTime = ScheduleFormViewModel.date(fromHHmm: "06:00")
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.schedules(on: try day(-1)).first?.startTime, "07:00")
        XCTAssertEqual(store.schedules(on: try day(2)).first?.startTime, "06:00")

        try await store.deleteSchedule(id: schedule.id)
        XCTAssertEqual(store.schedules(on: try day(-1)).first?.startTime, "07:00")
        XCTAssertTrue(store.schedules(on: try day(2)).isEmpty)
        XCTAssertEqual(store.categoryReferences()?["study"], [.history])
    }

    func testSingleEventBeforeTheChangeTakesEffectIsRejectedWithAReason() async throws {
        var schedule = try dailySchedule()
        schedule.startTime = "00:00"
        schedule.endTime = "00:01"
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: Date())
        form.repeatsEnabled = false
        form.startTime = ScheduleFormViewModel.date(fromHHmm: "20:00")
        form.endTime = ScheduleFormViewModel.date(fromHHmm: "20:30")
        let saved = await form.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertTrue(form.saveErrorMessage?.contains("以降の日付を選んでください") == true)
        XCTAssertEqual(store.schedules, [schedule], "断った変更で予定を消さない")
        form.onceDate = try day(1)
        let retried = await form.save(scope: .all)
        XCTAssertTrue(retried)
        XCTAssertEqual(store.schedules(on: try day(1)).first?.startTime, "20:00")
    }

    func testDeletedScheduleCannotBeDeletedOrChangedAgainFromThePast() async throws {
        // 今日の約束が残っている間は、今日で終わることを伝える（ERR-44）
        let schedule = try dailySchedule()
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        try await store.deleteSchedule(id: schedule.id)
        let ending = store.schedules
        let opened = try XCTUnwrap(store.schedules(on: try day(-3)).first)
        let form = ScheduleFormViewModel(editing: opened, firestoreService: store, targetDate: try day(-3))
        let deleted = await form.delete(scope: .all)
        XCTAssertFalse(deleted)
        XCTAssertEqual(form.saveErrorMessage, ScheduleFormViewModel.endsTomorrowMessage)
        XCTAssertFalse(form.showDocumentNotFoundAlert)
        XCTAssertEqual(store.schedules, ending)

        // 前の日までに終わった予定は、削除済みとして扱う（ERR-11）
        var ended = schedule
        ended.endedFrom = try day(-1).dateKey
        let past = FirestoreService(schedules: [ended], categories: [], records: [], savedScheduleUserID: owner)
        let old = ScheduleFormViewModel(editing: try XCTUnwrap(past.schedules(on: try day(-3)).first), firestoreService: past, targetDate: try day(-3))
        let deletedAgain = await old.delete(scope: .all)
        XCTAssertFalse(deletedAgain)
        XCTAssertTrue(old.showDocumentNotFoundAlert)
        old.title = "寝る"
        let saved = await old.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertEqual(past.schedules, [ended])
    }

    func testChangingTheWeekdayOrPeriodIsNotOfferedForASingleOccurrence() throws {
        var schedule = try dailySchedule()
        schedule.repeatType = .weekly
        schedule.repeatDays = [.sat]
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        XCTAssertTrue(form.allowsSingleOccurrenceEdit)
        form.repeatDays = [.sun]
        XCTAssertFalse(form.allowsSingleOccurrenceEdit)
        form.repeatDays = [.sat]
        form.repeatType = .daily
        XCTAssertFalse(form.allowsSingleOccurrenceEdit)
    }

    func testExcludedWeekdayIsShownUnselectedAndReturnsWhenReselected() async throws {
        var schedule = try dailySchedule()
        schedule.repeatType = .weekly
        schedule.repeatDays = Weekday.allCases
        let excluded = try day(2)
        schedule.occurrenceExclusions = [
            ScheduleOccurrenceExclusion(from: try day(-7).dateKey, until: nil, weekday: excluded.weekday, holidayScope: .any)
        ]
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        XCTAssertTrue(store.schedules(on: excluded).isEmpty)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        XCTAssertFalse(form.repeatDays.contains(excluded.weekday))
        XCTAssertTrue(form.excludedWeekdayNotice?.contains("上書きで外れています") == true)

        form.title = "読書"
        let renamed = await form.save(scope: .all)
        XCTAssertTrue(renamed)
        XCTAssertTrue(store.schedules(on: excluded).isEmpty, "選び直すまでは戻さない")

        let again = ScheduleFormViewModel(editing: try XCTUnwrap(store.storedSchedule(id: schedule.id)), firestoreService: store,
                                          targetDate: try day(1))
        again.repeatDays.insert(excluded.weekday)
        XCTAssertFalse(again.allowsSingleOccurrenceEdit)
        let restored = await again.save(scope: .all)
        XCTAssertTrue(restored)
        XCTAssertEqual(store.schedules(on: excluded).first?.title, "読書")
        XCTAssertTrue(store.schedules(on: try day(-5)).isEmpty, "過去の回は変えない")
    }

    func testExcludedWeekdayOfADailyScheduleReturnsWithTheButton() async throws {
        var schedule = try dailySchedule()
        let excluded = try day(2)
        schedule.occurrenceExclusions = [
            ScheduleOccurrenceExclusion(from: try day(-7).dateKey, until: nil, weekday: excluded.weekday, holidayScope: .any)
        ]
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store, targetDate: try day(1))
        XCTAssertEqual(form.stillExcludedWeekdays, [excluded.weekday])
        form.restoreExcludedWeekdays()
        XCTAssertTrue(form.stillExcludedWeekdays.isEmpty)
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertNotNil(store.schedules(on: excluded).first)
    }

    func testDeletedCategoryMustBeReselected() throws {
        let schedule = try dailySchedule()
        let store = FirestoreService(schedules: [schedule], categories: [Category(id: "work", name: "仕事", colorHex: "#4DABF7", isDefault: true)],
                                     records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        XCTAssertFalse(form.validate())
        form.categoryId = "work"
        XCTAssertTrue(form.validate())
    }

    func testScheduleWeekdaySwitchDropsWeekendsAndRequiresAWeekday() async {
        let store = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: owner)
        let form = ScheduleFormViewModel(firestoreService: store)
        form.title = "勉強"
        form.categoryId = "study"
        form.repeatsEnabled = true
        form.repeatType = .weekly
        form.repeatDays = [.tue, .sat]

        form.setWeekdayCondition(.businessDaysOnly)
        XCTAssertEqual(form.repeatDays, [.tue])
        XCTAssertEqual(form.weekdayConditionNotice, "平日のみのため、土曜を外しました。")
        XCTAssertFalse(form.weekdayCondition.allowsSelection(of: .sat))

        form.setWeekdayCondition(.includeHolidays)
        XCTAssertTrue(form.weekdayCondition.allowsSelection(of: .sat))
        form.repeatDays = [.sat, .sun]
        form.setWeekdayCondition(.businessDaysOnly)
        XCTAssertTrue(form.repeatDays.isEmpty)
        XCTAssertEqual(form.businessDaysError, WeeklyDayCondition.invalidBusinessDaysMessage)
        let saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertTrue(store.schedules.isEmpty)

        form.repeatDays = [.tue]
        let corrected = await form.save()
        XCTAssertTrue(corrected)
        XCTAssertEqual(store.schedules.first?.repeatDays, [.tue])
        XCTAssertEqual(store.schedules.first?.weekdayCondition, .businessDaysOnly)
    }

    func testLegacyWeekdaysAreNormalizedInDraftsWhileStoredRulesAreKeptOnOpen() throws {
        let openedDay = try PrivateEventDay("2026-11-03")
        let schedule = Schedule(
            id: "legacy-schedule", title: "勉強", startTime: "09:00", endTime: "10:00",
            repeatType: .weekly, repeatDays: [.tue, .sat], categoryId: "study", isProtectedTime: false,
            preNotifyMinutesList: [], followUpMinutesList: [], weekdayCondition: .businessDaysOnly
        )
        var event = PrivateEvent(id: "legacy-private", title: "買い物", date: openedDay.raw)
        event.privateRecurrence = PrivateEventRecurrence(
            rule: .init(frequency: .weekly, weekdays: [3, 7], weekdayCondition: .businessDaysOnly), originAnchor: openedDay
        )
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], privateEvents: [event], savedScheduleUserID: owner)
        let scheduleForm = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        let privateForm = PrivateEventFormViewModel(event: event, service: store)
        XCTAssertEqual(scheduleForm.repeatDays, [.tue])
        XCTAssertEqual(privateForm.repeatWeekdays, [3])
        XCTAssertTrue(scheduleForm.weekdayConditionNotice?.contains("保存済みの設定に土曜") == true)
        XCTAssertEqual(privateForm.weekdayConditionNotice, scheduleForm.weekdayConditionNotice)
        XCTAssertEqual(store.schedules, [schedule])
        XCTAssertEqual(store.privateEvents, [event])

        privateForm.setWeekdayCondition(.includeHolidays)
        privateForm.toggleWeekday(7)
        privateForm.toggleWeekday(3)
        privateForm.setWeekdayCondition(.businessDaysOnly)
        privateForm.toggleWeekday(7)
        XCTAssertTrue(privateForm.repeatWeekdays.isEmpty)
        XCTAssertEqual(privateForm.businessDaysError, WeeklyDayCondition.invalidBusinessDaysMessage)
        XCTAssertEqual(store.privateEvents, [event])
    }

    func testEditingOnlyTheTitlePreservesLegacyWeekdaysAndChangingWeekdaysNormalizesThem() async throws {
        let day = try PrivateEventDay("2026-11-10")
        let schedule = Schedule(
            id: "legacy-schedule", title: "勉強", startTime: "09:00", endTime: "10:00",
            repeatType: .weekly, repeatDays: [.tue, .sat], categoryId: "study", isProtectedTime: false,
            preNotifyMinutesList: [], followUpMinutesList: [], weekdayCondition: .businessDaysOnly
        )
        var event = PrivateEvent(id: "legacy-private", title: "買い物", date: day.raw)
        event.privateRecurrence = .init(
            rule: .init(frequency: .weekly, weekdays: [3, 7], weekdayCondition: .businessDaysOnly), originAnchor: day
        )
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], privateEvents: [event], savedScheduleUserID: owner)
        let context = PrivateEventOwnerContext(id: owner)
        let occurrence = try XCTUnwrap(event.privateSeriesEditingContext(owner: context))
        let scheduleEditor = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        let privateEditor = PrivateEventFormViewModel(occurrence: occurrence, service: store)
        scheduleEditor.title = "英語"
        privateEditor.title = "日用品の買い物"

        let savedScheduleTitle = await scheduleEditor.save(scope: .all)
        let savedPrivateTitle = await privateEditor.save()
        XCTAssertTrue(savedScheduleTitle)
        XCTAssertTrue(savedPrivateTitle)
        let updatedSchedule = try XCTUnwrap(store.schedules.first)
        let updatedEvent = try XCTUnwrap(store.privateEvents.first)
        XCTAssertEqual(updatedSchedule.title, "英語")
        XCTAssertEqual(updatedSchedule.repeatDays, [.tue, .sat])
        XCTAssertEqual(updatedEvent.title, "日用品の買い物")
        XCTAssertEqual(updatedEvent.privateRecurrence?.rule.weekdays, [3, 7])

        let updatedOccurrence = try XCTUnwrap(updatedEvent.privateSeriesEditingContext(owner: context))
        let weekdayEditor = ScheduleFormViewModel(editing: updatedSchedule, firestoreService: store)
        let privateWeekdayEditor = PrivateEventFormViewModel(occurrence: updatedOccurrence, service: store)
        weekdayEditor.repeatDays.insert(.thu)
        privateWeekdayEditor.toggleWeekday(5)
        let savedScheduleWeekdays = await weekdayEditor.save(scope: .all)
        let savedPrivateWeekdays = await privateWeekdayEditor.save()
        XCTAssertTrue(savedScheduleWeekdays)
        XCTAssertTrue(savedPrivateWeekdays)
        XCTAssertEqual(store.schedules.first?.repeatDays, [.tue, .thu])
        XCTAssertEqual(store.privateEvents.first?.privateRecurrence?.rule.weekdays, [3, 5])
    }

    func testUnstoredWeekdayConditionDefaultsToIncludeHolidays() async throws {
        let schedule = Schedule(
            id: "unconfigured-schedule", title: "勉強", startTime: "09:00", endTime: "10:00",
            repeatType: .weekly, repeatDays: [.sat], categoryId: "study", isProtectedTime: false,
            preNotifyMinutesList: [], followUpMinutesList: []
        )
        let day = try PrivateEventDay("2026-11-07")
        var event = PrivateEvent(id: "unconfigured-private", title: "買い物", date: day.raw)
        event.privateRecurrence = .init(rule: .init(frequency: .weekly, weekdays: [7]), originAnchor: day)
        let store = FirestoreService(schedules: [schedule], categories: [], records: [], privateEvents: [event], savedScheduleUserID: owner)
        let occurrence = try XCTUnwrap(event.privateSeriesEditingContext(owner: .init(id: owner)))
        let scheduleEditor = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        let privateEditor = PrivateEventFormViewModel(occurrence: occurrence, service: store)
        XCTAssertEqual(scheduleEditor.weekdayCondition, .includeHolidays)
        XCTAssertEqual(privateEditor.weekdayCondition, .includeHolidays)
        XCTAssertEqual(scheduleEditor.repeatDays, [.sat])
        XCTAssertEqual(privateEditor.repeatWeekdays, [7])
        scheduleEditor.title = "英語"
        privateEditor.title = "日用品の買い物"
        let savedSchedule = await scheduleEditor.save(scope: .all)
        let savedPrivate = await privateEditor.save()
        XCTAssertTrue(savedSchedule)
        XCTAssertTrue(savedPrivate)
        XCTAssertNil(store.schedules.first?.weekdayCondition)
        XCTAssertNil(store.privateEvents.first?.privateRecurrence?.rule.weekdayCondition)
    }

    func testScheduleSaveAndDeleteFailuresCanRetryAndSuccessStaysQuiet() async {
        var rejectsWrites = true
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEventUserID: owner, memoryWrite: { _ in
            if rejectsWrites { throw WriteFailure.rejected }
        })
        var messages: [String] = []
        let observer = NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded)
            .compactMap { $0.object as? String }.sink { messages.append($0) }
        defer { observer.cancel() }

        let form = ScheduleFormViewModel(firestoreService: store)
        form.title = "勉強"
        form.categoryId = "study"
        let firstSave = await form.save()
        XCTAssertFalse(firstSave)
        XCTAssertEqual(form.title, "勉強")
        XCTAssertNotNil(form.saveErrorMessage)
        XCTAssertTrue(store.schedules.isEmpty)
        XCTAssertTrue(messages.isEmpty)

        rejectsWrites = false
        let retrySave = await form.retryFailedOperation()
        XCTAssertTrue(retrySave)
        XCTAssertNil(form.saveErrorMessage)
        guard let schedule = store.schedules.first else { return XCTFail("保存した予定がありません") }

        let editor = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        rejectsWrites = true
        let firstDelete = await editor.delete(scope: .all)
        XCTAssertFalse(firstDelete)
        XCTAssertTrue(editor.saveErrorMessage?.hasPrefix("削除") == true)
        XCTAssertEqual(store.schedules, [schedule])

        rejectsWrites = false
        let retryDelete = await editor.retryFailedOperation()
        XCTAssertTrue(retryDelete)
        XCTAssertNil(editor.saveErrorMessage)
        XCTAssertTrue(store.schedules.isEmpty)
        // 一覧を見れば分かるので、成功の知らせは出さない（詳細設計16-4）
        XCTAssertTrue(messages.isEmpty)
    }

    func testPrivateSaveAndDeleteFailuresCanRetryAndSuccessStaysQuiet() async {
        var rejectsWrites = true
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEventUserID: owner, privateEventWrite: { _ in
            if rejectsWrites { throw WriteFailure.rejected }
        })
        var messages: [String] = []
        let observer = NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded)
            .compactMap { $0.object as? String }.sink { messages.append($0) }
        defer { observer.cancel() }

        let form = PrivateEventFormViewModel(service: store)
        form.title = "買い物"
        let firstSave = await form.save()
        XCTAssertFalse(firstSave)
        XCTAssertTrue(form.canRetryOperation)
        XCTAssertEqual(form.title, "買い物")
        XCTAssertTrue(store.privateEvents.isEmpty)
        XCTAssertTrue(messages.isEmpty)

        rejectsWrites = false
        let retrySave = await form.retryFailedOperation()
        XCTAssertTrue(retrySave)
        XCTAssertFalse(form.canRetryOperation)
        XCTAssertNil(form.errorMessage)
        guard let event = store.privateEvents.first else { return XCTFail("保存した私用予定がありません") }

        let editor = PrivateEventFormViewModel(event: event, service: store)
        rejectsWrites = true
        let firstDelete = await editor.delete()
        XCTAssertFalse(firstDelete)
        XCTAssertTrue(editor.errorMessage?.hasPrefix("削除") == true)
        XCTAssertEqual(store.privateEvents, [event])

        rejectsWrites = false
        let retryDelete = await editor.retryFailedOperation()
        XCTAssertTrue(retryDelete)
        XCTAssertFalse(editor.canRetryOperation)
        XCTAssertNil(editor.errorMessage)
        XCTAssertTrue(store.privateEvents.isEmpty)
        XCTAssertTrue(messages.isEmpty)
    }

    // MARK: - 絵と色・プライベート（詳細設計15-7-3）

    /// 実際に保存される最初のカテゴリは、見本データとIDが違う。どちらでも絵が出ることを確かめる
    func testDefaultCategoriesHaveIconsWithTheirRealIDs() throws {
        func category(_ id: String, _ name: String, isDefault: Bool = true, icon: String? = nil) -> TimeManager.Category {
            TimeManager.Category(id: id, name: name, colorHex: "#FF6B6B", isDefault: isDefault, icon: icon)
        }
        XCTAssertEqual((1...5).map { category("default_\($0)", "x").shownIcon }, [.book, .run, .work, .moon, .dots], "名前を変えても絵は残る")
        XCTAssertEqual(category("ランダムなID", "睡眠").shownIcon, .moon, "IDを固定する前に作られたカテゴリ")
        XCTAssertEqual(MockData.categories.filter(\.isDefault).map(\.shownIcon), [.book, .run, .work, .moon, .dots])
        XCTAssertNil(category("cat_1", "読書", isDefault: false).shownIcon, "自分で作ったものは、選ぶまで頭文字")
        XCTAssertEqual(category("cat_1", "英語", isDefault: false, icon: "music").shownIcon, .music)
        XCTAssertEqual(category("default_1", "読書", icon: "heart").shownIcon, .heart)
        XCTAssertEqual(category("default_1", "読書", icon: "これから足す絵").shownIcon, .book)

        let old = try JSONDecoder().decode(TimeManager.Category.self, from: Data(##"{"id":"a","name":"b","colorHex":"#FF6B6B","isDefault":false}"##.utf8))
        XCTAssertNil(old.icon, "絵の項目がない古い文書も読める")
    }

    func testSameCategoryNameIsRefusedOnlyWhenItChanges() {
        let first = TimeManager.Category(id: "a", name: "英語", colorHex: "#FF6B6B", isDefault: false)
        let second = TimeManager.Category(id: "b", name: "英語", colorHex: "#FF6B6B", isDefault: false)
        let form = CategoryViewModel(firestoreService: FirestoreService(schedules: [], categories: [first, second], records: []))
        XCTAssertNotNil(form.validateName("英語"))
        XCTAssertNotNil(form.validateName(" 英語 "))
        XCTAssertNil(form.validateName("英語", editing: second), "前から重なっている名前は、色だけ変えて保存できる")
        XCTAssertNil(form.validateName("数学", editing: second))
        XCTAssertNotNil(form.validateName("  "))
    }

    func testTappingDaysAndWeekdaysOfAPrivateEvent() throws {
        let event = PrivateEvent(id: "trip", title: "旅行", date: "2026-12-29")
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event], savedScheduleUserID: "u")
        let form = PrivateEventFormViewModel(event: event, service: store)
        form.pick(try PrivateEventDay("2026-12-31"))
        XCTAssertEqual([form.date, form.endDate], ["2026-12-31", "2026-12-31"], "開いたときの日からの期間にしない")
        form.pick(try PrivateEventDay("2027-01-02"))
        XCTAssertEqual([form.date, form.endDate], ["2026-12-31", "2027-01-02"])
        form.pick(try PrivateEventDay("2026-12-30"))
        XCTAssertEqual([form.date, form.endDate], ["2026-12-30", "2026-12-30"])
        XCTAssertEqual(form.selectedWeekdays, [.wed], "曜日を触るまでは、開始日の曜日に合わせる")

        form.frequency = .weekly
        XCTAssertTrue(form.canRestOnHolidays)
        form.setWeekdayCondition(.businessDaysOnly)
        let before = form.input
        form.tapWeekday(.sat)
        XCTAssertEqual(form.selectedWeekdays, [.wed, .sat])
        XCTAssertEqual(form.weekdayCondition, .includeHolidays)
        XCTAssertFalse(form.canRestOnHolidays)
        form.tapWeekday(.sat)
        XCTAssertEqual(form.input, before, "押して戻したら「祝日は休み」も戻る")
        form.tapWeekday(.mon)
        form.tapWeekday(.wed)
        form.tapWeekday(.wed)
        form.tapWeekday(.mon)
        XCTAssertEqual(form.input, before)

        form.turnOnRepeatLimit()
        XCTAssertEqual(form.repeatUntil, "2027-01-29")
        form.repeatUntil = "2027-03-01"
        form.endsOnDate = false
        form.turnOnRepeatLimit()
        XCTAssertEqual(form.repeatUntil, "2027-03-01", "選んだ期限は残す")
    }

    /// 期限の日に始まる回を開いて期限のボタンを押しても、期限を勝手に延ばさない
    func testOpeningTheRepeatLimitDoesNotMoveIt() throws {
        var event = PrivateEvent(id: "class", title: "教室", date: "2026-12-31")
        event.privateRecurrence = PrivateEventRecurrence(
            rule: .init(frequency: .daily, until: try PrivateEventDay("2026-12-31")), originAnchor: try PrivateEventDay("2026-12-31"))
        let form = PrivateEventFormViewModel(event: event, service: FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event]))
        let opened = form.input
        form.turnOnRepeatLimit()
        XCTAssertEqual(form.repeatUntil, "2026-12-31")
        XCTAssertEqual(form.input, opened)
    }

    func testCategoryIconIsSavedAndReadBack() async throws {
        let store = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: "u")
        let form = CategoryViewModel(firestoreService: store)
        var category = TimeManager.Category(id: "eng", name: "英語", colorHex: "#D6336C", isDefault: false, icon: "music")
        let added = await form.save(category, isNew: true)
        XCTAssertTrue(added)
        category.icon = "book"
        let updated = await form.save(category, isNew: false)
        XCTAssertTrue(updated)
        XCTAssertEqual(store.categories, [category])
        XCTAssertEqual(try JSONDecoder().decode(TimeManager.Category.self, from: JSONEncoder().encode(category)), category)
    }

    /// 計測は、止めた結果だけを知らせる（詳細設計16-4）
    func testOnlyStoppingARecordHasAResultMessage() throws {
        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: dailySchedule(), startDate: day(0)))
        let end = occurrence.interval.end
        var record = Record(scheduleId: occurrence.schedule.id, date: occurrence.startDateKey, status: .inProgress)
        record.actualStartAt = occurrence.interval.start

        XCTAssertNil(HomeViewModel.resultMessage(.inProgress, occurrence: occurrence, previous: nil, at: end))
        XCTAssertNil(HomeViewModel.resultMessage(.notStarted, occurrence: occurrence, previous: record, at: end))
        XCTAssertEqual(HomeViewModel.resultMessage(.done, occurrence: occurrence, previous: record, at: end), "「朝活」：遅れなしで終わりました")
    }
}
