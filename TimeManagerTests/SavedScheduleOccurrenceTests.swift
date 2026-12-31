import Foundation
import XCTest
@testable import TimeManager

@MainActor
final class SavedScheduleOccurrenceTests: XCTestCase {
    private let owner = "isolated-saved-schedule-owner"
    private let target = "2026-12-16"
    private let following = "2026-12-23"

    func testCandidateListRequiresAConfirmedEmptySnapshot() {
        typealias State = FirestoreService.SavedScheduleLoadState
        let pending = FirestoreService(schedules: [], categories: [], records: [])
        XCTAssertEqual(pending.savedScheduleLoadState, .loading)
        XCTAssertNil(pending.categoryReferences())
        XCTAssertEqual(State.result(decoded: 0, total: 0, fromCache: true), .loading)
        XCTAssertEqual(State.result(decoded: 0, total: 1, fromCache: false), .failed)
        XCTAssertEqual(State.result(decoded: 1, total: 2, fromCache: true), .failed)
        XCTAssertEqual(State.result(decoded: 0, total: 0, fromCache: false), .loaded)
        XCTAssertEqual(State.result(decoded: 1, total: 1, fromCache: true), .loaded)
        XCTAssertEqual(fixture().service.savedScheduleLoadState, .loaded)
    }

    func testResultBannerFormatsFixedDateOverwriteAndSingleOutcomes() {
        let store = FirestoreService(schedules: [], categories: [], records: [])
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: date("2026-12-22"))
        var result = SavedScheduleApplyResult(weekdays: [], weekdayCondition: .includeHolidays)

