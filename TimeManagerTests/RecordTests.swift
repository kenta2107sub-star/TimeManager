import XCTest
@testable import TimeManager

/// FR-09 Step5の遅れ算出式と、FR-23（2026-08-01追加。同日中に改訂）の`DelayCalculationMode`
/// （active/draft/promoteIfNeeded）のテスト。算出式は`DelayCalculationMode.current`で切り替わる：
/// - `.endTimeOnly`（デフォルト）：max(0, round((actualEndAt-予定終了) / 60))（分）
/// - `.startAndEnd`：max(0, round((actualStartAt-予定開始 + actualEndAt-予定終了) / 60))（分）
/// 対象：`Record.delayMinutes(scheduleStartTime:scheduleEndTime:calendar:on:mode:)`・
/// `DelayCalculationMode`（いずれもTimeManager/Models/Record.swift）
///
/// 注意：`DelayCalculationMode`は`UserDefaults.standard`を直接参照するグローバルな状態のため、
/// このテストでは各テストの前後で`resetDelayCalculationModeUserDefaults()`により該当キーを
/// 削除し、他のテストや実行順序に影響しないようにしている
final class RecordTests: XCTestCase {

    private let delayCalculationModeKeys = [
        DelayCalculationMode.activeKey,
        DelayCalculationMode.draftKey,
        DelayCalculationMode.activeDateKeyKey
    ]
    private var originalDelayCalculationModeValues: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        originalDelayCalculationModeValues = delayCalculationModeKeys.reduce(into: [:]) { values, key in
            values[key] = UserDefaults.standard.object(forKey: key)
        }
    }

    override func tearDown() {
        resetDelayCalculationModeUserDefaults()
        for (key, value) in originalDelayCalculationModeValues {
            UserDefaults.standard.set(value, forKey: key)
        }
        originalDelayCalculationModeValues.removeAll()
        super.tearDown()
    }

    /// テスト全体で固定タイムゾーンのCalendarを使う（実行環境のタイムゾーンに依存させないため）
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    /// テスト基準日（2026-07-30固定）
    private var baseDate: Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 7
        components.day = 30
        return calendar.date(from: components)!
    }

    private func scheduledTime(hour: Int, minute: Int) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: baseDate)!
    }

    private func makeRecord(status: RecordStatus, actualStartAt: Date?, actualEndAt: Date?) -> Record {
        Record(
            scheduleId: "schedule-1",
            date: "2026-07-30",
            status: status,
            reason: nil,
            reasonNote: nil,
            actualStartAt: actualStartAt,
            actualEndAt: actualEndAt
        )
    }

    // MARK: - 正常系（.startAndEnd：開始・終了の合計。2026-08-01以前の唯一の方式）

    func test_delayMinutes_startAndEnd_onTime_returnsZero() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_startAndEnd_lateStartAndLateEnd_sumsBoth() {
        // requirements.md FR-09 Step5・画面表示例：実際の開始07:02・終了07:35 → 10分の遅れ
        // (開始+2分、終了+5分の予定に対し実際は+2分/+5分早遅れ想定ではなく、ここでは単純に開始5分遅れ・終了10分遅れの合算15分を検証する)
        let start = calendar.date(byAdding: .minute, value: 5, to: scheduledTime(hour: 7, minute: 0))!
        let end = calendar.date(byAdding: .minute, value: 10, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 15)
    }

    func test_delayMinutes_startAndEnd_earlyStartOffsetsLateEnd_sumsToPositive() {
        // 開始4分早い(-4分)・終了20分遅い(+20分) → 合計+16分の遅れ
        let start = calendar.date(byAdding: .minute, value: -4, to: scheduledTime(hour: 7, minute: 0))!
        let end = calendar.date(byAdding: .minute, value: 20, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 16)
    }

    func test_delayMinutes_startAndEnd_netEarly_clampsToZero_notNegative() {
        // requirements.md FR-09 Step5：「合計がマイナス（早い）の場合は『遅れなし』」→ 0にクランプされる
        // 開始4分早い・終了10分早い → 合計-14分（早い）だが返り値は0
        let start = calendar.date(byAdding: .minute, value: -4, to: scheduledTime(hour: 7, minute: 0))!
        let end = calendar.date(byAdding: .minute, value: -10, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_startAndEnd_roundsHalfMinuteAwayFromZero_pointFiveRoundsUp() {
        // 合計90秒（1.5分）→ Double.rounded()のデフォルト規則(.toNearestOrAwayFromZero)で2分に丸められる
        let start = calendar.date(byAdding: .second, value: 90, to: scheduledTime(hour: 7, minute: 0))!
        let end = scheduledTime(hour: 7, minute: 30) // 終了は予定通り(差分0)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 2)
    }

    func test_delayMinutes_startAndEnd_roundsDownWhenLessThanHalfMinute() {
        // 合計20秒（0.33分）→ 0分に丸められる（0.5未満は切り捨て方向）
        let start = calendar.date(byAdding: .second, value: 20, to: scheduledTime(hour: 7, minute: 0))!
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertEqual(result, 0)
    }

    // MARK: - 正常系（.endTimeOnly：終了時刻のみ。FR-23で2026-08-01追加、デフォルト）

    func test_delayMinutes_endTimeOnly_onTime_returnsZero() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .endTimeOnly)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_endTimeOnly_lateEndOnly_returnsEndDelay() {
        // 開始は予定通り、終了が7分遅れ → 7分の遅れ
        let start = scheduledTime(hour: 7, minute: 0)
        let end = calendar.date(byAdding: .minute, value: 7, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .endTimeOnly)

        XCTAssertEqual(result, 7)
    }

    func test_delayMinutes_endTimeOnly_lateStartIsIgnored() {
        // 開始が15分遅れても、終了が予定通りなら遅れ0（開始の遅れは無視される）
        let start = calendar.date(byAdding: .minute, value: 15, to: scheduledTime(hour: 7, minute: 0))!
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .endTimeOnly)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_endTimeOnly_lateStartButEarlyEnd_clampsToZero() {
        // 開始が10分遅れでも、終了が5分早ければ遅れ0（.startAndEndなら+5分になるはずが、
        // .endTimeOnlyでは開始の遅れを合算しないためクランプされて0のまま）
        let start = calendar.date(byAdding: .minute, value: 10, to: scheduledTime(hour: 7, minute: 0))!
        let end = calendar.date(byAdding: .minute, value: -5, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .endTimeOnly)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_endTimeOnly_earlyEnd_clampsToZero_notNegative() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = calendar.date(byAdding: .minute, value: -10, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .endTimeOnly)

        XCTAssertEqual(result, 0)
    }

    // MARK: - DelayCalculationMode：current/draft/promoteIfNeeded（FR-23、2026-08-01改訂）

    private func resetDelayCalculationModeUserDefaults() {
        UserDefaults.standard.removeObject(forKey: DelayCalculationMode.activeKey)
        UserDefaults.standard.removeObject(forKey: DelayCalculationMode.draftKey)
        UserDefaults.standard.removeObject(forKey: DelayCalculationMode.activeDateKeyKey)
    }

    func test_delayCalculationMode_whenUnset_currentAndDraftDefaultToEndTimeOnly() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        XCTAssertEqual(DelayCalculationMode.current, .endTimeOnly)
        XCTAssertEqual(DelayCalculationMode.draft, .endTimeOnly)
    }

    func test_delayCalculationMode_changingDraft_doesNotAffectCurrentUntilPromoted() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        DelayCalculationMode.draft = .startAndEnd

        XCTAssertEqual(DelayCalculationMode.draft, .startAndEnd)
        XCTAssertEqual(DelayCalculationMode.current, .endTimeOnly, "draftを変更しただけではcurrent（本日有効な値）は変わらない")
    }

    func test_delayCalculationMode_promoteIfNeeded_promotesDraftToCurrentOnNewDay() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        DelayCalculationMode.draft = .startAndEnd
        DelayCalculationMode.promoteIfNeeded(today: baseDate)

        XCTAssertEqual(DelayCalculationMode.current, .startAndEnd)
    }

    func test_delayCalculationMode_promoteIfNeeded_doesNotRePromoteWithinSameDay() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        DelayCalculationMode.draft = .startAndEnd
        DelayCalculationMode.promoteIfNeeded(today: baseDate)
        // 同じ日のうちにdraftをさらに変更しても、再度promoteIfNeededを呼んでもcurrentは変わらない
        DelayCalculationMode.draft = .endTimeOnly
        DelayCalculationMode.promoteIfNeeded(today: baseDate)

        XCTAssertEqual(DelayCalculationMode.current, .startAndEnd, "同じ日のうちは再昇格しないはず")
    }

    func test_delayCalculationMode_promoteIfNeeded_promotesAgainOnNextDay() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        DelayCalculationMode.draft = .startAndEnd
        DelayCalculationMode.promoteIfNeeded(today: baseDate)

        let nextDay = calendar.date(byAdding: .day, value: 1, to: baseDate)!
        DelayCalculationMode.draft = .endTimeOnly
        DelayCalculationMode.promoteIfNeeded(today: nextDay)

        XCTAssertEqual(DelayCalculationMode.current, .endTimeOnly, "日付が変われば新しいdraftが昇格するはず")
    }

    // MARK: - デフォルト設定（`mode`省略時に`DelayCalculationMode.current`を参照する）

    func test_delayMinutes_defaultMode_whenUnset_behavesAsEndTimeOnly() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }

        // 開始が遅れても終了が予定通りなら遅れ0になるはず（.endTimeOnlyがデフォルトのため）
        let start = calendar.date(byAdding: .minute, value: 20, to: scheduledTime(hour: 7, minute: 0))!
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate)

        XCTAssertEqual(result, 0)
    }

    func test_delayMinutes_defaultMode_afterPromotingStartAndEnd_usesStartAndEnd() {
        resetDelayCalculationModeUserDefaults()
        defer { resetDelayCalculationModeUserDefaults() }
        DelayCalculationMode.draft = .startAndEnd
        DelayCalculationMode.promoteIfNeeded(today: baseDate)

        let start = calendar.date(byAdding: .minute, value: 5, to: scheduledTime(hour: 7, minute: 0))!
        let end = calendar.date(byAdding: .minute, value: 10, to: scheduledTime(hour: 7, minute: 30))!
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate)

        XCTAssertEqual(result, 15)
    }

    // MARK: - 異常系（nilを返すべきケース。modeの影響を受けないguard節の検証）

    func test_delayMinutes_statusNotStarted_returnsNil() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .notStarted, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }

    func test_delayMinutes_statusInProgress_returnsNil() {
        let start = scheduledTime(hour: 7, minute: 0)
        let record = makeRecord(status: .inProgress, actualStartAt: start, actualEndAt: nil)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }

    func test_delayMinutes_doneButMissingActualStartAt_returnsNil() {
        // 通常は起こらない組み合わせだが、guard節（early exit）のテストとして検証する
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: nil, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }

    func test_delayMinutes_doneButMissingActualEndAt_returnsNil() {
        // 2026-07-29以前の旧方式（completedAtのみ）で記録された過去データを模した状態。
        // 呼び出し側はnilを「未実施と同様に扱う」（過去分の遅れ復元は行わない方針。Record.swiftのコメント参照）
        let start = scheduledTime(hour: 7, minute: 0)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: nil)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }

    func test_delayMinutes_malformedStartTimeString_returnsNil() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        // "HH:mm"形式ではない（コロンなし）ため`combine`内のsplit(":").count == 2チェックで弾かれる
        let result = record.delayMinutes(scheduleStartTime: "invalid", scheduleEndTime: "07:30", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }

    func test_delayMinutes_malformedEndTimeString_returnsNil() {
        let start = scheduledTime(hour: 7, minute: 0)
        let end = scheduledTime(hour: 7, minute: 30)
        let record = makeRecord(status: .done, actualStartAt: start, actualEndAt: end)

        let result = record.delayMinutes(scheduleStartTime: "07:00", scheduleEndTime: "invalid", calendar: calendar, on: baseDate, mode: .startAndEnd)

        XCTAssertNil(result)
    }
}
