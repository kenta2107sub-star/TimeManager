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
                    Text(timerInterval: context.state.scheduledStartAt...context.state.scheduledEndAt, countsDown: true)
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
                }
            } compactLeading: {
                liveActivityRing(state: context.state)
                    .frame(width: 20, height: 20)
            } compactTrailing: {
                Text(timerInterval: context.state.scheduledStartAt...context.state.scheduledEndAt, countsDown: true)
                    .monospacedDigit()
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
///
/// - Parameter showsRemainingLabel: 記録中、リング中央に「残り」＋ライブカウントダウンを
///   2段で表示するか（2026-08-11新設。ユーザー要望で、リング下のキャプション表示から
///   リング中央への表示に変更した）。Dynamic Islandの縮小表示では場所が無いためfalseにする
@ViewBuilder
private func liveActivityRing(
    state: TimeManagerActivityAttributes.ContentState,
    showsRemainingLabel: Bool = false
) -> some View {
    if state.recordStatus == .done {
        Image(systemName: "checkmark.circle.fill")
            .resizable()
            .foregroundStyle(Color.appLeafText)
    } else {
        ProgressView(
            timerInterval: state.scheduledStartAt...state.scheduledEndAt,
            countsDown: true
        ) {
            EmptyView()
        } currentValueLabel: {
            if showsRemainingLabel && state.recordStatus == .inProgress {
                // 2026-08-11修正：分数のみの静的表示を試したが、「Aに戻そう」（ライブ更新優先）との
                // 指示を受けText(timerInterval:)によるMM:SS形式のライブカウントダウンに戻した
                VStack(spacing: 0) {
                    Text("残り")
                        .font(.system(size: 10, weight: .regular, design: .default))
                        .foregroundStyle(Color.appInkMuted)
                    Text(timerInterval: state.scheduledStartAt...state.scheduledEndAt, countsDown: true)
                        .font(.system(size: 12, weight: .bold, design: .default).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            } else {
                EmptyView()
            }
        }
        .progressViewStyle(.circular)
        .tint(state.recordStatus == .inProgress ? Color.appDuskText : Color.appLeaf)
    }
}

private struct LockScreenView: View {
    let attributes: TimeManagerActivityAttributes
    let state: TimeManagerActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                liveActivityRing(state: state, showsRemainingLabel: true)
                    .frame(width: 60, height: 60)

                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.title)
                        .font(.appFont(.body, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    primaryContent
                }

                Spacer(minLength: 0)

                if #available(iOS 17.0, *) {
                    actionButton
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
    }

    /// 状態ごとの主表示。ユーザーの選択どおり「記録中はストップウォッチを主役にする」ため、
    /// `.inProgress`では実際の経過時間（大きく太字）を先に、予定終了までの残り時間は
    /// 小さく併記するにとどめる
    @ViewBuilder
    private var primaryContent: some View {
        switch state.recordStatus {
        case .notStarted:
            // 2026-08-11修正（実機確認後・4回目）：前回追加した`.fixedSize()`が原因で、円環
            // プログレスとこのテキストが重なって表示される不具合が発生した（`.fixedSize()`は
            // 親のレイアウト制約を無視して理想サイズで描画するため、カード幅に収まらない場合に
            // 他要素と衝突しうる）。`.fixedSize()`を削除して通常のレイアウト制約に戻した。
            // あわせて「まだ文字が大きい」との指摘を受け22pt→17ptに縮小した（「実績」側は
            // 指摘が無いため22ptのまま維持）
            HStack(spacing: 4) {
                Text("残り")
                    .font(.system(size: 17, weight: .bold, design: .default))
                    .foregroundStyle(Color.appInkMuted)
                Text(timerInterval: state.scheduledStartAt...state.scheduledEndAt, countsDown: true)
                    .font(.system(size: 17, weight: .bold, design: .default).monospacedDigit())
                    .foregroundStyle(Color.appInk)
            }
        case .inProgress:
            // 2026-08-11修正：「経過中・残り」の併記テキストを削除し、残り時間は円環プログレスの
            // 中央（liveActivityRing側）に移した
            if let start = state.actualStartAt {
                Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                    .font(.appFont(.title, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.appDuskText)
            }
        case .done:
            if let start = state.actualStartAt, let end = state.actualEndAt {
                HStack(spacing: 6) {
                    Text("実績")
                        .font(.appFont(.caption2, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(Color.appInkMuted)
                    Text(start.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 22, weight: .bold, design: .default).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.appInkFaint)
                    Text(end.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 22, weight: .bold, design: .default).monospacedDigit())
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
            Button(intent: StartLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                Text("スタート")
                    .font(.appFont(.footnote, weight: .bold))
            }
            .tint(Color.appLeaf)
        case .inProgress:
            Button(intent: StopLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                Text("ストップ")
                    .font(.appFont(.footnote, weight: .bold))
            }
            .tint(Color.appDuskText)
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
            Button(intent: StartLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                Text("スタート")
                    .font(.appFont(.caption, weight: .bold))
            }
            .tint(Color.appLeaf)
        case .inProgress:
            HStack(spacing: 6) {
                if let start = state.actualStartAt {
                    Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                        .monospacedDigit()
                }
                Button(intent: StopLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey, ownerID: attributes.ownerID)) {
                    Text("ストップ")
                }
                .tint(Color.appDuskText)
            }
            .font(.appFont(.caption, weight: .bold))
            .foregroundStyle(Color.appDuskText)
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
