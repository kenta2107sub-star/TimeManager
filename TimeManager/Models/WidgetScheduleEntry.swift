import Foundation

/// FR-20（ホーム画面ウィジェット）：App Group共有コンテナ経由でWidget Extensionに渡す
/// 当日のスケジュール1件分。Widget ExtensionはFirebase非依存のため、この型もFirebase非依存に保つ。
struct WidgetScheduleEntry: Codable {
    let startTime: String
    /// 表示件数が上限を超えた際、終了済みの予定を読み飛ばす判定に使う（2026-07-24追加）
    let endTime: String
    let title: String
    let isProtectedTime: Bool
}

/// App Group共有コンテナのキー定義。アプリ側（書き込み）・Widget Extension側（読み取り）の
/// 両方から参照するため、値のズレが起きないようここに集約する。
enum WidgetSharedStorage {
    static let appGroupID = "group.com.hoshikenta.timemanager"
    static let todaySchedulesKey = "todaySchedules"
    static let widgetKind = "TodayScheduleWidget"
    /// SCR-08と違い、この画面では表示件数の上限を1箇所に集約する（basic_design.md WG-01参照）
    static let maxVisibleEntries = 6
}
