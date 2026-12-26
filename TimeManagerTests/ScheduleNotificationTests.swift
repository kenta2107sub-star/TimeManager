import XCTest
import UserNotifications
@testable import TimeManager

final class ScheduleNotificationTests: XCTestCase {
    private func day(_ key: String) -> Date { Date.mockDateFormatter.date(from: key)! }

    private func schedule() -> Schedule {
        var value = Schedule(id: "test", title: "英語", startTime: "00:10", endTime: "00:05",
                             repeatType: .weekly, repeatDays: [.tue], categoryId: "learning",
                             isProtectedTime: true, preNotifyMinutesList: [15], followUpMinutesList: [15])
        value.weekdayCondition = .businessDaysOnly
        return value
    }

    func testNotificationsFollowStartDayAcrossMidnightAndExcludeHoliday() {
        let store = FirestoreService(schedules: [schedule()], categories: [], records: [],
                                     memoryWrite: { _ in })
        func requests(_ monday: String) -> [UNNotificationRequest] {
            NotificationService.requests(now: day(monday), records: []) { store.schedules(on: $0) }
        }
        XCTAssertTrue(requests("2026-11-02").isEmpty)
        let ordinary = requests("2026-11-09")
        XCTAssertEqual(ordinary.map(\.identifier), [
            "test_2026-11-10_preNotify1", "test_2026-11-10_reminder", "test_2026-11-10_followUp1"
        ])
        XCTAssertEqual(ordinary.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.day },
                       [9, 10, 11])
    }

    func testCompletedOccurrenceDoesNotRestoreFollowUp() {
        let records = [Record(scheduleId: "test", date: "2026-11-10", status: .done)]
        let requests = NotificationService.requests(now: day("2026-11-09"), records: records) {
            $0.dateKey == "2026-11-10" ? [self.schedule()] : []
        }
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(requests.contains { $0.identifier.contains("followUp") })
    }

    func testNotificationsNameTheScheduleAndOfferTheRightButton() throws {
        func contents(_ status: RecordStatus?) -> [String: UNNotificationContent] {
            let records = status.map { [Record(scheduleId: "test", date: "2026-11-10", status: $0)] } ?? []
            let requests = NotificationService.requests(now: day("2026-11-09"), records: records) {
                $0.dateKey == "2026-11-10" ? [self.schedule()] : []
            }
            return Dictionary(uniqueKeysWithValues: requests.map { ($0.identifier.replacingOccurrences(of: "test_2026-11-10_", with: ""), $0.content) })
        }
        let idle = contents(nil)
        XCTAssertEqual(Set(idle.values.map(\.title)), ["英語"])
        XCTAssertEqual(idle["reminder"]?.body, "開始の時間です")
        XCTAssertEqual(idle["preNotify1"]?.body, "15分後に始まります")
        XCTAssertEqual(idle["reminder"]?.categoryIdentifier, WidgetRecordActions.Notice.startCategory)
        XCTAssertEqual(idle["followUp1"]?.body, "まだ記録がありません（1回目）")
        XCTAssertEqual(idle["followUp1"]?.categoryIdentifier, "", "開始していない回は止められない")
        XCTAssertEqual(idle["followUp1"]?.userInfo[WidgetRecordActions.Notice.dateKeyKey] as? String, "2026-11-10")

        let running = contents(.inProgress)
        XCTAssertEqual(running["followUp1"]?.body, "まだストップしていません（1回目）")
        XCTAssertEqual(running["followUp1"]?.categoryIdentifier, WidgetRecordActions.Notice.stopCategory)
        XCTAssertEqual(running["reminder"]?.categoryIdentifier, "", "計測中の回を始め直させない")
    }

    func testOrdinaryScheduleHasNoButton() {
        var ordinary = schedule()
        ordinary.isProtectedTime = false
        let requests = NotificationService.requests(now: day("2026-11-09"), records: []) { $0.dateKey == "2026-11-10" ? [ordinary] : [] }
        XCTAssertEqual(requests.map(\.content.categoryIdentifier), [""])
    }

    func testNotificationOwnershipDoesNotDependOnOccurrenceIdentifier() {
        func requests(ownerID: String?) -> [UNNotificationRequest] {
            NotificationService.requests(now: day("2026-11-09"), records: [], ownerID: ownerID) {
                $0.dateKey == "2026-11-10" ? [self.schedule()] : []
            }
        }
        let firstOwner = requests(ownerID: "fixture-a")
        let secondOwner = requests(ownerID: "fixture-b")
        let legacy = requests(ownerID: nil)
        XCTAssertEqual(firstOwner.count, 3)
        XCTAssertEqual(firstOwner.map(\.identifier), secondOwner.map(\.identifier))
        XCTAssertEqual(firstOwner.map(\.identifier), legacy.map(\.identifier))
        for request in firstOwner {
            XCTAssertTrue(NotificationService.belongs(request, to: "fixture-a"))
            XCTAssertFalse(NotificationService.belongs(request, to: "fixture-b"))
            XCTAssertFalse(NotificationService.belongs(request, to: nil))
        }
        for request in secondOwner {
            XCTAssertTrue(NotificationService.belongs(request, to: "fixture-b"))
            XCTAssertFalse(NotificationService.belongs(request, to: "fixture-a"))
        }
        for request in legacy {
            XCTAssertFalse(NotificationService.belongs(request, to: "fixture-a"))
        }
    }
}
