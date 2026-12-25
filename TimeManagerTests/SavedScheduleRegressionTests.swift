import Foundation
import XCTest
@testable import TimeManager

@MainActor
final class SavedScheduleRegressionTests: XCTestCase {
    private let owner = "saved-schedule-regression-owner"
    private let timeZone = TimeZone(identifier: "Asia/Tokyo")!

    func testAppliedScheduleReadRejectsInvalidMiddleExclusion() throws {
        let content = row("夜間作業", "23:00", "01:00")
        var laterContent = content
        laterContent.startTime = "22:00"
        var applied = AppliedScheduleRow(sourceID: UUID().uuidString, rowID: content.rowID, weekday: .wed,
                                         versions: [.init(validFrom: "2026-12-01", validUntil: "2026-12-23",
                                                          weekdayCondition: .includeHolidays, content: content),
                                                    .init(validFrom: "2026-12-23", weekdayCondition: .includeHolidays,
                                                          content: laterContent)])
        let valid = ScheduleOccurrenceExclusion(from: "2026-12-16", until: "2026-12-17", weekday: .wed, holidayScope: .any)
        let open = ScheduleOccurrenceExclusion(from: "2026-12-30", until: nil, weekday: .wed, holidayScope: .any)

        for (from, until) in [("2026-11-31", "2026-12-17"), ("2026-12-16", "2026-12-32"),
                              ("2026-12-16", "2026-12-16"), ("2026-12-17", "2026-12-16")] {
            applied.occurrenceExclusions = [valid, .init(from: from, until: until, weekday: .wed, holidayScope: .any), open]
            let decoded = try JSONDecoder().decode(AppliedScheduleRow.self, from: JSONEncoder().encode(applied))
            XCTAssertThrowsError(try decoded.validated(documentID: applied.id), "\(from) / \(until)") { error in
                XCTAssertEqual(error as? SavedScheduleError, .invalidInput)
            }
        }

        applied.occurrenceExclusions = [valid, open]
        let decoded = try JSONDecoder().decode(AppliedScheduleRow.self, from: JSONEncoder().encode(applied))
        let validated = try decoded.validated(documentID: applied.id)
        let store = FirestoreService(schedules: [], categories: [], records: [], appliedScheduleRows: [validated])
        XCTAssertEqual(store.schedules(on: date("2026-12-09"), calendar: calendar).map(\.startTime), [content.startTime])
        XCTAssertTrue(store.schedules(on: date("2026-12-16"), calendar: calendar).isEmpty)
        XCTAssertEqual(store.schedules(on: date("2026-12-23"), calendar: calendar).map(\.startTime), [laterContent.startTime])
        XCTAssertTrue(store.schedules(on: date("2026-12-30"), calendar: calendar).isEmpty)
    }

    func testManualScheduleReadPreservesValidSingleDayExclusion() throws {
        var manual = Schedule(id: "manual-daily", title: "手動予定", startTime: "08:00", endTime: "09:00",
                              repeatType: .daily, repeatDays: [], categoryId: "study", isProtectedTime: false,
                              preNotifyMinutesList: [], followUpMinutesList: [])
        let exclusion = ScheduleOccurrenceExclusion(from: "2026-12-16", until: "2026-12-17", weekday: .wed, holidayScope: .any)
        manual.occurrenceExclusions = [exclusion, .init(from: "2026-12-16", until: "2026-12-16", weekday: .wed, holidayScope: .any)]
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let invalid = try decoder.decode(Schedule.self, from: encoder.encode(manual))
        XCTAssertThrowsError(try invalid.validatedOccurrenceExclusions()) { error in
            XCTAssertEqual(error as? SavedScheduleError, .invalidInput)
        }

        manual.occurrenceExclusions = [exclusion]
        let decoded = try decoder.decode(Schedule.self, from: encoder.encode(manual)).validatedOccurrenceExclusions()
        XCTAssertEqual(decoded, manual)
        let store = FirestoreService(schedules: [decoded], categories: [], records: [])
        XCTAssertEqual(store.schedules(on: date("2026-12-15"), calendar: calendar), [manual])
        XCTAssertTrue(store.schedules(on: date("2026-12-16"), calendar: calendar).isEmpty)
        XCTAssertEqual(store.schedules(on: date("2026-12-17"), calendar: calendar), [manual])
    }

