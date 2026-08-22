import XCTest
@testable import TimeManager

/// HomeViewModel（FR-04一覧表示・FR-09実施記録・FR-14ストリーク由来の演出トリガー）のテスト。
///
/// 【対象を絞った理由】
/// `todaySchedules`・`todayStatuses`・`protectedDoneCount`・`protectedTotalCount`・`protectedTodayRate`・
/// `status(for:)`・`achievementFlourishToken`は、initでCombine購読した`.receive(on: DispatchQueue.main)`
/// 経由の非同期`reload(schedules:records:)`（`private`メソッド）が実行されて初めて値が入る。この
/// `reload`を同期的に強制発火する公開の手段がなく（GardenViewModelの`periodType` didSetのような
/// 同期トリガーが存在しない）、確実にテストするには`Task.sleep`等でメインキューの処理を待つしかない。
/// これはタイミング依存で不安定なテストになりやすいため、本テストではあえて避けた
/// （test_report.mdの設計観察として記載）。
/// 代わりに、内部状態(`todaySchedules`/`todayStatuses`)に依存せず、`firestoreService`から都度
/// 直接データを引く`delayText(for:)`・`scheduledEndDate(for:)`・`category(for:)`のみを対象にする。
@MainActor
final class HomeViewModelTests: XCTestCase {

    private var todayKey: String { Date().dateKey }

    private func makeSchedule(id: String, startTime: String, endTime: String, categoryId: String = "cat_1") -> Schedule {
        Schedule(
            id: id, title: "テスト予定", startTime: startTime, endTime: endTime,
            repeatType: .once, repeatDays: [], date: todayKey, categoryId: categoryId,
            isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [],
            motivationText: nil, pledge: nil, createdAt: nil
        )
    }

    // MARK: - delayText(for:)（正常系）

    func test_delayText_onTime_returnsNoDelayMessage() {
        let schedule = makeSchedule(id: "s1", startTime: "00:01", endTime: "00:02")
        let now = Calendar.current.startOfDay(for: Date())
        let start = Calendar.current.date(bySettingHour: 0, minute: 1, second: 0, of: now)!
        let end = Calendar.current.date(bySettingHour: 0, minute: 2, second: 0, of: now)!
        let record = Record(scheduleId: "s1", date: todayKey, status: .done, reason: nil, reasonNote: nil, actualStartAt: start, actualEndAt: end)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [record])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertEqual(viewModel.delayText(for: schedule), "遅れなし")
    }

    func test_delayText_withDelay_returnsMinutesMessage() {
        let schedule = makeSchedule(id: "s1", startTime: "00:01", endTime: "00:02")
        let today = Calendar.current.startOfDay(for: Date())
        let start = Calendar.current.date(bySettingHour: 0, minute: 1, second: 0, of: today)!
        let scheduledEnd = Calendar.current.date(bySettingHour: 0, minute: 2, second: 0, of: today)!
        let end = Calendar.current.date(byAdding: .minute, value: 10, to: scheduledEnd)!
        let record = Record(scheduleId: "s1", date: todayKey, status: .done, reason: nil, reasonNote: nil, actualStartAt: start, actualEndAt: end)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [record])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertEqual(viewModel.delayText(for: schedule), "10分の遅れ")
    }

    // MARK: - delayText(for:)（異常系）

    func test_delayText_noRecordForToday_returnsNil() {
        let schedule = makeSchedule(id: "s1", startTime: "00:01", endTime: "00:02")
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertNil(viewModel.delayText(for: schedule))
    }

    func test_delayText_statusNotDone_returnsNil() {
        let schedule = makeSchedule(id: "s1", startTime: "00:01", endTime: "00:02")
        let record = Record(scheduleId: "s1", date: todayKey, status: .inProgress, reason: nil, reasonNote: nil, actualStartAt: Date(), actualEndAt: nil)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [record])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertNil(viewModel.delayText(for: schedule))
    }

    // MARK: - scheduledEndDate(for:)（正常系）

    func test_scheduledEndDate_combinesTodayWithScheduleEndTime() throws {
        let schedule = makeSchedule(id: "s1", startTime: "07:00", endTime: "08:15")
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = HomeViewModel(firestoreService: service)

        let result = try XCTUnwrap(viewModel.scheduledEndDate(for: schedule))

        let expectedComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: result)
        XCTAssertEqual(expectedComponents.hour, 8)
        XCTAssertEqual(expectedComponents.minute, 15)
        let todayComponents = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        XCTAssertEqual(expectedComponents.year, todayComponents.year)
        XCTAssertEqual(expectedComponents.month, todayComponents.month)
        XCTAssertEqual(expectedComponents.day, todayComponents.day)
    }

    // MARK: - category(for:)（正常系・異常系）

    func test_category_returnsMatchingCategory() {
        let schedule = makeSchedule(id: "s1", startTime: "07:00", endTime: "08:00", categoryId: "cat_reading")
        let category = Category(id: "cat_reading", name: "読書", colorHex: "#FF6B6B", isDefault: true)
        let service = FirestoreService(schedules: [schedule], categories: [category], records: [])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertEqual(viewModel.category(for: schedule)?.id, "cat_reading")
    }

    func test_category_returnsNilWhenNoMatchingCategoryExists() {
        let schedule = makeSchedule(id: "s1", startTime: "07:00", endTime: "08:00", categoryId: "cat_missing")
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])
        let viewModel = HomeViewModel(firestoreService: service)

        XCTAssertNil(viewModel.category(for: schedule))
    }
}
