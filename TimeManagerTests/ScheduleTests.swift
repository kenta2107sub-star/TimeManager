import XCTest
@testable import TimeManager

/// TimeManager/Models/Schedule.swiftの純粋なロジックのテスト。
/// - RecordStatusのrawValue後方互換性（FR-09 2026-07-29改訂でcase名のみ変更、rawValueは維持）
/// - Weekdayの表示ラベル
/// - Scheduleのエンコード/デコードのラウンドトリップ（Firestoreへの読み書きの土台となるCodable準拠）
final class ScheduleTests: XCTestCase {

    // MARK: - RecordStatus：rawValueの後方互換性（正常系）

    func test_recordStatus_notStarted_rawValueIsLegacyNotDone() {
        // Schedule.swiftのコメント：「Firestore上の既存ドキュメントとの後方互換のため、
        // rawValueは"notDone"のまま変更しない」
        XCTAssertEqual(RecordStatus.notStarted.rawValue, "notDone")
    }

    func test_recordStatus_inProgress_rawValue() {
        XCTAssertEqual(RecordStatus.inProgress.rawValue, "inProgress")
    }

    func test_recordStatus_done_rawValue() {
        XCTAssertEqual(RecordStatus.done.rawValue, "done")
    }

    func test_recordStatus_decodesLegacyNotDoneString_asNotStarted() {
        // Firestoreに保存済みの旧データ（rawValue "notDone"）が新しいcase名notStartedとして
        // デコードされることを確認する（後方互換性の実質的な検証）
        let decoded = RecordStatus(rawValue: "notDone")
        XCTAssertEqual(decoded, .notStarted)
    }

    // MARK: - Weekday：表示ラベル（正常系）

    func test_weekday_shortLabels_areJapaneseSingleCharacters() {
        let expected: [Weekday: String] = [
            .mon: "月", .tue: "火", .wed: "水", .thu: "木",
            .fri: "金", .sat: "土", .sun: "日"
        ]
        for (weekday, label) in expected {
            XCTAssertEqual(weekday.shortLabel, label, "\(weekday)のshortLabelが想定と異なる")
        }
    }

    func test_weekday_id_matchesRawValue() {
        for weekday in Weekday.allCases {
            XCTAssertEqual(weekday.id, weekday.rawValue)
        }
    }

    // MARK: - RepeatType：rawValue（正常系）

    func test_repeatType_rawValues() {
        XCTAssertEqual(RepeatType.daily.rawValue, "daily")
        XCTAssertEqual(RepeatType.weekly.rawValue, "weekly")
        // FR-03 2026-07-24追加：単発予定
        XCTAssertEqual(RepeatType.once.rawValue, "once")
    }

    // MARK: - Schedule：Codableラウンドトリップ（正常系）

    func test_schedule_codableRoundTrip_preservesAllFields_weeklyRepeatingProtectedTime() throws {
        let original = Schedule(
            id: "schedule-1",
            title: "読書",
            startTime: "07:00",
            endTime: "07:30",
            repeatType: .weekly,
            repeatDays: [.mon, .wed, .fri],
            date: nil,
            categoryId: "category-1",
            isProtectedTime: true,
            preNotifyMinutesList: [30, 15],
            followUpMinutesList: [10],
            motivationText: "三日坊主を克服したいから",
            pledge: "三日坊主、卒業しよう",
            createdAt: Date(timeIntervalSince1970: 1_753_000_000)
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Schedule.self, from: data)

        XCTAssertEqual(decoded, original)
    }

    func test_schedule_codableRoundTrip_onceRepeatType_withDateAndNoOptionalFields() throws {
        // FR-03：repeatTypeがonceの場合はdateが対象日を持ち、事前通知・フォローアップ通知は未設定でもよい
        let original = Schedule(
            id: "schedule-2",
            title: "単発の予定",
            startTime: "10:00",
            endTime: "11:00",
            repeatType: .once,
            repeatDays: [],
            date: "2026-08-01",
            categoryId: "category-2",
            isProtectedTime: false,
            preNotifyMinutesList: [],
            followUpMinutesList: [],
            motivationText: nil,
            pledge: nil,
            createdAt: nil
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Schedule.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.date, "2026-08-01")
        XCTAssertNil(decoded.createdAt)
    }
}