    func testSpecifiedDayUsesLocalDateAndRejectsNonexistentDay() async throws {
        let content = row("朝の予定", "08:00", "09:00")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [content])
        let store = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: owner,
                                     savedSchedules: [source])
        var input = command(source, rows: [content], weekdays: [], at: date("2026-12-01"))
        input.mode = .keep
        for day in ["2026-11-30", "2026-12-32", "2026-12-1"] {
            input.targetDay = day
            do {
                _ = try await store.previewSavedScheduleApplication(input, ownerID: owner)
                XCTFail("\(day) が指定日として受理された")
            } catch SavedScheduleError.invalidInput {}
        }

        input.targetDay = "2026-12-01"
        let plan = try await store.previewSavedScheduleApplication(input, ownerID: owner)
        _ = try await store.applySavedSchedule(input, confirming: plan, ownerID: owner)
        XCTAssertEqual(store.schedules(on: date("2026-12-01"), calendar: calendar).map(\.title), [content.title])
    }

    func testLegacyWeeklyScheduleKeepsOccurrencesAfterUnchangedSaveAndReopen() async throws {
        let legacyDocument = Data("""
        {
          "id": "legacy-weekly", "title": "英語", "startTime": "08:00", "endTime": "08:30",
          "repeatType": "weekly", "repeatDays": ["tue", "sat"], "categoryId": "study",
          "isProtectedTime": true, "preNotifyMinutesList": [15], "followUpMinutesList": [10],
          "motivationText": "毎週続ける", "pledge": "続けます", "createdAt": "2026-11-02T00:00:00Z"
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(Schedule.self, from: legacyDocument).validatedOccurrenceExclusions()
        XCTAssertNil(legacy.weekdayCondition)
        XCTAssertNil(legacy.recurrenceStartDay)

        let store = FirestoreService(schedules: [legacy], categories: [], records: [], savedScheduleUserID: owner)
        let holiday = date("2026-11-03")
        XCTAssertEqual(store.schedules(on: holiday, calendar: calendar), [legacy])
        let form = ScheduleFormViewModel(editing: legacy, firestoreService: store, targetDate: holiday)
        XCTAssertEqual(form.weekdayCondition, .includeHolidays)
        XCTAssertTrue(form.allowsSingleOccurrenceEdit)
        let savedBeforeScopeSelection = await form.save()
        XCTAssertFalse(savedBeforeScopeSelection)
        XCTAssertEqual(form.pendingEditScopeSchedule, legacy)
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertNil(form.saveErrorMessage)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let stored = try XCTUnwrap(store.schedules.first)
        let persisted = try decoder.decode(Schedule.self, from: encoder.encode(stored))
        // FR-28: 未設定のまま保存し、表示・発生の判定で「祝日も含める」として扱う。
        XCTAssertEqual(persisted, legacy)
        let reopenedStore = FirestoreService(schedules: [persisted], categories: [], records: [], savedScheduleUserID: owner)
        let reopened = ScheduleFormViewModel(editing: persisted, firestoreService: reopenedStore, targetDate: holiday)
        XCTAssertTrue(reopened.repeatsEnabled)
        XCTAssertEqual(reopened.repeatType, .weekly)
        XCTAssertEqual(reopened.repeatDays, [.tue, .sat])
        XCTAssertEqual(reopened.weekdayCondition, .includeHolidays)
        for key in ["2026-11-03", "2026-11-07", "2026-11-10"] { // Holiday Tuesday, Saturday, regular Tuesday.
            XCTAssertEqual(reopenedStore.schedules(on: date(key), calendar: calendar), [legacy], key)
        }
        XCTAssertTrue(reopenedStore.schedules(on: date("2026-11-04"), calendar: calendar).isEmpty)
        XCTAssertTrue(reopenedStore.schedules(on: date("2026-10-31"), calendar: calendar).isEmpty)
        reopened.title = "英会話"
        let resaved = await reopened.save(scope: .all)
        XCTAssertTrue(resaved)
        let edited = try XCTUnwrap(reopenedStore.schedules.first)
        XCTAssertNil(edited.weekdayCondition)
        XCTAssertEqual(edited.repeatDays, legacy.repeatDays)
        for key in ["2026-11-03", "2026-11-07", "2026-11-10"] {
            XCTAssertEqual(reopenedStore.schedules(on: date(key), calendar: calendar).map(\.title), ["英会話"], key)
        }
        XCTAssertTrue(reopenedStore.schedules(on: date("2026-11-04"), calendar: calendar).isEmpty)
    }

    func testApplyFormStagesRowEditsAndKeepsSavedSource() async throws {
        let original = row("英語", "08:00", "08:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [original])
        let category = Category(id: original.categoryId, name: "学習", colorHex: "#2563EB", isDefault: false)
        let store = FirestoreService(schedules: [], categories: [category], records: [], savedScheduleUserID: owner)
        try await store.saveSavedSchedule(source, ownerID: owner)
        let now = localDate("2026-12-09", hour: 8)
        let form = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { now })
        form.choose(source)
        XCTAssertNil(form.editingRow)
        XCTAssertFalse(form.hasDraftChanges)

        form.beginRowEdit(original)
        form.edit(title: "今回だけ")
        form.cancelRowEdit()
        XCTAssertEqual(form.rows, [original])
        XCTAssertFalse(form.hasDraftChanges)

        form.removeRow(original.id)
        form.mode = .all
        XCTAssertTrue(form.hasNoWork)
        XCTAssertFalse(form.canSubmit)
        await form.submit()
        XCTAssertNil(form.confirmation)

        form.beginRowEdit()
        let added = try XCTUnwrap(form.editingRow)
        XCTAssertNotEqual(added.id, original.id)
        XCTAssertEqual(added.startTime, "07:00")
        XCTAssertEqual(added.endTime, "07:30")
        form.finishRowEdit()
        XCTAssertTrue(form.showRowValidation)
        XCTAssertNotNil(form.categoryError(added))
        XCTAssertTrue(form.rows.isEmpty)
        form.edit(categoryID: category.id)
        form.edit(title: "読書", startTime: "10:00")
        XCTAssertEqual(form.editingRow?.endTime, "10:30")
        form.finishRowEdit()
        XCTAssertNil(form.editingRow)
        XCTAssertEqual(form.rows.map(\.title), ["読書"])
        XCTAssertTrue(form.hasDraftChanges)

        await form.submit()
        XCTAssertNotNil(form.confirmation)
        XCTAssertNil(form.result)
        XCTAssertTrue(store.schedules(on: now).isEmpty)
        form.cancelConfirmation()
        XCTAssertNil(form.confirmation)
        XCTAssertEqual(form.rows.map(\.title), ["読書"])

        await form.submit()
        let confirmed = try XCTUnwrap(form.confirmation)
        await form.confirm(confirmed)
        XCTAssertEqual(form.result?.added, 1)
        XCTAssertEqual(store.schedules(on: now).map(\.title), ["読書"])
        XCTAssertEqual(store.savedSchedules, [source])
        form.choose(source)
        XCTAssertEqual(form.mode, .keep)
        XCTAssertEqual(form.rows, [original])
        XCTAssertFalse(form.hasDraftChanges)
    }

    func testWeeklyBusinessDaysRemoveWeekendSelections() async throws {
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [row("英語", "08:00", "08:30")])
        let store = FirestoreService(schedules: [], categories: [], records: [], savedScheduleUserID: owner)
        let now = localDate("2026-12-09", hour: 8)
        let form = SavedScheduleApplyViewModel(service: store, ownerID: owner, now: { now })
        form.choose(source)
        form.isWeekly = true
        form.toggleWeekday(.sat)
        form.setCondition(.businessDaysOnly)
        XCTAssertTrue(form.weekdays.isEmpty)
        XCTAssertEqual(form.weekendNotice, "平日のみのため、土曜を外しました")
        XCTAssertEqual(form.weekdayError, WeeklyDayCondition.invalidBusinessDaysMessage)
        XCTAssertFalse(form.canSubmit)
        form.toggleWeekday(.sun)
        XCTAssertTrue(form.weekdays.isEmpty)
        form.toggleWeekday(.tue)
        XCTAssertTrue(form.canSubmit)
        form.setCondition(.includeHolidays)
        form.toggleWeekday(.sat)
        XCTAssertEqual(form.weekdays, [.tue, .sat])
    }

    func testFixedDayReconfirmsWhenImpactShrinksBeforeFinalApply() async throws {
        let elapsed = row("読書", "08:00", "08:15")
        let upcoming = row("英語", "09:00", "09:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [elapsed, upcoming])
        let appointment = Schedule(id: "appointment", title: "通院", startTime: "08:10", endTime: "08:40",
                                   repeatType: .once, repeatDays: [], date: "2026-12-09", categoryId: "study",
                                   isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
        let store = FirestoreService(schedules: [appointment], categories: [], records: [], savedScheduleUserID: owner)
        try await store.saveSavedSchedule(source, ownerID: owner)
        var now = localDate("2026-12-09", hour: 8)
        let form = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: now, now: { now })
        form.choose(source)
        form.mode = .overlap
        await form.submit()
        let first = try XCTUnwrap(form.confirmation)
        XCTAssertTrue(first.elapsedRows.isEmpty)
        XCTAssertEqual(first.removals.map(\.title), ["通院"])

        now = now.addingTimeInterval(60)
        await form.confirm(first)
        let revised = try XCTUnwrap(form.confirmation)
        XCTAssertTrue(form.confirmationChanged)
        XCTAssertEqual(revised.elapsedRows, [elapsed])
        XCTAssertTrue(revised.removals.isEmpty)
        XCTAssertNil(form.result)
        XCTAssertEqual(store.schedules(on: now).map(\.title), ["通院"])

        await form.confirm(revised)
        XCTAssertEqual(form.result?.added, 1)
        XCTAssertEqual(form.result?.removed, 0)
        XCTAssertEqual(Set(store.schedules(on: now).map(\.title)), ["通院", "英語"])
    }

    func testFixedDayBlocksPastAndStopsOverwriteWhenAllRowsElapsed() async throws {
        let original = row("英語", "08:00", "08:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [original])
        let appointment = Schedule(id: "appointment", title: "通院", startTime: "10:00", endTime: "10:30",
                                   repeatType: .once, repeatDays: [], date: "2026-12-09", categoryId: "study",
                                   isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
        let store = FirestoreService(schedules: [appointment], categories: [], records: [], savedScheduleUserID: owner)
        try await store.saveSavedSchedule(source, ownerID: owner)
        var now = localDate("2026-12-09", hour: 8)
        let yesterday = localDate("2026-12-08", hour: 8)
        let past = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: yesterday, now: { now })
        past.choose(source)
        await past.submit()
        XCTAssertNotNil(past.dateError)
        XCTAssertFalse(past.canSubmit)
        XCTAssertNil(past.confirmation)

        let form = SavedScheduleApplyViewModel(service: store, ownerID: owner, fixedDate: now, now: { now })
        form.choose(source)
        form.mode = .all
        await form.submit()
        let first = try XCTUnwrap(form.confirmation)
        XCTAssertEqual(first.removals.map(\.title), ["通院"])
        now = now.addingTimeInterval(60)
        await form.confirm(first)
        let revised = try XCTUnwrap(form.confirmation)
        XCTAssertEqual(revised.elapsedRows, [original])
        XCTAssertTrue(revised.removals.isEmpty)
        XCTAssertFalse(form.canConfirm)
        await form.confirm(revised)
        XCTAssertNil(form.result)
        XCTAssertEqual(store.schedules(on: now).map(\.title), ["通院"])
    }

    func testReapplyPreservesHistoryOtherWeekdayAndProtectedTodayOccurrences() async throws {
        let exactStart = row("英語", "09:00", "09:30")
        let removable = row("散歩", "11:00", "11:30")
        let recordedEarly = row("読書", "13:00", "13:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [exactStart, removable, recordedEarly])
        let otherSource = SavedSchedule(id: UUID().uuidString, name: "別の保存元", rows: [removable])
        let record = Record(scheduleId: AppliedScheduleRow.id(sourceID: source.id, rowID: recordedEarly.rowID, weekday: .mon),
                            date: "2026-11-09", status: .inProgress, actualStartAt: date("2026-11-09", hour: 8))
        let store = FirestoreService(schedules: [], categories: [], records: [record], savedScheduleUserID: owner)
        try await store.saveSavedSchedule(source, ownerID: owner)
        try await store.saveSavedSchedule(otherSource, ownerID: owner)

        let first = command(source, rows: source.rows, weekdays: [.mon, .tue], at: date("2026-11-02"))
        let firstResult = try await store.applySavedSchedule(first, confirming: nil, ownerID: owner)
        XCTAssertEqual(firstResult.added, 6)
        let other = command(otherSource, rows: otherSource.rows, weekdays: [.mon], at: date("2026-11-02"))
        _ = try await store.applySavedSchedule(other, confirming: nil, ownerID: owner)

        let previousMonday = store.schedules(on: date("2026-11-02"), calendar: calendar)
        let otherWeekday = store.schedules(on: date("2026-11-10"), calendar: calendar)
        XCTAssertEqual(previousMonday.count, 4)
        XCTAssertEqual(otherWeekday.count, 3)
        let today = date("2026-11-09", hour: 9)
        let originalToday = store.schedules(on: today, calendar: calendar)
        let edited = SavedScheduleRow(rowID: exactStart.rowID, title: "英会話", startTime: "10:00", endTime: "10:30",
                                      categoryId: exactStart.categoryId, isProtectedTime: false,
                                      preNotifyMinutesList: [], followUpMinutesList: [])
        let added = row("復習", "14:00", "14:30")
        let second = command(source, rows: [edited, added], weekdays: [.mon], at: today)
        let preview = try await store.previewSavedScheduleApplication(second, ownerID: owner)
        XCTAssertEqual(Set(preview.removals.map(\.title)), [removable.title, recordedEarly.title])
        do {
            _ = try await store.applySavedSchedule(second, confirming: nil, ownerID: owner)
            XCTFail("Removal requires confirmation")
        } catch SavedScheduleError.stalePlan {
            XCTAssertEqual(store.schedules(on: today, calendar: calendar), originalToday)
        }
        let result = try await store.applySavedSchedule(second, confirming: preview, ownerID: owner)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.removed, 2)
        let retry = try await store.applySavedSchedule(second, confirming: preview, ownerID: owner)
        XCTAssertEqual(retry, result)

        XCTAssertEqual(Set(store.schedules(on: date("2026-11-02"), calendar: calendar)), Set(previousMonday))
        XCTAssertEqual(store.schedules(on: date("2026-11-10"), calendar: calendar), otherWeekday)
        let todayRows = store.schedules(on: today, calendar: calendar)
        XCTAssertEqual(todayRows.map(\.title).sorted(), [exactStart.title, recordedEarly.title, removable.title, added.title].sorted())
        let otherID = AppliedScheduleRow.id(sourceID: otherSource.id, rowID: removable.rowID, weekday: .mon)
        XCTAssertEqual(todayRows.filter { $0.title == removable.title }.map(\.id), [otherID])
        XCTAssertEqual(todayRows.first { $0.id == record.scheduleId }, originalToday.first { $0.id == record.scheduleId })
        XCTAssertEqual(store.records, [record])

        let nextMonday = store.schedules(on: date("2026-11-16"), calendar: calendar)
        XCTAssertEqual(nextMonday.map(\.title).sorted(), [edited.title, removable.title, added.title].sorted())
        let oldID = try XCTUnwrap(originalToday.first { $0.title == exactStart.title }?.id)
        XCTAssertEqual(todayRows.first { $0.id == oldID }?.startTime, exactStart.startTime)
        XCTAssertEqual(nextMonday.first { $0.id == oldID }?.startTime, edited.startTime)
        XCTAssertEqual(nextMonday.first { $0.id == otherID }, todayRows.first { $0.id == otherID })
        XCTAssertEqual(store.savedSchedules.first { $0.id == source.id }, source)
    }

    func testManualWeeklyDuplicateIsSkippedByWeekdayAndSurvivesRemoval() async throws {
        let original = row("英語", "08:00", "08:30")
        let source = SavedSchedule(id: UUID().uuidString, name: "朝", rows: [original])
        let manual = Schedule(id: "manual-weekly", title: original.title, startTime: original.startTime, endTime: original.endTime,
                              repeatType: .weekly, repeatDays: [.mon], categoryId: original.categoryId, isProtectedTime: false,
                              preNotifyMinutesList: [], followUpMinutesList: [])
        let store = FirestoreService(schedules: [manual], categories: [], records: [], savedScheduleUserID: owner)
        try await store.saveSavedSchedule(source, ownerID: owner)
        let first = command(source, rows: [original], weekdays: [.mon, .tue], at: date("2026-11-02"))
        let applied = try await store.applySavedSchedule(first, confirming: nil, ownerID: owner)
        XCTAssertEqual(applied.added, 1)
        XCTAssertEqual(applied.skippedDuplicates, 1)
        XCTAssertEqual(store.schedules(on: date("2026-11-09"), calendar: calendar), [manual])
        XCTAssertFalse(store.isAppliedSchedule(id: manual.id))
        let tuesday = try XCTUnwrap(store.schedules(on: date("2026-11-03"), calendar: calendar).first)
        XCTAssertEqual(applied.scheduleIDs, [tuesday.id])

        let removal = command(source, rows: [], weekdays: [.mon, .tue], at: date("2026-11-09"))
        let preview = try await store.previewSavedScheduleApplication(removal, ownerID: owner)
        XCTAssertEqual(preview.removals.map(\.scheduleID), [tuesday.id])
        let result = try await store.applySavedSchedule(removal, confirming: preview, ownerID: owner)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(store.schedules(on: date("2026-11-16"), calendar: calendar), [manual])
        XCTAssertEqual(store.schedules(on: date("2026-11-03"), calendar: calendar), [tuesday])
        XCTAssertTrue(store.schedules(on: date("2026-11-10"), calendar: calendar).isEmpty)
        XCTAssertEqual(store.schedules, [manual])
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func date(_ day: String, hour: Int = 0) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH"
        return formatter.date(from: "\(day) \(String(format: "%02d", hour))")!
    }

    private func localDate(_ day: String, hour: Int) -> Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
    }

    private func row(_ title: String, _ start: String, _ end: String) -> SavedScheduleRow {
        SavedScheduleRow(rowID: UUID().uuidString, title: title, startTime: start, endTime: end, categoryId: "study",
                         isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
    }

    private func command(_ source: SavedSchedule, rows: [SavedScheduleRow], weekdays: Set<Weekday>,
                         at date: Date) -> SavedScheduleApplyCommand {
        SavedScheduleApplyCommand(operationID: UUID().uuidString, sourceID: source.id, rows: rows, weekdays: weekdays,
                                  weekdayCondition: .includeHolidays, confirmedAt: date, timeZone: timeZone)
    }
}
