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
        // 催促は、催促のテストでだけ入れる
        value.support = PromiseSupport(nag: nil)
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

    // MARK: - 催促（FR-29・詳細設計15-3）

    private func requests(_ schedules: [Schedule], from now: Date, status: RecordStatus? = nil) -> [UNNotificationRequest] {
        let records = status.map { status in schedules.map { Record(scheduleId: $0.id, date: now.dateKey, status: status) } } ?? []
        return NotificationService.requests(now: now, records: records) { _ in schedules }
    }

    private func promise(_ id: String = "p", start: String = "22:30", end: String = "23:30") -> Schedule {
        Schedule(id: id, title: "寝る準備", startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: "sleep",
                 isProtectedTime: true, preNotifyMinutesList: [], followUpMinutesList: [])
    }

    func testNagRepeatsUntilTheStartForTodayAndTomorrowOnly() throws {
        let all = requests([promise()], from: day("2026-12-30").addingTimeInterval(12 * 3600))
        let nags = all.filter { $0.identifier.contains("_nag") }
        XCTAssertEqual(Set(nags.map { String($0.identifier.dropFirst(2).prefix(10)) }), ["2026-12-30", "2026-12-31"])
        let first = nags.filter { $0.identifier.hasPrefix("p_2026-12-30") }
        XCTAssertEqual(first.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.minute }, [35, 40, 45, 50, 55, 0])
        XCTAssertEqual(first.first?.content.title, "寝る準備")
        XCTAssertEqual(first.first?.content.body, "まだ始めていません（1回目）")
        XCTAssertEqual(first.first?.content.categoryIdentifier, WidgetRecordActions.Notice.startCategory)
        XCTAssertEqual(all.filter { $0.identifier.hasSuffix("_reminder") }.count, 7, "開始の通知は、これまでどおり7日分")
    }

    func testNagStopsOnceTheOccurrenceHasStarted() {
        let now = day("2026-12-30").addingTimeInterval(12 * 3600)
        for status in [RecordStatus.inProgress, .done] {
            XCTAssertFalse(requests([promise()], from: now, status: status).contains { $0.identifier.contains("2026-12-30_nag") })
        }
        var ordinary = promise(), off = promise()
        ordinary.isProtectedTime = false
        off.support = PromiseSupport(nag: nil)
        XCTAssertFalse(requests([ordinary, off], from: now).contains { $0.identifier.contains("_nag") })
        // 始める時刻を過ぎてからも、残りの回を知らせる
        let late = requests([promise()], from: day("2026-12-30").addingTimeInterval(22 * 3600 + 42 * 60))
        XCTAssertEqual(late.first?.identifier, "p_2026-12-30_nag3")
        // 前の日から続いている約束
        let overnight = requests([promise(start: "23:50", end: "00:40")], from: day("2026-12-31").addingTimeInterval(60))
        XCTAssertEqual(overnight.first?.identifier, "p_2026-12-30_nag3")
    }

    /// 予約の枠（64件）は、今日と明日の通知、今日と明日の催促、3日目以降の通知の順に使う（2026-12-30に本人が選択）
    func testNagComesBeforeLaterDaysButNeverPushesOutTodayAndTomorrow() {
        let now = day("2026-12-30").addingTimeInterval(12 * 3600)
        func count(_ all: [UNNotificationRequest], _ suffix: String, _ days: [String]) -> Int {
            all.filter { request in request.identifier.contains(suffix) && days.contains { request.identifier.contains($0) } }.count
        }
        let near = ["2026-12-30", "2026-12-31"], later = ["2027-01-01", "2027-01-02", "2027-01-03", "2027-01-04", "2027-01-05"]

        // 普通の予定が多く、7日分の開始の通知だけで枠が埋まる場合
        let ordinary = (0..<9).map { index -> Schedule in
            var value = promise("o\(index)", start: String(format: "%02d:00", 13 + index), end: String(format: "%02d:30", 13 + index))
            value.isProtectedTime = false
            return value
        }
        let busy = requests(ordinary + [promise()], from: now)
        XCTAssertEqual(busy.count, 64)
        XCTAssertEqual(count(busy, "_reminder", near), 20, "今日と明日の開始は全部残る")
        XCTAssertEqual(count(busy, "_nag", near), 12, "今日と明日の催促も全部入る")
        XCTAssertEqual(count(busy, "_reminder", later), 32, "残りの枠を、近い日の開始から使う")

        // 約束が多く、催促だけで枠を超える場合
        let many = (0..<6).map { promise("p\($0)", start: String(format: "%02d:00", 14 + $0), end: String(format: "%02d:50", 14 + $0)) }
        let full = requests(many, from: now)
        XCTAssertEqual(full.count, 64)
        XCTAssertEqual(count(full, "_reminder", near), 12)
        XCTAssertEqual(count(full, "_nag", ["2026-12-30"]), 36, "近い回の催促から入れる")
        XCTAssertEqual(count(full, "_nag", ["2026-12-31"]), 16)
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

    /// 読む物を決めた約束では、通知のボタンでアプリを開いてカメラを出す（FR-30）
    func testCodePromiseOpensTheCameraInsteadOfRecording() {
        var value = promise()
        value.support = PromiseSupport(nag: .standard, code: PromiseCode(name: "歯磨き粉", kind: "ean13", value: "111"))
        let now = day("2026-12-30").addingTimeInterval(12 * 3600)
        let categories = Set(requests([value], from: now).filter { !$0.identifier.contains("followUp") }.map(\.content.categoryIdentifier))
        XCTAssertEqual(categories, [WidgetRecordActions.Notice.scanCategory])
        XCTAssertFalse(requests([value], from: now, status: .inProgress).contains {
            $0.identifier.contains("2026-12-30") && $0.content.categoryIdentifier == WidgetRecordActions.Notice.scanCategory
        }, "始めた回には出さない")
        XCTAssertFalse(requests([value], from: now).contains { $0.content.body.contains("111") || $0.content.userInfo.values.contains { "\($0)".contains("111") } })
    }
}
