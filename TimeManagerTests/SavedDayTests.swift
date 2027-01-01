import XCTest
@testable import TimeManager

/// 「いつもの日」の表と、名前・中身の直し、削除（基本設計14-4）
@MainActor
final class SavedDayTests: XCTestCase {
    private let owner = "saved-day-owner"

    private func row(_ title: String, _ start: String, _ end: String, promise: Bool = false) -> SavedScheduleRow {
        SavedScheduleRow(rowID: UUID().uuidString, title: title, startTime: start, endTime: end, categoryId: "c", isProtectedTime: promise,
                         preNotifyMinutesList: [], followUpMinutesList: [])
    }

    private func store(_ days: [SavedSchedule], schedules: [Schedule] = []) -> FirestoreService {
        FirestoreService(schedules: schedules, categories: [Category(id: "c", name: "仕事", colorHex: "#4DABF7", isDefault: true)], records: [],
                         savedScheduleUserID: owner, savedSchedules: days)
    }

    private func schedule(_ id: String, _ start: String, _ end: String) -> Schedule {
        Schedule(id: id, title: id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "c", isProtectedTime: false,
                 preNotifyMinutesList: [], followUpMinutesList: [])
    }

    // MARK: - 表

    func testTableIsSortedAndShowsOnlyRealGaps() {
        let rows = DayTableRow.sorted([row("昼", "12:00", "13:00"), row("長い", "07:00", "11:00", promise: true), row("重なる", "08:00", "09:00"),
                                       row("すぐ後", "13:20", "14:00"), row("夜", "23:00", "01:00")].map { DayTableRow($0) })
        XCTAssertEqual(rows.map(\.title), ["長い", "重なる", "昼", "すぐ後", "夜"])
        let gaps = DayTableRow.gaps(rows)
        XCTAssertEqual(rows.map { gaps[$0.id] }, [nil, 60, nil, 540, nil], "重なる予定の後は、長いほうの終わりから数える。30分より短いすき間は出さない")
        XCTAssertEqual(rows[0].detail, "11:00まで・4時間")
        XCTAssertEqual(rows[4].detail, "翌1:00まで・2時間")
        XCTAssertTrue(rows[0].isPromise)
    }

    func testComparisonMarksWhatIsAddedRemovedAndKept() {
        let before = [schedule("買い物", "09:00", "10:00"), schedule("映画", "21:00", "22:00")]
        let after = [schedule("仕事", "09:00", "12:00"), before[1]]
        let rows = DayTableRow.comparison(before: before, after: after)
        XCTAssertEqual(rows.map(\.title), ["買い物", "仕事", "映画"])
        XCTAssertEqual(rows.map(\.mark), [.removed, .added, .kept])
    }

    // MARK: - 名前と中身

    func testRenamingAndEditingAreSavedOneByOne() async throws {
        let work = SavedSchedule(id: UUID().uuidString, name: "仕事の日", rows: [row("仕事", "09:00", "12:00")])
        let service = store([work])
        let model = SavedDayViewModel(service: service, ownerID: owner, day: work)
        XCTAssertFalse(model.canRemoveRow, "最後の1件は消せない")
        let emptyName = await model.rename("  ")
        XCTAssertFalse(emptyName)
        let renamed = await model.rename(" 平日 ")
        XCTAssertTrue(renamed)
        XCTAssertEqual(service.savedSchedules.map(\.name), ["平日"])

        let lunch = row("昼食", "12:00", "13:00")
        let added = await model.put(lunch)
        XCTAssertTrue(added)
        var later = lunch
        later.startTime = "12:30"
        let edited = await model.put(later, replacing: lunch)
        XCTAssertTrue(edited)
        XCTAssertEqual(service.savedSchedules.first?.rows.map(\.startTime), ["09:00", "12:30"])
        let removed = await model.remove(work.rows[0])
        XCTAssertTrue(removed)
        XCTAssertEqual(service.savedSchedules.first?.rows.map(\.title), ["昼食"])
        let removedLast = await model.remove(later)
        XCTAssertFalse(removedLast)
    }

