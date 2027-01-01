import DeviceActivity
import FamilyControls
import ManagedSettings  // `ApplicationToken`などは`ManagedSettings`のtypealiasなので、型名を書くときに要る
import SwiftUI

/// 残り時間の拡張（FR-22。詳細設計7-5）。本体は使った時間を読めないので、この拡張が計算して描いたものを、
/// 本体の画面に埋め込む。すべての枠を1つの条件で受け取り、ここで枠ごとに分けて合計する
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

        // `segment.totalActivityDuration`は、条件で選んでいないアプリの時間まで入る
        // （Apple Developer Forums thread #735012）。条件が正しく効くアプリごとの値まで掘り下げて足す（2026-07-31）。
        // 秒のまま集め、アプリの枠とカテゴリの枠の両方へ加える。アプリごとに分へ切り捨てると、短い使用が消える（2026-12-26）
        var usage: [(frameIDs: Set<UUID>, duration: TimeInterval)] = []
        for await activityData in data {
            for await segment in activityData.activitySegments {
                for await category in segment.categories {
                    for await app in category.applications {
                        guard let appToken = app.application.token else { continue }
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

        // 並びは、本体が行を並べた順（`displayOrder`）に合わせる。件数は必ず今日有効な枠と同じにする。
        // 1つでも読み飛ばすと、それ以降の残り時間が別の枠の行に重なる（2026-08-07・2027-01-01）
        let monitoringStore = AppLockMonitoringStore()
        let frames = AppLockMonitoring.arranged(settings.active, by: monitoringStore.displayOrder, id: \.id).map { frame -> FrameGaugeConfiguration in
            guard let allowance = settings.todayAllowanceByFrameId.first(where: { $0.frameId == frame.id }) else {
                return FrameGaugeConfiguration(id: frame.id, state: .offDay(baseMinutes: frame.baseBudgetMinutes))
            }
            // ロックされない枠に残り時間を出すと、制限が効いていると誤解させる
            if monitoringStore.hasFailed(frame.id) { return FrameGaugeConfiguration(id: frame.id, state: .notRegistered) }
            return FrameGaugeConfiguration(id: frame.id, state: .gauge(
                remainingMinutes: max(0, allowance.todayAllowanceMinutes - (usedMinutesByFrameId[frame.id] ?? 0)),
                todayAllowanceMinutes: allowance.todayAllowanceMinutes))
        }
        return RemainingScreenTimeConfiguration(frames: frames)
    }
}

struct RemainingScreenTimeConfiguration {
    let frames: [FrameGaugeConfiguration]
}

/// 枠1件ぶんの残り時間
struct FrameGaugeConfiguration: Identifiable {
    enum State {
        case gauge(remainingMinutes: Int, todayAllowanceMinutes: Int)
        /// 今日は対象の曜日ではない
        case offDay(baseMinutes: Int)
        /// 監視を登録できていない（ERR-24〜ERR-27）。理由は、本体が画面の一番上に出す
        case notRegistered
    }
    let id: UUID
    let state: State
}

/// 「時間の上限」の行に重ねる、残り時間と棒（拡張の中で描かれる）。
///
/// Appleが、1つの画面に複数の`DeviceActivityReport`を置くことを勧めていないため、全部の行を1つにまとめて描く。
/// 拡張は本体のカードの位置を知らないので、行の高さと余白を`AppLockLayoutMetrics`で本体とそろえる。
/// アプリの絵と補足の文は本体が描く。ここでは、本体から読めない残り時間だけを描く（2027-01-01に円から変更）
struct RemainingGaugeListView: View {
    let configuration: RemainingScreenTimeConfiguration

    var body: some View {
        VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
            ForEach(configuration.frames) { FrameGaugeRow(state: $0.state).frame(height: AppLockLayoutMetrics.cardHeight) }
        }
        .frame(maxWidth: .infinity)
        // 本体の行と同じ所で文字の拡大を止める。違うと、補足の文と重なる
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .appTextDefaults()
    }
}

private struct FrameGaugeRow: View {
    let state: FrameGaugeConfiguration.State

    var body: some View {
        VStack(spacing: 0) {
            figure
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: AppLockLayoutMetrics.figureHeight)
                .padding(.leading, AppLockLayoutMetrics.iconsWidth)
            Spacer(minLength: 0)
            bar
        }
        .padding(.horizontal, AppLockLayoutMetrics.horizontalPadding).padding(.vertical, AppLockLayoutMetrics.verticalPadding)
        .opacity(isOffDay ? 0.5 : 1)
    }

    private var isOffDay: Bool {
        if case .offDay = state { return true }
        return false
    }

    @ViewBuilder
    private var figure: some View {
        switch state {
        case .gauge(let remaining, _):
            Text("残り ").font(.appFont(.subheadline, weight: .regular)).foregroundColor(.appInkMuted)
                + Text(AppLockStatusText.length(remaining)).font(.appFont(.title2).monospacedDigit()).foregroundColor(.appInk)
        case .offDay(let base):
            Text(AppLockStatusText.length(base)).font(.appFont(.title2).monospacedDigit()).foregroundColor(.appInk)
                .accessibilityLabel("今日は対象の曜日ではありません")
        case .notRegistered:
            Text("停止中").font(.appFont(.title3)).foregroundColor(.appDuskText)
        }
    }

    @ViewBuilder
    private var bar: some View {
        switch state {
        case .gauge(let remaining, let allowance):
            LockProgressBar(fraction: allowance > 0 ? 1 - Double(remaining) / Double(allowance) : 1, isResting: remaining == 0)
        case .offDay, .notRegistered:
            LockProgressBar(fraction: 0, isResting: false)
        }
    }
}
