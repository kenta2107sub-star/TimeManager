import DeviceActivity
import FamilyControls
import ManagedSettings  // 2026-08-07：`ApplicationToken`/`ActivityCategoryToken`は`ManagedSettings`の
                        // typealias（`FamilyControls`ではない）のため、明示的に型名を書く箇所では
                        // このimportがないと「Cannot find type in scope」になる（実機ビルドで発覚）
import SwiftUI

/// FR-22拡張（2026-07-29追加）。計算結果の数値を持ち出すのではなく、計算結果を描画したView自体を
/// ホストアプリの画面に埋め込むための`DeviceActivityReport`拡張本体（detailed_design.md 7-5参照）。
/// `DeviceActivityReport.Context.remainingScreenTime`は`Models/ScreenTimeSettings.swift`に移動した
/// （2026-07-30：AppLockView（メインアプリ）と共有するため）。
///
/// 2026-08-05：複数枠対応に伴い全面改訂。Apple公式が複数の`DeviceActivityReport`を画面に同時配置
/// することを非推奨としているため（技術前提参照）、全active枠を合算した単一のフィルタで受け取った
/// 使用実績を、この拡張内部でアプリトークン単位まで辿って枠ごとに再集計し、1つのゲージ一覧として
/// 描画する。
struct RemainingScreenTimeReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .remainingScreenTime
    let content: (RemainingScreenTimeConfiguration) -> RemainingGaugeListView

    func makeConfiguration(
        representing data: DeviceActivityResults<DeviceActivityData>
    ) async -> RemainingScreenTimeConfiguration {
        let settings = ScreenTimeSettings.loadFromAppGroup() ?? .default

        // 枠ごとのトークン集合から「トークン→枠id」の逆引き表を作る（2026-08-05新設）
        var frameIdByAppToken: [ApplicationToken: UUID] = [:]
        var frameIdByCategoryToken: [ActivityCategoryToken: UUID] = [:]
        var frameIdByWebDomainToken: [WebDomainToken: UUID] = [:]
        for frame in settings.active {
            for token in frame.restrictedSelection.applicationTokens { frameIdByAppToken[token] = frame.id }
            for token in frame.restrictedSelection.categoryTokens { frameIdByCategoryToken[token] = frame.id }
            for token in frame.restrictedSelection.webDomainTokens { frameIdByWebDomainToken[token] = frame.id }
        }

        // 2026-07-31修正：`segment.totalActivityDuration`（activitySegmentsの階層）はDeviceActivityFilterの
        // applications/categories指定を反映せず、ロック対象に含めていないアプリの利用時間まで
        // 合算されてしまう既知の挙動（Apple Developer Forums thread #735012で複数の開発者が報告・
        // ワークアラウンドとして`categories.applications`まで掘り下げる方法が案内されている）。
        // フィルタは`applications`（アプリ単位）の階層でのみ正しく効くため、そこまで辿って合算する。
        // 2026-08-05：各アプリトークンについて上記の逆引き表でどの枠に属するか判定し、
        // 枠ごとに合算する処理を追加した
        // 2026-12-26修正：アプリごとに分へ切り捨ててから足すと、短い使用が消えて残り時間が多く出ていた。
        // 秒のまま集め、アプリの枠とカテゴリの枠の両方へ加える（監視もカテゴリ全体を数えるため）
        var usage: [(frameIDs: Set<UUID>, duration: TimeInterval)] = []
        for await activityData in data {
            for await segment in activityData.activitySegments {
                for await category in segment.categories {
                    for await app in category.applications {
                        guard let appToken = app.application.token else { continue }
                        // アプリトークンとカテゴリトークンの両方で判定する
                        // （2026-08-07修正：カテゴリトークンが無い場合のフォールバックとしてappTokenを
                        // 誤って渡していたため、ApplicationTokenをActivityCategoryTokenのキーとして
                        // 参照しようとする型エラーが実機ビルドで発覚。カテゴリトークンが無い場合は
                        // 単純に判定不能としてスキップするよう修正した）
                        let categoryToken = category.category.token
                        let frameIDs = Set([frameIdByAppToken[appToken], categoryToken.flatMap { frameIdByCategoryToken[$0] }]
                            .compactMap { $0 })
                        guard !frameIDs.isEmpty else { continue }
                        usage.append((frameIDs: frameIDs, duration: app.totalActivityDuration))
                    }
                    for await website in category.webDomains {
                        let frameIDs = Set([website.webDomain.token.flatMap { frameIdByWebDomainToken[$0] },
                                            category.category.token.flatMap { frameIdByCategoryToken[$0] }].compactMap { $0 })
                        guard !frameIDs.isEmpty else { continue }
                        usage.append((frameIDs: frameIDs, duration: website.totalActivityDuration))
                    }
                }
            }
        }

        let usedMinutesByFrameId = AppLockMonitoring.usedMinutes(seconds: usage)

        // active枠と同じ並び順・同じ件数でゲージ設定を組み立てる（2026-08-07修正：曜日指定機能の
        // 追加に伴い、今日の許容時間が未算出＝FrameAllowance未登録の枠（対象曜日外の枠。
        // 起動直後の一瞬のみ発生しうる旧来のケースも含む）を`compactMap`で読み飛ばすと、
        // ホスト側〔AppLockView〕は全active枠ぶんの固定高さカードを並べているのに対し、この
        // 一覧だけ行数が減ってしまい、それ以降のゲージが1行分ずつ上にズレてホスト側の別のカードと
        // 重なってしまう不具合になる。行数・並び順を必ずactive枠と一致させるため、`map`に変更し
        // 該当なしの枠は`.offDay`状態として同じ高さの行を維持する）
        let monitoringStore = AppLockMonitoringStore()
        let frames = settings.active.map { frame -> FrameGaugeConfiguration in
            guard let allowance = settings.todayAllowanceByFrameId.first(where: { $0.frameId == frame.id }) else {
                return FrameGaugeConfiguration(id: frame.id, subtractsDelay: frame.losesTimeToDelay, state: .offDay)
            }
            // ロックされない枠に残り時間を出すと、制限が効いていると誤解させる
            if monitoringStore.hasFailed(frame.id) {
                return FrameGaugeConfiguration(id: frame.id, subtractsDelay: frame.losesTimeToDelay, state: .notRegistered)
            }
            let usedMinutes = usedMinutesByFrameId[frame.id] ?? 0
            return FrameGaugeConfiguration(
                id: frame.id,
                subtractsDelay: frame.losesTimeToDelay,
                state: .gauge(
                    remainingMinutes: max(0, allowance.todayAllowanceMinutes - usedMinutes),
                    todayAllowanceMinutes: allowance.todayAllowanceMinutes
                )
            )
        }
        return RemainingScreenTimeConfiguration(frames: frames)
    }
}

