import Combine
import XCTest
@testable import TimeManager

/// 今日の約束を守る決まりが、保存・削除・画面の入力のどこからでも効くこと（FR-32・詳細設計15-2）
@MainActor
final class PromiseStoreTests: XCTestCase {
    private let owner = "isolated-promise"
    private let calendar = Calendar.current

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

    private func appliedRow() throws -> AppliedScheduleRow {
        let id = UUID().uuidString
        let content = SavedScheduleRow(rowID: id, title: "寝る準備", startTime: "22:30", endTime: "23:30", categoryId: "sleep",
                                       isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
        let weekday = try XCTUnwrap(Weekday(calendarWeekday: calendar.component(.weekday, from: Date())))
        return AppliedScheduleRow(sourceID: UUID().uuidString, rowID: id, weekday: weekday,
                                  versions: [AppliedScheduleVersion(validFrom: try now(-30).dateKey, weekdayCondition: .includeHolidays, content: content)])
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
        let saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(try occurrence(store, 0)?.id, row.id, "今日の回は元のまま")
        XCTAssertEqual(try occurrence(store, 0)?.promiseSupport.nag, .standard)
        let next = try XCTUnwrap(occurrence(store, 7))
        XCTAssertNotEqual(next.id, row.id)
        XCTAssertEqual(next.startTime, "22:30")
        XCTAssertNil(next.promiseSupport.nag)
        XCTAssertEqual(store.schedules(on: try now(7)).count, 1)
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
        XCTAssertNil(form.input.support)
        form.isProtectedTime = true
        XCTAssertEqual(form.input.promiseSupport.nag, .standard)
        form.nag = PromiseNag(everyMinutes: 10, times: 3)
        XCTAssertEqual(form.input.promiseSupport.nag, PromiseNag(everyMinutes: 10, times: 3))
        form.isProtectedTime = false
        XCTAssertNil(form.input.support)
    }
}
