import XCTest
@testable import TimeManager

@MainActor
final class RangeTimelineViewModelTests: XCTestCase {
    private let today = Date.mockDateFormatter.date(from: "2026-10-28")!
    private func schedule() -> Schedule {
        Schedule(id: "night", title: "night", startTime: "23:00", endTime: "02:00", repeatType: .daily, repeatDays: [], categoryId: "c", isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [5])
    }
    private func service(schedules: [Schedule] = [], events: [PrivateEvent] = [], write: ((FirestoreService.PrivateEventMutation) async throws -> Void)? = nil) -> FirestoreService {
        FirestoreService(schedules: schedules, categories: [], records: [], privateEvents: events, privateEventUserID: "isolated", privateEventWrite: write ?? { (_: FirestoreService.PrivateEventMutation) async throws -> Void in }, memoryWrite: { (_: FirestoreService.MemoryMutation) async throws -> Void in })
    }

    func testPrivateSingleDateFollowsUntilEndIsExplicit() {
        let form = PrivateEventFormViewModel(initialDate: today, service: service())
        form.date = "2026-10-29"
        XCTAssertEqual(form.endDate, "2026-10-29")
        form.setEndDate("2026-11-01")
        form.date = "2026-10-30"
        XCTAssertEqual(form.endDate, "2026-11-01")
    }

    func testPrivateReversalAndFailureKeepEveryInput() async {
        enum Failure: Error { case rejected }
        var writes = 0
        let store = service(write: { _ in writes += 1; throw Failure.rejected })
        let form = PrivateEventFormViewModel(initialDate: today, service: store)
        form.title = "trip"; form.memo = "memo"; form.colorHex = "#123456"
        form.setEndDate("2026-10-27")
        let reversedSaved = await form.save()
        XCTAssertFalse(reversedSaved)
        XCTAssertEqual(writes, 0)
        XCTAssertNotNil(form.validationErrors["endDate"])
        form.setEndDate("2026-10-31")
        let failedSaved = await form.save()
        XCTAssertFalse(failedSaved)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(form.title, "trip")
        XCTAssertEqual(form.memo, "memo")
        XCTAssertEqual(form.colorHex, "#123456")
        XCTAssertEqual(form.endDate, "2026-10-31")
        XCTAssertFalse(form.isSaving)
    }

    func testPrivateRangeToSingleClearsEndAndPreservesCreation() async {
        let created = today.addingTimeInterval(-86400)
        let original = PrivateEvent(id: "range", title: "range", date: today.dateKey, endDate: "2026-10-31", colorHex: "#123456", createdAt: created)
        let store = service(events: [original])
        let form = PrivateEventFormViewModel(event: original, service: store)
        form.setEndDate(today.dateKey)
        let saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertNil(store.privateEvents.first?.endDate)
        XCTAssertEqual(store.privateEvents.first?.createdAt, created)
    }

    func testCalendarDateRevisionChangesForSameDayAndSelectDate() {
        let calendar = CalendarViewModel(firestoreService: service())
        let initial = calendar.dateSelectionRevision
        calendar.targetDate = today
        XCTAssertEqual(calendar.dateSelectionRevision, initial + 1)
        calendar.targetDate = today
        XCTAssertEqual(calendar.dateSelectionRevision, initial + 2)
        calendar.selectDate(today)
        XCTAssertEqual(calendar.dateSelectionRevision, initial + 3)
        XCTAssertEqual(calendar.targetDate, today)
    }

    func testHomeDateIsIndependentAndMemoryRecordControlsCannotWrite() async throws {
        let store = service(schedules: [schedule()])
        let home = HomeViewModel(firestoreService: store, checkNotificationPermission: false, now: { self.today })
        let calendar = CalendarViewModel(firestoreService: store)
        calendar.selectDate(today)
        home.moveDay(by: 1)
        XCTAssertFalse(home.isDisplayingToday)
        XCTAssertEqual(calendar.targetDate, today)
        let occurrence = try XCTUnwrap(ScheduleOccurrence(schedule: schedule(), startDate: today))
        home.startRecord(for: occurrence); home.stopRecord(for: occurrence); home.cancelRecord(for: occurrence)
        XCTAssertTrue(store.records.isEmpty)
        home.showToday()
        home.startRecord(for: occurrence)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertTrue(home.isDisplayingToday)
        let previous = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let previousSegment = try XCTUnwrap(store.segments(on: today).first { $0.occurrence.startDateKey == previous.dateKey })
        XCTAssertEqual(previousSegment.occurrence.date.dateKey, previous.dateKey)
        let editor = ScheduleFormViewModel(editing: previousSegment.occurrence.schedule, firestoreService: store, targetDate: previousSegment.occurrence.date)
        XCTAssertEqual(editor.onceDate.dateKey, previous.dateKey)
        XCTAssertEqual(editor.resolvedInterval?.start.dateKey, previous.dateKey)
        XCTAssertEqual(home.protectedTotalCount, 1)
    }

    func testScheduleFormMemorySaveFailureAndOvernightValidation() async {
        enum Failure: Error { case rejected }
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEventUserID: "isolated", memoryWrite: { _ in throw Failure.rejected })
        let form = ScheduleFormViewModel(firestoreService: store, targetDate: today)
        form.title = "night"; form.categoryId = "c"
        form.startTime = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: today)!
        form.endTime = Calendar.current.date(bySettingHour: 2, minute: 0, second: 0, of: today)!
        XCTAssertTrue(form.validate())
        XCTAssertEqual(form.resolvedInterval?.end.dateKey, "2026-10-29")
        let saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertNotNil(form.saveErrorMessage)
        XCTAssertEqual(form.title, "night")
        XCTAssertEqual(form.categoryId, "c")
        XCTAssertTrue(store.schedules.isEmpty)
        form.endTime = form.startTime
        XCTAssertFalse(form.validate())
    }

    func testMemoryScheduleAndExceptionCRUDCannotEscapeToFirebase() async throws {
        let store = service()
        var item = schedule()
        item.createdAt = today
        try await store.addSchedule(item)
        let previous = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        XCTAssertTrue(store.schedules(on: previous).isEmpty)
        try await store.addScheduleException(ScheduleException(originalScheduleId: item.id, date: today.dateKey, overrideFields: ["title": "override"]))
        XCTAssertEqual(store.schedules(on: today).first?.title, "override")
        try await store.addScheduleException(ScheduleException(originalScheduleId: item.id, date: today.dateKey, overrideFields: ["isDeleted": "true"]))
        XCTAssertTrue(store.schedules(on: today).isEmpty)
        try await store.deleteSchedule(id: item.id)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date()))
        XCTAssertTrue(store.schedules(on: tomorrow).isEmpty)
        do {
            try await store.startRecord(scheduleId: item.id, date: today.dateKey, ownerID: "isolated", at: today)
            XCTFail("An isolated store must reject record writes")
        } catch FirestoreServiceError.unauthenticated {}
        do {
            try await store.stopRecord(scheduleId: item.id, date: today.dateKey, ownerID: "isolated", at: today)
            XCTFail("An isolated store must reject record writes")
        } catch FirestoreServiceError.unauthenticated {}
        do {
            try await store.cancelRecord(scheduleId: item.id, date: today.dateKey, ownerID: "isolated")
            XCTFail("An isolated store must reject record writes")
        } catch FirestoreServiceError.unauthenticated {}
        XCTAssertTrue(store.records.isEmpty)
    }
}