/// 2026-08-05：単一枠のremainingMinutes/todayAllowanceMinutesから、active枠ぶんの配列に変更
struct RemainingScreenTimeConfiguration {
    let frames: [FrameGaugeConfiguration]
}

/// 枠1件ぶんのゲージ設定（2026-08-05新設）。`id`はホスト側（`AppLockView`のカード一覧）との
/// 対応付けに使う並び順のキーであり、この拡張の中では表示以外の用途はない
struct FrameGaugeConfiguration: Identifiable {
    /// 2026-08-07新設：曜日指定機能により、今日この枠が対象曜日かどうかで表示内容が分かれる
    enum State {
        case gauge(remainingMinutes: Int, todayAllowanceMinutes: Int)
        case offDay
        /// 監視を登録できていない（ERR-24〜ERR-27）
        case notRegistered
    }
    let id: UUID
    /// 使えない理由を、きのうの遅れとして書くか
    let subtractsDelay: Bool
    let state: State
}

/// SCR-12「今日の状態」の各枠カードに重ねて表示されるゲージ一覧本体（拡張のサンドボックス内で
/// 描画される）。
///
/// 2026-08-01（デザイン刷新）：システム標準の`Gauge(.accessoryCircularCapacity)`は素っ気ない見た目で
/// アプリの「墨と朱の帳面」デザインから浮いていた。円相（`EnsoShape`。SCR-10の実施率リングと同じ
/// シェイプ）を再利用した手描き風のリングに変更し、ホストアプリと視覚的な一貫性を持たせた
/// （`DesignTokens.swift`・`InkComponents.swift`をこの拡張ターゲットへ共有。project.yml参照）。
/// 単なる装飾ではなく状態が伝わるよう、残り時間の割合で色を変える
/// （潤沢＝appLeaf、残りわずか＝appMustard、0分＝appDuskText）。
///
/// 2026-08-05：単一ゲージから、active枠ぶんを縦に並べるリストへ全面改訂。
/// 2026-08-07（ユーザー要望・実機確認後）：この一覧は単独のセクションとしてではなく、
/// `AppLockView`側の枠カード一覧の**背景に重ねて**表示するよう変更した（Apple公式が複数の
/// `DeviceActivityReport`を画面に同時配置することを非推奨としているため、枠ごとに個別の
/// レポートは配置できない。1つのレポートをカード一覧に重ねることで「カードの中にゲージが
/// 入っている」ように見せる）。この拡張はホストアプリ側のカードの実際の高さを知りようがないため、
/// `AppLockLayoutMetrics.cardHeight`という共有定数で1行の高さを固定し、ホスト側の
/// カードの高さと一致させることで位置がずれないようにしている。ゲージはカードの下半分に
/// 収まるよう`.frame(height:alignment:)`で下寄せする（カード上半分はホスト側がモード名・
/// アイコン・前日の遅れへのリンクを描画するため、重ならないようにする設計）。
///
/// ⚠️ 2026-08-07修正（実機確認・ユーザー指摘）：当初はゲージを行の水平中央に配置していたが、
/// カード側のテキスト要素（モード名・「前日の遅れ」行）はすべて左寄せのため、ゲージだけが
/// 中央にあると視覚的に浮いて見える（テキストとゲージの間の余白が不均一になる）指摘を受けた。
/// カードの左端の余白（`.padding(16)`）に合わせてゲージも左寄せに統一し、`.padding(.leading, 16)`
/// で位置を揃えた
struct RemainingGaugeListView: View {
    let configuration: RemainingScreenTimeConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: AppLockLayoutMetrics.frameCardSpacing) {
            ForEach(configuration.frames) { frame in
                FrameGaugeRow(frame: frame)
                    .frame(height: AppLockLayoutMetrics.cardHeight, alignment: .bottomLeading)
            }
        }
        .padding(.leading, AppLockLayoutMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appTextDefaults()
    }
}

