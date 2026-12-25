import Combine
import Foundation
import XCTest
@testable import TimeManager

@MainActor
final class ScheduleFormOperationTests: XCTestCase {
    private let owner = "isolated-form-operations"
    private enum WriteFailure: Error { case rejected }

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

    func testScheduleSaveAndDeleteFailuresCanRetryAndOnlySuccessPosts() async {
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
        XCTAssertEqual(messages, ["「勉強」を保存しました。"])
        guard let schedule = store.schedules.first else { return XCTFail("保存した予定がありません") }

        let editor = ScheduleFormViewModel(editing: schedule, firestoreService: store)
        rejectsWrites = true
        let firstDelete = await editor.delete(scope: .all)
        XCTAssertFalse(firstDelete)
        XCTAssertTrue(editor.saveErrorMessage?.hasPrefix("削除") == true)
        XCTAssertEqual(store.schedules, [schedule])
        XCTAssertEqual(messages.count, 1)

        rejectsWrites = false
        let retryDelete = await editor.retryFailedOperation()
        XCTAssertTrue(retryDelete)
        XCTAssertNil(editor.saveErrorMessage)
        XCTAssertTrue(store.schedules.isEmpty)
        XCTAssertEqual(messages, ["「勉強」を保存しました。", "「勉強」を削除しました。"])
    }

    func testPrivateSaveAndDeleteFailuresCanRetryAndOnlySuccessPosts() async {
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
        XCTAssertEqual(messages, ["「買い物」を保存しました。"])
        guard let event = store.privateEvents.first else { return XCTFail("保存した私用予定がありません") }

        let editor = PrivateEventFormViewModel(event: event, service: store)
        rejectsWrites = true
        let firstDelete = await editor.delete()
        XCTAssertFalse(firstDelete)
        XCTAssertTrue(editor.errorMessage?.hasPrefix("削除") == true)
        XCTAssertEqual(store.privateEvents, [event])
        XCTAssertEqual(messages.count, 1)

        rejectsWrites = false
        let retryDelete = await editor.retryFailedOperation()
        XCTAssertTrue(retryDelete)
        XCTAssertFalse(editor.canRetryOperation)
        XCTAssertNil(editor.errorMessage)
        XCTAssertTrue(store.privateEvents.isEmpty)
        XCTAssertEqual(messages, ["「買い物」を保存しました。", "「買い物」を削除しました。"])
    }
}
