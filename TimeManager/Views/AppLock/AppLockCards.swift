import FamilyControls
import ManagedSettings
import SwiftUI

// アプリ休みの画面に並べる部品（基本設計12-1「アプリ休み」）

extension ScheduledLockDateRange {
    /// 端末が12時間表示でも午前と午後を取り違えないよう、24時間で書く
    var displayText: String { "\(Self.day(start)) \(Self.time(start)) → \(Self.day(end)) \(Self.time(end))" }
    /// 一覧に出す時刻と日付。何日も続くときは、日付を「1/2〜1/4」にする
    var timeText: String { "\(Self.time(start))–\(Self.time(end))" }
    var dayText: String {
        let nights = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start), to: Calendar.current.startOfDay(for: end)).day ?? 0
        return nights > 1 || (nights == 1 && Self.minute(start) <= Self.minute(end)) ? "\(Self.day(start))〜\(Self.day(end))" : Self.day(start)
    }

    private static func minute(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    private static func time(_ date: Date) -> String { ClockText.text(minute(date)) }
    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }
}

struct LockBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(.appFont(.caption, weight: .bold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3).background(color.opacity(0.15), in: Capsule())
    }
}

/// 明日からの変更があることの札
struct PendingChangeBadge: View {
    let change: PendingFrameChange

    // 補足の1行に収まるよう、短い言葉にする
    var body: some View {
        LockBadge(text: change == .pendingDeletion ? "今日まで" : "明日〜", color: .appInkMuted)
            .accessibilityLabel(change == .pendingDeletion ? "明日から削除" : "明日から変更")
    }
}

/// 選んだアプリの絵を3つまでと、残りの数
struct LockTargets: View {
    let selection: FamilyActivitySelection

    var body: some View {
        let rest = selection.targetCount - 3
        HStack(spacing: 6) {
            SelectedAppsIconRow(selection: selection, limit: 3)
            if rest > 0 { Text("+\(rest)").font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInkMuted) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selection.hasTargets ? "対象\(selection.targetCount)件" : "対象が選択されていません")
    }
}

// MARK: - 一番上の、休み中のアプリ

/// 休み中のアプリの絵と、次に使える時刻だけを並べる。理由は書かない（2027-01-01に本人の指摘で変更）
struct RestingCard: View {
    let entries: [LockRelease.Entry<LockTarget>]
    let now: Date
    /// 絵が何段にもならないようにする
    private static let shown = 10
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 62

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("休み中", systemImage: AppSymbol.rest).font(.appFont(.body))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 8, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(entries.prefix(Self.shown), id: \.target) { entry in
                    let text = LockRelease.text(entry.until, now: now)
                    VStack(spacing: 2) {
                        LockTargetIcon(target: entry.target).padding(.bottom, 4)
                        Text(text.time).font(.appFont(.subheadline).monospacedDigit())
                        if let day = text.day { Text(day).font(.appFont(.caption)) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    // アプリの名前は、絵の側が読み上げる
                    .accessibilityElement(children: .combine)
                }
            }
            if entries.count > Self.shown { Text("ほか\(entries.count - Self.shown)件").font(.appFont(.footnote)) }
        }
        .foregroundStyle(Color.appButtonText)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appNightText, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
    }
}

/// 休みの対象1つの絵
struct LockTargetIcon: View {
    let target: LockTarget
    var size: CGFloat = 46

