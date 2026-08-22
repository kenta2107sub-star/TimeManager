import XCTest
import FamilyControls
import DeviceActivity
import ManagedSettings
@testable import TimeManager

/// TimeManager/Models/ScreenTimeSettings.swift（FR-22）のテスト。
///
/// 注意：`FamilyActivitySelection`の`applicationTokens`/`categoryTokens`は非透過なApple独自の型で、
/// 実機で`FamilyActivityPicker`をユーザーが操作しないと空でない値を作れない（NF-07参照）。そのため
/// ここでは`.default`（空のFamilyActivitySelection）を使ったCodableラウンドトリップのみを検証する。
/// 実際にアプリ・カテゴリを選択した状態の永続化はこのテストの対象外（実機確認が必要）。
///
/// 2026-08-05：「ロック対象を複数の独立した枠として持てるようにしたい」というユーザー要望に対応する
/// ため、単一の対象アプリ・予算・ペナルティのセットから`AppLockFrame`の配列（`active`/`draft`とも
/// `[AppLockFrame]`）へ全面改訂されたことに伴い改訂。
final class ScreenTimeSettingsTests: XCTestCase {

    // MARK: - default値（正常系）

    func test_default_hasEmptyFrameArrays() {
        let defaults = ScreenTimeSettings.default

        XCTAssertTrue(defaults.active.isEmpty)
        XCTAssertTrue(defaults.draft.isEmpty)
        XCTAssertTrue(defaults.todayAllowanceByFrameId.isEmpty)
        XCTAssertNil(defaults.activeDateKey)
        XCTAssertNil(defaults.monitoringRegisteredDateKey)
    }

    // MARK: - AppLockFrame.makeNew（正常系）

    func test_makeNew_timeLimitOnly_hasNilPenaltyAndDefaultBudget() {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)

