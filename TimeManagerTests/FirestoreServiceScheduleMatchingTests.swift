import XCTest
@testable import TimeManager

/// `FirestoreService.schedules(on:)`（TimeManager/Services/FirestoreService.swift）のテスト。
/// FR-04/FR-05/FR-10/FR-14/FR-21が共通で使う「対象日に該当するスケジュール」判定ロジックであり、
/// FR-19共通ルール#8（繰り返し予定は作成日より前の日には適用しない）もこの関数が担う。
///
/// 【実行環境についての重要な注意】
/// `FirestoreService`は`private let db = Firestore.firestore()`という遅延評価ではないstored propertyを持つため、
/// このクラスをどの初期化子経由でインスタンス化しても`Firestore.firestore()`が呼ばれる。これは
/// `FirebaseApp.configure()`が事前に呼ばれていることを前提とする（さもないとFirebase側がfatalErrorを
/// 投げる）。本テストターゲットはTimeManager.appにホストされる設定（TEST_HOST/BUNDLE_LOADER。project.yml参照）
/// にしてあり、`TimeManagerApp.init()`のFirebaseApp.configure()がテスト実行前に完了している前提で書いている。
/// この前提はこのサンドボックス環境ではxcodebuildを実行できず検証できていない（test_report.md参照）。
///
/// 【スコープ外にした観点】
/// `scheduleExceptions`（FR-04「この回のみ」編集・削除の反映）は`FirestoreService`の指定イニシャライザに
/// 注入経路がなく（`@Published private(set) var scheduleExceptions: [ScheduleException] = []`固定で、
/// 公開のセッターも存在しない）、`startListening(uid:)`経由のFirestoreリスナーでしか値が入らないため、
/// このテストでは検証できない（test_report.mdの設計観察として記載）。
final class FirestoreServiceScheduleMatchingTests: XCTestCase {