    func testANewDayIsSavedWithItsFirstPlan() async {
        let service = store([])
        let model = SavedDayViewModel.new(name: "休日", service: service, ownerID: owner)
        let renamed = await model.rename("のんびりする日")
        XCTAssertTrue(renamed)
        XCTAssertFalse(model.isSaved)
        XCTAssertTrue(service.savedSchedules.isEmpty, "予定がない間は保存しない")
        let saved = await model.put(row("散歩", "10:00", "11:00"))
        XCTAssertTrue(saved)
        XCTAssertTrue(model.isSaved)
        XCTAssertNil(model.deletion)
        XCTAssertEqual(service.savedSchedules.map(\.name), ["のんびりする日"])
    }

    func testAnOpenScreenFollowsChangesAndDeletionElsewhere() async throws {
        let meal = row("昼食", "12:00", "13:00")
        let work = SavedSchedule(id: UUID().uuidString, name: "仕事の日", rows: [row("仕事", "09:00", "12:00"), meal])
        let service = store([work])
        let model = SavedDayViewModel(service: service, ownerID: owner, day: work)
        var later = meal, mine = meal
        later.startTime = "12:30"
        mine.title = "外食"
        let changed = SavedSchedule(id: work.id, name: work.name, rows: [work.rows[0], later])
        try await service.updateSavedSchedule(changed, from: work, ownerID: owner)
        XCTAssertEqual(model.day, changed, "開いている画面も新しい内容になる")

        let overwritten = await model.put(mine, replacing: meal)
        XCTAssertFalse(overwritten, "画面を開いた後に変わった予定は、上書きしない")
        XCTAssertTrue(model.needsReview)
        XCTAssertNotNil(model.errorMessage)
        let removed = await model.remove(meal)
        XCTAssertFalse(removed)
        XCTAssertEqual(service.savedSchedules, [changed])

        // 入ったのに返事だけが届かず、もう一度押した形。もう同じ内容なので、済んだことにする
        var typed = later
        typed.title = " 昼食 "
        let repeated = await model.put(typed, replacing: meal)
        XCTAssertTrue(repeated)
        XCTAssertNil(model.errorMessage)
        let gone = await model.remove(row("もうない", "08:00", "09:00"))
        XCTAssertTrue(gone)
        XCTAssertEqual(service.savedSchedules, [changed])

        try await service.deleteSavedSchedule(changed, ownerID: owner)
        XCTAssertEqual(model.deletion, .elsewhere)
        let revived = await model.put(row("夜", "20:00", "21:00"))
        XCTAssertFalse(revived, "ほかの端末で消した日を、作り直さない")
        XCTAssertTrue(service.savedSchedules.isEmpty)
    }

    func testAChangeMadeElsewhereIsNotOverwritten() async throws {
        let work = SavedSchedule(id: UUID().uuidString, name: "仕事の日", rows: [row("仕事", "09:00", "12:00")])
        let service = store([work])
        let changed = SavedSchedule(id: work.id, name: "ほかの端末で変えた", rows: work.rows)
        try await service.updateSavedSchedule(changed, from: work, ownerID: owner)
        // 同じ内容のやり直しは通し、古い内容からの上書きと削除は断る
        try await service.updateSavedSchedule(changed, from: work, ownerID: owner)
        do {
            try await service.updateSavedSchedule(SavedSchedule(id: work.id, name: "古い画面から", rows: work.rows), from: work, ownerID: owner)
            XCTFail("上書きした")
        } catch { XCTAssertEqual(error as? SavedScheduleError, .conflict) }
        do {
            try await service.deleteSavedSchedule(work, ownerID: owner)
            XCTFail("削除した")
        } catch { XCTAssertEqual(error as? SavedScheduleError, .conflict) }
        XCTAssertEqual(service.savedSchedules.map(\.name), ["ほかの端末で変えた"])
    }

    // MARK: - 予定に入れる・削除

