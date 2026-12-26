import Combine
import XCTest
@testable import TimeManager

/// GardenViewModel（FR-14ストリーク・FR-10実施率・FR-24追加集計指標）のテスト。
///
/// 【テスト設計上の重要な注意】
/// - `GardenViewModel`は`@MainActor`のためテストクラス全体を`@MainActor`にしている。
/// - `recalculate()`はprivateだが、`periodType`のdidSetから同期的に呼ばれる。initで購読している
///   Combineパイプライン（`.receive(on: DispatchQueue.main)`）経由の初回呼び出しは非同期でありテストの
///   タイミングに依存するため、集計値の単体テストでは**明示的に`periodType`へ代入し直して同期的にrecalculate()を
///   発火させてから**アサーションする（didSetは値が変化していなくても必ず発火するSwiftの仕様を利用）。
/// - `periodDays(for:referenceDate:calendar:)`・`combine(...)`・`calculateStreaks(calendar:)`・
///   `rate(done:total:)`等はいずれも`private static/instance func`であり、`@testable import`でも
///   到達できない。そのため計算過程を直接は呼べず、公開されたPublishedプロパティ経由でのみ検証している。
/// - `periodDays`は実行時の`Date()`を基準にした「今週/今月」を使うため、`.daily`の繰り返し予定だと
///   実行日が週の何日目かによってテスト結果が変わってしまう（過去の曜日分もすべて平均に混ざるため）。
///   これを避けるため、本テストでは`repeatType: .once`かつ`date`を「今日」等の特定日に固定した
///   スケジュールのみを使い、期間内で該当するのが意図した日だけになるようにしている。
/// - 2026-08-01：FR-21廃止に伴い、旧`health`/`PlantHealth`（4段階の花の状態）・旧定義の
///   `averageDelayMinutes`（未実施に固定180分ペナルティを課す方式）のテストは削除した。
///   新しい`averageDelayMinutes`（FR-24）は`done`の回のみを平均し、未実施はペナルティを課さず
///   `missedCount`で別途カウントする点に注意（旧仕様と計算方法が異なる）。
/// - `bestStreak`は全履歴を1回の走査で算出するため（`UserDefaults`等の永続化には依存しない）、
///   `daysAgo`をまたいだ複数日のセットアップだけで検証できる。
/// - `loadAIComment()`・`loadWeeklyReport()`（FR-16/FR-17）は`AIFeedbackService`を経由するため対象外
///   （test_report.md参照。現状の`AIFeedbackService`はGemini未接続のモック実装のため、仮に呼んでも
///   実際のAI連携ロジックの検証にはならない）。
@MainActor
final class GardenViewModelTests: XCTestCase {

    private typealias Record = TimeManager.Record
    private let calendar = Calendar.current

    private var todayKey: String { Date().dateKey }

    private func startOfToday() -> Date {
        calendar.startOfDay(for: Date())
    }

    private func daysAgo(_ n: Int) -> Date {
        calendar.date(byAdding: .day, value: -n, to: startOfToday())!
    }