    // 2026-07-27(月)〜2026-08-02(日)固定の1週間で検証する
    private func date(_ day: Int, month: Int = 7) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar.current.date(from: components)!
    }

    private func makeSchedule(
        id: String,
        title: String = "テスト予定",
        startTime: String,
        endTime: String = "23:59",
        repeatType: RepeatType,
        repeatDays: [Weekday] = [],
        date: String? = nil,
        createdAt: Date? = nil
    ) -> Schedule {
        Schedule(
            id: id,
            title: title,
            startTime: startTime,
            endTime: endTime,
            repeatType: repeatType,
            repeatDays: repeatDays,
            date: date,
            categoryId: "cat_1",
            isProtectedTime: false,
            preNotifyMinutesList: [],
            followUpMinutesList: [],
            motivationText: nil,
            pledge: nil,
            createdAt: createdAt
        )
    }

    // MARK: - 正常系

    func test_dailySchedule_matchesEveryDay() {
        let schedule = makeSchedule(id: "s1", startTime: "07:00", repeatType: .daily)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(27)).map(\.id), ["s1"])
        XCTAssertEqual(service.schedules(on: date(28)).map(\.id), ["s1"])
        XCTAssertEqual(service.schedules(on: date(2, month: 8)).map(\.id), ["s1"])
    }

    func test_weeklySchedule_matchesOnlySpecifiedWeekdays() {
        // 月・水・金のみ
        let schedule = makeSchedule(id: "s1", startTime: "07:00", repeatType: .weekly, repeatDays: [.mon, .wed, .fri])
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(27)).map(\.id), ["s1"], "月曜は該当するはず")
        XCTAssertEqual(service.schedules(on: date(29)).map(\.id), ["s1"], "水曜は該当するはず")
        XCTAssertTrue(service.schedules(on: date(28)).isEmpty, "火曜は該当しないはず")
        XCTAssertTrue(service.schedules(on: date(2, month: 8)).isEmpty, "日曜は該当しないはず")
    }

    func test_onceSchedule_matchesOnlyExactDate() {
        let schedule = makeSchedule(id: "s1", startTime: "10:00", repeatType: .once, date: "2026-07-28")
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(28)).map(\.id), ["s1"])
        XCTAssertTrue(service.schedules(on: date(27)).isEmpty, "指定日以外には出現しないはず")
        XCTAssertTrue(service.schedules(on: date(29)).isEmpty)
    }

    func test_multipleMatchingSchedules_areSortedByStartTimeAscending() {
        let late = makeSchedule(id: "late", startTime: "19:00", repeatType: .daily)
        let early = makeSchedule(id: "early", startTime: "07:00", repeatType: .daily)
        let mid = makeSchedule(id: "mid", startTime: "12:30", repeatType: .daily)
        let service = FirestoreService(schedules: [late, early, mid], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(27)).map(\.id), ["early", "mid", "late"])
    }

    // MARK: - エッジケース（FR-19共通ルール#8：繰り返し予定は作成日より前の日には適用しない）

    func test_dailySchedule_excludedBeforeCreatedAt() {
        // 作成日は7/28。7/27（作成日より前）は対象外、7/28（作成日当日）は対象内
        let schedule = makeSchedule(id: "s1", startTime: "07:00", repeatType: .daily, createdAt: date(28))
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertTrue(service.schedules(on: date(27)).isEmpty, "作成日より前の日は対象外のはず")
        XCTAssertEqual(service.schedules(on: date(28)).map(\.id), ["s1"], "作成日当日は含むはず")
        XCTAssertEqual(service.schedules(on: date(29)).map(\.id), ["s1"], "作成日より後は対象内のはず")
    }

    func test_weeklySchedule_excludedBeforeCreatedAt() {
        // 作成日は7/29(水)。7/27(月・作成日より前)は対象外、8/3(月・作成日より後)は対象内
        let schedule = makeSchedule(
            id: "s1", startTime: "07:00", repeatType: .weekly, repeatDays: [.mon], createdAt: date(29)
        )
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertTrue(service.schedules(on: date(27)).isEmpty, "作成日より前の月曜は対象外のはず")
        XCTAssertEqual(service.schedules(on: date(3, month: 8)).map(\.id), ["s1"], "作成日より後の月曜は対象内のはず")
    }

    func test_onceSchedule_isNotAffectedByCreatedAtCutoff() {
        // 単発予定はdateで対象日を明示するため、createdAtが対象日より後でも除外されない
        // （FirestoreService.swiftコメント：「単発予定は`date`が対象日そのものであり、過去日を意図的に
        // 選べる仕様のため対象外」）
        let schedule = makeSchedule(
            id: "s1", startTime: "10:00", repeatType: .once, date: "2026-07-27", createdAt: date(29)
        )
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(27)).map(\.id), ["s1"], "createdAtが対象日より後でも単発予定は除外されないはず")
    }

    func test_dailySchedule_withNilCreatedAt_isNotExcludedByCutoff() {
        // createdAtが未設定（過去にこのフィールドが存在しなかった頃のレガシーデータ等）の場合は
        // 作成日カットオフの判定自体を行わない（`if let createdAt = schedule.createdAt`のguardを通らない）
        let schedule = makeSchedule(id: "s1", startTime: "07:00", repeatType: .daily, createdAt: nil)
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        XCTAssertEqual(service.schedules(on: date(27)).map(\.id), ["s1"])
    }

    // MARK: - 異常系（該当なし）

    func test_noSchedules_returnsEmpty() {
        let service = FirestoreService(schedules: [], categories: [], records: [])

        XCTAssertTrue(service.schedules(on: date(27)).isEmpty)
    }

    func test_weeklySchedule_withEmptyRepeatDays_neverMatches() {
        let schedule = makeSchedule(id: "s1", startTime: "07:00", repeatType: .weekly, repeatDays: [])
        let service = FirestoreService(schedules: [schedule], categories: [], records: [])

        for day in 27...31 {
            XCTAssertTrue(service.schedules(on: date(day)).isEmpty, "repeatDaysが空の場合はどの曜日にも一致しないはず")
        }
    }
}
