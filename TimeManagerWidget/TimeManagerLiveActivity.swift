import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents

/// Live Activityのロック画面・Dynamic Island UIを定義する（FR-13・FR-18）。
/// `TimeManagerActivityAttributes`は`Models/TimeManagerActivityAttributes.swift`に移動した
/// （2026-07-30：メインアプリの`LiveActivityService`と共有するため）。
///
/// 2026-08-11：iOS17以降限定でスタート/ストップの実施記録操作を追加。ユーザーとの対話（3方向の
/// モックアップ比較）を経て「B. タイマー中心・円環プログレス」案を採用し、全面デザイン刷新した。
/// 「誓」の角印は廃止（円環プログレス自体が主役のため不要と判断）。円環プログレス・残り時間表示は
/// `ProgressView(timerInterval:)`/`Text(timerInterval:)`という公式サポートのライブ更新API
/// （iOS16以降。対応OS16.2の範囲内のため全ユーザーに提供できる）を採用し、アプリのフォアグラウンド
/// 復帰を待たずに端末側だけで正確にカウントダウンする（旧`remainingMinutes: Int`方式は
/// フォアグラウンド復帰時にしか更新されず、表示が古いまま固定される不具合があった。ユーザー指摘で発覚）
struct TimeManagerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimeManagerActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            let range = countdown(context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    liveActivityRing(state: context.state, range: range)
                        .frame(width: 32, height: 32)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // 開始の時刻に、数える相手が「開始まで」から「終わりまで」に変わる。数字だけでは飛んで見える
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(isBeforeStart(context.state, isStale: context.isStale) ? "開始まで" : "残り").font(.appFont(.caption, weight: .regular))
                        Text(timerInterval: range, countsDown: true).font(.appFont(.footnote, weight: .regular).monospacedDigit()).multilineTextAlignment(.trailing)
                    }
                    .foregroundStyle(Color.appInkMuted)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.appFont(.body))
                        .foregroundStyle(Color.appInk)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let pledge = context.state.pledge {
                            Text("「\(pledge)」")
                                .font(.appFont(.caption, weight: .regular))
                                .foregroundStyle(Color.appLeafText)
                        }
                        if #available(iOS 17.0, *) {
                            DynamicIslandRecordSection(attributes: context.attributes, state: context.state)
                        }
                    }
                    .appTextDefaults()
                }
            } compactLeading: {
                liveActivityRing(state: context.state, range: range)
                    .frame(width: 20, height: 20)
            } compactTrailing: {
                Text(timerInterval: range, countsDown: true)
                    .font(.appFont(fixed: 15, weight: .semibold).monospacedDigit())
            } minimal: {
                liveActivityRing(state: context.state, range: range)
                    .frame(width: 20, height: 20)
            }
        }
    }
}

/// 始まる前の表示か。開始の時刻になると`isStale`が立って描き直されるので、そのときは時計を見ずに「過ぎた」とする
private func isBeforeStart(_ state: TimeManagerActivityAttributes.ContentState, isStale: Bool) -> Bool {
    !isStale && state.isBeforeStart(at: Date())
}

/// 数える範囲。始まる前は開始まで、それからは終わりまで
private func countdown(_ state: TimeManagerActivityAttributes.ContentState, isStale: Bool) -> ClosedRange<Date> {
    isBeforeStart(state, isStale: isStale) ? min(Date(), state.scheduledStartAt)...state.scheduledStartAt : state.countdownRange
}

/// 円環プログレス（未着手・記録中）／チェックマーク（記録済み）。Dynamic Islandの目印と、記録済みのロック画面に使う
@ViewBuilder
private func liveActivityRing(state: TimeManagerActivityAttributes.ContentState, range: ClosedRange<Date>) -> some View {
    if state.recordStatus == .done {
        Image(systemName: "checkmark.circle.fill")
            .resizable()
            .foregroundStyle(Color.appLeafText)
    } else {
        ProgressView(
            timerInterval: range,
            countsDown: true
        ) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(Color.appLeaf)
    }
}

/// 開始・ストップの塗りのボタン。赤は遅れたときだけの色なので使わない（詳細設計16-9）
struct RecordButtonLabel: View {
    let title: String
    var isCompact = false

