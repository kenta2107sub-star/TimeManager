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
            LockScreenView(attributes: context.attributes, state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    liveActivityRing(state: context.state)
                        .frame(width: 32, height: 32)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.state.countdownRange, countsDown: true)
                        .font(.appFont(.footnote, weight: .regular).monospacedDigit())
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
                liveActivityRing(state: context.state)
                    .frame(width: 20, height: 20)
            } compactTrailing: {
                Text(timerInterval: context.state.countdownRange, countsDown: true)
                    .font(.appFont(fixed: 15, weight: .semibold).monospacedDigit())
            } minimal: {
                liveActivityRing(state: context.state)
                    .frame(width: 20, height: 20)
            }
        }
    }
}

/// 円環プログレス（未着手・記録中）／チェックマーク（記録済み）。「誓」の角印に代わる新しい主役要素。
/// `ProgressView(timerInterval:countsDown:)`はiOS16以降のAPIのため`@available`ゲート不要
/// （対応OS16.2の範囲内で全ユーザーに提供できる）。
@ViewBuilder
private func liveActivityRing(state: TimeManagerActivityAttributes.ContentState) -> some View {
    if state.recordStatus == .done {
        Image(systemName: "checkmark.circle.fill")
            .resizable()
            .foregroundStyle(Color.appLeafText)
    } else {
        ProgressView(
            timerInterval: state.countdownRange,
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if state.recordStatus != .inProgress {
                    liveActivityRing(state: state)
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
            HStack(spacing: 4) {
                Text("あと")
                    .font(.appFont(fixed: 17, weight: .bold))
                    .foregroundStyle(Color.appInkMuted)
                Text(timerInterval: state.countdownRange, countsDown: true)
                    .font(.appFont(fixed: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.appInk)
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
