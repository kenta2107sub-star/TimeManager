import FamilyControls
import ManagedSettings
import SwiftUI

// アプリ休みの画面に並べる枠のカード（基本設計12-1「アプリ休み」）

extension ScheduledLockDateRange {
    /// 端末が12時間表示でも午前と午後を取り違えないよう、24時間で書く
    var displayText: String {
        func text(_ date: Date) -> String {
            let parts = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: date)
            return "\(parts.month ?? 0)/\(parts.day ?? 0) \(ClockText.text((parts.hour ?? 0) * 60 + (parts.minute ?? 0)))"
        }
        return "\(text(start)) → \(text(end))"
    }
}

/// 明日からの変更があることの札
struct PendingChangeBadge: View {
    let change: PendingFrameChange

    var body: some View { LockBadge(text: change == .pendingDeletion ? "明日から削除" : "明日から変更", color: .appInkMuted) }
}

struct LockBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(.appFont(.caption, weight: .bold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3).background(color.opacity(0.15), in: Capsule())
    }
}

/// 選んだアプリの絵を3つまでと、残りの数
struct LockTargets: View {
    let selection: FamilyActivitySelection

    var body: some View {
        let rest = selection.targetCount - 3
        HStack(spacing: 6) {
            SelectedAppsIconRow(selection: selection, limit: 3)
            if rest > 0 { Text("＋\(rest)").font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInkMuted) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selection.hasTargets ? "対象\(selection.targetCount)件" : "対象が選択されていません")
    }
}

/// 「1日の上限」1件ぶんのカード。左に残り時間の円、右にアプリ・決めた上限・曜日を置く。
///
/// 円と残り時間は、`RemainingGaugeListView`（Screen Timeの拡張）がこのカードに重ねて描く。
/// 本体からは残り時間を読めず、拡張はカードの位置を知らないため、高さは`AppLockLayoutMetrics`で固定する。
/// 押す場所は円に重ねない。重なった場所のタップは、どちらに届くかが決まらない（2026-08-13の不具合）
struct UsageLimitCard: View {
    let frame: AppLockFrame
    let delayBreakdown: [DelayBreakdownItem]
    /// 今日の上限。今日が対象の曜日でなければ`nil`
    let todayAllowance: Int?
    let pendingChange: PendingFrameChange?
    /// スクリーンタイムの許可があるか。ないと、拡張は何も描けない
    let isAuthorized: Bool
    let onEdit: () -> Void

    @State private var isShowingCalculation = false
    private var subtractsDelay: Bool { frame.losesTimeToDelay }
    /// きのうの遅れで減った分
    private var reduction: Int { todayAllowance.map { max(0, frame.baseBudgetMinutes - $0) } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "hourglass").font(.system(size: 14)).foregroundStyle(Color.appLeafText).accessibilityHidden(true)
                Text("1日の上限").font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted).lineLimit(1)
                Spacer(minLength: 4)
                if let pendingChange { PendingChangeBadge(change: pendingChange) }
            }
            .frame(height: AppLockLayoutMetrics.headerHeight)
            .padding(.bottom, AppLockLayoutMetrics.headerSpacing)
            HStack(spacing: 20) {
                Group {
                    if isAuthorized {
                        Color.clear
                    } else {
                        Text("停止中").font(.appFont(.body)).foregroundStyle(Color.appDuskText)
                    }
                }
                .frame(width: AppLockLayoutMetrics.ringDiameter)
                VStack(alignment: .leading, spacing: 8) {
                    LockTargets(selection: frame.restrictedSelection)
                    HStack(spacing: 8) {
                        Text(ClockText.length(frame.baseBudgetMinutes)).font(.appFont(.title3).monospacedDigit()).foregroundStyle(Color.appInk)
                        if subtractsDelay, reduction > 0 { LockBadge(text: "−\(reduction)分", color: .appDuskText) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(limitDescription)
                    WeekdayDots(days: frame.activeWeekdays)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: AppLockLayoutMetrics.ringDiameter)
            .padding(.bottom, AppLockLayoutMetrics.ringCaptionSpace + AppLockLayoutMetrics.actionsSpacing)
            HStack {
                if subtractsDelay { action("計算のしかた") { isShowingCalculation = true } }
                Spacer(minLength: 8)
                action("編集", run: onEdit)
            }
            .frame(height: AppLockLayoutMetrics.actionsHeight)
        }
        // 高さを拡張と合わせて固定しているため、文字の拡大に上限を付ける。計算の全部は「計算のしかた」で読める
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(AppLockLayoutMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: AppLockLayoutMetrics.cardHeight)
        .softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
        .sheet(isPresented: $isShowingCalculation) { calculation }
    }

    private var limitDescription: String {
        let base = "1日\(ClockText.length(frame.baseBudgetMinutes))まで"
        guard let todayAllowance else { return base }
        return [base, "今日の上限は\(todayAllowance)分",
                AppLockStatusText.reduction(base: frame.baseBudgetMinutes, allowance: todayAllowance, subtractsDelay: subtractsDelay)]
            .compactMap { $0 }.joined(separator: "、")
    }

    private func action(_ title: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run).buttonStyle(TextButtonStyle())
            .accessibilityLabel("1日の上限、対象\(frame.restrictedSelection.targetCount)件、\(title)")
    }

    private var calculation: some View {
        NavigationStack {
            LimitCalculationView(breakdown: delayBreakdown, missedPenaltyMinutes: frame.missedPenaltyMinutes ?? 0,
                                 baseMinutes: frame.baseBudgetMinutes, todayAllowance: todayAllowance)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { isShowingCalculation = false }.foregroundStyle(Color.appInkMuted)
                    }
                }
        }
    }
}

