import XCTest
@testable import TimeManager

@MainActor
final class PrivateEventTests: XCTestCase {
    private final class Writer {
        var shouldFail = false
    }

    private func event(
        id: String = UUID().uuidString,
        title: String = "買い物",
        date: String = Date().dateKey,
        memo: String? = nil,
        createdAt: Date? = nil
    ) -> PrivateEvent {
        PrivateEvent(id: id, title: title, date: date, memo: memo, createdAt: createdAt)
    }

    private func schedule(id: String, date: String, protected: Bool) -> Schedule {
        Schedule(
            id: id, title: id, startTime: "09:00", endTime: "10:00",
            repeatType: .once, repeatDays: [], date: date, categoryId: "default",
            isProtectedTime: protected, preNotifyMinutesList: [], followUpMinutesList: [],
            motivationText: nil, pledge: nil, createdAt: .distantPast
        )
    }

    func test_codableDoesNotPersistTimeFields() throws {
        let data = try JSONEncoder().encode(event(memo: "メモ"))
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertNil(values["startTime"])
        XCTAssertNil(values["endTime"])
        XCTAssertNil(values["allDay"])
        XCTAssertEqual(try JSONDecoder().decode(PrivateEvent.self, from: data).title, "買い物")
    }

    func test_formRejectsBoundariesBeforeWriting() async {
        let writer = Writer()
        let service = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [], privateEventUserID: "test", privateEventWrite: { _ in
            writer.shouldFail = false
        })
        let viewModel = PrivateEventFormViewModel(service: service)

        viewModel.title = ""
        var saved = await viewModel.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(viewModel.validationErrors["title"], "予定名を入力してください")

        viewModel.title = String(repeating: "あ", count: 101)
        saved = await viewModel.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(viewModel.validationErrors["title"], "予定名は100文字以内で入力してください")

        viewModel.title = "予定"
        viewModel.date = "2026-02-30"
        saved = await viewModel.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(viewModel.validationErrors["date"], "日付を選択してください")

