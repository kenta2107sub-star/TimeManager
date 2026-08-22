import DeviceActivity
import SwiftUI

/// 拡張のエントリポイント（2026-07-30修正）。`DeviceActivityReportExtension`/`DeviceActivityReportScene`は
/// `DeviceActivity`フレームワークのクロスインポート・オーバーレイ（`DeviceActivity`と`SwiftUI`を
/// 両方importしたときだけ見える追加API）として定義されており、`import SwiftUI`が無いと
/// 「Cannot find type in scope」になる（実機のGenerated Interfaceを直接確認して特定。
/// `RemainingScreenTimeReport.swift`は両方importしていたためエラーが出ていなかった）。
/// `@main`ベースのエントリポイントで`NSExtensionPrincipalClass`不要という点は変更なし。
@main
struct TimeManagerActivityReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        RemainingScreenTimeReport { configuration in
            RemainingGaugeListView(configuration: configuration)
        }
    }
}
