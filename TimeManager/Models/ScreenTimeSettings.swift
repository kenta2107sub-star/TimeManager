import Foundation
import FamilyControls
import DeviceActivity
import ManagedSettings
import SwiftUI

/// UserDefaults(suiteName: "group.com.hoshikenta.timemanager")にJSON encodeして保存する
/// 永続化用の値型（FR-22）。`ScreenTimeService`と`TimeManagerScreenTimeMonitor`/
/// `TimeManagerActivityReport`拡張の全てが読む。Firestoreドキュメントではなく端末ローカル専用
/// （`restrictedSelection`がFirestoreへ送信できないApple独自の不透明型のため）。
///
/// 2026-08-05：ユーザー要望により「ロック対象を複数の独立した枠として持てるようにしたい」との
/// 要望を受け、単一の対象アプリ・予算・ペナルティのセットから、`AppLockFrame`の配列
/// （`active`/`draft`とも`[AppLockFrame]`。最大10件）へ全面改訂した。
/// 既存のApp Group保存データはこの構造変更により初回読込時にデコード失敗し`.default`へ一度
/// リセットされる（個人利用のみのPhase 1のため移行コードは書かない。ユーザー承認済み）。
struct ScreenTimeSettings: Codable {
    /// 今日ロック中の確定設定。監視・シールド・残り時間ゲージのfilterはすべてこちらを参照する
    var active: [AppLockFrame]
    /// 編集中の下書き設定。枠一覧・「枠を追加/編集」モーダルの操作はすべてこちらを更新する
    var draft: [AppLockFrame]
    /// activeがどの日付（YYYY-MM-DD）向けに確定したものか。nilは初回未確定。配列まるごと単位で
    /// 昇格する（個々の枠だけを先行してactiveへ昇格させる仕組みは持たない）
    var activeDateKey: String?
    /// `ScreenTimeService.applyTodayAllowances()`が直近に計算した「枠ごとの今日の許容時間」。
    /// `TimeManagerActivityReport`拡張がここから読み込み、本日の実使用時間との差分（残り時間）を
    /// 枠ごとに計算する
    var todayAllowanceByFrameId: [FrameAllowance]
    /// `DeviceActivityCenter.startMonitoring`を最後に全枠分登録した日付キー（YYYY-MM-DD）。
    /// 同じ日には1回だけ全枠まとめて登録するためのガードに使う
    var monitoringRegisteredDateKey: String?

    static let `default` = ScreenTimeSettings(
        active: [], draft: [], activeDateKey: nil,
        todayAllowanceByFrameId: [], monitoringRegisteredDateKey: nil
    )

    static let suiteName = "group.com.hoshikenta.timemanager"
    private static let userDefaultsKey = "screenTimeSettings"

    static func loadFromAppGroup() -> ScreenTimeSettings? {
        guard let data = UserDefaults(suiteName: suiteName)?.data(forKey: userDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(ScreenTimeSettings.self, from: data)
    }

    func saveToAppGroup() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.suiteName)?.set(data, forKey: Self.userDefaultsKey)
    }
}

extension FamilyActivitySelection {
    /// ロックの対象が1件以上あるか。ウェブサイトだけの選択も対象になる（2026-12-26）
    var hasTargets: Bool { targetCount > 0 }
    var targetCount: Int { applicationTokens.count + categoryTokens.count + webDomainTokens.count }
}

extension ManagedSettingsStore {
    /// 選んだアプリ・カテゴリ・ウェブサイトをロックする。カテゴリは、そこに含まれるサイトも対象にする
    func shield(_ selection: FamilyActivitySelection) {
        shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }
}

/// 「1. 時間制限のみ」「2. 時間制限−遅れ時間」（2026-08-05新設）
enum AppLockMode: String, Codable {
    case timeLimitOnly
    case timeLimitWithDelay
}