        XCTAssertEqual(frame.mode, .timeLimitOnly)
        XCTAssertEqual(frame.baseBudgetMinutes, 60)
        XCTAssertNil(frame.missedPenaltyMinutes)
        XCTAssertEqual(frame.restrictedSelection.applicationTokens.count, 0)
    }

    func test_makeNew_timeLimitWithDelay_hasDefaultPenalty() {
        let frame = AppLockFrame.makeNew(mode: .timeLimitWithDelay)

        XCTAssertEqual(frame.mode, .timeLimitWithDelay)
        XCTAssertEqual(frame.baseBudgetMinutes, 60)
        XCTAssertEqual(frame.missedPenaltyMinutes, 60)
    }

    /// 2026-08-07新設：曜日指定機能。デフォルトは全曜日（＝毎日ロック、既存挙動と後方互換）
    func test_makeNew_hasAllWeekdaysActiveByDefault() {
        let frame = AppLockFrame.makeNew(mode: .timeLimitOnly)

        XCTAssertEqual(frame.activeWeekdays, Set(Weekday.allCases))
    }

    func test_makeNew_generatesUniqueIds() {
        let frame1 = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let frame2 = AppLockFrame.makeNew(mode: .timeLimitOnly)

        XCTAssertNotEqual(frame1.id, frame2.id)
    }

    // MARK: - Codableラウンドトリップ（正常系）

    func test_codableRoundTrip_preservesFrameArraysAndAllowances() throws {
        var settings = ScreenTimeSettings.default
        let frame1 = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let frame2 = AppLockFrame.makeNew(mode: .timeLimitWithDelay)
        settings.active = [frame1, frame2]
        settings.draft = [frame1]
        settings.todayAllowanceByFrameId = [
            FrameAllowance(frameId: frame1.id, todayAllowanceMinutes: 45),
            FrameAllowance(frameId: frame2.id, todayAllowanceMinutes: 0)
        ]
        settings.activeDateKey = "2026-08-05"

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertEqual(decoded.active.count, 2)
        XCTAssertEqual(decoded.draft.count, 1)
        XCTAssertEqual(decoded.active.map(\.id), [frame1.id, frame2.id])
        XCTAssertEqual(decoded.activeDateKey, "2026-08-05")
        XCTAssertEqual(decoded.todayAllowanceByFrameId.first(where: { $0.frameId == frame1.id })?.todayAllowanceMinutes, 45)
        XCTAssertEqual(decoded.todayAllowanceByFrameId.first(where: { $0.frameId == frame2.id })?.todayAllowanceMinutes, 0)
    }

    /// 2026-08-05：active/draftが独立して保持・往復されることを確認する
    /// （編集中の下書きが確定済みの今日の設定を上書きしないことの保証）
    func test_codableRoundTrip_activeAndDraftAreIndependent() throws {
        var settings = ScreenTimeSettings.default
        let activeOnlyFrame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        let draftOnlyFrame = AppLockFrame.makeNew(mode: .timeLimitWithDelay)
        settings.active = [activeOnlyFrame]
        settings.draft = [draftOnlyFrame]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertEqual(decoded.active.map(\.id), [activeOnlyFrame.id])
        XCTAssertEqual(decoded.draft.map(\.id), [draftOnlyFrame.id])
    }

    func test_codableRoundTrip_timeLimitOnlyFrame_missedPenaltyMinutesStaysNil() throws {
        var settings = ScreenTimeSettings.default
        settings.active = [AppLockFrame.makeNew(mode: .timeLimitOnly)]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertNil(decoded.active[0].missedPenaltyMinutes)
    }

    // MARK: - エッジケース

    func test_codableRoundTrip_withEmptyTodayAllowanceByFrameId() throws {
        // フォアグラウンド復帰による再計算がまだ一度も走っていない初期状態を想定
        let settings = ScreenTimeSettings.default

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertTrue(decoded.todayAllowanceByFrameId.isEmpty)
    }

    func test_codableRoundTrip_withNilActiveDateKey() throws {
        // 初回起動でまだactiveが一度も確定していない状態を想定
        let settings = ScreenTimeSettings.default

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertNil(decoded.activeDateKey)
    }

    /// `monitoringRegisteredDateKey`（startMonitoring再登録防止用のガード値）が
    /// 独立して往復されることを確認する
    func test_codableRoundTrip_monitoringRegisteredDateKey() throws {
        var settings = ScreenTimeSettings.default
        settings.activeDateKey = "2026-08-05"
        settings.monitoringRegisteredDateKey = "2026-08-05"

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertEqual(decoded.monitoringRegisteredDateKey, "2026-08-05")
    }

    func test_codableRoundTrip_withNilMonitoringRegisteredDateKey() throws {
        // 初回起動でまだ一度もstartMonitoringを登録していない状態を想定
        let settings = ScreenTimeSettings.default

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertNil(decoded.monitoringRegisteredDateKey)
    }

    /// 2026-08-07新設：曜日指定機能。一部の曜日のみ選択した状態がCodableで正しく往復することを確認
    func test_codableRoundTrip_preservesActiveWeekdays() throws {
        var settings = ScreenTimeSettings.default
        var frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        frame.activeWeekdays = [.mon, .wed, .fri]
        settings.active = [frame]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertEqual(decoded.active[0].activeWeekdays, [.mon, .wed, .fri])
    }

    func test_codableRoundTrip_zeroBaseBudget() throws {
        // baseBudgetMinutesは要件上「1以上の整数」だが、モデル自体はバリデーションを持たないため
        // 0を渡した場合でもCodableとしては素直に往復することを確認する（バリデーションはUI層の責務）
        var settings = ScreenTimeSettings.default
        var frame = AppLockFrame.makeNew(mode: .timeLimitOnly)
        frame.baseBudgetMinutes = 0
        settings.active = [frame]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ScreenTimeSettings.self, from: data)

        XCTAssertEqual(decoded.active[0].baseBudgetMinutes, 0)
    }

    // MARK: - DeviceActivityの識別子（正常系）

    func test_deviceActivityName_forFrame_generatesPrefixedIdentifier() {
        let id = UUID()

        XCTAssertEqual(DeviceActivityName.forFrame(id).rawValue, "appLockFrame_\(id.uuidString)")
    }

    func test_deviceActivityName_frameId_roundTripsThroughForFrame() {
        let id = UUID()
        let name = DeviceActivityName.forFrame(id)

        XCTAssertEqual(name.frameId, id)
    }

    func test_deviceActivityName_frameId_isNilForUnrelatedName() {
        XCTAssertNil(DeviceActivityName("someOtherActivity").frameId)
    }

    func test_deviceActivityEventName_budgetExceeded_rawValue() {
        XCTAssertEqual(DeviceActivityEvent.Name.budgetExceeded.rawValue, "budgetExceeded")
    }

    func test_managedSettingsStoreName_forFrame_generatesPrefixedIdentifier() {
        let id = UUID()

        XCTAssertEqual(ManagedSettingsStore.Name.forFrame(id).rawValue, "appLockFrame_\(id.uuidString)")
    }
}