    private func time(_ date: Date, hour: Int, minute: Int) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
    }

    /// `GardenViewModel`内部の`gardenCalendar`（月曜始まり固定）と揃えた、週境界計算用のカレンダー
    private var mondayStartCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }

    /// 今週の月曜日より1週間前（＝先週の月曜日）
    private func previousWeekMonday() -> Date {
        let currentWeekStart = mondayStartCalendar.dateInterval(of: .weekOfMonth, for: Date())!.start
        return mondayStartCalendar.date(byAdding: .day, value: -7, to: currentWeekStart)!
    }

    private func makeOnceSchedule(
        id: String,
        categoryId: String = "cat_1",
        startTime: String = "00:01",
        endTime: String = "00:02",
        date: String,
        isProtectedTime: Bool = true
    ) -> Schedule {
        Schedule(
            id: id, title: id, startTime: startTime, endTime: endTime,
            repeatType: .once, repeatDays: [], date: date, categoryId: categoryId,
            isProtectedTime: isProtectedTime, preNotifyMinutesList: [], followUpMinutesList: [],
            motivationText: nil, pledge: nil, createdAt: nil
        )
    }

    private func makeDoneRecord(scheduleId: String, dateKey: String, scheduledStart: Date, scheduledEnd: Date, delayMinutes: Int) -> Record {
        // 開始は予定通り、終了をdelayMinutes分だけ遅らせることで合計の遅れをdelayMinutesちょうどにする
        let actualEnd = calendar.date(byAdding: .minute, value: delayMinutes, to: scheduledEnd)!
        return Record(
            scheduleId: scheduleId, date: dateKey, status: .done, reason: nil, reasonNote: nil,
            actualStartAt: scheduledStart, actualEndAt: actualEnd
        )
    }

    private func forceRecalculate(_ viewModel: GardenViewModel) {
        // didSetは値が変わらなくても必ず発火するため、同じ値を再代入するだけで同期的にrecalculate()が走る
        viewModel.periodType = viewModel.periodType
    }

    private func makeAppliedRow(title: String, on day: Date,
                                startTime: String = "00:01", endTime: String = "00:02") -> AppliedScheduleRow {
        let content = SavedScheduleRow(rowID: UUID().uuidString, title: title, startTime: startTime,
                                       endTime: endTime, categoryId: "cat_1", isProtectedTime: true,
                                       preNotifyMinutesList: [], followUpMinutesList: [5])
        return AppliedScheduleRow(sourceID: UUID().uuidString, rowID: content.id, weekday: day.weekday,
                                  versions: [AppliedScheduleVersion(validFrom: day.dateKey,
                                                                    weekdayCondition: .includeHolidays,
                                                                    content: content)])
    }

    private func waitForScheduleUpdates() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    // MARK: - hasProtectedSchedule（periodTypeに依存しない・全件対象）

    func test_hasProtectedSchedule_trueIfAnyProtectedScheduleExists_regardlessOfPeriod() {
        let farFutureSchedule = makeOnceSchedule(id: "s1", date: "2099-01-01")
        let service = FirestoreService(schedules: [farFutureSchedule], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertTrue(viewModel.hasProtectedSchedule)
    }

    func test_hasProtectedSchedule_falseWhenOnlyNonProtectedSchedulesExist() {
        let nonProtected = makeOnceSchedule(id: "s1", date: todayKey, isProtectedTime: false)
        let service = FirestoreService(schedules: [nonProtected], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertFalse(viewModel.hasProtectedSchedule)
    }

    func testWeeklyAppliedProtectedScheduleAloneShowsCompletedReview() async {
        let day = startOfToday()
        let row = makeAppliedRow(title: "英語", on: day)
        let start = time(day, hour: 0, minute: 1)
        let end = time(day, hour: 0, minute: 2)
        let record = makeDoneRecord(scheduleId: row.id, dateKey: day.dateKey, scheduledStart: start,
                                    scheduledEnd: end, delayMinutes: 0)
        let service = FirestoreService(schedules: [], categories: [], records: [record],
                                       savedScheduleUserID: "review-test", appliedScheduleRows: [row])
        let viewModel = GardenViewModel(firestoreService: service)
        await waitForScheduleUpdates()

        XCTAssertTrue(viewModel.hasProtectedSchedule)
        XCTAssertEqual(viewModel.overallRate, 100)
    }

    func testReviewRecalculatesAfterWeeklyApplyAndOccurrenceException() async throws {
        let day = startOfToday()
        let manual = makeOnceSchedule(id: "manual", date: day.dateKey)
        let record = makeDoneRecord(scheduleId: manual.id, dateKey: day.dateKey,
                                    scheduledStart: time(day, hour: 0, minute: 1),
                                    scheduledEnd: time(day, hour: 0, minute: 2), delayMinutes: 0)
        let row = makeAppliedRow(title: "読書", on: day, startTime: "00:03", endTime: "00:04")
        let source = SavedSchedule(id: row.sourceID, name: "朝", rows: row.versions.map(\.content))
        let owner = "review-test"
        let service = FirestoreService(schedules: [manual], categories: [], records: [record],
                                       savedScheduleUserID: owner, savedSchedules: [source])
        let viewModel = GardenViewModel(firestoreService: service)
        await waitForScheduleUpdates()
        XCTAssertEqual(viewModel.overallRate, 100)

        let command = SavedScheduleApplyCommand(operationID: UUID().uuidString, sourceID: source.id,
                                                rows: source.rows, weekdays: [day.weekday],
                                                weekdayCondition: .includeHolidays, confirmedAt: day, mode: .keep)
        let plan = try await service.previewSavedScheduleApplication(command, ownerID: owner)
        _ = try await service.applySavedSchedule(command, confirming: plan, ownerID: owner)
        await waitForScheduleUpdates()
        XCTAssertEqual(viewModel.overallRate, 50)

        let applied = try XCTUnwrap(service.appliedScheduleRows.first)
        try await service.addScheduleException(ScheduleException(originalScheduleId: applied.id, date: day.dateKey,
                                                                 overrideFields: ["isDeleted": "true"]))
        await waitForScheduleUpdates()
        XCTAssertEqual(viewModel.overallRate, 100)
    }

    func testReviewRecalculatesWhenOnlyAppliedRowsChange() async throws {
        let future = try XCTUnwrap(calendar.date(byAdding: .day, value: 8, to: startOfToday()))
        let row = makeAppliedRow(title: "英語", on: future)
        let service = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: "review-test",
                                       appliedScheduleRows: [row])
        let viewModel = GardenViewModel(firestoreService: service)
        await waitForScheduleUpdates()
        XCTAssertTrue(viewModel.hasProtectedSchedule)
        XCTAssertNil(viewModel.overallRate)

        try await service.deleteSchedule(id: row.id)
        await waitForScheduleUpdates()
        XCTAssertFalse(viewModel.hasProtectedSchedule)
    }

    func testExcuseUsesEachAppliedOccurrenceTitleAndRecordsItsOriginalDay() async throws {
        let day = daysAgo(1)
        let first = makeAppliedRow(title: "読書", on: day)
        let second = makeAppliedRow(title: "英語", on: day)
        let moved = ScheduleException(originalScheduleId: second.id, date: day.dateKey,
                                      overrideFields: ["title": "夜の英語", "startTime": "23:30", "endTime": "00:15"])
        let service = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: "excuse-test",
                                       appliedScheduleRows: [first, second], scheduleExceptions: [moved])
        let viewModel = ExcuseViewModel(firestoreService: service, targets: [])
        let nextDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        viewModel.refreshPendingTargets(asOf: time(nextDay, hour: 12, minute: 0))

        XCTAssertEqual(viewModel.pendingTargets.map(\.scheduleId), [first.id, second.id])
        for (row, title, reason) in [(first, "読書", ExcuseReason.busy), (second, "夜の英語", .forgot)] {
            let target = try XCTUnwrap(viewModel.currentTarget)
            XCTAssertEqual(target.scheduleId, row.id)
            XCTAssertEqual(target.date, day.dateKey)
            XCTAssertEqual(viewModel.scheduleTitle(for: target), title)

            let saved = expectation(description: "Reason saved for \(title)")
            let observation = viewModel.$isSaving.dropFirst().first(where: { !$0 }).sink { _ in saved.fulfill() }
            defer { observation.cancel() }
            viewModel.selectReason(reason)
            XCTAssertTrue(viewModel.recordCurrent())
            await fulfillment(of: [saved], timeout: 1)
            XCTAssertEqual(service.record(scheduleId: row.id, date: day.dateKey)?.reason, reason)
            XCTAssertNil(service.record(scheduleId: row.id, date: nextDay.dateKey))
        }
        XCTAssertTrue(viewModel.pendingTargets.isEmpty)

        // 押し間違いは、直前の1件だけ選び直せる（詳細設計14-4）
        XCTAssertEqual(viewModel.previousTarget?.scheduleId, second.id)
        viewModel.redoPrevious()
        XCTAssertEqual(viewModel.pendingTargets.map(\.scheduleId), [second.id])
        XCTAssertNil(viewModel.previousTarget)
        let saved = expectation(description: "Reason replaced")
        let observation = viewModel.$isSaving.dropFirst().first(where: { !$0 }).sink { _ in saved.fulfill() }
        defer { observation.cancel() }
        viewModel.choose(.busy)
        await fulfillment(of: [saved], timeout: 1)
        XCTAssertEqual(service.record(scheduleId: second.id, date: day.dateKey)?.reason, .busy)
        XCTAssertTrue(viewModel.pendingTargets.isEmpty)

        // 新しい対象がなければ、画面を閉じた後の知らせからも選び直せる
        viewModel.refreshPendingTargets(asOf: time(nextDay, hour: 13, minute: 0))
        XCTAssertNotNil(viewModel.previousTarget)
        try await service.setExcuse(scheduleId: first.id, date: day.dateKey, reason: .other, reasonNote: "電車が止まった")
        try await service.setExcuse(scheduleId: first.id, date: day.dateKey, reason: .forgot, reasonNote: nil)
        XCTAssertNil(service.record(scheduleId: first.id, date: day.dateKey)?.reasonNote, "選び直したら、前の文を残さない")
    }

    func testChoosingOtherWaitsForTheText() {
        let viewModel = ExcuseViewModel(firestoreService: FirestoreService(schedules: [], categories: [], records: []), targets: [("a", "2026-12-25")])
        viewModel.choose(.other)
        XCTAssertFalse(viewModel.isSaving)
        XCTAssertEqual(viewModel.selectedReason, .other)
        XCTAssertEqual(viewModel.pendingTargets.count, 1)
    }

    // MARK: - FR-10 実施率集計（rateDefinition: .completion がデフォルト）

    func test_overallRate_completionDefinition_computesPercentageOfDoneOverTotal() {
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let doneSchedule = makeOnceSchedule(id: "s1", date: todayKey)
        let missedSchedule = makeOnceSchedule(id: "s2", date: todayKey)
        // 完了率タブでは遅れがあっても「done」であれば分子に含む
        let record = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 8)
        let service = FirestoreService(schedules: [doneSchedule, missedSchedule], categories: [], records: [record])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.overallRate, 50)
    }

    func test_onlyFinishedOrCompletedOccurrencesAreCounted() throws {
        let schedule = Schedule(
            id: "s", title: "朝活", startTime: "07:00", endTime: "08:00", repeatType: .daily, repeatDays: [],
            categoryId: "c", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: []
        )
        let day = startOfToday()
        let before = time(day, hour: 7, minute: 30), after = time(day, hour: 8, minute: 0)
        let done = Record(scheduleId: "s", date: day.dateKey, status: .done, actualStartAt: day, actualEndAt: before)
        XCTAssertFalse(GardenViewModel.isCounted(schedule, on: day, record: nil, now: before))
        XCTAssertTrue(GardenViewModel.isCounted(schedule, on: day, record: nil, now: after))
        XCTAssertTrue(GardenViewModel.isCounted(schedule, on: day, record: done, now: before))
    }

    func test_overallRate_isNilWhenNoProtectedScheduleInPeriod() {
        let service = FirestoreService(schedules: [], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertNil(viewModel.overallRate)
    }

    func test_overallRate_onTimeDefinition_excludesDelayedCompletions() {
        // 2026-08-01新設：オンタイム率タブでは「done」でも遅れがあれば分子に含めない
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let onTimeSchedule = makeOnceSchedule(id: "s1", date: todayKey)
        let delayedSchedule = makeOnceSchedule(id: "s2", date: todayKey)
        let onTimeRecord = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0)
        let delayedRecord = makeDoneRecord(scheduleId: "s2", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 5)
        let service = FirestoreService(schedules: [onTimeSchedule, delayedSchedule], categories: [], records: [onTimeRecord, delayedRecord])
        let viewModel = GardenViewModel(firestoreService: service)
        viewModel.rateDefinition = .onTime

        // completionタブなら100%のはずが、オンタイムタブでは1/2=50%になることを確認する
        XCTAssertEqual(viewModel.overallRate, 50)
    }

    func test_categoryRates_nilRateForCategoryWithZeroMatchingSchedules_andSortedDescendingWithNilLast() {
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let fullyDone = makeOnceSchedule(id: "s1", categoryId: "cat_perfect", date: todayKey)
        let halfDone1 = makeOnceSchedule(id: "s2", categoryId: "cat_half", date: todayKey)
        let halfDone2 = makeOnceSchedule(id: "s3", categoryId: "cat_half", date: todayKey)
        let record1 = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0)
        let record2 = makeDoneRecord(scheduleId: "s2", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0)
        // s3（cat_half）は記録なし＝未達成
        let categories = [
            Category(id: "cat_perfect", name: "完璧カテゴリ", colorHex: "#000000", isDefault: false),
            Category(id: "cat_half", name: "半分カテゴリ", colorHex: "#000000", isDefault: false),
            Category(id: "cat_empty", name: "空カテゴリ", colorHex: "#000000", isDefault: false)
        ]
        let service = FirestoreService(
            schedules: [fullyDone, halfDone1, halfDone2],
            categories: categories,
            records: [record1, record2]
        )
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.categoryRates.map(\.id), ["cat_perfect", "cat_half", "cat_empty"])
        XCTAssertEqual(viewModel.categoryRates.first { $0.id == "cat_perfect" }?.rate, 100)
        XCTAssertEqual(viewModel.categoryRates.first { $0.id == "cat_half" }?.rate, 50)
        XCTAssertNil(viewModel.categoryRates.first { $0.id == "cat_empty" }?.rate)
    }

    // MARK: - FR-14 currentStreak / bestStreak（periodTypeに依存しない）

    func test_currentStreak_countsConsecutiveAchievedDaysGoingBackFromYesterday() {
        // 昨日・一昨日・3日前を達成（遅れ0）、4日前を未達成にして連続3日を検証する
        var schedules: [Schedule] = []
        var records: [Record] = []
        for n in 1...4 {
            let day = daysAgo(n)
            let dateKey = Date.mockDateFormatter.string(from: day)
            let id = "s\(n)"
            schedules.append(makeOnceSchedule(id: id, date: dateKey))
            if n <= 3 {
                let start = time(day, hour: 0, minute: 1)
                let end = time(day, hour: 0, minute: 2)
                records.append(makeDoneRecord(scheduleId: id, dateKey: dateKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0))
            }
            // n == 4 は記録なし（未達成）
        }
        let service = FirestoreService(schedules: schedules, categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.currentStreak, 3)
        XCTAssertEqual(viewModel.bestStreak, 3)
    }

    func test_currentStreak_isZero_whenYesterdayNotDone() {
        let day = daysAgo(1)
        let dateKey = Date.mockDateFormatter.string(from: day)
        let schedule = makeOnceSchedule(id: "s1", date: dateKey)
        // 記録を作らない＝未達成
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.currentStreak, 0)
    }

    func test_currentStreak_requiresZeroDelay_notJustDoneStatus() {
        // 2026-08-01改訂：「done」でも遅れがあれば達成日にならない（FR-14 Step2の厳格化）
        let day = daysAgo(1)
        let dateKey = Date.mockDateFormatter.string(from: day)
        let schedule = makeOnceSchedule(id: "s1", date: dateKey)
        let start = time(day, hour: 0, minute: 1)
        let end = time(day, hour: 0, minute: 2)
        let delayedRecord = makeDoneRecord(scheduleId: "s1", dateKey: dateKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 5)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [delayedRecord])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.currentStreak, 0)
        XCTAssertEqual(viewModel.bestStreak, 0)
    }

    func test_currentStreak_daysWithNoApplicableProtectedSchedule_areSkippedNotBroken() {
        // 週次(weekly)で「昨日」「3日前」「4日前」の曜日のみに該当する誓いの時間を用意し、
        // 「2日前」はこのスケジュールが該当しない日にする。2日前がストリークを途切れさせず
        // スキップ扱いになることを検証する（FR-14 Step3：該当する誓いの時間が0件の日は継続扱い）
        let yesterday = daysAgo(1)
        let twoDaysAgo = daysAgo(2)
        let threeDaysAgo = daysAgo(3)
        let fourDaysAgo = daysAgo(4)

        let weekly = Schedule(
            id: "weekly-1", title: "誓いの時間", startTime: "00:01", endTime: "00:02",
            repeatType: .weekly,
            repeatDays: [yesterday.weekday, threeDaysAgo.weekday, fourDaysAgo.weekday],
            date: nil, categoryId: "cat_1", isProtectedTime: true,
            preNotifyMinutesList: [], followUpMinutesList: [],
            motivationText: nil, pledge: nil, createdAt: nil
        )

        let yesterdayKey = Date.mockDateFormatter.string(from: yesterday)
        let threeDaysAgoKey = Date.mockDateFormatter.string(from: threeDaysAgo)
        // 4日前はあえて記録なし（未達成）にして、そこでストリークが止まることを確認する

        let records = [
            makeDoneRecord(scheduleId: "weekly-1", dateKey: yesterdayKey, scheduledStart: time(yesterday, hour: 0, minute: 1), scheduledEnd: time(yesterday, hour: 0, minute: 2), delayMinutes: 0),
            makeDoneRecord(scheduleId: "weekly-1", dateKey: threeDaysAgoKey, scheduledStart: time(threeDaysAgo, hour: 0, minute: 1), scheduledEnd: time(threeDaysAgo, hour: 0, minute: 2), delayMinutes: 0)
        ]
        let service = FirestoreService(schedules: [weekly], categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        // 昨日(該当・達成)→2日前(非該当・スキップ)→3日前(該当・達成)→4日前(該当・未達成で打ち切り) = streak 2
        XCTAssertEqual(viewModel.currentStreak, 2)
        _ = twoDaysAgo // 非該当日であることが前提のため参照のみ
    }

    func test_bestStreak_remembersLongestRunEvenAfterAReset() {
        // 5〜10日前を6日連続で達成、4日前だけ未達成で分断、1〜3日前を3日連続で達成。
        // 直近の連続記録(3日)より、途切れる前の記録(6日)のほうが長いことを検証する
        var schedules: [Schedule] = []
        var records: [Record] = []
        for n in 1...10 {
            let day = daysAgo(n)
            let dateKey = Date.mockDateFormatter.string(from: day)
            let id = "s\(n)"
            schedules.append(makeOnceSchedule(id: id, date: dateKey))
            guard n != 4 else { continue } // 4日前だけ未達成にして連続記録を分断する
            let start = time(day, hour: 0, minute: 1)
            let end = time(day, hour: 0, minute: 2)
            records.append(makeDoneRecord(scheduleId: id, dateKey: dateKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0))
        }
        let service = FirestoreService(schedules: schedules, categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.currentStreak, 3)
        XCTAssertEqual(viewModel.bestStreak, 6)
    }

    // MARK: - FR-24① 未実施回数

    func test_missedCount_countsNonDoneProtectedSchedulesInPeriod() {
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let doneSchedule = makeOnceSchedule(id: "s1", date: todayKey)
        let missedSchedule1 = makeOnceSchedule(id: "s2", date: todayKey)
        let missedSchedule2 = makeOnceSchedule(id: "s3", date: todayKey)
        let record = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 0)
        let service = FirestoreService(schedules: [doneSchedule, missedSchedule1, missedSchedule2], categories: [], records: [record])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.missedCount, 2)
        XCTAssertEqual(viewModel.missedSchedules.reduce(0) { $0 + $1.count }, 2, "予定ごとの回数は、合計と一致する")
        XCTAssertGreaterThanOrEqual(viewModel.countedOccurrences, 2)
    }

    func test_missedCount_isNilWhenNoProtectedScheduleInPeriod() {
        let service = FirestoreService(schedules: [], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertNil(viewModel.missedCount)
    }

    // MARK: - FR-24② ワーストランキング（カテゴリ別・予定別、上位3件）

    func test_worstCategoriesAndWorstSchedules_averagedAndSortedDescending_top3Only() {
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)

        func done(id: String, categoryId: String, delay: Int) -> (Schedule, Record) {
            let schedule = makeOnceSchedule(id: id, categoryId: categoryId, date: todayKey)
            let record = makeDoneRecord(scheduleId: id, dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: delay)
            return (schedule, record)
        }

        let a = done(id: "s_a", categoryId: "cat_a", delay: 5)
        let b1 = done(id: "s_b1", categoryId: "cat_b", delay: 15)
        let b2 = done(id: "s_b2", categoryId: "cat_b", delay: 25) // cat_bの平均は(15+25)/2=20
        let c = done(id: "s_c", categoryId: "cat_c", delay: 2)
        let d = done(id: "s_d", categoryId: "cat_d", delay: 30)
        // 未実施（記録なし）はランキング対象外であることを確認するためのダミー
        let missed = makeOnceSchedule(id: "s_missed", categoryId: "cat_a", date: todayKey)

        let schedules = [a.0, b1.0, b2.0, c.0, d.0, missed]
        let records = [a.1, b1.1, b2.1, c.1, d.1]
        let service = FirestoreService(schedules: schedules, categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        // カテゴリ別：cat_d(30) > cat_b(20) > cat_a(5) > cat_c(2) のうち上位3件のみ
        XCTAssertEqual(viewModel.worstCategories.map(\.id), ["cat_d", "cat_b", "cat_a"])
        XCTAssertEqual(viewModel.worstCategories.map(\.avgDelayMinutes), [30, 20, 5])

        // 予定別：s_d(30) > s_b2(25) > s_b1(15) > s_a(5) > s_c(2) のうち上位3件のみ
        XCTAssertEqual(viewModel.worstSchedules.map(\.id), ["s_d", "s_b2", "s_b1"])
        XCTAssertEqual(viewModel.worstSchedules.map(\.avgDelayMinutes), [30, 25, 15])
    }

    func test_worstRanking_isEmpty_whenNoDoneRecordsInPeriod() {
        let schedule = makeOnceSchedule(id: "s1", date: todayKey)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertTrue(viewModel.worstCategories.isEmpty)
        XCTAssertTrue(viewModel.worstSchedules.isEmpty)
    }

    // MARK: - FR-24③ 平均遅れ時間とその推移

    func test_averageDelayMinutes_onlyAveragesDoneRecords_excludesMissedFromAverage() {
        // 2026-08-01改訂：旧FR-21は未実施に固定180分ペナルティを課していたが、新しいFR-24の
        // averageDelayMinutesはdoneの回のみを平均する（未実施はmissedCountで別途カウントする）
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let doneA = makeOnceSchedule(id: "s1", date: todayKey)
        let doneB = makeOnceSchedule(id: "s2", date: todayKey)
        let missed = makeOnceSchedule(id: "s3", date: todayKey)
        let recordA = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 4)
        let recordB = makeDoneRecord(scheduleId: "s2", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 10)
        let service = FirestoreService(schedules: [doneA, doneB, missed], categories: [], records: [recordA, recordB])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.averageDelayMinutes, 7)
        XCTAssertEqual(viewModel.missedCount, 1)
    }

    func test_averageDelayMinutes_isNilWhenNoDoneRecordsInPeriod() {
        let schedule = makeOnceSchedule(id: "s1", date: todayKey)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertNil(viewModel.averageDelayMinutes)
    }

    func test_previousAverageDelayMinutes_comparesAgainstPriorWeek() {
        // 今週：遅れ10分のdoneが1件 → averageDelayMinutes = 10
        let todaySchedule = makeOnceSchedule(id: "s_this_week", date: todayKey)
        let todayStart = time(startOfToday(), hour: 0, minute: 1)
        let todayEnd = time(startOfToday(), hour: 0, minute: 2)
        let todayRecord = makeDoneRecord(scheduleId: "s_this_week", dateKey: todayKey, scheduledStart: todayStart, scheduledEnd: todayEnd, delayMinutes: 10)

        // 先週：遅れ20分のdoneが1件 → previousAverageDelayMinutes = 20
        let lastWeekDay = previousWeekMonday()
        let lastWeekKey = Date.mockDateFormatter.string(from: lastWeekDay)
        let lastWeekSchedule = makeOnceSchedule(id: "s_last_week", date: lastWeekKey)
        let lastWeekStart = time(lastWeekDay, hour: 0, minute: 1)
        let lastWeekEnd = time(lastWeekDay, hour: 0, minute: 2)
        let lastWeekRecord = makeDoneRecord(scheduleId: "s_last_week", dateKey: lastWeekKey, scheduledStart: lastWeekStart, scheduledEnd: lastWeekEnd, delayMinutes: 20)

        let service = FirestoreService(
            schedules: [todaySchedule, lastWeekSchedule],
            categories: [],
            records: [todayRecord, lastWeekRecord]
        )
        let viewModel = GardenViewModel(firestoreService: service)
        viewModel.periodType = .week

        XCTAssertEqual(viewModel.averageDelayMinutes, 10)
        XCTAssertEqual(viewModel.previousAverageDelayMinutes, 20)
    }

    func test_previousAverageDelayMinutes_isNil_whenNoPriorPeriodDoneRecords() {
        let start = time(startOfToday(), hour: 0, minute: 1)
        let end = time(startOfToday(), hour: 0, minute: 2)
        let schedule = makeOnceSchedule(id: "s1", date: todayKey)
        let record = makeDoneRecord(scheduleId: "s1", dateKey: todayKey, scheduledStart: start, scheduledEnd: end, delayMinutes: 3)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [record])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertNil(viewModel.previousAverageDelayMinutes)
        XCTAssertEqual(viewModel.averageDelayMinutes, 3)
    }

    // MARK: - FR-24④ 言い訳の傾向

    func test_topExcuseReason_picksMostFrequentReasonInPeriod() {
        let records = [
            Record(scheduleId: "any1", date: todayKey, status: .notStarted, reason: .busy, reasonNote: nil, actualStartAt: nil, actualEndAt: nil),
            Record(scheduleId: "any2", date: todayKey, status: .notStarted, reason: .forgot, reasonNote: nil, actualStartAt: nil, actualEndAt: nil),
            Record(scheduleId: "any3", date: todayKey, status: .notStarted, reason: .forgot, reasonNote: nil, actualStartAt: nil, actualEndAt: nil)
        ]
        let service = FirestoreService(schedules: [], categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.topExcuseReason, .forgot)
        XCTAssertEqual(viewModel.topExcuseReasonCount, 2)
    }

    func test_topExcuseReason_tieBreaksToFirstInEnumDeclarationOrder() {
        // ExcuseReasonの宣言順は busy, forgot, notMotivated, other。同数(各1件)の場合は
        // 宣言順で先頭の busy が採用されることを確認する（FR-24 Step11）
        let records = [
            Record(scheduleId: "any1", date: todayKey, status: .notStarted, reason: .other, reasonNote: nil, actualStartAt: nil, actualEndAt: nil),
            Record(scheduleId: "any2", date: todayKey, status: .notStarted, reason: .busy, reasonNote: nil, actualStartAt: nil, actualEndAt: nil)
        ]
        let service = FirestoreService(schedules: [], categories: [], records: records)
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertEqual(viewModel.topExcuseReason, .busy)
        XCTAssertEqual(viewModel.topExcuseReasonCount, 1)
    }

    func test_topExcuseReason_isNilWhenNoReasonRecordedInPeriod() {
        let service = FirestoreService(schedules: [], categories: [], records: [])
        let viewModel = GardenViewModel(firestoreService: service)
        forceRecalculate(viewModel)

        XCTAssertNil(viewModel.topExcuseReason)
        XCTAssertEqual(viewModel.topExcuseReasonCount, 0)
    }
}
