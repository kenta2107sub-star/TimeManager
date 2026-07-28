import SwiftUI

/// SCR-06 振り返り画面（FR-10・FR-16・FR-17）。
/// デザイン：「絵日記帳の振り返りページ」— 実施率をその期間の"空模様"の挿絵と
/// 色が移ろう円相で描き、AIの言葉は丸眼鏡の朱筆先生が朱書きで添える。
struct ReviewView: View {
    @StateObject private var viewModel: ReviewViewModel

    // FR-17（Gemini連携）は環境制約により保留中のため、再開するまで週次レポートUIを非表示にする
    private let isWeeklyReportEnabled = false

    @MainActor
    init(viewModel: ReviewViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? ReviewViewModel())
    }

    private var periodLabel: String {
        viewModel.periodType == .week ? "週" : "月"
    }

    var body: some View {
        ScrollView {
            // 2026-07-24デザイン刷新：区切り線で仕切るのをやめ、1セクション＝1枚の浮いたカードにした
            VStack(alignment: .leading, spacing: 16) {
                periodSwitcher
                    .padding(.bottom, 2)

                aiCommentSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .softCard()

                ensoSection
                    .padding(16)
                    .softCard()

                rateSection(title: "カテゴリ別", rates: viewModel.categoryRates)
                    .padding(16)
                    .softCard()

                if isWeeklyReportEnabled {
                    weeklyReportSection
                        .padding(16)
                        .softCard()
                }
            }
            .padding(20)
            .padding(.bottom, 28)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("振り返り")
        .task { await viewModel.loadAIComment() }
    }

    // MARK: - 期間切替（墨文字＋朝焼け色の下線）

    private var periodSwitcher: some View {
        HStack {
            InkTabSwitcher(
                options: ReviewPeriodType.allCases.map { ($0, $0.rawValue) },
                selection: $viewModel.periodType
            )
            Spacer()
        }
    }

    // MARK: - AIコメント（朱筆先生の朱書き）

    @ViewBuilder
    private var aiCommentSection: some View {
        if !viewModel.hasExcuseRecords {
            Text("まだ言い訳の記録がありません")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        } else if viewModel.isLoadingComment {
            SkeletonBox(height: 44)
        } else if let comment = viewModel.aiComment {
            HStack(alignment: .top, spacing: 10) {
                SenseiFace(size: 30)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) {
                    Text("朱筆先生から")
                        .font(.appFont(.caption2))
                        .foregroundStyle(Color.appLeafText)
                        .tracking(2)
                    Text(comment)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appLeafText)
                        .lineSpacing(5)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.appLeaf)
                        .frame(width: 2)
                }
            }
        }
    }

    // MARK: - 全体実施率（色の移ろう円相）

    private var ensoSection: some View {
        HStack(spacing: 22) {
            // .idにより週次⇄月次の切替のたび、および実施率の値そのものが変わるたびに
            // 円相が一筆で描き直される
            EnsoRateView(rate: viewModel.overallRate)
                .id("\(viewModel.periodType)_\(viewModel.overallRate ?? -1)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.overallRate.map { "全体実施率\($0)パーセント" } ?? "全体実施率 データなし")

            VStack(alignment: .leading, spacing: 6) {
                Text("全体実施率")
                    .font(.appFont(.headline))
                    .foregroundStyle(Color.appInk)
                Text("この\(periodLabel)、決めたことを守れた割合")
                    .font(.appFont(.caption, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                    .lineSpacing(3)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - カテゴリ別・スケジュール別（彩りの墨線）

    private func rateSection(title: String, rates: [RateEntry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.appFont(.caption))
                .foregroundStyle(Color.appInkMuted)
                .tracking(2)
            ForEach(Array(rates.enumerated()), id: \.element.id) { index, item in
                InkRateLine(
                    label: item.label,
                    value: item.rate,
                    strokeColor: (item.rate ?? 100) < 50
                        ? .appLeaf
                        : DesignTokens.playfulPalette[index % DesignTokens.playfulPalette.count],
                    delay: 0.25 + Double(index) * 0.12
                )
            }
        }
        // .idにより週次⇄月次の切替のたびに墨線が走り直す
        .id(viewModel.periodType)
    }

    // MARK: - 週次レポート

    private var weeklyReportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("今週の弱点分析")
                    .font(.appFont(.headline))
                    .foregroundStyle(Color.appInk)
                Spacer()
                Button("週次レポートを見る") {
                    Task { await viewModel.loadWeeklyReport() }
                }
                .font(.appFont(.footnote))
                .foregroundStyle(Color.appLeafText)
                .disabled(!viewModel.hasEnoughData || viewModel.isLoadingReport)
            }

            if !viewModel.hasEnoughData {
                Text("分析には十分なデータがまだありません")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            } else if viewModel.isLoadingReport {
                SkeletonBox(height: 88)
            } else if let errorMessage = viewModel.reportErrorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appDuskText)
                    Button("再試行") {
                        Task { await viewModel.loadWeeklyReport() }
                    }
                    .font(.appFont(.footnote))
                    .foregroundStyle(Color.appLeafText)
                }
            } else if let report = viewModel.weeklyReport {
                VStack(alignment: .leading, spacing: 8) {
                    weakPointLine(symbol: "calendar", symbolColor: .appDayText, label: "最も苦手な曜日", value: report.weakestDay)
                    weakPointLine(symbol: "tag", symbolColor: .appTeal, label: "最も苦手なカテゴリ", value: report.weakestCategory)
                    Text(report.summary)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                        .lineSpacing(4)
                    Text(report.suggestion)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                        .lineSpacing(4)
                }
            }
        }
    }

    /// 弱点項目。値に朱の下線（赤入れ）を引く。
    private func weakPointLine(symbol: String, symbolColor: Color, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(symbolColor)
            Text(label)
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
            Text(value)
                .font(.appFont(.subheadline, weight: .bold))
                .foregroundStyle(Color.appInk)
                .overlay(alignment: .bottom) {
                    InkRule()
                        .stroke(Color.appLeaf.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .frame(height: 3)
                        .offset(y: 3)
                }
        }
    }
}