private struct FrameGaugeRow: View {
    let frame: FrameGaugeConfiguration

    var body: some View {
        Group {
            switch frame.state {
            case .gauge(let remainingMinutes, let todayAllowanceMinutes):
                GaugeContent(remainingMinutes: remainingMinutes, todayAllowanceMinutes: todayAllowanceMinutes, subtractsDelay: frame.subtractsDelay)
            case .offDay:
                // 2026-08-07新設：曜日指定機能。今日が対象曜日でない枠はゲージのかわりにこの文を表示する
                message("今日は対象の曜日ではありません", color: .appInkMuted)
            case .notRegistered:
                message("まだロックされません。監視を登録できていません", color: .appDuskText)
            }
        }
        // カードと同じ所で文字の拡大を止める。違うと、円とカードの文字の位置がずれる
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.bottom, AppLockLayoutMetrics.cardPadding + AppLockLayoutMetrics.actionsSpace)
    }

    /// 円の代わりに出す文。右の欄（アプリ・上限・曜日）に重ならないよう、円と同じ場所に収める
    private func message(_ text: String, color: Color) -> some View {
        Text(text).font(.appFont(.footnote, weight: .semibold)).foregroundStyle(color)
            .multilineTextAlignment(.center).minimumScaleFactor(0.8)
            .frame(width: AppLockLayoutMetrics.ringDiameter, height: AppLockLayoutMetrics.ringDiameter)
            .padding(.bottom, AppLockLayoutMetrics.ringCaptionSpace)
    }
}

/// ゲージ本体の描画（2026-08-07：`FrameGaugeRow`から切り出し。`.offDay`と表示を分岐するため）
private struct GaugeContent: View {
    let remainingMinutes: Int
    let todayAllowanceMinutes: Int
    let subtractsDelay: Bool

    private var remainingFraction: Double {
        guard todayAllowanceMinutes > 0 else { return 0 }
        return min(1, max(0, Double(remainingMinutes) / Double(todayAllowanceMinutes)))
    }

    private var ringColor: Color {
        if remainingMinutes == 0 { return .appDuskText }
        if remainingFraction <= 0.25 { return .appMustard }
        return .appLeaf
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                // 満量の目安を示す薄い下地の円（`EnsoShape`自体は目盛りを持たないため補助として敷く）
                Circle()
                    .stroke(Color.appInkFaint, lineWidth: 3)

                EnsoShape(progress: remainingFraction)
                    .fill(ringColor)

                VStack(spacing: 0) {
                    Text("あと")
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(remainingMinutes)")
                            .font(.appFont(fixed: 42, weight: .bold))
                        Text("分")
                            .font(.appFont(.footnote, weight: .semibold))
                    }
                    .foregroundStyle(Color.appInk)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 12)
            }
            .frame(width: AppLockLayoutMetrics.ringDiameter, height: AppLockLayoutMetrics.ringDiameter)

            // 2026-07-30追加：残り0分時のロック中バナー（requirements.md Step8.5。2026-08-05：枠ごとに表示）。
            // 2026-08-07：カードの高さを固定に揃えるため、表示の有無に関わらず常に同じ高さを
            // 確保する（テキストの`opacity`だけを切り替え、レイアウトの高さは変えない）
            Text(AppLockStatusText.usageLimit(allowance: todayAllowanceMinutes, isReached: true, subtractsDelay: subtractsDelay))
                .font(.appFont(.caption, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(Color.appDuskText)
                .frame(height: AppLockLayoutMetrics.ringCaptionSpace - 4)
                .opacity(remainingMinutes == 0 ? 1 : 0)
        }
    }
}
