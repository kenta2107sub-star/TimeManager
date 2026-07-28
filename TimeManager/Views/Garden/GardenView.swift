import SwiftUI

/// SCR-10 誓いの庭（FR-21）。
/// 対象期間の全「誓いの時間」の済マークの遅れの平均を、本物のSceneKit 3Dで描いた庭の
/// 草花の枯れ具合で表す専用画面。庭は指で自由に回せる（`GardenSceneView`）。
struct GardenView: View {
    @StateObject private var viewModel: GardenViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(viewModel: GardenViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? GardenViewModel())
    }

    private var delayLabel: String {
        guard let average = viewModel.averageDelayMinutes else { return "-" }
        return "平均遅れ\(Int(average.rounded()))分"
    }

    var body: some View {
        VStack(spacing: 14) {
            periodSwitcher
                .padding(.horizontal, 20)

            if viewModel.hasProtectedSchedule {
                garden
            } else {
                emptyState
                    .padding(.horizontal, 20)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("誓いの庭")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - ストリーク

    /// 誓いの時間の連続達成日数（FR-14）。`periodType`（週次／月次）の切替とは無関係に常に同じ値を
    /// 表示する（2026-07-24追加。design/TimeManager_basic_design.md SCR-10参照）。
    /// ホーム画面の遅れ時間表示と同じく、数字部分だけ太字・朱色で強調する
    private var streakText: Text {
        Text("連続達成 ")
            .font(.appFont(.subheadline, weight: .regular))
            .foregroundColor(Color.appInkMuted)
        + Text("\(viewModel.currentStreak)日")
            .font(.appFont(.subheadline, weight: .bold).monospacedDigit())
            .foregroundColor(Color.appLeafText)
    }

    // MARK: - 期間切替

    private var periodSwitcher: some View {
        HStack {
            InkTabSwitcher(
                options: ReviewPeriodType.allCases.map { ($0, $0.rawValue) },
                selection: $viewModel.periodType
            )
            Spacer()
            if viewModel.hasProtectedSchedule {
                streakText
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("連続達成\(viewModel.currentStreak)日")
            }
        }
    }

    // MARK: - 3Dの花

    /// 3Dシーンは切り取らず画面幅いっぱいに広げ、残りの高さすべてを使う（2026-07-23ユーザー要望）
    private var garden: some View {
        VStack(spacing: 14) {
            GardenSceneView(health: viewModel.health, reduceMotion: reduceMotion, hour: currentHour)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 空は3Dシーンの背景ではなくSwiftUI側で敷く（時間帯パレットをそのまま使えるため。
                // 2026-07-24の3D拡張）
                .background {
                    ZStack {
                        LinearGradient(colors: currentPhase.skyGradient, startPoint: .top, endPoint: .bottom)
                        if currentPhase == .night {
                            NightSkyStars(reduceMotion: reduceMotion)
                        }
                    }
                    .ignoresSafeArea(edges: .horizontal)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(phaseLabel)の庭。誓いの時間の様子は\(viewModel.health.label)、\(delayLabel)")

            statusCard
                .padding(.horizontal, 20)
        }
    }

    /// 光の時間帯は画面を開いた時点の時刻で決める（開いている間はタイマーで監視せず切り替えない。
    /// 2026-07-24の3D拡張・basic_design.md「3D拡張 A」参照）
    private let currentHour = Calendar.current.component(.hour, from: Date())

    private var currentPhase: DayPhase { DayPhase.from(hour: currentHour) }

    private var phaseLabel: String {
        switch currentPhase {
        case .dawn: return "朝"
        case .day: return "昼"
        case .dusk: return "夕暮れ"
        case .night: return "夜"
        }
    }

    // MARK: - 状態一覧

    /// 4つの`PlantHealth`すべてを常に縦一列で表示し、該当する行だけ強調する
    /// （2026-07-24、1行キャプションから変更。design/TimeManager_basic_design.md SCR-10参照）
    private let displayOrder: [PlantHealth] = [.bud, .thriving, .wilting, .withered]

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(displayOrder, id: \.self) { health in
                statusRow(for: health)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .softCard()
    }

    private func statusRow(for health: PlantHealth) -> some View {
        let isCurrent = health == viewModel.health
        return HStack {
            Text(health.label)
                .font(.appFont(.subheadline, weight: isCurrent ? .bold : .regular))
            Spacer()
            Text(timeText(for: health))
                .font(.appFont(.subheadline, weight: isCurrent ? .bold : .regular).monospacedDigit())
        }
        .foregroundStyle(isCurrent ? color(for: health) : Color.appInkMuted.opacity(0.4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(health.label)、\(timeText(for: health))\(isCurrent ? "、現在の状態" : "")")
    }

    /// 非該当時は判定基準の範囲、該当時（`bud`を除く）は実際の平均遅れ分数を表示する
    private func timeText(for health: PlantHealth) -> String {
        if health == viewModel.health, let average = viewModel.averageDelayMinutes {
            return "平均遅れ\(Int(average.rounded()))分"
        }
        return rangeLabel(for: health)
    }

    private func rangeLabel(for health: PlantHealth) -> String {
        switch health {
        case .bud: return "判定対象なし"
        case .thriving: return "平均遅れ5分以内"
        case .wilting: return "平均遅れ6〜30分"
        case .withered: return "平均遅れ31分以上"
        }
    }

    private func color(for health: PlantHealth) -> Color {
        switch health {
        case .bud: return Color.appTeal
        case .thriving: return Color.appLeafText
        case .wilting: return Color.appMustard
        case .withered: return Color.appInkMuted
        }
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.spacingM) {
            Spacer()
            EmptyScheduleIllustration()
            Text("まだ「誓いの時間」がありません。スケジュール登録画面で設定してみましょう")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 夜空の星（2026-07-24の3D拡張）

/// 夜（19〜5時）に3Dの庭の背後で瞬く星。SceneKitのパーティクルではなくSwiftUIで描く
/// （空そのものがSwiftUIのグラデーションのため、同じレイヤーに置いたほうが軽く整合も取れる）。
private struct NightSkyStars: View {
    let reduceMotion: Bool

    /// 位置・大きさ・瞬きの周期は固定値にする（毎回ランダムだと再描画のたびに星が動いてしまう）
    private static let stars: [(x: Double, y: Double, size: Double, period: Double)] = [
        (0.08, 0.10, 2.2, 2.6), (0.19, 0.28, 1.6, 3.4), (0.31, 0.07, 2.6, 2.1),
        (0.42, 0.21, 1.5, 4.0), (0.55, 0.09, 2.0, 2.9), (0.63, 0.30, 1.7, 3.6),
        (0.74, 0.14, 2.4, 2.3), (0.86, 0.26, 1.6, 3.1), (0.94, 0.08, 2.1, 3.8),
        (0.14, 0.42, 1.5, 3.3), (0.49, 0.38, 1.8, 2.7), (0.81, 0.44, 1.5, 4.2),
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if reduceMotion {
                    ForEach(Array(Self.stars.enumerated()), id: \.offset) { _, star in
                        dot(star, in: geo.size, opacity: 0.8)
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        ForEach(Array(Self.stars.enumerated()), id: \.offset) { _, star in
                            let blink = 0.45 + 0.55 * (0.5 + 0.5 * sin(t * 2 * .pi / star.period))
                            dot(star, in: geo.size, opacity: blink)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dot(_ star: (x: Double, y: Double, size: Double, period: Double),
                     in size: CGSize,
                     opacity: Double) -> some View {
        Circle()
            .fill(Color(hex: "#F4E9B8"))
            .frame(width: star.size, height: star.size)
            .opacity(opacity)
            .position(x: size.width * star.x, y: size.height * star.y)
    }
}

#Preview("庭あり") {
    NavigationStack {
        GardenView()
    }
}

#Preview("空の状態") {
    let viewModel = GardenViewModel(firestoreService: FirestoreService(schedules: [], categories: MockData.categories, records: []))
    return NavigationStack {
        GardenView(viewModel: viewModel)
    }
}