    var body: some View {
        Text(title)
            .font(.appFont(isCompact ? .footnote : .subheadline, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(Color.appButtonText)
            .padding(.horizontal, isCompact ? 12 : 16)
            .frame(minHeight: isCompact ? 28 : 44)
            .background(Color.appButton, in: Capsule())
            .contentShape(Capsule())
    }
}

/// 読む物を決めた約束の「開始」。記録せずにアプリを開き、カメラを出す（FR-30）
struct StartLink: View {
    let scheduleId: String
    let dateKey: String
    var isCompact = false

    var body: some View {
        Link(destination: StartRequest(scheduleId: scheduleId, dateKey: dateKey).url) {
            RecordButtonLabel(title: "開始", isCompact: isCompact)
        }
        .accessibilityLabel("開始。アプリでカメラを開きます")
    }
}

private struct LockScreenView: View {
    let attributes: TimeManagerActivityAttributes
    let state: TimeManagerActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if state.recordStatus == .done {
                    liveActivityRing(state: state, range: state.countdownRange)
                        .frame(width: 44, height: 44)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.title)
                        .font(.appFont(.body, weight: .bold))
                        .foregroundStyle(Color.appInk)
                        .lineLimit(1)
                    primaryContent
                }

                Spacer(minLength: 0)

                if #available(iOS 17.0, *) {
                    actionButton.layoutPriority(1)
                }
            }

            if let pledge = state.pledge {
                Text("「\(pledge)」")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appLeafText)
            }
        }
        .padding()
        .background(Color.appPaper)
        .appTextDefaults()
    }

    /// 計測中は、アプリのパネルと同じく「あと何分か」を主役にする（2026-12-30に本人が選択）。
    /// 終了の時刻を過ぎるとカウントダウンは0:00で止まるので、計測した時間も小さく残す
    @ViewBuilder
    private var primaryContent: some View {
        switch state.recordStatus {
        case .notStarted:
            if isBeforeStart(state, isStale: isStale) {
                // 始まる前：いつ始まるかと、あと何分か。終わりの時刻は出さない（2027-01-01に本人の指摘で変更）
                Text("\(state.scheduledStartAt.formatted(.dateTime.hour().minute()))に開始")
                    .font(.appFont(fixed: 26, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk).lineLimit(1).minimumScaleFactor(0.6)
                timer("あと", countdown(state, isStale: isStale))
            } else {
                // 過ぎた：何分過ぎたかと、終わりまでの残り
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // 終わりの時刻までの範囲にする。長い範囲を渡すと、その分の幅を先に取り、次の言葉との間が空く
                    Text(timerInterval: state.scheduledStartAt...state.scheduledEndAt, countsDown: false)
                        .font(.appFont(fixed: 26, weight: .bold).monospacedDigit())
                        // 時計の字は幅いっぱいに広がるので、次の言葉と離れないように縮める
                        .fixedSize()
                    Text("すぎています").font(.appFont(.subheadline, weight: .bold))
                }
                .foregroundStyle(Color.appDuskText).lineLimit(1).minimumScaleFactor(0.6)
                timer("残り", state.countdownRange)
            }
        case .inProgress:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("あと").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                Text(timerInterval: state.countdownRange, countsDown: true)
                    .font(.appFont(fixed: 34, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.appInk)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack(spacing: 6) {
                Text("\(state.scheduledEndAt.formatted(.dateTime.hour().minute()))まで")
                if let start = state.actualStartAt {
                    Text("計測")
                    Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false).monospacedDigit()
                }
            }
            .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).lineLimit(1)
        case .done:
            if let start = state.actualStartAt, let end = state.actualEndAt {
                HStack(spacing: 6) {
                    Text("実績")
                        .font(.appFont(.caption, weight: .bold))
                        .foregroundStyle(Color.appInkMuted)
                    Text(start.formatted(.dateTime.hour().minute()))
                        .font(.appFont(fixed: 22, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appInkMuted)
                    Text(end.formatted(.dateTime.hour().minute()))
                        .font(.appFont(fixed: 22, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                }
            }
        }
    }

    private func timer(_ label: String, _ range: ClosedRange<Date>) -> some View {
        HStack(spacing: 4) {
            Text(label)
            Text(timerInterval: range, countsDown: true).monospacedDigit()
        }
        .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).lineLimit(1)
    }

    @available(iOS 17.0, *)
    @ViewBuilder
    private var actionButton: some View {
        switch state.recordStatus {
        case .notStarted:
            if state.needsCode == true {
                StartLink(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey)
            } else {
                Button(intent: StartLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                    RecordButtonLabel(title: "開始")
                }
                .buttonStyle(.plain)
            }
        case .inProgress:
            Button(intent: StopLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                RecordButtonLabel(title: "ストップ")
            }
            .buttonStyle(.plain)
        case .done:
            EmptyView()
        }
    }
}

