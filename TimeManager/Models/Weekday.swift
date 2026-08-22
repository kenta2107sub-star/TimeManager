import Foundation

/// 2026-08-08：もとは`Schedule.swift`（FR-03）にのみ定義されていたが、`AppLockFrame.activeWeekdays`
/// （FR-22）が同じ型を再利用することになり、`TimeManagerScreenTimeMonitor`/`TimeManagerActivityReport`
/// の各拡張ターゲットは`Schedule.swift`全体ではなく`ScreenTimeSettings.swift`のみを共有している
/// （project.yml参照）ため、`Schedule.swift`に置いたままでは拡張側から`Weekday`を解決できず
/// 「Cannot find type 'Weekday' in scope」でビルドが失敗した（実機ビルドで発覚）。`RepeatType`・
/// `Schedule`本体等の不要な依存を拡張側に持ち込まないよう、`Weekday`単体をこの専用ファイルへ
/// 切り出し、project.ymlの両拡張ターゲットのsourcesに追加して共有する
enum Weekday: String, Codable, CaseIterable, Identifiable {
    case mon, tue, wed, thu, fri, sat, sun

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .mon: return "月"
        case .tue: return "火"
        case .wed: return "水"
        case .thu: return "木"
        case .fri: return "金"
        case .sat: return "土"
        case .sun: return "日"
        }
    }
}