/// 対象アプリ・モード・予算・ペナルティの1セット＝「枠」（2026-08-05新設。旧`DailyConfig`を
/// 置き換える）。`active`/`draft`どちらの配列要素にも共通の形。
/// `Equatable`（2026-08-07追加）：`AppLockViewModel.pendingChange(for:)`が同idのactive/draft枠を
/// 比較し、カードに「翌日反映予定」バッジを表示するかどうかを判定するために使う
/// （`FamilyActivitySelection`は`Equatable`準拠済み。既存の`.onChange(of:)`利用実績から確認済み）
struct AppLockFrame: Codable, Identifiable, Equatable {
    var id: UUID
    var mode: AppLockMode
    var restrictedSelection: FamilyActivitySelection  // FamilyControlsがCodable準拠を提供する
    var baseBudgetMinutes: Int
    /// `mode`が`.timeLimitWithDelay`の場合のみ使用する（`.timeLimitOnly`の場合は`nil`）
    var missedPenaltyMinutes: Int?
    /// この枠が制限を適用する曜日（2026-08-07新設）。`Weekday`はFR-03（`Models/Schedule.swift`）で
    /// 既に定義済みの型をそのまま再利用する。1件以上必須（ERR-19）。デフォルトは全曜日
    var activeWeekdays: Set<Weekday>

    /// 遅れのために今日の上限が減ることがあるか。自分で0分に決めた枠は、遅れのせいにしない
    var losesTimeToDelay: Bool { mode == .timeLimitWithDelay && baseBudgetMinutes > 0 }

    /// 「枠を追加」モーダルの初期値生成（2026-08-05新設。2026-08-07：activeWeekdaysのデフォルトを追加）
    static func makeNew(mode: AppLockMode) -> AppLockFrame {
        AppLockFrame(
            id: UUID(),
            mode: mode,
            restrictedSelection: FamilyActivitySelection(),
            baseBudgetMinutes: 60,
            missedPenaltyMinutes: mode == .timeLimitWithDelay ? 60 : nil,
            activeWeekdays: Set(Weekday.allCases)
        )
    }
}

/// 枠ごとの「今日の許容時間」計算結果（2026-08-05新設）。前日の遅れ計算はFirestoreの
/// `schedules`/`records`に依存するため`AppLockFrame`自体には持たせず、計算結果のみを
/// 別配列として`ScreenTimeSettings`に保持する
struct FrameAllowance: Codable {
    var frameId: UUID
    var todayAllowanceMinutes: Int
}

/// 枠ごとの監視の登録内容と、上限に達した記録（詳細設計13-5）。`ScreenTimeSettings`とは別のキーに置く。
/// 登録内容はアプリ本体、達した記録は監視の拡張だけが書くため、書込みが競合しない。
struct AppLockMonitoringStore {
    private struct Registered: Codable {
        let selection: FamilyActivitySelection
        let registration: AppLockRegistration
    }

    var defaults: UserDefaults? = UserDefaults(suiteName: ScreenTimeSettings.suiteName)

    private func registeredKey(_ id: UUID) -> String { "appLockRegistered_\(id.uuidString)" }
    private func reachedKey(_ id: UUID) -> String { "appLockReached_\(id.uuidString)" }
    private func failedKey(_ id: UUID) -> String { "appLockFailed_\(id.uuidString)" }

    private func load<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save<Value: Encodable>(_ value: Value, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults?.set(data, forKey: key)
    }

    func registration(_ id: UUID) -> AppLockRegistration? { load(Registered.self, registeredKey(id))?.registration }
    func registeredSelection(_ id: UUID) -> FamilyActivitySelection? { load(Registered.self, registeredKey(id))?.selection }
    func setRegistration(_ registration: AppLockRegistration, selection: FamilyActivitySelection, for id: UUID) {
        save(Registered(selection: selection, registration: registration), registeredKey(id))
    }

    func reached(_ id: UUID) -> AppLockReached? { load(AppLockReached.self, reachedKey(id)) }
    func setReached(_ reached: AppLockReached, for id: UUID) { save(reached, reachedKey(id)) }
    func clearReached(_ id: UUID) { defaults?.removeObject(forKey: reachedKey(id)) }

    /// 監視を登録できていない枠。残り時間の拡張が、ゲージの代わりに知らせを出すために読む
    func hasFailed(_ id: UUID) -> Bool { defaults?.bool(forKey: failedKey(id)) ?? false }
    func setFailed(_ failed: Bool, for id: UUID) {
        if failed { defaults?.set(true, forKey: failedKey(id)) } else { defaults?.removeObject(forKey: failedKey(id)) }
    }

    func clearRegistration(_ id: UUID) { defaults?.removeObject(forKey: registeredKey(id)) }