        XCTAssertEqual(model.resultMessage(result), "同じ予定があるため変更はありません")
        result.added = 1
        XCTAssertEqual(model.resultMessage(result), "12月22日に1件追加しました")
        result.removed = 1
        XCTAssertEqual(model.resultMessage(result), "12月22日に1件追加しました。\n1件を外しました")
        result.added = 0
        XCTAssertEqual(model.resultMessage(result), "12月22日に1件を外しました")
    }

    func testOnlyCommittedOverwriteReleasesUnreferencedCategory() async throws {
        var appointment = schedule("once", "通院", "09:00", "09:30", .once, day: target)
        appointment.categoryId = "clinic"
        let category = Category(id: "clinic", name: "通院", colorHex: "#BB3355", isDefault: false)
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
        let store = FirestoreService(schedules: [appointment], categories: [category], records: [],
                                     savedScheduleUserID: owner, savedSchedules: [source])
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: date(target),
                                               now: { self.date("2026-12-09", hour: 8) })
        model.choose(source)
        model.mode = .overlap
        await model.loadPreview()
        await model.submit()
        let confirmation = try XCTUnwrap(model.confirmation)
        let before = try await store.deleteCategory(id: category.id)
        XCTAssertFalse(before)
        await model.confirm(confirmation)
        XCTAssertEqual(model.result?.added, 1)
        XCTAssertTrue(store.schedules.contains { $0.id == appointment.id })
        XCTAssertEqual(store.schedules(on: date(target)).map(\.title), ["勉強"])
        XCTAssertNil(CategoryViewModel(firestoreService: store).deletionReasons[category.id])
        let after = try await store.deleteCategory(id: category.id)
        XCTAssertTrue(after)
        XCTAssertTrue(store.categories.isEmpty)
        XCTAssertEqual(store.savedSchedules, [source])
    }

    func testOverlappingCategoryDeletionsWaitForTheFirstOperation() async throws {
        let first = Category(id: "clinic", name: "通院", colorHex: "#BB3355", isDefault: false)
        let second = Category(id: "study", name: "学習", colorHex: "#114488", isDefault: false)
        let firstAtWrite = expectation(description: "First deletion is suspended at its write")
        let secondStarted = expectation(description: "Second deletion has been requested")
        let overlappingWrite = expectation(description: "Second write entered while the first deletion was suspended")
        overlappingWrite.isInverted = true
        let releaseFirst = AsyncStream<Void>.makeStream()
        var firstIsSuspended = true

        let store = FirestoreService(schedules: [], categories: [first, second], records: [],
                                     memoryWrite: { @MainActor mutation in
            guard case let .deleteCategory(id) = mutation else { return }
            if id == first.id {
                firstAtWrite.fulfill()
                for await _ in releaseFirst.stream {}
            } else if id == second.id && firstIsSuspended {
                overlappingWrite.fulfill()
            }
        })
        let firstDeletion = Task { try await store.deleteCategory(id: first.id) }
        await fulfillment(of: [firstAtWrite], timeout: 2)

        let secondDeletion = Task {
            secondStarted.fulfill()
            return try await store.deleteCategory(id: second.id)
        }
        await fulfillment(of: [secondStarted], timeout: 2)
        await fulfillment(of: [overlappingWrite], timeout: 0.25)

        firstIsSuspended = false
        releaseFirst.continuation.finish()
        let firstDeleted = try await firstDeletion.value
        let secondDeleted = try await secondDeletion.value
        XCTAssertTrue(firstDeleted)
        XCTAssertTrue(secondDeleted)
        XCTAssertTrue(store.categories.isEmpty)
    }

    func testExclusionsPreserveOtherReferencesAndHistory() async throws {
        var once = schedule("once", "予約", "09:00", "09:30", .once, day: target)
        once.occurrenceExclusions = [.init(from: target, until: "2026-12-17", weekday: .wed, holidayScope: .any)]
        let category = Category(id: "study", name: "学習", colorHex: "#114488", isDefault: false)
        let source = SavedSchedule(id: UUID().uuidString, name: "保存元", rows: [row("復習", "11:00", "12:00")])
        let record = Record(scheduleId: once.id, date: target, status: .done)
        let weekly = schedule("weekly", "毎週", "20:00", "21:00", .weekly)
        let edited = ScheduleException(originalScheduleId: weekly.id, date: following, overrideFields: ["categoryId": "study"])
        var wrongDay = once
        wrongDay.occurrenceExclusions = [.init(from: target, until: following, weekday: .mon, holidayScope: .any)]
        var changed = weekly
        changed.categoryId = "other"
        for (schedules, sources, records, edits, reference) in [
            ([once], [source], [], [], FirestoreService.CategoryReference.saved),
            ([once], [], [record], [], .history),
            ([once, weekly], [], [], [], .schedule),
            ([once, changed], [], [], [edited], .schedule),
            ([wrongDay], [], [], [], .schedule)
        ] as [([Schedule], [SavedSchedule], [Record], [ScheduleException], FirestoreService.CategoryReference)] {
            let store = FirestoreService(schedules: schedules, categories: [category], records: records,
                                         savedScheduleUserID: owner, savedSchedules: sources, scheduleExceptions: edits)
            XCTAssertTrue(try XCTUnwrap(store.categoryReferences()?[category.id]).contains(reference))
            let deleted = try await store.deleteCategory(id: category.id)
            XCTAssertFalse(deleted)
            XCTAssertEqual(store.categories, [category])
        }
    }

    func testExcludedOneOffRestoresBothCategoriesOnlyWithRecordedActivity() async throws {
        var once = schedule("once", "予約", "09:00", "09:30", .once, day: target)
        once.occurrenceExclusions = [.init(from: target, until: "2026-12-17", weekday: .wed, holidayScope: .any)]
        let edited = ScheduleException(originalScheduleId: once.id, date: target, overrideFields: ["categoryId": "clinic"])
        let cancelled = Record(scheduleId: once.id, date: target, status: .notStarted)
        let orphan = Record(scheduleId: "deleted", date: target, status: .done)
        let unused = FirestoreService(schedules: [once], categories: [], records: [cancelled, orphan],
                                      savedScheduleUserID: owner, scheduleExceptions: [edited])
        XCTAssertTrue(try XCTUnwrap(unused.categoryReferences()).isEmpty)

        let recorded = FirestoreService(schedules: [once], categories: [], records: [cancelled],
                                        savedScheduleUserID: owner, scheduleExceptions: [edited])
        try await recorded.setExcuse(scheduleId: once.id, date: target, reason: .busy, reasonNote: nil)
        XCTAssertEqual(recorded.categoryReferences()?[once.categoryId], [.schedule, .history])
        XCTAssertEqual(recorded.categoryReferences()?["clinic"], [.schedule, .history])
    }

    func testSaveContainsStartsOnSelectedDayAndRejectsEmptyInput() async throws {
        let context = fixture()
        let store = context.service
        XCTAssertTrue(store.savedSchedules.isEmpty)
        let rows = store.savedScheduleRows(on: date(target))
        XCTAssertEqual(rows.map(\.title), ["通院", "移動した読書", "境界", "買い物", "計測済み"])
        XCTAssertFalse(rows.contains { $0.title == "夜間作業" || $0.title == "家族と昼食" })

        for (name, rows) in [("   ", rows), ("空の保存元", [])] {
            let invalid = SavedSchedule(id: UUID().uuidString, name: name, rows: rows)
            do {
                try await store.saveSavedSchedule(invalid, ownerID: owner)
                XCTFail("空の名前または行が保存された")
            } catch SavedScheduleError.invalidInput {
                XCTAssertTrue(store.savedSchedules.isEmpty)
            }
        }
        let valid = SavedSchedule(id: UUID().uuidString, name: "水曜日", rows: rows)
        try await store.saveSavedSchedule(valid, ownerID: owner)
        XCTAssertEqual(store.savedSchedules, [valid])
    }

    func testSettingsFixedDateKeepsBothAndReapplicationDoesNotDuplicate() async throws {
        try await verifyMode(.keep, entry: .settingsDate, removals: [])
    }

    func testHomeFixedDateOverwritesOnlyOverlappingOccurrences() async throws {
        try await verifyMode(.overlap, entry: .fixedDay, removals: ["appointment", "reading"])
    }

    func testCalendarFixedDateOverwritesAllOccurrencesStartingThatDay() async throws {
        try await verifyMode(.all, entry: .fixedDay, removals: ["appointment", "reading", "boundary", "shopping"])
    }

    func testSettingsWeeklyKeepsBothAndReapplicationDoesNotDuplicate() async throws {
        try await verifyMode(.keep, entry: .settingsWeekly, removals: [])
    }

    func testSettingsWeeklyOverwritesOverlappingRecurrenceAndProtectsOneOff() async throws {
        try await verifyMode(.overlap, entry: .settingsWeekly, removals: ["reading"])
    }

    func testSettingsWeeklyOverwritesAllTargetRecurrencesAndProtectsOneOff() async throws {
        try await verifyMode(.all, entry: .settingsWeekly, removals: ["reading", "boundary", "shopping"])
    }

    func testWeeklyApplySkipsElapsedRowsTodayAndAddsThemNextWeek() async throws {
        let today = date("2026-12-09")
        let started = schedule("started", "開始済み", "07:30", "08:30", .weekly)
        let store = FirestoreService(schedules: [started], categories: [], records: [], savedScheduleUserID: owner)
        let earlier = row("経過", "07:00", "07:30")
        let boundary = row("同じ分", "08:00", "08:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [earlier, boundary])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09", hour: 8) })
        model.choose(source)
        model.isWeekly = true
        model.toggleWeekday(.wed)
        model.mode = .all
        await model.submit()
        let confirmation = try XCTUnwrap(model.confirmation)
        XCTAssertEqual(confirmation.elapsedRows, [earlier])
        XCTAssertFalse(confirmation.removals.contains { $0.scheduleID == started.id && $0.day == "2026-12-09" })
        await model.confirm(confirmation)
        XCTAssertNotNil(model.result)
        XCTAssertEqual(Set(store.schedules(on: today).map(\.title)), ["開始済み", "同じ分"])
        XCTAssertEqual(Set(store.schedules(on: date(target)).map(\.title)), ["経過", "同じ分"])
    }

    /// 2本の帯の「入れた後」が、実際に入れた結果と同じになる（詳細設計15-7-3）
    func testComparisonMatchesWhatIsApplied() async throws {
        func titles(_ schedules: [Schedule]) -> [String] { schedules.map(\.title).sorted() }
        for mode in [SavedScheduleApplyMode.keep, .overlap, .all] {
            let store = FirestoreService(schedules: [schedule("a", "通院", "09:00", "09:30", .once, day: target),
                                                     schedule("b", "散歩", "18:00", "18:30", .once, day: target)],
                                         categories: [], records: [], savedScheduleUserID: owner)
            let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
            try await store.saveSavedSchedule(source, ownerID: owner)
            let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09") })
            model.choose(source)
            model.selectedDate = date(target)
            model.mode = mode
            XCTAssertNil(model.schedulesAfter, "計算できるまでは、結果のように見せない")
            await model.loadPreview()
            XCTAssertEqual(titles(model.schedulesBefore), ["散歩", "通院"])
            let expected = titles(try XCTUnwrap(model.schedulesAfter))
            XCTAssertEqual(expected, mode == .keep ? ["勉強", "散歩", "通院"] : mode == .overlap ? ["勉強", "散歩"] : ["勉強"])
            XCTAssertEqual(titles(store.schedules(on: date(target))), ["散歩", "通院"], "見せるだけでは書き込まない")
            await model.submit()
            await model.confirm(try XCTUnwrap(model.confirmation))
            XCTAssertNotNil(model.result)
            XCTAssertEqual(store.schedules(on: date(target)).map(\.title).sorted(), expected, "\(mode)")
        }
    }

    /// 前に毎週入れた「いつもの日」を、1行だけ直して入れ直す。どの入れ方でも、帯と結果が同じになる
    func testWeeklyComparisonMatchesWhatIsAppliedAgain() async throws {
        for (mode, expected) in [(SavedScheduleApplyMode.keep, ["06:45", "07:00", "20:00"]), (.overlap, ["06:45", "20:00"]), (.all, ["06:45", "20:00"])] {
            let store = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: owner)
            let source = SavedSchedule(id: UUID().uuidString, name: "朝晩", rows: [row("読書", "07:00", "07:30"), row("日記", "20:00", "20:30")])
            try await store.saveSavedSchedule(source, ownerID: owner)
            func model() -> SavedScheduleApplyViewModel {
                let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09", hour: 12) })
                model.choose(source)
                model.selectDays([.wed])
                return model
            }
            let first = model()
            XCTAssertTrue(first.isWeekly)
            XCTAssertEqual(ScheduleTiming.dateKey(first.sampleDate), target, "今日が水曜でも、次の水曜で比べる")
            await first.submit()
            await first.confirm(try XCTUnwrap(first.confirmation))

            let second = model()
            second.mode = mode
            second.beginRowEdit(second.rows[0])
            second.edit(startTime: "06:45", endTime: "07:15")
            second.finishRowEdit()
            XCTAssertTrue(second.hasEditedRows)
            await second.loadPreview()
            XCTAssertEqual(second.schedulesBefore.map(\.startTime).sorted(), ["07:00", "20:00"])
            XCTAssertEqual(second.schedulesAfter?.map(\.startTime).sorted(), expected, "同じ内容の予定は二重に出さない。\(mode)")
            await second.submit()
            await second.confirm(try XCTUnwrap(second.confirmation))
            XCTAssertEqual(store.schedules(on: date(target)).map(\.startTime).sorted(), expected, "\(mode)")
        }
    }

    /// 例の日だけ動かした回と、約束だけが違う同じ名前の予定。IDや名前だけで比べると、結果とずれる
    func testComparisonHandlesMovedOccurrencesAndDifferentPromises() async throws {
        let moved = ScheduleException(originalScheduleId: "gym", date: target, overrideFields: ["startTime": "15:00", "endTime": "15:30"])
        var study = schedule("study", "勉強", "09:00", "10:00", .weekly)
        study.isProtectedTime = true
        let store = FirestoreService(schedules: [schedule("gym", "運動", "09:10", "09:40", .weekly), study], categories: [], records: [],
                                     savedScheduleUserID: owner, scheduleExceptions: [moved])
        for mode in [SavedScheduleApplyMode.keep, .overlap] {
            let source = SavedSchedule(id: UUID().uuidString, name: "\(mode)", rows: [row("勉強", "09:00", "10:00")])
            try await store.saveSavedSchedule(source, ownerID: owner)
            let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09", hour: 12) })
            model.choose(source)
            model.selectDays([.wed])
            model.mode = mode
            await model.loadPreview()
            let shown = try XCTUnwrap(model.schedulesAfter).map { "\($0.startTime) \($0.title) \($0.isProtectedTime)" }.sorted()
            XCTAssertTrue(shown.contains("15:00 運動 false"), "動かした回は重ならないので残る")
            XCTAssertTrue(shown.contains("09:00 勉強 false"), "約束だけが違う行は足される")
            await model.submit()
            await model.confirm(try XCTUnwrap(model.confirmation))
            XCTAssertEqual(store.schedules(on: date(target)).map { "\($0.startTime) \($0.title) \($0.isProtectedTime)" }.sorted(), shown, "\(mode)")
        }
    }

    /// 「祝日は休み」では、予定が入らない祝日を例に使わない。2027-01-01は金曜の祝日
    func testComparisonDaySkipsHolidaysWhenTheyAreOff() {
        let store = fixture().service
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-31") })
        model.choose(SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")]))
        model.selectDays([.fri])
        XCTAssertEqual(ScheduleTiming.dateKey(model.sampleDate), "2027-01-01")
        model.setCondition(.businessDaysOnly)
        XCTAssertEqual(ScheduleTiming.dateKey(model.sampleDate), "2027-01-08")
    }

    func testChoosingWeekdaysSwitchesBetweenWeeklyAndOneDay() {
        let store = fixture().service
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09") })
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
        model.choose(source)
        model.mode = .all
        model.selectDays([.mon])
        model.setCondition(.businessDaysOnly)
        model.selectDays([.mon, .sat])
        XCTAssertEqual(model.weekdays, [.mon, .sat])
        XCTAssertEqual(model.condition, .includeHolidays)
        XCTAssertFalse(model.canRestOnHolidays)
        model.selectDays([.mon])
        XCTAssertEqual(model.condition, .businessDaysOnly)

        let other = SavedSchedule(id: UUID().uuidString, name: "午後", rows: [row("運動", "15:00", "16:00")])
        model.replaceSource(other)
        XCTAssertEqual(model.rows, other.rows)
        XCTAssertEqual(model.weekdays, [.mon], "いつもの日を替えても、入れる日と入れ方は残る")
        XCTAssertEqual(model.mode, .all)

        model.selectDays([])
        XCTAssertFalse(model.isWeekly)
        XCTAssertEqual(model.condition, .includeHolidays)
        XCTAssertNil(model.dateError)
        model.selectDays([.tue])
        XCTAssertEqual(model.condition, .businessDaysOnly, "曜日を1つずつ選び替えても「祝日は休み」を黙って外さない")
        for days in [[.tue, .sun], [.sun], [], [.thu]] as [Set<Weekday>] { model.selectDays(days) }
        XCTAssertEqual(model.condition, .businessDaysOnly)
    }

    func testApplyFailureRetainsDraftAndRetriesAfterSourceBecomesAvailable() async throws {
        let store = fixture().service
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09") })
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
        model.choose(source)
        model.selectedDate = date(target)
        model.mode = .overlap
        model.beginRowEdit(source.rows[0])
        model.edit(title: "編集した勉強")
        model.finishRowEdit()
        let draft = model.rows
        await model.submit()
        XCTAssertEqual(model.errorMessage, "いつもの日を適用できませんでした。もう一度お試しください")
        XCTAssertNil(model.confirmation)
        XCTAssertEqual(model.source, source)
        XCTAssertEqual(model.rows, draft)
        XCTAssertEqual(model.selectedDate, date(target))
        XCTAssertEqual(model.mode, .overlap)
        XCTAssertTrue(store.appliedScheduleRows.isEmpty)
        XCTAssertFalse(store.schedules(on: date(target)).contains { $0.title == "編集した勉強" })

        try await store.saveSavedSchedule(source, ownerID: owner)
        await model.retry()
        XCTAssertNil(model.errorMessage)
        let confirmation = try XCTUnwrap(model.confirmation)
        model.cancelConfirmation()
        XCTAssertNil(model.confirmation)
        XCTAssertNil(model.result)
        XCTAssertFalse(store.schedules(on: date(target)).contains { $0.title == "編集した勉強" })
        XCTAssertEqual(model.rows, draft)
        XCTAssertEqual(confirmation.result.added, 1)
    }

    func testCurrentMinuteIsIncludedButAlreadyStartingAppointmentIsProtected() async throws {
        let appointment = schedule("appointment", "通院", "09:00", "09:30", .once, day: target)
        let store = FirestoreService(schedules: [appointment], categories: [], records: [], savedScheduleUserID: owner)
        let earlier = row("読書", "08:59", "09:10")
        let source = SavedSchedule(id: UUID().uuidString, name: "午前",
                                   rows: [earlier, row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let instant = date(target, hour: 9).addingTimeInterval(59)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: date(target), now: { instant })
        model.choose(source)
        model.mode = .all
        await model.submit()
        let review = try XCTUnwrap(model.confirmation)
        XCTAssertEqual(review.elapsedRows, [earlier])
        XCTAssertTrue(review.removals.isEmpty)
        await model.confirm(review)
        XCTAssertEqual(model.result?.added, 1)
        XCTAssertEqual(Set(store.schedules(on: date(target)).map(\.title)), ["通院", "勉強"])
    }

    func testFixedDayConfirmationCrossingSevenAndNineNeverOverwritesAfterAllRowsElapse() async throws {
        let appointment = schedule("late-appointment", "午後の通院", "13:00", "14:00", .once, day: target)
        let store = FirestoreService(schedules: [appointment], categories: [], records: [], savedScheduleUserID: owner)
        let first = row("読書", "07:00", "07:30")
        let second = row("勉強", "09:00", "10:00")
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [first, second])
        try await store.saveSavedSchedule(source, ownerID: owner)
        var now = date(target, hour: 7).addingTimeInterval(-60)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: date(target), now: { now })
        model.choose(source)
        model.mode = .all
        await model.submit()
        let beforeSeven = try XCTUnwrap(model.confirmation)
        XCTAssertTrue(beforeSeven.elapsedRows.isEmpty)
        XCTAssertEqual(beforeSeven.removals.map(\.scheduleID), [appointment.id])

        now = date(target, hour: 7).addingTimeInterval(60)
        await model.confirm(beforeSeven)
        let afterSeven = try XCTUnwrap(model.confirmation)
        XCTAssertTrue(model.confirmationChanged)
        XCTAssertEqual(afterSeven.elapsedRows, [first])
        XCTAssertEqual(afterSeven.result.added, 1)
        XCTAssertEqual(afterSeven.removals.map(\.scheduleID), [appointment.id])
        XCTAssertTrue(model.canConfirm)
        XCTAssertNil(model.result)
        XCTAssertEqual(store.schedules(on: date(target)), [appointment])

        now = date(target, hour: 9).addingTimeInterval(60)
        await model.confirm(afterSeven)
        let afterNine = try XCTUnwrap(model.confirmation)
        XCTAssertTrue(model.confirmationChanged)
        XCTAssertEqual(afterNine.elapsedRows, [first, second])
        XCTAssertTrue(afterNine.removals.isEmpty)
        XCTAssertFalse(model.canConfirm)
        await model.confirm(afterNine)
        XCTAssertNil(model.result)
        XCTAssertEqual(store.schedules(on: date(target)), [appointment])
    }

    func testOperationLookupDistinguishesUnregisteredAndAlreadyAppliedCommands() async throws {
        let store = fixture().service
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let command = SavedScheduleApplyCommand(operationID: UUID().uuidString, sourceID: source.id, rows: source.rows,
                                                weekdays: [.wed], weekdayCondition: .includeHolidays,
                                                confirmedAt: date(target, hour: 8), targetDay: target, mode: .keep)
        let beforeWrite = try await store.completedSavedScheduleApplication(command, ownerID: owner)
        XCTAssertNil(beforeWrite)
        let plan = try await store.previewSavedScheduleApplication(command, ownerID: owner)
        let committed = try await store.applySavedSchedule(command, confirming: plan, ownerID: owner)
        XCTAssertEqual(committed.added, 1)

        let recovered = try await store.completedSavedScheduleApplication(command, ownerID: owner)
        XCTAssertEqual(recovered, committed)
        let replayed = try await store.applySavedSchedule(command, confirming: plan, ownerID: owner)
        XCTAssertEqual(replayed, committed)
        XCTAssertEqual(store.schedules(on: date(target)).filter { $0.title == "勉強" }.count, 1)
    }

    func testSettingsBusinessDaysUsesHolidayCalendarAndDropsWeekendSelection() async throws {
        let store = fixture().service
        let source = SavedSchedule(id: UUID().uuidString, name: "午前", rows: [row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2027-01-04") })
        model.choose(source)
        model.isWeekly = true
        model.toggleWeekday(.mon)
        model.toggleWeekday(.tue)
        model.toggleWeekday(.sat)
        model.setCondition(.businessDaysOnly)
        XCTAssertEqual(model.weekdays, [.mon, .tue])
        XCTAssertEqual(model.weekendNotice, "平日のみのため、土曜を外しました")
        await model.submit()
        let plan = try XCTUnwrap(model.confirmation)
        await model.confirm(plan)
        XCTAssertEqual(model.result?.weekdays, [.mon, .tue])
        XCTAssertEqual(model.result?.weekdayCondition, .businessDaysOnly)
        for day in ["2027-01-09", "2027-01-11", "2027-03-22"] {
            XCTAssertFalse(store.schedules(on: date(day)).contains { $0.title == "勉強" }, day)
        }
        for day in ["2027-01-18", "2027-01-19"] {
            XCTAssertTrue(store.schedules(on: date(day)).contains { $0.title == "勉強" }, day)
        }
    }

    func testWeeklyOverwriteCountsNormalAndEditedDetailsOncePerWeekday() async throws {
        let store = fixture().service
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-12-09") })
        model.choose(source)
        model.isWeekly = true
        model.toggleWeekday(.wed)
        model.mode = .overlap
        await model.submit()
        let plan = try XCTUnwrap(model.confirmation)
        XCTAssertEqual(Set(plan.removals.map(\.startTime)), ["09:35", "09:50"])
        XCTAssertEqual(plan.result.removed, 1)
        await model.confirm(plan)
        let result = try XCTUnwrap(model.result)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(model.resultMessage(result), "今後の毎週水曜に1件追加しました。\n1件を外しました")
        for day in [target, following] {
            XCTAssertFalse(store.schedules(on: date(day)).contains { $0.id == "reading" })
        }
    }

    func testFixedDayHoldsOnlyOverwritesAffectedByUnknownHolidays() async throws {
        var existing = schedule("work", "仕事", "09:30", "10:30", .weekly)
        existing.weekdayCondition = .businessDaysOnly
        let store = FirestoreService(schedules: [existing], categories: [], records: [], savedScheduleUserID: owner)
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { self.date("2026-04-01") })
        model.choose(source)
        model.selectedDate = date("2028-01-05")
        for mode in [SavedScheduleApplyMode.overlap, .all] {
            model.mode = mode
            await model.submit()
            let plan = try XCTUnwrap(model.confirmation)
            XCTAssertTrue(plan.overwriteNeedsHolidayStatus)
            XCTAssertFalse(model.canConfirm)
            await model.confirm(plan)
            XCTAssertNil(model.result)
            XCTAssertEqual(store.schedules, [existing])
            model.cancelConfirmation()
        }
        model.mode = .keep
        await model.submit()
        XCTAssertTrue(model.canConfirm)
        model.mode = .all
        for (day, expected) in [("2026-04-29", 0), ("2026-05-13", 1)] {
            model.selectedDate = date(day)
            await model.submit()
            XCTAssertTrue(model.canConfirm)
            XCTAssertEqual(model.confirmation?.result.removed, expected)
        }
    }

    private enum Entry {
        case settingsDate, fixedDay, settingsWeekly
    }

    private func verifyMode(_ mode: SavedScheduleApplyMode, entry: Entry, removals: Set<String>) async throws {
        let context = fixture()
        let store = context.service
        let source = SavedSchedule(id: UUID().uuidString, name: "午前の学習", rows: [row("勉強", "09:00", "10:00")])
        try await store.saveSavedSchedule(source, ownerID: owner)
        let model = SavedScheduleApplyViewModel(service: store, ownerID: owner,
                                                fixedDate: entry == .fixedDay ? date(target) : nil,
                                                now: { self.date("2026-12-09", hour: 8) })
        model.choose(source)
        XCTAssertEqual(model.mode, .keep)
        model.mode = mode
        if entry == .settingsWeekly {
            model.isWeekly = true
            model.toggleWeekday(.wed)
        } else if entry == .settingsDate {
            model.selectedDate = date(target)
        }
        let baseline = Set(store.schedules(on: date(target)).map(\.id))
        await model.loadPreview()
        let draft = try XCTUnwrap(model.plan)
        XCTAssertEqual(Set(draft.removals.map(\.scheduleID)), removals)
        await model.submit()
        let confirmation = try XCTUnwrap(model.confirmation)
        XCTAssertNotEqual(draft.revision, confirmation.revision)
        XCTAssertEqual(Set(confirmation.removals.map(\.scheduleID)), removals)
        if mode == .overlap {
            XCTAssertEqual(confirmation.removals.first { $0.scheduleID == "reading" }?.endTime, "11:00")
        }
        if entry != .settingsWeekly { XCTAssertTrue(confirmation.hasCarryover) }
        XCTAssertEqual(confirmation.result.added, 1)
        XCTAssertEqual(Set(store.schedules(on: date(target)).map(\.id)), baseline)
        await model.confirm(confirmation)
        XCTAssertEqual(model.result?.added, 1)
        XCTAssertEqual(Set(store.schedules(on: date(target)).filter { $0.title != "勉強" }.map(\.id)),
                       baseline.subtracting(removals))
        XCTAssertEqual(store.schedules(on: date(target)).filter { $0.title == "勉強" }.count, 1)
        XCTAssertTrue(store.occurrences(overlapping: date(target)).contains { $0.schedule.id == "overnight" })
        XCTAssertEqual(store.privateEvents, [context.privateEvent])
        XCTAssertEqual(store.records, [context.record])
        XCTAssertEqual(store.savedSchedules, [source])

        let future = store.schedules(on: date(following))
        if entry == .settingsWeekly {
            XCTAssertEqual(future.filter { $0.title == "勉強" }.count, 1)
            XCTAssertEqual(Set(future.filter { $0.title != "勉強" }.map(\.id)),
                           Set(["reading", "boundary", "shopping"]).subtracting(removals))
        } else {
            XCTAssertEqual(Set(future.map(\.id)), ["reading", "boundary", "shopping"])
        }
        if mode == .keep {
            let reapplyDay = entry == .settingsWeekly ? date(target, hour: 8) : date("2026-12-09", hour: 8)
            let repeatModel = SavedScheduleApplyViewModel(service: store, ownerID: owner,
                                                          fixedDate: entry == .settingsWeekly ? nil : date(target),
                                                          now: { reapplyDay })
            repeatModel.choose(source)
            if entry == .settingsWeekly {
                repeatModel.isWeekly = true
                repeatModel.toggleWeekday(.wed)
            }
            await repeatModel.submit()
            let second = try XCTUnwrap(repeatModel.confirmation)
            XCTAssertEqual(second.result.added, 0)
            XCTAssertEqual(second.result.skippedDuplicates, 1)
            await repeatModel.confirm(second)
            XCTAssertEqual(repeatModel.result?.skippedDuplicates, 1)
            XCTAssertEqual(store.schedules(on: date(target)).filter { $0.title == "勉強" }.count, 1)
        }
    }

    private func fixture() -> (service: FirestoreService, privateEvent: PrivateEvent, record: Record) {
        let schedules = [
            schedule("overnight", "夜間作業", "23:30", "09:15", .once, day: "2026-12-15"),
            schedule("appointment", "通院", "09:00", "09:30", .once, day: target),
            schedule("reading", "読書", "09:35", "11:00", .weekly),
            schedule("boundary", "境界", "10:00", "11:00", .weekly),
            schedule("shopping", "買い物", "15:00", "16:00", .weekly),
            schedule("recorded", "計測済み", "17:00", "18:00", .once, day: target)
        ]
        let moved = ScheduleException(originalScheduleId: "reading", date: target,
                                      overrideFields: ["title": "移動した読書", "startTime": "09:50"])
        let privateEvent = PrivateEvent(id: "lunch", title: "家族と昼食", date: target)
        let record = Record(scheduleId: "recorded", date: target, status: .notStarted,
                            actualStartAt: date(target, hour: 17))
        let store = FirestoreService(schedules: schedules, categories: [], records: [record],
                                     privateEvents: [privateEvent], savedScheduleUserID: owner, scheduleExceptions: [moved])
        return (store, privateEvent, record)
    }

    private func schedule(_ id: String, _ title: String, _ start: String, _ end: String,
                          _ repeatType: RepeatType, day: String? = nil) -> Schedule {
        Schedule(id: id, title: title, startTime: start, endTime: end, repeatType: repeatType,
                 repeatDays: repeatType == .weekly ? [.wed] : [], date: day, categoryId: "study",
                 isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
    }

    private func row(_ title: String, _ start: String, _ end: String) -> SavedScheduleRow {
        SavedScheduleRow(rowID: UUID().uuidString, title: title, startTime: start, endTime: end, categoryId: "study",
                         isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
    }

    private func date(_ day: String, hour: Int = 0) -> Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
    }
}