/// Dynamic Island展開時の記録セクション（2026-08-11新設）。幅が狭いため`LockScreenView`より
/// 簡略化した表示にする（進行中の経過時間ライブ表示・ボタンラベルは共通、残り時間の併記は省略。
/// 残り時間は`.trailing`リージョンに常時表示されているため重複させない）
@available(iOS 17.0, *)
private struct DynamicIslandRecordSection: View {
    let attributes: TimeManagerActivityAttributes
    let state: TimeManagerActivityAttributes.ContentState

    var body: some View {
        switch state.recordStatus {
        case .notStarted:
            if state.needsCode == true {
                StartLink(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, isCompact: true)
            } else {
                Button(intent: StartLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                    RecordButtonLabel(title: "開始", isCompact: true)
                }
                .buttonStyle(.plain)
            }
        case .inProgress:
            HStack(spacing: 6) {
                if let start = state.actualStartAt {
                    Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                        .monospacedDigit()
                }
                Button(intent: StopLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                    RecordButtonLabel(title: "ストップ", isCompact: true)
                }
                .buttonStyle(.plain)
            }
            .font(.appFont(.footnote, weight: .bold))
            .foregroundStyle(Color.appInk)
        case .done:
            if let start = state.actualStartAt, let end = state.actualEndAt {
                Text("\(start.formatted(.dateTime.hour().minute())) → \(end.formatted(.dateTime.hour().minute()))")
                    .font(.appFont(.caption, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }
}

@available(iOS 16.2, *)
struct TimeManagerLiveActivity_Previews: PreviewProvider {
    static let attributes = TimeManagerActivityAttributes(
        title: MockData.liveActivityTitle, scheduleId: "sched_preview", dateKey: "2026-08-11"
    )
    static let stateNotStarted = TimeManagerActivityAttributes.ContentState(
        scheduledStartAt: Date(),
        scheduledEndAt: Date().addingTimeInterval(5 * 60),
        pledge: MockData.pledgeGenerationResult,
        recordStatus: .notStarted,
        actualStartAt: nil,
        actualEndAt: nil
    )
    static let stateInProgress = TimeManagerActivityAttributes.ContentState(
        scheduledStartAt: Date().addingTimeInterval(-12 * 60),
        scheduledEndAt: Date().addingTimeInterval(5 * 60),
        pledge: nil,
        recordStatus: .inProgress,
        actualStartAt: Date().addingTimeInterval(-12 * 60),
        actualEndAt: nil
    )
    static let stateDone = TimeManagerActivityAttributes.ContentState(
        scheduledStartAt: Date().addingTimeInterval(-20 * 60),
        scheduledEndAt: Date().addingTimeInterval(-5 * 60),
        pledge: nil,
        recordStatus: .done,
        actualStartAt: Date().addingTimeInterval(-20 * 60),
        actualEndAt: Date().addingTimeInterval(-5 * 60)
    )

    static var previews: some View {
        attributes
            .previewContext(stateNotStarted, viewKind: .content)
            .previewDisplayName("未着手（誓いの言葉あり）")
        attributes
            .previewContext(stateInProgress, viewKind: .content)
            .previewDisplayName("記録中")
        attributes
            .previewContext(stateDone, viewKind: .content)
            .previewDisplayName("記録済み")
    }
}