    func clear(_ id: UUID) {
        setFailed(false, for: id)
        clearRegistration(id)
        clearReached(id)
    }
}

/// 枠ごとの`DeviceActivityName`・`ManagedSettingsStore.Name`の生成規則（2026-08-05新設）。
/// `ScreenTimeService`（メインアプリ）と`DeviceActivityMonitorExtension`の双方から参照する
extension DeviceActivityName {
    static func forFrame(_ id: UUID) -> Self { Self("appLockFrame_\(id.uuidString)") }

    /// 逆変換。`DeviceActivityMonitorExtension`が発火元のactivityから対象の枠idを復元するために使う
    var frameId: UUID? {
        guard rawValue.hasPrefix("appLockFrame_") else { return nil }
        return UUID(uuidString: String(rawValue.dropFirst("appLockFrame_".count)))
    }
}

extension DeviceActivityEvent.Name {
    /// 枠をまたいで共通のイベント名でよい（発火元の枠は`DeviceActivityName`側で判別できる）
    static let budgetExceeded = budgetExceeded(offset: 0)
    /// 上限の`offset`分後に届く予備（`AppLockMonitoring.eventOffsets`）
    static func budgetExceeded(offset: Int) -> Self { Self(AppLockMonitoring.eventName(offset: offset)) }
}

extension ManagedSettingsStore.Name {
    /// 枠ごとに専用の名前付きストアを割り当てる（名前付き`ManagedSettingsStore`の上限50に対し
    /// 枠は最大10のため余裕がある。「より厳しい方が優先」される仕様のため、枠同士が同じアプリを
    /// 対象にしないという制約と対で運用する）
    static func forFrame(_ id: UUID) -> Self { Self("appLockFrame_\(id.uuidString)") }
}

/// FR-22拡張（ライブ残り時間表示）。`AppLockView`（メインアプリ）と`RemainingScreenTimeReport`
/// （`TimeManagerActivityReport`拡張）の両方で使うため共有ファイルに置く。`DeviceActivityReport.Context`
/// 自体が「`DeviceActivity`と`SwiftUI`を両方importしたときだけ見えるクロスインポート・
/// オーバーレイAPI」のため、このファイルにも`import SwiftUI`を追加している
extension DeviceActivityReport.Context {
    static let remainingScreenTime = Self("remainingScreenTime")
}

/// SCR-12の枠カード一覧（`AppLockView`）とゲージ一覧（`TimeManagerActivityReport`拡張の
/// `RemainingGaugeListView`）の行の高さを一致させるための共有定数（2026-08-07新設）。
///
/// ユーザー要望により、単一の`DeviceActivityReport`（拡張側で描画するゲージ一覧）を
/// カード一覧の**背景に重ねて**表示し、各枠カードの中にゲージが入っているように見せる構成に
/// 変更した。拡張側は自分がホストアプリのどこに配置されるか関知できないため、ホスト側の
/// カード1件ぶんの高さと、拡張側のゲージ1件ぶんの行の高さを**同じ定数**で固定して位置を
/// 合わせる必要がある（片方だけ変更すると表示がずれるため、変更する場合は両方一緒に直すこと）
enum AppLockLayoutMetrics {
    /// カードの内側の余白
    static let cardPadding: CGFloat = 16
    /// カードの一番上の1行（「1日の上限」と、明日からの変更の札）の高さと、円までの余白（2026-12-31）
    static let headerHeight: CGFloat = 26
    static let headerSpacing: CGFloat = 8
    /// 円グラフの直径と、その下の1行（使い切った知らせ）の高さ
    static let ringDiameter: CGFloat = 120
    static let ringCaptionSpace: CGFloat = 21
    /// 円グラフの下に置くボタン（計算のしかた・編集）の高さと余白（2026-12-30）
    static let actionsHeight: CGFloat = 44
    static let actionsSpacing: CGFloat = 4
    static let actionsSpace = actionsHeight + actionsSpacing
    /// 枠カード1件ぶんの高さ（`UsageLimitCard`の`.frame(height:)`と
    /// `RemainingGaugeListView`内の1行の高さの両方に使う）
    static let cardHeight = cardPadding * 2 + headerHeight + headerSpacing + ringDiameter + ringCaptionSpace + actionsSpace
    /// カード間の縦の余白
    static let frameCardSpacing: CGFloat = 12
}
