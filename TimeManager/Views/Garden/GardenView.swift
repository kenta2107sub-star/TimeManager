import SwiftUI

/// SCR-10 振り返り画面。タブラベルは2026-07-29より「振り返り」（FR-21由来。画面IDは維持）。
///
/// 2026-08-01：3Dの庭（FR-21）を全面廃止し、「振り返り画面を見た時に『時間を守らなきゃ』と
/// 自分に言い聞かせる」という目的の再定義に伴い、統計中心のダッシュボードに刷新した。
/// SCR-05（カレンダー）・SCR-11（設定）・SCR-12（アプリロック）と同じ`List`＋`Section`＋
/// `.listRowBackground(Color.appCard)`の構成に統一している（design/TimeManager_basic_design.md
/// SCR-10参照）。旧`GardenSceneView`・`GardenBuilder`の3D庭本体は削除済み（git履歴に残る）。
struct GardenView: View {
    @StateObject private var viewModel: GardenViewModel
    @ObservedObject private var screenTimeService = ScreenTimeService.shared

    // FR-17（Gemini連携）は環境制約により保留中のため、再開するまで週次レポートUIを非表示にする
    // （2026-07-29：旧ReviewView.swiftから引き継いだフラグ。変更なし）
    private let isWeeklyReportEnabled = false
    // FR-16（Gemini連携）も同じ理由で保留中のため、再開するまでAIコメントUIを非表示にする
    // （2026-08-12追加。isWeeklyReportEnabledと同じパターン。ユーザー要望により追加）
    private let isAICommentEnabled = false