    var body: some View {
        Group {
            switch target {
            case .app(let token): Label(token)
            case .category(let token): Label(token)
            case .website(let token): Label(token)
            }
        }
        // 絵の大きさは決まっているので、枠に合わせて伸び縮みさせる
        .labelStyle(.iconOnly).scaleEffect(size / 33)
        .frame(width: size, height: size)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

// MARK: - 2つの一覧で同じ形の行

/// 左にアプリの絵、右に大きい数字と補足、下に棒。「時間の上限」では、数字と棒を拡張が重ねて描く
struct LockRow<Figure: View, Caption: View>: View {
    let selection: FamilyActivitySelection
    /// 今日は動かないか、もう終わったもの
    let isDimmed: Bool
    /// `nil`なら、拡張が描く場所を空けておく
    let bar: LockProgressBar?
    @ViewBuilder let figure: () -> Figure
    @ViewBuilder let caption: () -> Caption
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // 拡張が重ねて描く行は高さを変えられないので、文字の拡大を途中で止める。それ以外は、縦に並べて全部を見せる
        if bar != nil, dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                LockTargets(selection: selection)
                figure().fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6, content: caption).font(.appFont(.footnote, weight: .regular))
                bar
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LockRowCard(isDimmed: isDimmed))
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    LockTargets(selection: selection).layoutPriority(1)
                    VStack(alignment: .trailing, spacing: 0) {
                        figure().lineLimit(1).minimumScaleFactor(0.5).frame(height: AppLockLayoutMetrics.figureHeight)
                        HStack(spacing: 6, content: caption).font(.appFont(.footnote, weight: .regular))
                            .lineLimit(1).minimumScaleFactor(0.7).frame(height: AppLockLayoutMetrics.captionHeight)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Spacer(minLength: 0)
                bar
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(height: AppLockLayoutMetrics.cardHeight - AppLockLayoutMetrics.verticalPadding * 2, alignment: .top)
            .modifier(LockRowCard(isDimmed: isDimmed))
        }
    }
}

private struct LockRowCard: ViewModifier {
    let isDimmed: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.appInkMuted)
            .opacity(isDimmed ? 0.5 : 1)
            .padding(.horizontal, AppLockLayoutMetrics.horizontalPadding).padding(.vertical, AppLockLayoutMetrics.verticalPadding)
            .softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
            .contentShape(Rectangle())
    }
}

/// 「時間の上限」の1行。残り時間と棒は`RemainingGaugeListView`（Screen Timeの拡張）が描く
struct UsageLimitRow: View {
    let frame: AppLockFrame
    /// 今日の上限。今日が対象の曜日でなければ`nil`
    let todayAllowance: Int?
    let pendingChange: PendingFrameChange?
    /// スクリーンタイムの許可があるか。ないと、拡張は何も描けない
    let isAuthorized: Bool
    let isToday: Bool

    /// きのうの遅れで減った分
    private var reduction: Int { frame.losesTimeToDelay ? todayAllowance.map { max(0, frame.baseBudgetMinutes - $0) } ?? 0 : 0 }

    var body: some View {
        LockRow(selection: frame.restrictedSelection, isDimmed: !isToday, bar: isAuthorized ? nil : LockProgressBar(fraction: 0, isResting: false)) {
            if isAuthorized { Color.clear } else { Text("停止中").font(.appFont(.title3)).foregroundStyle(Color.appDuskText) }
        } caption: {
            if let pendingChange { PendingChangeBadge(change: pendingChange) }
            if reduction > 0 { LockBadge(text: "−\(reduction)分", color: .appDuskText) }
            if frame.activeWeekdays.count < Weekday.allCases.count { Text(AppLockStatusText.weekdays(frame.activeWeekdays)) }
            Text("/ \(ClockText.length(frame.baseBudgetMinutes))").layoutPriority(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .accessibilityHint("編集の画面を開きます")
        .accessibilityAddTraits(.isButton)
    }

    private var description: String {
        var parts = ["対象\(frame.restrictedSelection.targetCount)件", "1日\(ClockText.length(frame.baseBudgetMinutes))まで", AppLockStatusText.weekdays(frame.activeWeekdays)]
        if let todayAllowance {
            parts.append("今日の上限は\(todayAllowance)分")
            if let text = AppLockStatusText.reduction(base: frame.baseBudgetMinutes, allowance: todayAllowance, subtractsDelay: frame.losesTimeToDelay) { parts.append(text) }
        }
        if let pendingChange { parts.append(pendingChange == .pendingDeletion ? "明日から削除" : "明日から変更") }
        if !isAuthorized { parts.append("停止中") }
        return parts.joined(separator: "、")
    }
}

/// 今日の上限の計算と、前日の遅れの内訳（「計算のしかた」）
struct LimitCalculationView: View {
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
