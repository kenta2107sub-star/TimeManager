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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsDetails = false
    /// 「次の回を直す」で開く回。戻る動きの間も中身を残すため、開いているかとは別に持つ
    @State private var editing: ScheduleOccurrence?
    @State private var isEditing = false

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
        .navigationDestination(isPresented: $isEditing) {
            if let editing {
                ScheduleEditDestination(occurrence: editing, allowsAppliedPersonalization: true).id(editing.id)
            }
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
            summarySection
            missedSection
            categorySection
            detailsSection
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
            OperationResultBanner(message: "読み込みに失敗しました", isError: true, retry: { viewModel.reload() }, retryTitle: "再読み込み")
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    // MARK: - 期間切替

    private var periodSection: some View {
        Section {
            InkTabSwitcher(
                options: [(.week, "今週"), (.month, "今月")],
                selection: $viewModel.periodType,
                distributeEvenly: true
            )
            .padding(.vertical, 4)
            Text(viewModel.periodText)
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        }
        .listRowBackground(Color.appCard)
    }

    // MARK: - できた割合と3つの数字（FR-10・FR-14・FR-24。詳細設計16-8）

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 20))
                layout {
                    // .idにより週・月と数え方の切替のたびに、円相が一筆で描き直される
                    EnsoRateView(rate: viewModel.overallRate, diameter: 120)
                        .id("\(viewModel.periodType)_\(viewModel.rateDefinition)_\(viewModel.overallRate ?? -1)")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rateTitle).font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appInk)
                        Text(rateNote).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        if (viewModel.overallRate ?? 100) < 50 { LowRateTag() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(rateTitle)、\(viewModel.overallRate.map { "\($0)パーセント" } ?? "データなし")、\(rateNote)")

                Divider().overlay(Color.appInkFaint)

                let stats = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                stats {
                    stat("続けて守れた", viewModel.loadError ? "-" : "\(viewModel.currentStreak)日")
                    stat("できなかった", viewModel.missedCount.map { "\($0)回" } ?? "-")
                    stat("平均の遅れ", viewModel.averageDelayMinutes.map { "\(Int($0.rounded()))分" } ?? "-")
                }
            }
            .padding(.vertical, 8)
        }
        .listRowBackground(Color.appCard)
    }

    private var rateTitle: String { viewModel.rateDefinition == .completion ? "できた割合" : "時間どおりの割合" }

    private var rateNote: String {
        guard viewModel.countedOccurrences > 0 else { return "この期間に終わった約束の時間はありません" }
        guard viewModel.rateDefinition == .completion, let missed = viewModel.missedCount else { return "遅れなしで終えた回を数えています" }
        return "\(viewModel.countedOccurrences)回のうち\(viewModel.countedOccurrences - missed)回"
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.appFont(.title2, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
            Text(title).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)、\(value)")
    }

    // MARK: - カテゴリごと（FR-10）

    @ViewBuilder
    private var categorySection: some View {
        if !viewModel.categoryRates.isEmpty {
            Section(titled: "カテゴリごと") { rateRows }
                .listRowBackground(Color.appCard)
        }
    }

    /// 赤系は、割合が低いときだけに使う
    private static let rateColors: [Color] = [.appDay, .appTeal, .appMustard, .appNight, .appLeaf]

    private var rateRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(viewModel.categoryRates.enumerated()), id: \.element.id) { index, item in
                ReviewInkRateLine(
                    label: item.label,
                    value: item.rate,
                    isLow: (item.rate ?? 100) < 50,
                    strokeColor: (item.rate ?? 100) < 50
                        ? .appDuskText
                        : Self.rateColors[index % Self.rateColors.count],
                    delay: 0.25 + Double(index) * 0.12
                )
            }
        }
        // .idにより週次⇄月次・完了率⇄オンタイム率の切替のたびに墨線が走り直す
        .id("\(viewModel.periodType)_\(viewModel.rateDefinition)")
        .padding(.vertical, 4)
    }

    // MARK: - 直したほうがいい予定（FR-24①）

    @ViewBuilder
    private var missedSection: some View {
        if !viewModel.missedSchedules.isEmpty {
            Section(titled: "直したほうがいい予定") {
                ForEach(viewModel.missedSchedules) { entry in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.label).font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk)
                            Text("\(entry.count)回できなかった").font(.appFont(.footnote, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color.appDuskText)
                        }
                        Spacer(minLength: 0)
                        // NavigationLinkは一覧の中で矢印が自動で付くため使わない（詳細設計16-2）
                        if let next = entry.next {
                            Button("次の回を直す") { editing = next; isEditing = true }
                            .buttonStyle(TextButtonStyle())
                            .accessibilityLabel("\(entry.label)の次の回を直す")
                        }
                    }
                }
            }
            .listRowBackground(Color.appCard)
        }
    }

    // MARK: - ロックを外した日（FR-22。詳細設計14-5）

    private var revocationDays: [String] {
        let keys = Set(viewModel.periodDates.map(\.dateKey))
        return screenTimeService.revocationLog.days.filter(keys.contains).sorted()
    }

    private func revocationText(_ days: [String]) -> String {
        days.compactMap { Date.mockDateFormatter.date(from: $0) }
            .map { $0.formatted(.dateTime.month().day().weekday(.abbreviated).locale(Locale(identifier: "ja_JP"))) }.joined(separator: "、")
    }

    // MARK: - くわしく見る（FR-24②〜④）

    private var detailsSection: some View {
        Section {
            Button { withAnimation { showsDetails.toggle() } } label: {
                HStack {
                    Text(showsDetails ? "とじる" : "くわしく見る").font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appLeafText)
                    Spacer(minLength: 8)
                    if !showsDetails {
                        Text("数え方・遅れの順位・理由").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityValue(showsDetails ? "開いています" : "閉じています")
            if showsDetails {
                detail("割合の数え方") {
                    Picker("割合の数え方", selection: $viewModel.rateDefinition) {
                        ForEach(RateDefinition.allCases, id: \.self) { definition in
                            Text(definition.label).tag(definition)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                detail("続けて守れた日数の最高") {
                    Text(viewModel.loadError ? "-" : "\(viewModel.bestStreak)日").font(.appFont(.body, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                }
                if let average = viewModel.averageDelayMinutes, let trend = averageDelayTrendText(current: average) {
                    detail("平均の遅れ") {
                        Text(trend).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(averageDelayTrendColor(current: average))
                    }
                }
                detail("遅れが多い順（平均）") { worstRanking }
                detail("できなかった理由") { excuseTendency }
                if !viewModel.startsWithoutCode.isEmpty {
                    detail("バーコードなしで始めた") {
                        ForEach(viewModel.startsWithoutCode) { entry in
                            Text("\(entry.label)：\(entry.count)回").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInk)
                        }
                    }
                }
                let days = revocationDays
                if !days.isEmpty {
                    detail("ロックを外した日") {
                        Text("\(days.count)日").font(.appFont(.body, weight: .bold).monospacedDigit()).foregroundStyle(Color.appDuskText)
                        Text(revocationText(days)).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    }
                }
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func detail<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.appFont(.footnote, weight: .bold)).foregroundStyle(Color.appInkMuted)
            content()
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var worstRanking: some View {
            if viewModel.worstCategories.isEmpty && viewModel.worstSchedules.isEmpty {
                Text("この期間の完了記録はまだありません")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    rankingColumn(title: "カテゴリ", entries: viewModel.worstCategories)
                    rankingColumn(title: "予定", entries: viewModel.worstSchedules)
                }
            }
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

    private func averageDelayTrendText(current: Double) -> String? {
        guard let previous = viewModel.previousAverageDelayMinutes else { return nil }
        let diff = Int((current - previous).rounded())
        if diff == 0 {
            return "\(previousPeriodLabel)と同じです"
        } else if diff < 0 {
            return "\(previousPeriodLabel)より\(-diff)分へりました"
        } else {
            return "\(previousPeriodLabel)より\(diff)分ふえました"
        }
    }

    private func averageDelayTrendColor(current: Double) -> Color {
        guard let previous = viewModel.previousAverageDelayMinutes else { return Color.appInkMuted }
        if current < previous { return Color.appLeafText }
        if current > previous { return Color.appDuskText }
        return Color.appInkMuted
    }

    @ViewBuilder
    private var excuseTendency: some View {
            if let reason = viewModel.topExcuseReason {
                Text("いちばん多いのは「\(reason.label)」（\(viewModel.topExcuseReasonCount)回）")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInk)
            } else {
                Text("この期間の理由の記録はまだありません")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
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
        Text("要注意").font(.appFont(.caption, weight: .bold)).foregroundStyle(Color.appDuskText)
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
