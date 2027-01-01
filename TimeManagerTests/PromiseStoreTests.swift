import Combine
import XCTest
@testable import TimeManager

/// 今日の約束を守る決まりが、保存・削除・画面の入力のどこからでも効くこと（FR-32・詳細設計15-2）
@MainActor
final class PromiseStoreTests: XCTestCase {
    private let owner = "isolated-promise"
    private let calendar = Calendar.current
    private let endsTomorrow = "この予定は今日で終わります。明日からの予定があれば、そちらを開いて変えてください"

    /// 0時の前後で動かしても、今日の回がまだ始まっていない時刻
    private func now(_ offset: Int = 0) throws -> Date {
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date())))
        return day.addingTimeInterval(12 * 3600)
    }

    private func promise(_ type: RepeatType = .daily, created: Int = -30) throws -> Schedule {
        Schedule(id: "s", title: "寝る準備", startTime: "22:30", endTime: "23:30", repeatType: type, repeatDays: [],
                 date: type == .once ? try now().dateKey : nil, categoryId: "sleep", isProtectedTime: true,
                 preNotifyMinutesList: [], followUpMinutesList: [], createdAt: try now(created))
    }

    private func store(_ schedules: [Schedule], applied: [AppliedScheduleRow] = []) -> FirestoreService {
        FirestoreService(schedules: schedules, categories: [], records: [], savedScheduleUserID: owner, appliedScheduleRows: applied)
    }

    private func occurrence(_ store: FirestoreService, _ offset: Int) throws -> Schedule? { store.schedules(on: try now(offset)).first }

    private func assertFixed(_ work: () async throws -> Void, line: UInt = #line) async {
        do { try await work(); XCTFail("今日の約束は変えられない", line: line) }
        catch FirestoreServiceError.promiseTodayIsFixed {}
        catch { XCTFail("\(error)", line: line) }
    }

    func testMovingAndDeletingStartTomorrow() async throws {
        let store = store([try promise()])
        var moved = try promise()
        moved.startTime = "23:00"
        try await store.updateSchedule(moved, now: try now())
        XCTAssertEqual(try occurrence(store, 0)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(store, 1)?.startTime, "23:00")
        try await store.updateSchedule(try promise(), now: try now())
        XCTAssertNil(store.schedules.first?.pastVersions, "元に戻したら、明日からの変更も残さない")
        try await store.deleteSchedule(id: "s", now: try now())
        XCTAssertNotNil(try occurrence(store, 0))
        XCTAssertNil(try occurrence(store, 1))
    }

    func testSingleDayChangesCannotWeakenToday() async throws {
        let store = store([try promise()])
        func exception(_ offset: Int, _ fields: [String: String]) throws -> ScheduleException {
            ScheduleException(originalScheduleId: "s", date: try now(offset).dateKey, overrideFields: fields)
        }
        await assertFixed { try await store.addScheduleException(try exception(0, ["isDeleted": "true"]), now: try self.now()) }
        await assertFixed { try await store.addScheduleException(try exception(0, ["startTime": "23:00"]), now: try self.now()) }
        await assertFixed { try await store.addScheduleException(try exception(0, ["isProtectedTime": "false"]), now: try self.now()) }
        try await store.addScheduleException(try exception(0, ["title": "寝る"]), now: try now())
        XCTAssertEqual(try occurrence(store, 0)?.title, "寝る")
        try await store.addScheduleException(try exception(1, ["isDeleted": "true"]), now: try now())
        XCTAssertNil(try occurrence(store, 1), "明日の1回は休める")
        XCTAssertNotNil(try occurrence(store, 2))
    }

    func testOvernightPromiseFromYesterdayCannotBeWeakenedWhileItRuns() async throws {
        var overnight = try promise()
        overnight.endTime = "06:00"
        let store = store([overnight]), early = try now().addingTimeInterval(-9 * 3600)
        let skip = ScheduleException(originalScheduleId: "s", date: try now(-1).dateKey, overrideFields: ["isDeleted": "true"])
        await assertFixed { try await store.addScheduleException(skip, now: early) }
        try await store.addScheduleException(skip, now: try now())
        XCTAssertNil(try occurrence(store, -1), "終わった後は、これまでどおり直せる")
    }

    func testPromiseForTodayOnlyCannotBeDeletedUnlessItWasMadeToday() async throws {
        let old = store([try promise(.once)])
        await assertFixed { try await old.deleteSchedule(id: "s", now: try self.now()) }
        XCTAssertEqual(old.schedules.count, 1)
        let new = store([try promise(.once, created: 0)])
        try await new.deleteSchedule(id: "s", now: try now())
        XCTAssertTrue(new.schedules.isEmpty)
    }

    // MARK: - いつもの日から入れた約束

    /// - Parameters:
    ///   - offset: 何日後の曜日の行か
    ///   - start: 何日後から入っているか
    private func appliedRow(on offset: Int = 0, from start: Int = -30) throws -> AppliedScheduleRow {
        let id = UUID().uuidString
        let content = SavedScheduleRow(rowID: id, title: "寝る準備", startTime: "22:30", endTime: "23:30", categoryId: "sleep",
                                       isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
        return AppliedScheduleRow(sourceID: UUID().uuidString, rowID: id, weekday: try now(offset).weekday,
                                  versions: [AppliedScheduleVersion(validFrom: try now(start).dateKey, weekdayCondition: .includeHolidays, content: content)])
    }

    func testAppliedPromiseFollowsTheSameRule() async throws {
        let row = try appliedRow(), store = store([], applied: [row])
        var moved = try XCTUnwrap(occurrence(store, 0))
        moved.startTime = "23:00"
        moved.followUpMinutesList = [5]
        XCTAssertTrue(store.weakensPromiseToday(id: row.id, to: moved))
        try await store.updateSchedule(moved)
        XCTAssertEqual(try occurrence(store, 0)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(store, 0)?.followUpMinutesList, [5], "足した通知は今日から")
        XCTAssertEqual(try occurrence(store, 7)?.startTime, "23:00")
        XCTAssertEqual(try occurrence(store, -7)?.followUpMinutesList, [])
        try await store.deleteSchedule(id: row.id)
        XCTAssertNotNil(try occurrence(store, 0))
        XCTAssertNil(try occurrence(store, 7))
    }

    func testChangingTheNagOfAnAppliedPromiseTurnsItIntoAnOrdinarySchedule() async throws {
        let row = try appliedRow(), store = store([], applied: [row])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: Date())
        XCTAssertEqual(form.nag, .standard)
        form.nag = nil
        let asked = await form.save()
        XCTAssertFalse(asked)
        XCTAssertTrue(form.isReviewingChange, "「いつもの日」から入れた約束でも、今日と明日からを見せる")
        XCTAssertEqual(form.changeSummary?.tomorrow.notifies, false)
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(try occurrence(store, 0)?.id, row.id, "今日の回は元のまま")
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.nag, .standard)
        let next = try XCTUnwrap(occurrence(store, 7))
        XCTAssertNotEqual(next.id, row.id)
        XCTAssertEqual(next.startTime, "22:30")
        XCTAssertNil(next.promiseSupport.nag)
        XCTAssertEqual(store.schedules(on: try now(7)).count, 1)
    }

    /// 明日から普通の予定に切り替わった行を、同じ日にもう一度変えても、予定が二重にならない
    func testClosedRowCannotBeChangedAgainOnTheSameDay() async throws {
        let row = try appliedRow(), store = store([], applied: [row])
        func form() throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: Date())
        }
        let first = try form()
        first.nag = nil
        let switched = await first.save(scope: .all)
        XCTAssertTrue(switched)

        let second = try form()
        second.nag = PromiseNag(everyMinutes: 10, times: 3)
        let again = await second.save(scope: .all)
        XCTAssertFalse(again)
        XCTAssertEqual(second.saveErrorMessage, endsTomorrow)

        let renamed = try form()
        renamed.title = "寝る"
        let savedName = await renamed.save(scope: .all)
        XCTAssertFalse(savedName)
        XCTAssertEqual(renamed.saveErrorMessage, endsTomorrow)
        let deleted = await (try form()).delete(scope: .all)
        XCTAssertFalse(deleted)

        XCTAssertEqual(store.schedules(on: try now(7)).count, 1)
        XCTAssertNil(try occurrence(store, 7)?.promiseSupport.nag)
        XCTAssertEqual(try occurrence(store, 0)?.id, row.id)
        let today = await { let form = try? form(); form?.title = "寝る"; return await form?.save(scope: .thisOnly) }()
        XCTAssertEqual(today, true, "今日の回だけの名前の変更はできる")
    }

    /// 「今後すべて」で消した約束の、残っている今日の回から、消した予定が戻らない
    func testDeletedPromiseDoesNotComeBackFromTodaysOccurrence() async throws {
        let row = try appliedRow()
        for store in [store([], applied: [row]), store([try promise()])] {
            func form() throws -> ScheduleFormViewModel {
                ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: Date())
            }
            let deleted = await (try form()).delete(scope: .all)
            XCTAssertTrue(deleted)
            let renamed = try form()
            renamed.title = "寝る"
            let saved = await renamed.save(scope: .all)
            XCTAssertFalse(saved)
            XCTAssertEqual(renamed.saveErrorMessage, endsTomorrow)
            XCTAssertFalse(renamed.showDocumentNotFoundAlert)
            XCTAssertNotNil(try occurrence(store, 0))
            XCTAssertNil(try occurrence(store, 7))
        }
    }

    /// 催促を強めて普通の予定に切り替わっても、前からある約束として今日は守る
    func testStrengtheningAnAppliedPromiseDoesNotMakeItNew() async throws {
        let row = try appliedRow(), store = store([], applied: [row]), noon = try now()
        let original = try XCTUnwrap(occurrence(store, 0))
        var stronger = original
        stronger.id = UUID().uuidString
        stronger.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6))
        try await store.switchAppliedScheduleToManual(original: original, replacement: stronger, ownerID: owner, confirmedAt: noon, originalDay: noon)
        XCTAssertEqual(try occurrence(store, 0)?.id, stronger.id, "強める変更は今日から")
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.nag?.everyMinutes, 3)
        XCTAssertNotNil(store.fixedPromiseToday(id: stronger.id, now: noon))
        try await store.deleteSchedule(id: stronger.id, now: noon)
        XCTAssertNotNil(try occurrence(store, 0))
        XCTAssertNil(try occurrence(store, 7))
        XCTAssertNotNil(try occurrence(store, -7), "切り替える前の回も残る")
    }

    /// 0時を過ぎても、前の日から続いている約束は「今後すべて」で弱められない
    func testRunningOvernightPromiseKeepsItsSupport() async throws {
        let yesterday = try now(-1), early = try now().addingTimeInterval(-11 * 3600 - 50 * 60)
        let weekday = try XCTUnwrap(Weekday(calendarWeekday: calendar.component(.weekday, from: yesterday)))
        var overnight = try promise(.weekly)
        overnight.repeatDays = [weekday]
        overnight.startTime = "23:00"
        overnight.endTime = "01:00"
        overnight.followUpMinutesList = [5]
        overnight.support = PromiseSupport(nag: PromiseNag(everyMinutes: 10, times: 3))

        var quiet = overnight
        quiet.support = PromiseSupport(nag: nil)
        var ordinary = overnight
        ordinary.isProtectedTime = false
        ordinary.support = nil
        ordinary.followUpMinutesList = []
        for edited in [quiet, ordinary] {
            let store = store([overnight])
            try await store.updateSchedule(edited, now: early)
            let running = try XCTUnwrap(occurrence(store, -1))
            XCTAssertTrue(running.isProtectedTime)
            XCTAssertEqual(running.promiseSupport.nag, PromiseNag(everyMinutes: 10, times: 3))
            XCTAssertEqual(running.followUpMinutesList, [5])
            XCTAssertNil(try occurrence(store, 6)?.promiseSupport.nag)
        }

        var once = overnight
        once.repeatType = .once
        once.repeatDays = []
        once.date = yesterday.dateKey
        let single = store([once])
        await assertFixed { try await single.deleteSchedule(id: "s", now: early) }
        var cut = once
        cut.support = PromiseSupport(nag: nil)
        await assertFixed { try await single.updateSchedule(cut, now: early) }
        XCTAssertNotNil(try occurrence(single, -1))
        try await single.deleteSchedule(id: "s", now: try now())
        XCTAssertTrue(single.schedules.isEmpty, "終わった後は消せる")
    }

    /// 前に終わった「いつもの日」の行は、削除済みとして扱う
    func testRowThatEndedEarlierIsTreatedAsDeleted() async throws {
        var row = try appliedRow()
        row.close(from: try now(-3).dateKey)
        let store = store([], applied: [row])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, -7)), firestoreService: store, targetDate: try now(-7))
        form.title = "寝る"
        let saved = await form.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertTrue(form.showDocumentNotFoundAlert)
    }

    /// 催促を変えた約束でも、明日の1回だけ約束を外せる。明日からの変更が決まった後の名前の変更は、今日から効く
    func testSingleDayRestAndRenamingAfterAPendingChange() async throws {
        var quick = try promise()
        quick.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6))
        let store = store([quick])
        func form(_ offset: Int) throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, offset)), firestoreService: store, targetDate: try now(offset))
        }
        let rest = try form(1)
        rest.isProtectedTime = false
        XCTAssertTrue(rest.allowsSingleOccurrenceEdit)
        let weaker = try form(0)
        weaker.nag = nil
        let saved = await weaker.save(scope: .all)
        XCTAssertTrue(saved)
        let renamed = try form(0)
        renamed.title = "寝る"
        XCTAssertFalse(renamed.changesPromiseFromTomorrow)
        XCTAssertTrue(renamed.allowsSingleOccurrenceEdit)
    }

    // MARK: - 画面

    func testFormExplainsWhenTheChangeStarts() async throws {
        let store = store([try promise()])
        func form(_ offset: Int = 0) throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, offset)), firestoreService: store, targetDate: try now(offset))
        }
        let today = try form()
        XCTAssertFalse(today.changesPromiseFromTomorrow)
        XCTAssertEqual(today.input, try form().input, "開いただけでは、変更ありとしない")
        XCTAssertFalse(today.allowsSingleOccurrenceDelete)
        today.title = "寝る"
        XCTAssertFalse(today.changesPromiseFromTomorrow)
        XCTAssertTrue(today.allowsSingleOccurrenceEdit)
        today.nag = PromiseNag(everyMinutes: 3, times: 6)
        XCTAssertFalse(today.changesPromiseFromTomorrow, "催促を強めるのは今日から")
        XCTAssertFalse(today.allowsSingleOccurrenceEdit, "催促は1回だけの変更に含めない")
        today.nag = nil
        XCTAssertTrue(today.changesPromiseFromTomorrow)
        let saved = await today.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.nag, .standard)
        XCTAssertEqual(try occurrence(store, 0)?.title, "寝る")
        XCTAssertNil(try occurrence(store, 1)?.promiseSupport.nag)
        XCTAssertNil(try form(1).nag)
        XCTAssertTrue(try form(1).allowsSingleOccurrenceDelete)
    }

    /// 画面を見れば分かる保存では知らせない。今日の約束が残って明日から変わるときだけ知らせる（詳細設計16-4）
    func testOnlyChangesThatStartTomorrowPostAMessage() async throws {
        let store = store([try promise()])
        var messages: [String] = []
        let observer = NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded)
            .compactMap { $0.object as? String }.sink { messages.append($0) }
        defer { observer.cancel() }
        func form() throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        }
        let renamed = try form()
        renamed.title = "寝る"
        let savedName = await renamed.save(scope: .all)
        XCTAssertTrue(savedName)
        XCTAssertTrue(messages.isEmpty)

        let weakened = try form()
        weakened.nag = nil
        let savedNag = await weakened.save(scope: .all)
        XCTAssertTrue(savedNag)
        XCTAssertEqual(messages, ["「寝る」：今日の約束はそのままで、明日から変わります"])

        let deleted = await (try form()).delete(scope: .all)
        XCTAssertTrue(deleted)
        XCTAssertEqual(messages.last, "「寝る」：今日の約束は残り、明日からなくなります")
        XCTAssertNotNil(try occurrence(store, 0))
    }

    func testFormTellsWhyTodaysOnlyPromiseCannotBeChanged() async throws {
        let store = store([try promise(.once)])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        let deleted = await form.delete(scope: .all)
        XCTAssertFalse(deleted)
        XCTAssertEqual(form.saveErrorMessage, "今日の約束は、今日は削除できません")
        form.startTime = ScheduleFormViewModel.date(fromHHmm: "23:00")
        let saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(form.saveErrorMessage, "今日の約束は変更できません。明日からの予定として追加してください。")
        let retried = await form.retryFailedOperation()
        XCTAssertFalse(retried)
        XCTAssertEqual(store.schedules.first?.startTime, "22:30")
    }

    func testNewPromiseStartsWithTheStandardNagAndOrdinaryScheduleHasNone() async throws {
        let store = store([])
        let form = ScheduleFormViewModel(firestoreService: store)
        form.title = "読書"
        form.categoryId = "study"
        // カテゴリを1つ選べば、約束として保存できる形から始める（基本設計12-1）
        XCTAssertTrue(form.isProtectedTime)
        XCTAssertEqual(form.input.preNotifyMinutesList, [10])
        XCTAssertEqual(form.input.followUpMinutesList, [5])
        XCTAssertNil(form.input.promiseSupport.code)
        XCTAssertNil(form.input.promiseSupport.lock)
        XCTAssertEqual(form.input.promiseSupport.nag, .standard)
        form.nag = PromiseNag(everyMinutes: 10, times: 3)
        XCTAssertEqual(form.input.promiseSupport.nag, PromiseNag(everyMinutes: 10, times: 3))
        form.isProtectedTime = false
        XCTAssertNil(form.input.support)
        XCTAssertTrue(form.input.preNotifyMinutesList.isEmpty && form.input.followUpMinutesList.isEmpty)
    }

    // MARK: - 約束の変更の画面（SCR-13）

    /// くり返しの約束は、どの種類のどの日を開いて変えても、何も聞かずに保存しない（2027-01-01に実機で見つかった）
    func testChangingARepeatingPromiseNeverSavesWithoutAsking() async throws {
        var weekly = try promise(.weekly), today = try promise()
        weekly.repeatDays = [try now().weekday]
        today.createdAt = Date()
        let kinds: [(name: String, day: Int, store: FirestoreService)] = [
            ("毎日", 0, store([try promise()])), ("毎週", 0, store([weekly])), ("今日作った毎日", 0, store([today])),
            ("いつもの日", 0, store([], applied: [try appliedRow()])), ("今日入れたいつもの日", 0, store([], applied: [try appliedRow(from: 0)])),
            ("今日と違う曜日のいつもの日", 1, store([], applied: [try appliedRow(on: 1)]))
        ]
        let changes: [(name: String, apply: (ScheduleFormViewModel) -> Void)] = [
            ("知らせるを切る", { $0.toggleNotifies() }), ("30分遅らせる", { $0.moveStart(by: 30) }), ("約束をやめる", { $0.isProtectedTime = false }),
            ("曜日を足す", { $0.toggleDay($0.selectedDays.contains(.mon) ? .tue : .mon) })
        ]
        for kind in kinds {
            for day in [kind.day, kind.day + 7] {
                for change in changes {
                    let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(kind.store, day)), firestoreService: kind.store,
                                                     targetDate: try now(day), allowsAppliedPersonalization: true)
                    change.apply(form)
                    let saved = await form.save(), label = "\(kind.name)・\(day)日後・\(change.name)"
                    XCTAssertFalse(saved, "\(label)：聞かずに保存した")
                    XCTAssertTrue(form.isReviewingChange || form.pendingEditScopeSchedule != nil, "\(label)：何も出ない。\(form.validationErrors)")
                }
            }
        }
    }

    func testAskedChangeOfAnAppliedPromiseIsSavedForAllFollowingDays() async throws {
        let row = try appliedRow(on: 1), store = store([], applied: [row])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 1)), firestoreService: store, targetDate: try now(1),
                                         allowsAppliedPersonalization: true)
        form.toggleNotifies()
        _ = await form.save()
        XCTAssertFalse(form.allowsSingleOccurrenceEdit, "補助は、1回だけの変更に使えない")
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved, form.saveErrorMessage ?? "")
        for day in [1, 8] {
            XCTAssertEqual(store.schedules(on: try now(day)).count, 1)
            XCTAssertNil(try occurrence(store, day)?.promiseSupport.nag)
        }
    }

    func testWeakeningAPromiseShowsTodayAndTomorrowBeforeSaving() async throws {
        let store = store([try promise()])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        form.moveStart(by: 30)
        let asked = await form.save()
        XCTAssertFalse(asked)
        XCTAssertTrue(form.isReviewingChange)
        XCTAssertNil(form.pendingEditScopeSchedule, "範囲を聞く画面と一緒には出さない")
        XCTAssertNil(form.saveErrorMessage)
        let summary = try XCTUnwrap(form.changeSummary)
        XCTAssertEqual(summary.today.start, "22:30")
        XCTAssertEqual(summary.tomorrow.start, "23:00")
        XCTAssertEqual(summary.tomorrow.end, "0:00")

        form.revert()
        XCTAssertFalse(form.changesPromiseFromTomorrow)
        XCTAssertEqual(form.changeSummary?.tomorrow, form.changeSummary?.today)
        form.moveStart(by: 30)
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(try occurrence(store, 0)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(store, 1)?.startTime, "23:00")
    }

    /// 切った補助を約束の変更の画面で入れ直しても、元と同じ物・同じ終わりに戻る
    func testHelpTurnedBackOnIsTheSameAsBefore() throws {
        var coded = try promise()
        let soap = PromiseCode(name: "洗顔料", kind: "ean13", value: "222")
        coded.support = PromiseSupport(nag: .standard, code: soap, lock: PromiseLock(until: "06:00"))
        let store = store([coded])
        let form = ScheduleFormViewModel(editing: coded, firestoreService: store, targetDate: try now())
        let opened = form.input
        form.toggleCode(registered: [paste, soap])
        form.toggleLock()
        XCTAssertNil(form.code)
        XCTAssertNil(form.lock)
        form.toggleCode(registered: [paste, soap])
        form.toggleLock()
        XCTAssertEqual(form.input, opened, "一覧の先頭の物や、約束の終了までに変えない")
        // 開いた後に入力がなくなっていても、予定が持つ物に戻す
        form.code = nil
        form.toggleCode(registered: [paste])
        XCTAssertEqual(form.code, soap)
    }

    /// 比較の画面に出した内容と、保存した後の今日・明日の回が合う
    func testReviewMatchesWhatIsSaved() async throws {
        let edits: [(String, (ScheduleFormViewModel) -> Void)] = [
            ("時刻", { $0.moveStart(by: -60) }),
            ("曜日", { form in Weekday.allCases.dropFirst(2).forEach(form.toggleDay) }),
            ("補助を切る", { $0.toggleNotifies() }),
            ("足すのと弱めるのを同時", { $0.moveStart(by: -60); $0.code = PromiseCode(name: "歯磨き粉", kind: "ean13", value: "111") }),
            ("約束をやめる", { $0.isProtectedTime = false })
        ]
        // 「いつもの日」から入れた約束は、弱めると明日から普通の予定に切り替わり、今日の回には何も足せない
        let kinds = try edits.map { ("普通の予定、" + $0.0, store([try promise()]), $0.1) }
            + edits.filter { $0.0 != "曜日" }.map { ("いつもの日、" + $0.0, store([], applied: [try appliedRow()]), $0.1) }
        for (name, store, edit) in kinds {
            let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: Date())
            edit(form)
            XCTAssertTrue(form.changesPromiseFromTomorrow, name)
            let summary = try XCTUnwrap(form.changeSummary, name)
            XCTAssertEqual(summary.addedToday.isEmpty, name != "普通の予定、足すのと弱めるのを同時", name)
            let saved = await form.save(scope: .all)
            XCTAssertTrue(saved, name)
            let today = PromiseChangeSummary.Side(try XCTUnwrap(occurrence(store, 0), name))
            XCTAssertEqual(today.start, summary.today.start, name)
            XCTAssertEqual([today.notifies, today.needsCode, today.locksApps, today.isPromise],
                           [summary.today.notifies, summary.today.needsCode, summary.today.locksApps, summary.today.isPromise], name)
            let later = try (1...7).compactMap { try occurrence(store, $0) }.first
            let next = PromiseChangeSummary.Side(try XCTUnwrap(later, name))
            XCTAssertEqual(next, summary.tomorrow, name)
        }
    }

    func testMissingScheduleIsReportedAfterTheReviewCloses() async throws {
        let store = store([try promise()])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        form.moveStart(by: 30)
        _ = await form.save()
        XCTAssertTrue(form.isReviewingChange)
        try await store.deleteSchedule(id: "s", now: try now(-40))   // 別の端末で、予定ごと消えた
        guard store.schedules.isEmpty else { return XCTFail("用意の誤り：予定が残っている") }
        let saved = await form.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertFalse(form.showDocumentNotFoundAlert, "手前の画面が閉じるまでは出さない")
        form.isReviewingChange = false
        form.reviewDidClose()
        XCTAssertTrue(form.showDocumentNotFoundAlert)
        XCTAssertNil(form.saveErrorMessage)
    }

    /// 入力の誤りが残ったまま削除に失敗しても、理由が見えるように誤りを消す
    func testFailedDeletionDoesNotKeepOldInputErrors() async throws {
        let once = try promise(.once), store = store([once])
        let form = ScheduleFormViewModel(editing: once, firestoreService: store, targetDate: try now())
        form.title = ""
        XCTAssertFalse(form.validate())
        let deleted = await form.delete(scope: .all)
        XCTAssertFalse(deleted)
        XCTAssertTrue(form.validationErrors.isEmpty)
        XCTAssertNotNil(form.saveErrorMessage)
    }

    func testTappingADayAndBackKeepsTheDateOfASinglePromise() throws {
        let once = try promise(.once), store = store([once])
        let form = ScheduleFormViewModel(editing: once, firestoreService: store, targetDate: try now())
        let opened = form.input
        form.toggleDay(.mon)
        form.toggleDay(.mon)
        XCTAssertEqual(form.input, opened)
        // くり返しの約束を1回だけに変えるときは、明日を初めの値にする
        let daily = ScheduleFormViewModel(editing: try promise(), firestoreService: self.store([try promise()]), targetDate: try now())
        Weekday.allCases.forEach(daily.toggleDay)
        XCTAssertEqual(daily.input.date, try now(1).dateKey)
    }

    func testSingleOccurrenceIsNotOfferedForTodayInTheReview() throws {
        let store = store([try promise()])
        func form(_ offset: Int) throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, offset)), firestoreService: store, targetDate: try now(offset))
        }
        XCTAssertFalse(try form(0).offersSingleOccurrenceInReview, "「元に戻す」の後でも出さない")
        let later = try form(2)
        later.moveStart(by: 30)
        XCTAssertTrue(later.offersSingleOccurrenceInReview)
    }

    func testAddingHelpAsksTheUsualScopeAndHasNoReview() async throws {
        let store = store([try promise()])
        let form = ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        form.code = paste
        let asked = await form.save()
        XCTAssertFalse(asked)
        XCTAssertFalse(form.isReviewingChange, "足すだけなら今日から効く")
        XCTAssertNotNil(form.pendingEditScopeSchedule)
    }

    // MARK: - バーコード（FR-30）

    private let paste = PromiseCode(name: "歯磨き粉", kind: "ean13", value: "111")

    func testFormKeepsTheCodeAndExplainsWhenRemovingIt() async throws {
        let store = store([try promise()])
        func form() throws -> ScheduleFormViewModel {
            ScheduleFormViewModel(editing: try XCTUnwrap(occurrence(store, 0)), firestoreService: store, targetDate: try now())
        }
        let adding = try form()
        XCTAssertNil(adding.code)
        adding.code = paste
        XCTAssertNotEqual(adding.input, try form().input)
        XCTAssertFalse(adding.changesPromiseFromTomorrow, "足すのは今日から")
        XCTAssertFalse(adding.allowsSingleOccurrenceEdit, "1回だけの変更には含めない")
        let saved = await adding.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.code, paste)

        let removing = try form()
        XCTAssertEqual(removing.code, paste)
        removing.code = nil
        XCTAssertTrue(removing.changesPromiseFromTomorrow)
        let removed = await removing.save(scope: .all)
        XCTAssertTrue(removed)
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.code, paste)
        XCTAssertNil(try occurrence(store, 1)?.promiseSupport.code)
    }

    func testStartingACodePromiseAsksForTheCameraFirst() throws {
        var coded = try promise()
        coded.support = PromiseSupport(nag: .standard, code: paste)
        let home = HomeViewModel(firestoreService: store([coded]), checkNotificationPermission: false)
        var asked: [String] = []
        home.presentScan = { occurrence, code, _ in asked.append(occurrence.schedule.id + code.name) }
        let target = try XCTUnwrap(ScheduleOccurrence(schedule: coded, startDate: now()))
        home.startRecord(for: target)
        XCTAssertEqual(asked, ["s歯磨き粉"])
        home.startRecord(for: try XCTUnwrap(ScheduleOccurrence(schedule: promise(), startDate: now())))
        XCTAssertEqual(asked.count, 1, "読む物がない約束では出さない")
        home.stopRecord(for: target)
        XCTAssertEqual(asked.count, 1, "終わりには要らない")
    }

    func testStartRequestFindsOnlyAnOccurrenceThatHasNotStarted() throws {
        let key = try now().dateKey
        let idle = HomeViewModel(firestoreService: store([try promise()]), checkNotificationPermission: false)
        XCTAssertEqual(idle.occurrence(for: StartRequest(scheduleId: "s", dateKey: key))?.startDateKey, key)
        XCTAssertNil(idle.occurrence(for: StartRequest(scheduleId: "gone", dateKey: key)))
        let running = HomeViewModel(firestoreService: FirestoreService(schedules: [try promise()], categories: [],
            records: [Record(scheduleId: "s", date: key, status: .inProgress)]), checkNotificationPermission: false)
        XCTAssertNil(running.occurrence(for: StartRequest(scheduleId: "s", dateKey: key)))
    }

    /// 通知センターに残った前の日の通知から、終わった回を始めない
    func testStartRequestRefusesAnOccurrenceThatIsOver() throws {
        let key = try now().dateKey, midnight = calendar.startOfDay(for: try now(1))
        func home(_ schedule: Schedule, at date: Date) -> HomeViewModel {
            HomeViewModel(firestoreService: store([schedule]), checkNotificationPermission: false, now: { date })
        }
        let request = StartRequest(scheduleId: "s", dateKey: key)
        XCTAssertNotNil(home(try promise(), at: midnight.addingTimeInterval(-60)).occurrence(for: request), "その日のうち")
        XCTAssertNil(home(try promise(), at: midnight.addingTimeInterval(8 * 3600)).occurrence(for: request))
        var overnight = try promise()
        overnight.endTime = "00:30"
        XCTAssertNotNil(home(overnight, at: midnight.addingTimeInterval(600)).occurrence(for: request), "0時をまたいで続いている回")
        XCTAssertNil(home(overnight, at: midnight.addingTimeInterval(3600)).occurrence(for: request))
    }

    /// 読み取りの画面を開いたまま日が変わったら、終わった回を始めない
    func testScanLeftOpenOvernightDoesNotStartTheOldOccurrence() async throws {
        var coded = try promise()
        coded.support = PromiseSupport(nag: nil, code: paste)
        let midnight = calendar.startOfDay(for: try now(1)), evening = midnight.addingTimeInterval(-3600)
        let service = store([coded])
        var clock = evening
        let home = HomeViewModel(firestoreService: service, checkNotificationPermission: false, now: { clock })
        var start: ((StartMethod, Date) -> Void)?
        home.presentScan = { start = $2 }
        var failures: [String] = []
        let token = NotificationCenter.default.addObserver(forName: .timeManagerOperationFailed, object: nil, queue: nil) {
            failures.append($0.object as? String ?? "")
        }
        defer { NotificationCenter.default.removeObserver(token) }
        home.startRecord(for: try XCTUnwrap(ScheduleOccurrence(schedule: coded, startDate: now())))
        clock = midnight.addingTimeInterval(7 * 3600)
        try XCTUnwrap(start)(.code, clock)
        XCTAssertEqual(failures, ["「寝る準備」は終わったので、開始を記録しませんでした"])
        try XCTUnwrap(start)(.code, evening.addingTimeInterval(60))
        XCTAssertEqual(failures.count, 1, "その日のうちに読めた分は断らない")
    }

    /// 読み取りの画面が手前にある間、理由の画面は開きも閉じもしない
    func testExcuseSheetWaitsWhileTheScanIsInFront() {
        let service = FirestoreService(schedules: [], categories: [], records: [])
        let opening = ExcuseViewModel(firestoreService: service, targets: [("s", "2026-12-30")])
        XCTAssertTrue(opening.isPresented)
        opening.isCovered = true
        opening.postpone()
        XCTAssertTrue(opening.pendingTargets.isEmpty)
        XCTAssertTrue(opening.isPresented, "先に閉じると、手前の読み取りも一緒に閉じる")
        opening.isCovered = false
        XCTAssertFalse(opening.isPresented)
    }

    func testExcuseSheetOpensAfterTheScanCloses() throws {
        var past = try promise()
        past.createdAt = try now(-1)
        past.followUpMinutesList = [5]   // 終了後の通知がある約束だけ、理由を聞く
        let service = store([past])
        let model = ExcuseViewModel(firestoreService: service, targets: [])
        model.isCovered = true
        model.refreshPendingTargets(asOf: try now())
        XCTAssertFalse(model.pendingTargets.isEmpty, "昨日の約束の理由を聞く")
        XCTAssertFalse(model.isPresented)
        model.isCovered = false
        XCTAssertTrue(model.isPresented)
    }

    func testStartRequestExpiresAfterTwoMinutes() {
        let inbox = NotificationService.shared
        let request = StartRequest(scheduleId: "s", dateKey: "2026-12-31")
        inbox.receiveStart(request)
        XCTAssertEqual(inbox.currentStartRequest(now: Date().addingTimeInterval(100)), request)
        XCTAssertNil(inbox.currentStartRequest(now: Date().addingTimeInterval(121)))
        XCTAssertNil(inbox.pendingStart, "切れた頼みは残さない")
    }

    /// ウィジェットへ渡す一覧に、読み取りが要るかが入ること
    func testWidgetEntriesSayWhetherTheCodeIsNeeded() throws {
        var coded = try promise()
        coded.support = PromiseSupport(nag: nil, code: paste)
        func needs(_ schedule: Schedule) throws -> Bool? {
            let target = try XCTUnwrap(ScheduleOccurrence(schedule: schedule, startDate: now()))
            return WidgetDataBridge.entries(for: [target], records: [], ownerID: owner).first?.needsCode
        }
        XCTAssertEqual(try needs(coded), true)
        XCTAssertEqual(try needs(try promise()), false)
    }

    func testRegisteredItemsBelongToTheAccountAndUsedOnesStay() throws {
        let suite = "barcode-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let items = BarcodeStore(defaults: defaults)
        let soap = PromiseCode(name: "洗顔料", kind: "ean13", value: "222")
        items.add(soap, ownerID: "a")
        XCTAssertEqual(items.items(ownerID: "a", schedules: []), [soap])
        XCTAssertEqual(items.items(ownerID: "b", schedules: []), [])
        XCTAssertEqual(BarcodeStore(defaults: defaults).items(ownerID: "a", schedules: []), [soap], "開き直しても残る")

        // 入れ直した後は、予定が持つ物から作り直す。同じ物は1つにまとめる
        var coded = try promise()
        coded.support = PromiseSupport(nag: nil, code: paste)
        XCTAssertEqual(items.items(ownerID: "a", schedules: [coded, coded]), [soap, paste])
        var renamed = soap
        renamed.name = "石けん"
        items.add(renamed, ownerID: "a")
        XCTAssertEqual(items.items(ownerID: "a", schedules: []), [renamed])

        XCTAssertTrue(BarcodeStore.isUsed(paste, by: [coded]))
        coded.support = PromiseSupport(nag: nil, code: soap)
        coded.pastVersions = nil
        XCTAssertFalse(BarcodeStore.isUsed(paste, by: [coded]))
        // 一覧で付け直した名前を、予定が前の名前を持っていても使う
        XCTAssertEqual(items.named(soap, ownerID: "a").name, "石けん")
        XCTAssertEqual(items.named(paste, ownerID: "a"), paste, "一覧になければ、予定が持つ名前")
        items.remove(renamed, ownerID: "a")
        XCTAssertEqual(items.items(ownerID: "a", schedules: []), [])
    }

    /// 終わった約束は、物を使用中にしない
    func testItemsOfFinishedPromisesCanBeRemoved() throws {
        let suite = "barcode-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let items = BarcodeStore(defaults: defaults), today = try now().dateKey
        func check(_ schedule: Schedule, _ expected: Bool, _ name: String) {
            XCTAssertEqual(BarcodeStore.isUsed(paste, by: [schedule], today: today), expected, name)
            XCTAssertEqual(items.items(ownerID: "a", schedules: [schedule], today: today).isEmpty, !expected, name)
        }
        var daily = try promise(), once = try promise(.once)
        daily.support = PromiseSupport(nag: nil, code: paste)
        once.support = daily.support
        check(once, false, "今日の1回だけの約束。読む物は予定が持っているので、一覧から消しても今日は読める")
        once.date = try now(1).dateKey
        check(once, true, "明日の1回だけの約束")
        check(daily, true, "続いている約束")
        daily.endedFrom = try now(1).dateKey
        check(daily, false, "今日の回だけが残っている約束")
        daily.endedFrom = today
        check(daily, false, "昨日までで終わった約束")
    }

    /// 使っている物を消すと、明日の回から読まずに始められる。今日の約束は、読む形のまま残る（FR-30・FR-32）
    func testDeletingAnItemInUseFreesItsPromisesFromTomorrow() async throws {
        let soap = PromiseCode(name: "洗顔料", kind: "ean13", value: "222"), lock = PromiseLock()
        func coded(_ id: String, _ code: PromiseCode, created: Int = -30) throws -> Schedule {
            var schedule = try promise(created: created)
            schedule.id = id
            schedule.support = PromiseSupport(nag: .standard, code: code, lock: lock)
            return schedule
        }
        let store = store([try coded("old", paste), try coded("new", paste, created: 0), try coded("other", soap)])
        func code(_ id: String, _ offset: Int) throws -> PromiseCode? {
            try XCTUnwrap(store.schedules(on: try now(offset)).first { $0.id == id }).promiseSupport.code
        }
        let wrongOwner = try await store.stopReading(paste, ownerID: "someone-else", now: try now())
        XCTAssertFalse(wrongOwner)
        XCTAssertEqual(try code("old", 1), paste)

        let isDone = try await store.stopReading(paste, ownerID: owner, now: try now())
        XCTAssertTrue(isDone)
        XCTAssertEqual(try code("old", 0), paste, "今日の約束は弱めない")
        XCTAssertNil(try code("old", 1))
        XCTAssertNil(try code("new", 0), "今日作った約束は、すぐに外れる")
        XCTAssertEqual(try code("other", 1), soap, "別の物を読む約束は変えない")
        let tomorrow = try XCTUnwrap(store.schedules(on: try now(1)).first { $0.id == "old" })
        XCTAssertEqual(tomorrow.promiseSupport, PromiseSupport(nag: .standard, lock: lock), "ほかの補助は残る")
        XCTAssertFalse(BarcodeStore.isUsed(paste, by: store.schedules, today: try now().dateKey))
    }

    /// 途中で失敗したら知らせ、もう一度頼むと残りだけを進める
    func testDeletingAnItemInUseCanBeRetriedAfterAFailure() async throws {
        struct Offline: Error {}
        var writes: [String] = [], fails = true
        let schedules = try ["a", "b"].map { id -> Schedule in
            var schedule = try promise()
            schedule.id = id
            schedule.support = PromiseSupport(nag: nil, code: paste)
            return schedule
        }
        let store = FirestoreService(schedules: schedules, categories: [], records: [], memoryWrite: { mutation in
            guard case .updateSchedule(let saved) = mutation else { return }
            if saved.id == "b", fails { throw Offline() }
            writes.append(saved.id)
        }, savedScheduleUserID: owner)
        do {
            _ = try await store.stopReading(paste, ownerID: owner, now: try now())
            XCTFail("失敗を知らせていない")
        } catch is Offline {}
        XCTAssertTrue(BarcodeStore.isUsed(paste, by: store.schedules, today: try now().dateKey))
        fails = false
        _ = try await store.stopReading(paste, ownerID: owner, now: try now())
        XCTAssertEqual(writes, ["a", "b"])
        XCTAssertFalse(BarcodeStore.isUsed(paste, by: store.schedules, today: try now().dateKey))
    }

    func testReviewCountsStartsWithoutTheCode() throws {
        let key = try now().dateKey
        func review(_ method: StartMethod?) -> GardenViewModel {
            var record = Record(scheduleId: "s", date: key, status: .done, actualStartAt: Date(), actualEndAt: Date())
            record.startMethod = method
            let model = GardenViewModel(firestoreService: FirestoreService(schedules: [(try? promise())!], categories: [], records: [record]))
            model.periodType = .month   // 切り替えると、その場で集計し直す
            return model
        }
        XCTAssertEqual(review(.withoutCode).startsWithoutCode.map { "\($0.label)\($0.count)" }, ["寝る準備1"])
        XCTAssertTrue(review(.code).startsWithoutCode.isEmpty)
        XCTAssertTrue(review(nil).startsWithoutCode.isEmpty)
    }
}
