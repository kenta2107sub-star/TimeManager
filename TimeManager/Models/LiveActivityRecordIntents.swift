import AppIntents
import ActivityKit
import Foundation

/// FR-13拡張（2026-08-11新設）：Live Activity内のスタート/ストップボタン用`AppIntent`。
/// `Models/`に配置し`TimeManager`（メインアプリ）・`TimeManagerWidget`（拡張）の両ターゲットで
/// 共有する（project.ymlは両ターゲットとも`Models/`フォルダ全体を既に共有済みのため変更不要）。
///
/// ⚠️ Apple Developer Forums #735382で確認済み：`AppIntent.perform()`がWidget Extensionの
/// プロセスで実行された場合、`Activity<Attributes>.activities`が常に空配列を返し、表示中の
/// Live Activityを直接更新できない。同じ`AppIntent`型をメインアプリのターゲットにも含めることで、
/// iOSが`perform()`をメインアプリのプロセスで実行するようにする（これによって
/// `LiveActivityRecordUpdater`が正しく該当のActivityを見つけられる）。
/// 2026-12-26：Appleの資料では、通常の`AppIntent`は拡張のプロセスで動き、Live Activityの操作には
/// `LiveActivityIntent`を使う。準拠先をこちらへ変更した（実機での動作は未確認）。
///
/// FR-20（ウィジェット内実施記録）と同じくiOS17限定（アプリ全体の対応OSは16.2のまま）。
/// Firestoreへは直接書き込まず、`WidgetRecordStore`（`WidgetScheduleEntry.swift`参照）へ
/// 実際にタップされた時刻を即座に保存する。実際のFirestoreへの反映は、メインアプリを次に
/// 開いた時に`WidgetRecordSyncService`が行う（FR-20と共通の同期経路）。
@available(iOS 17.0, *)
struct StartLiveActivityRecordIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "記録を開始"

    @Parameter(title: "scheduleId")
    var scheduleId: String
    @Parameter(title: "dateKey")
    var dateKey: String
    @Parameter(title: "ownerID")
    var ownerID: String?

    init() {}

    init(scheduleId: String, dateKey: String, ownerID: String?) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
        self.ownerID = ownerID
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        guard let ownerID, WidgetRecordActions.start(
            ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now
        ) else { return .result() }
        await WidgetRecordActions.markFollowUpNotificationsRunning(scheduleId: scheduleId, dateKey: dateKey)
        await LiveActivityRecordUpdater.applyStart(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        return .result()
    }
}

@available(iOS 17.0, *)
struct StopLiveActivityRecordIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "記録を終了"

    @Parameter(title: "scheduleId")
    var scheduleId: String
    @Parameter(title: "dateKey")
    var dateKey: String
    @Parameter(title: "ownerID")
    var ownerID: String?

    init() {}

    init(scheduleId: String, dateKey: String, ownerID: String?) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
        self.ownerID = ownerID
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        guard let ownerID, await WidgetRecordActions.stop(
            ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now
        ) else { return .result() }
        await LiveActivityRecordUpdater.applyStop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        return .result()
    }
}

/// 表示中のActivityを直接検索し、タップ直後に見た目を即座に更新する（2026-08-11新設）。
/// Firestoreへの永続化は`WidgetRecordSyncService.reconcilePendingRecords()`が別途行う
enum LiveActivityRecordUpdater {
    static func applyStart(ownerID: String, scheduleId: String, dateKey: String, at date: Date) async {
        guard let activity = matchingActivity(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey) else { return }
        var state = activity.content.state
        state.recordStatus = .inProgress
        state.actualStartAt = date
        state.actualEndAt = nil
        await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: state.relevance(at: date)))
    }

    /// 2026-08-11追加：完了後5分でLive Activityが自動的に消えるようにするため、単なる`update`ではなく
    /// `end(_:dismissalPolicy:)`を呼ぶ（`ActivityUIDismissalPolicy.after(_:)`は「指定日時」と
    /// 「終了から4時間後」のいずれか早い方で消去される公式仕様。Apple Developer Documentationで確認済み）。
    /// ユーザー要望により追加
    static func applyStop(ownerID: String, scheduleId: String, dateKey: String, at date: Date) async {
        guard let activity = matchingActivity(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey) else { return }
        var state = activity.content.state
        state.recordStatus = .done
        state.actualEndAt = date
        await activity.end(
            ActivityContent(state: state, staleDate: nil),
            dismissalPolicy: .after(date.addingTimeInterval(5 * 60))
        )
    }

    // ⚠️ 2026-08-19修正（Phase 7ループ2周目・コードレビュー🟡）：`LiveActivityService.activeActivity(for:)`
    // は「`.ended`のActivityへ`update()`しても表示が反映されない」不具合（2026-08-12発覚）への対応で
    // `.active`状態のみを返すよう改修済みだが、こちらは同じ不具合クラスを再現し得る書き方のまま
    // 残っていた（現状はView側のガードにより実害はないが、再発防止のため揃える）
    private static func matchingActivity(ownerID: String, scheduleId: String, dateKey: String) -> Activity<TimeManagerActivityAttributes>? {
        Activity<TimeManagerActivityAttributes>.activities.first {
            $0.attributes.ownerID == ownerID && $0.attributes.scheduleId == scheduleId && $0.attributes.dateKey == dateKey && $0.activityState.isShown
        }
    }
}

extension ActivityState {
    /// 画面に出ていて、まだ書き換えられるか。開始の時刻を過ぎて「古い」とされた表示（`stale`）も、終わってはいない。
    /// `active`だけを見ると、見失って2枚目を作る
    var isShown: Bool { self == .active || self == .stale }
}