/// カテゴリ別・スケジュール別の実施率を一筆の墨線で表示する（FR-10）。
/// 薄い罫線（100%の位置まで）を下地に、実施した分だけ彩りの筆が1本ずつ時間差で走る。
/// 50%未満は朱で警告する。`value`が`nil`（対象期間に該当予定が1件もない）場合は「-」を表示し、
/// 墨線は伸ばさない。
private struct InkRateLine: View {
    let label: String
    let value: Int?
    let strokeColor: Color
    let delay: Double

    @State private var progress: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInk)
                Spacer()
                Text(value.map { "\($0)%" } ?? "-")
                    .font(.appFont(.subheadline).monospacedDigit())
                    .foregroundStyle((value ?? 100) < 50 ? Color.appDuskText : Color.appInk)
            }
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.appInkFaint)
                    .frame(height: 1)
                InkStrokeShape(progress: progress)
                    .fill(strokeColor)
            }
            .frame(height: 7)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.7).delay(delay)) {
                progress = Double(value ?? 0) / 100
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "\(label) \($0)パーセント" } ?? "\(label) データなし")
    }
}

private struct SkeletonBox: View {
    let height: CGFloat
    @State private var isAnimating = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Color.appInkFaint.opacity(0.6))
            .frame(height: height)
            .opacity(isAnimating ? 0.5 : 1)
            .animation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true), value: isAnimating)
            .onAppear { isAnimating = true }
            .onDisappear { isAnimating = false }
    }
}

#Preview("通常") {
    NavigationStack {
        ReviewView()
    }
}

#Preview("言い訳記録なし") {
    let viewModel = ReviewViewModel(firestoreService: FirestoreService(records: []))
    return NavigationStack {
        ReviewView(viewModel: viewModel)
    }
}

#Preview("データ不足") {
    let viewModel = ReviewViewModel()
    viewModel.hasEnoughData = false
    return NavigationStack {
        ReviewView(viewModel: viewModel)
    }
}

#Preview("レポート生成エラー") {
    let viewModel = ReviewViewModel()
    viewModel.reportErrorMessage = "レポートの生成に失敗しました"
    return NavigationStack {
        ReviewView(viewModel: viewModel)
    }
}

#Preview("ダークモード") {
    NavigationStack {
        ReviewView()
    }
    .preferredColorScheme(.dark)
}