/// 今日の上限の計算と、前日の遅れの内訳（「計算のしかた」）
private struct LimitCalculationView: View {
    let breakdown: [DelayBreakdownItem]
    let missedPenaltyMinutes: Int
    let baseMinutes: Int
    let todayAllowance: Int?

    private var raisedPenalty: Int? {
        breakdown.first { $0.kind == .missed && $0.delayMinutes > missedPenaltyMinutes }?.delayMinutes
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    if let todayAllowance {
                        Text("今日の上限 \(todayAllowance)分").font(.appFont(.title2, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                        Text(AppLockStatusText.formula(base: baseMinutes, delay: breakdown.reduce(0) { $0 + $1.delayMinutes }, allowance: todayAllowance))
                            .foregroundStyle(Color.appInkMuted)
                    } else {
                        Text("今日は対象の曜日ではありません").foregroundStyle(Color.appInkMuted)
                    }
                    if breakdown.isEmpty { Text("前日に約束の時間はありませんでした").foregroundStyle(Color.appInkMuted) }
                }
                .font(.appFont(.subheadline, weight: .regular))
            }
            .listRowBackground(Color.appCard)
            ForEach(breakdown) { item in
                HStack {
                    Text(item.title).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInk)
                    Spacer()
                    LockBadge(text: item.label, color: item.kind == .delay && item.delayMinutes == 0 ? .appLeafText : .appDuskText)
                }
                .listRowBackground(Color.appCard)
            }
            if let raisedPenalty {
                Text("できなかった予定は、この日の一番大きい遅れ（\(raisedPenalty)分）に合わせています")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("計算のしかた")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 時刻で始まる休み1件ぶんのカードの中身。時間帯・約束・日を選んだ休みで同じ並びにする
struct TimeLockCard<Footer: View>: View {
    let time: String
    let selection: FamilyActivitySelection
    /// 休みの最中か、効いていないときの知らせ
    let notice: String?
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice { FormErrorText(message: notice) }
            // 文字を大きくしたときは、アプリの絵を下の段に置く
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { timeText; Spacer(minLength: 8); LockTargets(selection: selection) }
                VStack(alignment: .leading, spacing: 8) { timeText; LockTargets(selection: selection) }
            }
            footer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
        .contentShape(Rectangle())
    }

    private var timeText: some View {
        HStack(spacing: 8) {
            Image(systemName: "moon").font(.system(size: 20)).foregroundStyle(Color.appLeafText).accessibilityHidden(true)
            Text(time).font(.appFont(.title3).monospacedDigit()).foregroundStyle(Color.appInk)
        }
    }
}

// MARK: - 選択済みアプリのアイコン一覧（2026-08-01新設・同日2回目でアイコンのみに変更）

/// 選択済みアプリ・カテゴリをアイコンのみで横並び表示する。`Label(ApplicationToken)`/
/// `Label(ActivityCategoryToken)`はApple公式APIで、bundle identifier等の文字列は取得できないが
/// アイコン・名前は安全に描画できる（requirements.md FR-22技術前提参照）。
/// `.labelStyle(.iconOnly)`で名前部分を隠す：アイコン付きの名前は1文字に省略されて読みにくく、
/// 件数が多いと縦に潰れて見えたため（2026-08-01・2回目、実機スクリーンショットでの指摘）。
/// 件数が多い場合に備え横スクロールにしている。
struct SelectedAppsIconRow: View {
    let selection: FamilyActivitySelection
    /// 出す数の上限。付けたときは横に送れる形にしない
    var limit: Int?

    var body: some View {
        let maximum = limit ?? .max
        let appTokens = Array(selection.applicationTokens.prefix(maximum))
        let categoryTokens = Array(selection.categoryTokens.prefix(max(0, maximum - appTokens.count)))
        let webDomainTokens = Array(selection.webDomainTokens.prefix(max(0, maximum - appTokens.count - categoryTokens.count)))
        if !selection.hasTargets {
            Text("対象が選択されていません")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appDuskText)
        } else {
            let icons = HStack(spacing: 8) {
                ForEach(appTokens, id: \.self) { token in
                    chip { Label(token) }
                }
                ForEach(categoryTokens, id: \.self) { token in
                    chip { Label(token) }
                }
                ForEach(webDomainTokens, id: \.self) { token in
                    chip { Label(token) }
                }
            }
            if limit == nil {
                ScrollView(.horizontal, showsIndicators: false) { icons }
            } else {
                icons
            }
        }
    }

    private func chip<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .labelStyle(.iconOnly)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.appLeafFaint))
            .clipShape(Circle())
    }
}