        viewModel.date = Date().dateKey
        viewModel.memo = String(repeating: "m", count: 1001)
        saved = await viewModel.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(viewModel.validationErrors["memo"], "メモは1000文字以内で入力してください")
        XCTAssertTrue(service.privateEvents.isEmpty)
    }

    func test_formKeepsInputAndCanRetryAfterWriteFailure() async {
        let writer = Writer()
        writer.shouldFail = true
        let service = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [], privateEventUserID: "test", privateEventWrite: { _ in
            if writer.shouldFail { throw URLError(.notConnectedToInternet) }
        })
        let viewModel = PrivateEventFormViewModel(service: service)
        viewModel.title = "病院"
        viewModel.memo = "保険証"

        var saved = await viewModel.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(viewModel.title, "病院")
        XCTAssertEqual(viewModel.memo, "保険証")
        XCTAssertNotNil(viewModel.errorMessage)

        writer.shouldFail = false
        saved = await viewModel.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(service.privateEvents.first?.title, "病院")
        XCTAssertEqual(service.privateEvents.first?.memo, "保険証")
    }

    func test_injectedServiceCrudAndMissingDocument() async throws {
        let service = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [], privateEventUserID: "test", privateEventWrite: { _ in })
        let original = event(id: "private-1", title: "買い物")

        try await service.addPrivateEvent(original)
        XCTAssertEqual(service.privateEvents(on: Date()).map(\.id), ["private-1"])

        var edited = original
        edited.title = "買い物（編集）"
        try await service.updatePrivateEvent(edited)
        XCTAssertEqual(service.privateEvents.first?.title, "買い物（編集）")

        try await service.deletePrivateEvent(id: original.id)
        XCTAssertTrue(service.privateEvents.isEmpty)

        do {
            try await service.updatePrivateEvent(original)
            XCTFail("Missing document must fail")
        } catch let error as FirestoreServiceError {
            guard case .documentNotFound = error else { return XCTFail("Unexpected error") }
        }

        do {
            try await service.deletePrivateEvent(id: original.id)
            XCTFail("Missing document must fail")
        } catch let error as FirestoreServiceError {
            guard case .documentNotFound = error else { return XCTFail("Unexpected error") }
        }
    }

    func test_authenticationAndSameDayOrdering() async {
        let unauthenticated = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [])
        do {
            try await unauthenticated.addPrivateEvent(event())
            XCTFail("Unauthenticated write must fail")
        } catch let error as FirestoreServiceError {
            guard case .unauthenticated = error else { return XCTFail("Unexpected error") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let later = event(id: "later", createdAt: Date(timeIntervalSince1970: 2))
        let earlier = event(id: "earlier", createdAt: Date(timeIntervalSince1970: 1))
        let service = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [later, earlier])
        XCTAssertEqual(service.privateEvents(on: Date()).map(\.id), ["earlier", "later"])
    }

    func test_stopListeningEmptiesPrivateEvents() {
        let service = FirestoreService(
            schedules: [], categories: [], records: [], privateEvents: [event()],
            privateEventUserID: "test", privateEventWrite: { _ in }
        )

        service.stopListening()

        XCTAssertTrue(service.privateEvents.isEmpty)
    }

    func test_calendarFiltersKeepPrivateEventsOutOfTimeFilters() {
        let date = Date().dateKey
        let privateEvent = event(id: "private", date: date)
        let protected = schedule(id: "protected", date: date, protected: true)
        let other = schedule(id: "other", date: date, protected: false)
        let service = FirestoreService(schedules: [protected, other], categories: [], records: [], privateEvents: [privateEvent])
        let viewModel = CalendarViewModel(firestoreService: service)

        XCTAssertEqual(viewModel.entries(on: Date()).map(\.id), ["private_private", "schedule_protected", "schedule_other"])
        viewModel.scheduleFilter = .protectedOnly
        XCTAssertEqual(viewModel.entries(on: Date()).map(\.id), ["schedule_protected"])
        viewModel.scheduleFilter = .nonProtectedOnly
        XCTAssertEqual(viewModel.entries(on: Date()).map(\.id), ["schedule_other"])
        viewModel.scheduleFilter = .privateOnly
        XCTAssertEqual(viewModel.entries(on: Date()).map(\.id), ["private_private"])
    }

    func test_homeUsesTodayThenNextAndDoesNotChangeAchievementRate() async {
        let today = Date().dateKey
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!.dateKey
        let service = FirestoreService(
            schedules: [schedule(id: "protected", date: today, protected: true)], categories: [], records: [],
            privateEvents: [event(id: "later", date: tomorrow), event(id: "today", date: today)]
        )
        let home = HomeViewModel(firestoreService: service, checkNotificationPermission: false)
        let loaded = expectation(description: "HomeViewModel receives initial schedules")
        DispatchQueue.main.async { loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 1)

        XCTAssertEqual(home.todayPrivateEvents.map(\.id), ["today"])
        XCTAssertEqual(home.nextPrivateEvents.map(\.id), ["later"])
        XCTAssertEqual(home.protectedTotalCount, 1)
        XCTAssertEqual(home.protectedDoneCount, 0)

        let futureOnly = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event(id: "later", date: tomorrow)])
        XCTAssertTrue(HomeViewModel(firestoreService: futureOnly, checkNotificationPermission: false).todayPrivateEvents.isEmpty)
        XCTAssertEqual(HomeViewModel(firestoreService: futureOnly, checkNotificationPermission: false).nextPrivateEvents.map(\.id), ["later"])

        let empty = HomeViewModel(firestoreService: FirestoreService(schedules: [], categories: [], records: [], privateEvents: []), checkNotificationPermission: false)
        XCTAssertTrue(empty.todayPrivateEvents.isEmpty)
        XCTAssertTrue(empty.nextPrivateEvents.isEmpty)
    }

    func test_holidaysIncludeOfficialSamplesAndColorPriority() {
        let provider = JapaneseHolidayProvider.shared
        let parse: (String) -> Date = { Date.mockDateFormatter.date(from: $0)! }

        XCTAssertEqual(provider.holidayName(on: parse("2026-09-21")), "敬老の日")
        XCTAssertEqual(provider.holidayName(on: parse("2026-09-22")), "休日")
        XCTAssertEqual(provider.holidayName(on: parse("2026-09-23")), "秋分の日")
        XCTAssertEqual(provider.holidayName(on: parse("2026-10-12")), "スポーツの日")
        XCTAssertEqual(provider.holidayName(on: parse("1955-01-01")), "元日")
        XCTAssertEqual(provider.holidayName(on: parse("2027-11-23")), "勤労感謝の日")
        XCTAssertNil(provider.holidayName(on: parse("2027-11-24")))
        XCTAssertEqual(provider.dayColor(on: parse("2026-09-23")), .holiday)
        XCTAssertEqual(provider.dayColor(on: parse("2026-09-26")), .saturday)
        XCTAssertEqual(provider.dayColor(on: parse("2026-09-27")), .holiday)
    }
}