    func testPutPlansStayAfterTheDayIsChangedOrDeleted() async throws {
        let now = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)))
        let monday = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .day, value: 3, to: now))
        let work = SavedSchedule(id: UUID().uuidString, name: "仕事の日", rows: [row("仕事", "09:00", "12:00")])
        let service = store([work], schedules: [schedule("買い物", "09:30", "10:00"), schedule("映画", "21:00", "22:00")])
        let apply = SavedScheduleApplyViewModel(service: service, ownerID: owner, now: { now })
        apply.choose(work)
        apply.mode = .overlap
        apply.selectDays([.mon])
        await apply.loadPreview()
        let after = try XCTUnwrap(apply.schedulesAfter)
        XCTAssertEqual(DayTableRow.comparison(before: apply.schedulesBefore, after: after).map(\.mark), [.added, .removed, .kept])
        await apply.apply()
        XCTAssertEqual(apply.result?.added, 1, "表のまま変わっていなければ、1回押すだけで入る")
        XCTAssertEqual(service.schedules(on: monday).map(\.title), ["仕事", "映画"])

        let model = SavedDayViewModel(service: service, ownerID: owner, day: work)
        var longer = work.rows[0]
        longer.endTime = "18:00"
        let edited = await model.put(longer, replacing: work.rows[0])
        XCTAssertTrue(edited)
        XCTAssertEqual(service.schedules(on: monday).map(\.endTime), ["12:00", "22:00"], "もう入れた予定は変わらない")
        let deleted = await model.delete()
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.deletion, .here)
        XCTAssertTrue(service.savedSchedules.isEmpty)
        XCTAssertEqual(service.schedules(on: monday).map(\.title), ["仕事", "映画"])
    }

    func testApplyShowsTheNewResultWhenPlansChangedMeanwhile() async throws {
        let now = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)))
        let tomorrow = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: now))
        let work = SavedSchedule(id: UUID().uuidString, name: "仕事の日", rows: [row("仕事", "09:00", "12:00")])
        let service = store([work])
        let apply = SavedScheduleApplyViewModel(service: service, ownerID: owner, fixedDate: tomorrow, now: { now })
        apply.choose(work)
        apply.mode = .overlap
        await apply.loadPreview()
        try await service.addSchedule(schedule("割り込み", "10:00", "11:00"))
        await apply.apply()
        XCTAssertNil(apply.result, "外れる予定が増えたのに、見せずに入れない")
        XCTAssertTrue(apply.confirmationChanged)
        XCTAssertEqual(apply.plan?.result.removed, 1)
        await apply.apply()
        XCTAssertEqual(apply.result?.removed, 1)
    }

    // MARK: - 入力

    func testRowDraftKeepsTheLengthAndFillsTheName() {
        let categories = [Category(id: "a", name: "読書", colorHex: "#FF6B6B", isDefault: true), Category(id: "b", name: "運動", colorHex: "#4DABF7", isDefault: true)]
        var draft = SavedRowDraft(after: [row("夜", "21:00", "23:45"), row("朝", "07:00", "08:00")])
        XCTAssertEqual([draft.start, draft.row.endTime], ["23:45", "00:15"], "最後の予定の終わりから30分")
        XCTAssertNotNil(draft.titleError)
        XCTAssertNotNil(draft.categoryError)
        draft.choose(categories[0], from: categories)
        draft.choose(categories[1], from: categories)
        XCTAssertEqual(draft.title, "運動")
        draft.title = "ジム"
        draft.choose(categories[0], from: categories)
        XCTAssertEqual(draft.title, "ジム", "自分で付けた名前は変えない")
        draft.length = 90
        draft.start = "07:00"
        XCTAssertEqual(draft.row.endTime, "08:30")
        draft.isPromise = true
        XCTAssertFalse(draft.row.preNotifyMinutesList.isEmpty)
        draft.isPromise = false
        XCTAssertTrue(draft.row.preNotifyMinutesList.isEmpty && draft.row.followUpMinutesList.isEmpty)
        XCTAssertNil(draft.titleError)
    }

    func testSwitchingThePromiseOffAndOnKeepsItsReminders() {
        var promise = row("仕事", "09:00", "12:00", promise: true)
        promise.preNotifyMinutesList = [45]
        promise.followUpMinutesList = []
        var draft = SavedRowDraft(promise)
        draft.isPromise = false
        XCTAssertNotEqual(draft, SavedRowDraft(promise))
        draft.isPromise = true
        XCTAssertEqual(draft, SavedRowDraft(promise), "初めの値ではなく、前の知らせに戻る")
    }
}