    @MainActor
    init(viewModel: GardenViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? GardenViewModel())
    }

    private var periodLabel: String {
        viewModel.periodType == .week ? "週" : "月"
    }

    private var previousPeriodLabel: String {
        viewModel.periodType == .week ? "先週" : "先月"
    }

    var body: some View {
        Group {
            if viewModel.hasProtectedSchedule {
                dashboard
            } else if viewModel.loadError {
                // 取得できなかっただけの状態を「予定がない」と伝えない
                List { errorBannerSection }.scrollContentBackground(.hidden)
            } else {
                emptyState
            }
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("振り返り")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence, allowsAppliedPersonalization: true)
        }
        .task {
            if isAICommentEnabled {
                await viewModel.loadAIComment()
            }
        }
    }

    private var dashboard: some View {
        List {
            if viewModel.loadError {
                errorBannerSection
            }
            periodSection
            streakSection
            rateSection
            missedCountSection
            revocationSection
            worstRankingSection
            averageDelaySection
            excuseTendencySection
            if isAICommentEnabled {
                aiCommentSectionWrapped
            }
            if isWeeklyReportEnabled {
                weeklyReportSectionWrapped
            }
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - 読み込みエラー（FR-10 Step8・ERR-07）

    private var errorBannerSection: some View {
        Section {
            VStack(spacing: 6) {
                Text("読み込みに失敗しました")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appDuskText)
                Button("再読み込み") {
                    viewModel.reload()
                }
                .font(.appFont(.footnote, weight: .bold))
                .foregroundStyle(Color.appLeafText)
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.appDusk.opacity(0.20))
    }

    // MARK: - 期間切替

    private var periodSection: some View {
        Section {
            InkTabSwitcher(
                options: ReviewPeriodType.allCases.map { ($0, $0.rawValue) },
                selection: $viewModel.periodType
            )
            .padding(.vertical, 4)
            Text(viewModel.periodText)
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        }
        .listRowBackground(Color.appCard)
    }

    // MARK: - FR-14 連続達成

    private var streakSection: some View {
        Section {
            if viewModel.loadError {
                Text("連続達成 -")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            } else {
                streakText
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("連続達成\(viewModel.currentStreak)日、自己ベスト\(viewModel.bestStreak)日")
            }
        } header: {
            Text("連続達成")
        }
        .listRowBackground(Color.appCard)
    }

    private var streakText: Text {
        Text("連続達成 ")
            .font(.appFont(.subheadline, weight: .regular))
            .foregroundColor(Color.appInkMuted)
        + Text("\(viewModel.currentStreak)日")
            .font(.appFont(.subheadline, weight: .bold).monospacedDigit())
            .foregroundColor(Color.appLeafText)
        + Text("（自己ベスト\(viewModel.bestStreak)日）")
            .font(.appFont(.footnote, weight: .regular))
            .foregroundColor(Color.appInkMuted)
    }

    // MARK: - FR-10 実施率

    private var rateSection: some View {
        Section {
            Picker("実施率の定義", selection: $viewModel.rateDefinition) {
                ForEach(RateDefinition.allCases, id: \.self) { definition in
                    Text(definition.label).tag(definition)
                }
            }
            .pickerStyle(.segmented)

            ensoSection

            if !viewModel.categoryRates.isEmpty {
                rateRows
            }
        } header: {
            Text("実施率")
        }
        .listRowBackground(Color.appCard)
    }

    private var ensoSection: some View {
        HStack(spacing: 22) {
            // .idにより週次⇄月次・完了率⇄オンタイム率の切替のたび、実施率の値そのものが変わる
            // たびに円相が一筆で描き直される
            EnsoRateView(rate: viewModel.overallRate)
                .id("\(viewModel.periodType)_\(viewModel.rateDefinition)_\(viewModel.overallRate ?? -1)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.overallRate.map { "全体実施率\($0)パーセント" } ?? "全体実施率 データなし")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("全体実施率")
                        .font(.appFont(.headline))
                        .foregroundStyle(Color.appInk)
                    if (viewModel.overallRate ?? 100) < 50 { LowRateTag() }
                }
                Text("この\(periodLabel)、決めたことを守れた割合（\(viewModel.rateDefinition.label)）")
                    .font(.appFont(.caption, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                    .lineSpacing(3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var rateRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(viewModel.categoryRates.enumerated()), id: \.element.id) { index, item in
                ReviewInkRateLine(
                    label: item.label,
                    value: item.rate,
                    isLow: (item.rate ?? 100) < 50,
                    strokeColor: (item.rate ?? 100) < 50
                        ? .appDuskText
                        : DesignTokens.playfulPalette[index % DesignTokens.playfulPalette.count],
                    delay: 0.25 + Double(index) * 0.12
                )
            }
        }
        // .idにより週次⇄月次・完了率⇄オンタイム率の切替のたびに墨線が走り直す
        .id("\(viewModel.periodType)_\(viewModel.rateDefinition)")
        .padding(.vertical, 4)
    }

    // MARK: - FR-24① 未実施回数

    private var missedCountSection: some View {
        Section {
            Text(viewModel.missedCount.map { "\(viewModel.countedOccurrences)回中\($0)回" } ?? "-")
                .font(.appFont(.title2, weight: .bold).monospacedDigit())
                .foregroundStyle(Color.appInk)
            ForEach(viewModel.missedSchedules) { entry in
                if let next = entry.next {
                    NavigationLink(value: next) {
                        missedRow(entry) {
                            Text("次の回を直す").font(.appFont(.footnote, weight: .bold)).foregroundStyle(Color.appLeafText)
                        }
                    }
                } else {
                    missedRow(entry) { EmptyView() }
                }
            }
        } header: {
            Text("未実施")
        }
        .listRowBackground(Color.appCard)
    }

    private func missedRow<Trailing: View>(_ entry: MissedEntry, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Text(entry.label).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInk)
            Text("\(entry.count)回").font(.appFont(.subheadline, weight: .bold).monospacedDigit()).foregroundStyle(Color.appDuskText)
            Spacer(minLength: 0)
            trailing()
        }
    }

    // MARK: - ロックを外した日（FR-22。詳細設計14-5）

    @ViewBuilder
    private var revocationSection: some View {
        let keys = Set(viewModel.periodDates.map(\.dateKey))
        let days = screenTimeService.revocationLog.days.filter(keys.contains).sorted()
        if !days.isEmpty {
            Section {
                Text("\(days.count)日").font(.appFont(.title2, weight: .bold).monospacedDigit()).foregroundStyle(Color.appDuskText)
                Text(days.compactMap { Date.mockDateFormatter.date(from: $0) }
                    .map { $0.formatted(.dateTime.month().day().weekday(.abbreviated).locale(Locale(identifier: "ja_JP"))) }.joined(separator: "、"))
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            } header: {
                Text("ロックを外した日")
            }
            .listRowBackground(Color.appCard)
        }
    }

    // MARK: - FR-24② ワーストランキング

    private var worstRankingSection: some View {
        Section {
            if viewModel.worstCategories.isEmpty && viewModel.worstSchedules.isEmpty {
                Text("この期間の完了記録はまだありません")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    rankingColumn(title: "カテゴリ", entries: viewModel.worstCategories)
                    rankingColumn(title: "予定", entries: viewModel.worstSchedules)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("ワースト（平均遅れ時間が多い順）")
        }
        .listRowBackground(Color.appCard)
    }

    private func rankingColumn(title: String, entries: [RankingEntry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.appFont(.caption, weight: .bold))
                .foregroundStyle(Color.appInkMuted)
            if entries.isEmpty {
                Text("-")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 4) {
                        Text("\(index + 1).")
                            .font(.appFont(.footnote, weight: .bold))
                            .foregroundStyle(Color.appInkMuted)
                        Text(entry.label)
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(Color.appInk)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(entry.avgDelayMinutes)分")
                            .font(.appFont(.footnote, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color.appDuskText)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - FR-24③ 平均遅れ時間

    private var averageDelaySection: some View {
        Section {
            if let average = viewModel.averageDelayMinutes {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(average.rounded()))分")
                        .font(.appFont(.title2, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                    if let trendText = averageDelayTrendText(current: average) {
                        Text(trendText)
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(averageDelayTrendColor(current: average))
                    }
                }
            } else {
                Text("-")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
        } header: {
            Text("平均遅れ時間")
        }
        .listRowBackground(Color.appCard)
    }

    private func averageDelayTrendText(current: Double) -> String? {
        guard let previous = viewModel.previousAverageDelayMinutes else { return nil }
        let diff = Int((current - previous).rounded())
        if diff == 0 {
            return "\(previousPeriodLabel)比 変化なし"
        } else if diff < 0 {
            return "\(previousPeriodLabel)比 \(diff)分／改善"
        } else {
            return "\(previousPeriodLabel)比 +\(diff)分／悪化"
        }
    }

    private func averageDelayTrendColor(current: Double) -> Color {
        guard let previous = viewModel.previousAverageDelayMinutes else { return Color.appInkMuted }
        if current < previous { return Color.appLeafText }
        if current > previous { return Color.appDuskText }
        return Color.appInkMuted
    }

    // MARK: - FR-24④ 言い訳の傾向

    private var excuseTendencySection: some View {
        Section {
            if let reason = viewModel.topExcuseReason {
                Text("今\(periodLabel)最多：「\(reason.label)」（\(viewModel.topExcuseReasonCount)回）")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInk)
            } else {
                Text("この期間の理由の記録はまだありません")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
        } header: {
            Text("できなかった理由")
        }
        .listRowBackground(Color.appCard)
    }

    // MARK: - AIコメント（朱書き。FR-16。2026-07-29追加、旧SCR-06から統合。2026-08-12：マスコット
    // 「朱筆先生」〔SenseiFace〕と名乗りキャッチは廃止）

    private var aiCommentSectionWrapped: some View {
        Section {
            aiCommentSection
        } header: {
            Text("AIコメント")
        }
        .listRowBackground(Color.appCard)
    }

    @ViewBuilder
    private var aiCommentSection: some View {
        if !viewModel.hasExcuseRecords {
            Text("まだ理由の記録がありません")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        } else if viewModel.isLoadingComment {
            ReviewSkeletonBox(height: 44)
        } else if let comment = viewModel.aiComment {
            Text(comment)
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appLeafText)
                .lineSpacing(5)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.appLeaf)
                        .frame(width: 2)
                }
        }
    }

    // MARK: - 週次レポート（FR-17。保留中。2026-07-29追加）

    private var weeklyReportSectionWrapped: some View {
        Section {
            weeklyReportSection
        } header: {
            Text("週次レポート")
        }
        .listRowBackground(Color.appCard)
    }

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
                ReviewSkeletonBox(height: 88)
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

    // MARK: - 空の状態

    private var emptyState: some View {
        VStack {
            Spacer()
            Text("まだ「約束の時間」がありません。時間の予定の「約束の時間」をオンにすると、ここに結果が出ます")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 振り返りセクションの部品（2026-07-29追加。旧ReviewView.swiftから移動）

/// 50%未満の実施率に付ける印。色だけに頼らない
private struct LowRateTag: View {
    var body: some View {
        Text("要注意").font(.appFont(.caption2, weight: .bold)).foregroundStyle(Color.appDuskText)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Capsule().fill(Color.appDuskText.opacity(0.12)))
    }
}

/// カテゴリ別の実施率を一筆の墨線で表示する（FR-10）。
/// 薄い罫線（100%の位置まで）を下地に、実施した分だけ彩りの筆が1本ずつ時間差で走る。
/// 50%未満は朱で警告する。`value`が`nil`（対象期間に該当予定が1件もない）場合は「-」を表示し、
/// 墨線は伸ばさない。
private struct ReviewInkRateLine: View {
    let label: String
    let value: Int?
    let isLow: Bool
    let strokeColor: Color
    let delay: Double

    @State private var progress: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInk)
                if isLow {
                    LowRateTag()
                }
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
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7).delay(delay)) {
                progress = Double(value ?? 0) / 100
            }
        }
        .onChange(of: value) { newValue in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) { progress = Double(newValue ?? 0) / 100 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "\(label) \($0)パーセント" + (isLow ? "、要注意" : "") } ?? "\(label) データなし")
    }
}

private struct ReviewSkeletonBox: View {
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

#Preview("振り返り") {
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

#Preview("言い訳記録なし") {
    let viewModel = GardenViewModel(firestoreService: FirestoreService(records: []))
    return NavigationStack {
        GardenView(viewModel: viewModel)
    }
}
