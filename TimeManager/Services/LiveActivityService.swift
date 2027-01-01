import Foundation
import ActivityKit

/// `ActivityKit`のLive Activityライフサイクル（開始・更新・終了）を管理する（FR-13。
/// 2026-07-30：コードレビューで未実装（空実装のスタブのまま）が発覚し実装した）。
/// `TimeManagerActivityAttributes`/`ContentState`は`TimeManagerWidget/TimeManagerLiveActivity.swift`に
/// 定義済み（変更不要。detailed_design.md 2-5参照）。
@MainActor
final class LiveActivityService {
    static let shared = LiveActivityService()

    private init() {}

    /// スケジュールごとに起動中のActivityを保持する（FR-13 Step7：同時間帯の複数スケジュールに
    /// 個別対応するため、schedule.idをキーにする）
    private var activities: [String: Activity<TimeManagerActivityAttributes>] = [:]
    private var dismissingActivityIDs: Set<String> = []

    /// 現在の利用者以外の表示を終了する。サインアウトではすべての表示が対象。
    func dismissActivities(except ownerID: String?) {
        let candidates = Array(activities.values) + Activity<TimeManagerActivityAttributes>.activities
        activities = activities.filter { ownerID != nil && $0.value.attributes.ownerID == ownerID }
        for activity in candidates where activity.activityState != .dismissed {
            guard ownerID == nil || activity.attributes.ownerID != ownerID else { continue }
            guard dismissingActivityIDs.insert(activity.id).inserted else { continue }
            Task {
                // 完了済みの表示はOSが取得と再終了を許す場合に限り消せる。
                await activity.end(activity.content, dismissalPolicy: .immediate)
                dismissingActivityIDs.remove(activity.id)
            }
        }
    }

    /// FR-13 Step5
    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    /// FR-13 Step1：isProtectedTime=trueのスケジュールのstartTime到達時に呼び出す。
    /// 2026-08-11追加：既にウィジェット/アプリ側で記録済み・進行中の場合、`currentRecordState(_:_:)`で
    /// その状態を引き継いだうえで開始する。2026-08-11改訂：残り時間は`remainingMinutes: Int`という
    /// 静的なスナップショットではなく、`scheduledStartAt`/`scheduledEndAt`（絶対時刻）を持たせ、
    /// 表示側が`Text(timerInterval:)`/`ProgressView(timerInterval:)`で端末側にライブ更新させる方式に
    /// 変更した（旧方式はアプリのフォアグラウンド復帰時にしか更新されず、その間は数字が固定
    /// されたままになる不具合があった。ユーザー指摘により発覚）
    func start(for schedule: Schedule, ownerID: String, startDate: Date = Date()) async throws {
        guard FirestoreService.shared.activeRecordOwnerID == ownerID else { return }
        guard areActivitiesEnabled else { throw LiveActivityServiceError.activitiesDisabled }
        // ⚠️ 2026-08-11バグ修正：`activities`はこのクラスのインスタンスが生きている間しか
        // 保持されないメモリ上のキャッシュのため、アプリが一度完全終了して再起動すると
        // （iOSによるバックグラウンド終了を含む）空の辞書に戻る。一方でLive Activity自体は
        // アプリのプロセスとは独立してロック画面に表示され続けるため、この辞書だけを見て
        // 「まだ無いから新規作成する」と判断すると、実際には表示中のLive Activityに対して
        // 重複してActivity.requestしてしまい、2つのLive Activityが同時に表示される不具合に
        // なっていた（片方だけがスタート/ストップ操作を反映し、もう片方は古い状態のまま残る。
        // ユーザー報告により発覚）。ActivityKitのプロセスをまたいで共有されるグローバルな一覧
        // （`Activity<Attributes>.activities`）に既存のActivityがないか必ず先に確認し、
        // あればそれを辞書へ復元して再利用する（新規作成しない）。2026-08-12改訂：`.ended`済み
        // （＝一度完了したLive Activity）は再利用対象から除外するよう`activeActivity(for:)`に
        // 変更した（本節末尾の2026-08-12ノート参照）
        let key = schedule.id + "_" + startDate.dateKey
        guard activeActivity(for: schedule.id, ownerID: ownerID, dateKey: startDate.dateKey) == nil else {
            // 既存（ローカルに元々あった、またはグローバルから復元した）Activityがある場合は
            // 新規作成せず、状態だけ最新化する
            await refreshRecordState(for: schedule, ownerID: ownerID, startDate: startDate)
            return
        }
        // 2026-08-12追加：ここに到達した時点で「.activeなActivityは無い」ことは確定しているが、
        // 前回完了時（.ended。5分後の自動消去待ち）のActivityがまだ残っている可能性がある。
        // 新規Activityを作る直前に、それがあれば即座に消去を試みる（「実績の記録し直し」時に
        // 旧・新2枚のLive Activityが並んで見えるのを防ぐ。ユーザー要望）
        await dismissLingeringActivity(for: schedule.id, ownerID: ownerID, dateKey: startDate.dateKey)
        guard FirestoreService.shared.activeRecordOwnerID == ownerID, let interval = ScheduleTiming.interval(startDate: startDate, startTime: schedule.startTime, endTime: schedule.endTime) else { return }
        let dateKey = startDate.dateKey
        let recordState = Self.currentRecordState(ownerID: ownerID, scheduleId: schedule.id, dateKey: dateKey)
        let attributes = TimeManagerActivityAttributes(title: schedule.title, scheduleId: schedule.id, dateKey: dateKey, ownerID: ownerID)
        let state = TimeManagerActivityAttributes.ContentState(
            scheduledStartAt: interval.start,
            scheduledEndAt: interval.end,
            pledge: schedule.pledge,
            recordStatus: recordState.status,
            actualStartAt: recordState.start,
            actualEndAt: recordState.end,
            needsCode: schedule.promiseSupport.code != nil
        )
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: Self.content(state)
            )
            activities[key] = activity
        } catch {
            throw LiveActivityServiceError.requestFailed(error)
        }
    }

    /// 記録状態（`recordStatus`/`actualStartAt`/`actualEndAt`）のみを再取得して反映する
    /// （2026-08-11改訂：残り時間は`Text(timerInterval:)`等により端末側で自動更新されるように
    /// なったため、このメソッドが担う役割ではなくなった。旧`updateRemainingTime`から改名）。
    /// 2026-08-11・2回目改訂：ウィジェット/アプリ側で完了（`.done`）したことをここで初めて検知した
    /// 場合も、`endActivity(_:state:)`で完了5分後の自動消去を設定して終了する（Live Activity自身の
    /// ストップボタン以外の経路で完了した場合も同じ挙動にするため）
    func refreshRecordState(for schedule: Schedule, ownerID: String, now: Date = Date(), startDate: Date? = nil) async {
        // 2026-08-11追加：ローカルの辞書に無くてもActivityKit側には存在する可能性があるため、
        // start(for:)と同じくグローバルな一覧もフォールバックとして確認する。2026-08-12改訂：
        // `activeActivity(for:)`経由にし、`.ended`済みのActivityは対象外にした
        let dateKey = (startDate ?? now).dateKey
        let key = schedule.id + "_" + dateKey
        guard let activity = activeActivity(for: schedule.id, ownerID: ownerID, dateKey: dateKey) else { return }
        let recordState = Self.currentRecordState(ownerID: ownerID, scheduleId: schedule.id, dateKey: activity.attributes.dateKey)
        var state = activity.content.state
        if let interval = ScheduleTiming.interval(startDate: startDate ?? now, startTime: schedule.startTime, endTime: schedule.endTime) {
            state.scheduledStartAt = interval.start
            state.scheduledEndAt = interval.end
        }
        state.pledge = schedule.pledge
        state.recordStatus = recordState.status
        state.actualStartAt = recordState.start
        state.actualEndAt = recordState.end
        state.needsCode = schedule.promiseSupport.code != nil
        if recordState.status == .done {
            await endActivity(activity, state: state)
            if activities[key]?.id == activity.id { activities[key] = nil }
        } else {
            activities[key] = activity
            await activity.update(Self.content(state))
        }
    }

    /// FR-13 Step3：endTime到達時に呼び出す。2026-08-11追加：記録中（`.inProgress`）の間は
    /// 終了させない（ストップボタンを消してしまうと記録を終えられなくなるため。ユーザーが
    /// 実際に「ストップ」をタップして`.done`になるまで表示を継続する）
    func end(for schedule: Schedule, ownerID: String, startDate: Date = Date()) async {
        // 2026-08-11追加：start(for:)/refreshRecordStateと同じく、ローカルの辞書に無くても
        // グローバルな一覧をフォールバックとして確認する。2026-08-12改訂：`activeActivity(for:)`経由にした
        guard let activity = activeActivity(for: schedule.id, ownerID: ownerID, dateKey: startDate.dateKey) else { return }
        let state = activity.content.state
        guard state.recordStatus != .inProgress else { return }
        await endActivity(activity, state: state)
        let key = schedule.id + "_" + startDate.dateKey
        if activities[key]?.id == activity.id { activities[key] = nil }
    }

    /// 2026-08-11新設：記録済み（`.done`）の場合は実際の終了時刻から5分後に自動的に消えるよう
    /// `dismissalPolicy`を設定して終了する（ユーザー要望。`ActivityUIDismissalPolicy.after(_:)`は
    /// 「指定日時」と「終了から4時間後」のいずれか早い方で消去される公式仕様）。それ以外
    /// （未着手のままendTimeに達した場合等）は即座に終了する。`LiveActivityRecordIntents.swift`の
    /// `LiveActivityRecordUpdater.applyStop(_:at:)`にも同じ方針の処理があり、Live Activity自身の
    /// ストップボタンからはそちらが直接呼ばれる（このメソッドはアプリ/ウィジェット側で完了した
    /// ことを`reconcile`が後から検知した場合の経路）
    private func endActivity(_ activity: Activity<TimeManagerActivityAttributes>, state: TimeManagerActivityAttributes.ContentState) async {
        if state.recordStatus == .done, let actualEndAt = state.actualEndAt {
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(actualEndAt.addingTimeInterval(5 * 60)))
        } else {
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
    }

    /// フォアグラウンド復帰のたびに呼び出す追いつき処理（2026-07-30追加。ユーザー承認済み：
    /// プッシュ通知・BGTaskScheduler等のサーバー基盤を持たないため、`startTime`/`endTime`到達の
    /// 正確な検知はアプリが実行中の間しか保証できない。バックグラウンドで見逃した分は次回
    /// フォアグラウンド復帰時にここで開始・更新・終了する）。`protectedSchedulesToday`は
    /// 呼び出し元が`FirestoreService.schedules(on:)`（scheduleExceptions反映済み）で
    /// 絞り込んだ本日の`isProtectedTime`スケジュールを渡す（FR-13 Step6）
    func reconcile(protectedSchedulesToday: [Schedule], now: Date = Date()) async {
        guard let ownerID = FirestoreService.shared.activeRecordOwnerID else { return }
        for schedule in protectedSchedulesToday {
            await syncActivity(for: schedule, ownerID: ownerID, startDate: now, now: now)
        }
    }

    func reconcile(occurrences: [ScheduleOccurrence], now: Date = Date()) async {
        guard let ownerID = FirestoreService.shared.activeRecordOwnerID else { return }
        for occurrence in occurrences where occurrence.schedule.isProtectedTime {
            await syncActivity(for: occurrence.schedule, ownerID: ownerID, startDate: occurrence.date, now: now)
        }
        // 終了後も記録中の回は、表示日の抽出から外れても元の開始日で同期する。
        for activity in Activity<TimeManagerActivityAttributes>.activities
        where activity.attributes.ownerID == ownerID && activity.activityState.isShown {
            guard let origin = Date.mockDateFormatter.date(from: activity.attributes.dateKey) else { continue }
            let schedule = FirestoreService.shared.schedules(on: origin).first { $0.id == activity.attributes.scheduleId }
            let isRunning = Self.currentRecordState(ownerID: ownerID, scheduleId: activity.attributes.scheduleId,
                                                    dateKey: activity.attributes.dateKey).status == .inProgress
            let interval = schedule.flatMap { ScheduleTiming.interval(startDate: origin, startTime: $0.startTime, endTime: $0.endTime) }
            // 予定の削除・「約束の時間」の解除・後ろへの移動・名前の変更で合わなくなった表示は終える。
            // 名前は表示の途中で変えられないため、時間帯の中なら新しい表示を作り直す
            let isObsolete = schedule.map { !$0.isProtectedTime || interval.map { now < Self.shownFrom($0) } != false } ?? true
            if (isObsolete && !isRunning) || schedule == nil || schedule?.title != activity.attributes.title {
                activities[activity.attributes.scheduleId + "_" + activity.attributes.dateKey] = nil
                await activity.end(activity.content, dismissalPolicy: .immediate)
            }
            guard let schedule, !isObsolete || isRunning else { continue }
            await syncActivity(for: schedule, ownerID: ownerID, startDate: origin, now: now)
        }
    }

    /// 2026-08-12新設：HomeView（アプリ内）で記録の開始・終了・キャンセルが行われた直後に
    /// `HomeViewModel`から呼び出す。フォアグラウンド復帰時の`reconcile()`を待たずにLive Activityへ
    /// 即座に反映する（`HomeViewModel`は元々Firestoreへの書き込みのみで、Live Activityへは
    /// 一切通知していなかった。特に「実績を記録し直す」操作〔`startRecord`の再利用〕では、既に
    /// `.done`で終了済みのLive Activityが次のフォアグラウンド復帰まで古いまま残ってしまい、
    /// さらに`.ended`のActivityへの`update()`は反映されない〔本節末尾ノート参照〕ため、
    /// 単に次回のreconcile任せにするだけでは解決しない不具合だった。ユーザー報告により発覚）
    func syncAfterRecordChange(for schedule: Schedule, ownerID: String, now: Date = Date(), startDate: Date? = nil) async {
        guard schedule.isProtectedTime else {
            // 計測中に「約束の時間」を外した回：新しい表示は作らず、残っている表示だけを合わせる
            await refreshRecordState(for: schedule, ownerID: ownerID, now: now, startDate: startDate)
            return
        }
        await syncActivity(for: schedule, ownerID: ownerID, startDate: startDate ?? now, now: now)
    }

    private static func content(_ state: TimeManagerActivityAttributes.ContentState, now: Date = Date()) -> ActivityContent<TimeManagerActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.staleDate(at: now), relevanceScore: state.relevance(at: now))
    }

    /// 出し始める時刻。開始の少し前から、いつ始まるかを見せる
    private static func shownFrom(_ interval: DateInterval) -> Date { interval.start.addingTimeInterval(-TimeManagerActivityAttributes.leadTime) }

    private func syncActivity(for schedule: Schedule, ownerID: String, startDate: Date, now: Date) async {
        guard FirestoreService.shared.activeRecordOwnerID == ownerID, let interval = ScheduleTiming.interval(startDate: startDate, startTime: schedule.startTime, endTime: schedule.endTime) else { return }
        // 早めに始めた回は、出し始める時刻の前でも出す。ロック画面からストップできるように
        let isRunning = Self.currentRecordState(ownerID: ownerID, scheduleId: schedule.id, dateKey: startDate.dateKey).status == .inProgress
        if (isRunning || now >= Self.shownFrom(interval)) && now < interval.end {
            if activeActivity(for: schedule.id, ownerID: ownerID, dateKey: startDate.dateKey) == nil {
                // 完了済みの回の表示は、終了5分後に消える既存の1枚だけにする（FR-13 Step7）。
                guard Self.currentRecordState(ownerID: ownerID, scheduleId: schedule.id, dateKey: startDate.dateKey).status != .done else { return }
                try? await self.start(for: schedule, ownerID: ownerID, startDate: startDate)
            } else {
                await refreshRecordState(for: schedule, ownerID: ownerID, now: now, startDate: startDate)
            }
        } else {
            // 終わりを過ぎた回と、早めに始めて、出し始める時刻の前に止めた（取り消した）回
            await refreshRecordState(for: schedule, ownerID: ownerID, now: now, startDate: startDate)
            await self.end(for: schedule, ownerID: ownerID, startDate: startDate)
        }
    }

    /// 2026-08-12新設：状態が`.active`のActivityのみを「再利用可能な既存Activity」とみなして返す。
    /// WebSearchでApple公式ドキュメント・Developer Forumsを確認したところ、一度`.end()`した
    /// Activityは`.ended`状態になり、それ以降`.update()`を呼んでも表示内容は変わらない
    /// （ended状態からのcontentの巻き戻し・復活は不可能で、再開するには`Activity.request()`で
    /// 新規作成するしかない）。以前の実装は`.ended`かどうかを見ずにscheduleId一致だけで
    /// 「既存Activityあり」と判断していたため、①ローカル辞書に前回完了時の`.ended`済み参照が
    /// 残ったまま（`LiveActivityRecordIntents.applyStop`はActivityKitのグローバル一覧を直接
    /// 操作するため、このクラスのローカル辞書は同期されない）、②グローバル一覧にも`.ended`だが
    /// 未消去（5分後dismissalより前）のActivityが残っている、のいずれかに該当すると、
    /// 完了後に「実績を記録し直す」操作をしても新規Activityが作られず、Live Activityが
    /// 更新されないまま取り残される不具合になっていた（ユーザー報告により発覚）。
    /// ローカル辞書に`.active`でない参照が残っていた場合はここで取り除く（副作用）
    private func activeActivity(for scheduleId: String, ownerID: String, dateKey: String) -> Activity<TimeManagerActivityAttributes>? {
        guard FirestoreService.shared.activeRecordOwnerID == ownerID else { return nil }
        let key = scheduleId + "_" + dateKey
        if let cached = activities[key] {
            if cached.attributes.ownerID == ownerID && cached.activityState.isShown {
                return cached
            }
            activities[key] = nil
        }
        guard let found = Activity<TimeManagerActivityAttributes>.activities.first(where: {
            $0.attributes.ownerID == ownerID && $0.attributes.scheduleId == scheduleId &&
                $0.attributes.dateKey == dateKey && $0.activityState.isShown && !dismissingActivityIDs.contains($0.id)
        }) else { return nil }
        activities[key] = found
        return found
    }

    /// 2026-08-11新設：指定スケジュールの「現在の記録状態」を判定する。`WidgetRecordStore`
    /// （FR-20と共有。ウィジェット/Live Activity内操作で未同期の分）を`FirestoreService.shared.records`
    /// より優先する（タップ直後の見た目を優先し、フォアグラウンド復帰での同期完了を待たない）
    private static func currentRecordState(ownerID: String, scheduleId: String, dateKey: String) -> (status: RecordStatus, start: Date?, end: Date?) {
        if let pending = WidgetRecordStore.shared.pendingRecord(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey) {
            return (pending.actualEndAt == nil ? .inProgress : .done, pending.actualStartAt, pending.actualEndAt)
        }
        if let record = FirestoreService.shared.record(scheduleId: scheduleId, date: dateKey) {
            return (record.status, record.actualStartAt, record.actualEndAt)
        }
        return (.notStarted, nil, nil)
    }

    /// ⚠️ 2026-08-12新設：`start(for:)`が新規Activityを作る直前に、同じscheduleIdの残存Activity
    /// （`.active`でないことは呼び出し元で確認済み＝前回完了時の`.ended`。5分後の自動消去待ち）が
    /// あれば即座に消去を試みる。WebSearchでApple公式ドキュメント・Developer Forumsを確認したが
    /// 「既にendしたActivityへ再度end()を呼んだ場合の挙動」は明確に文書化されておらず、確実に
    /// 効くという保証はない（`end`は非throwingのため、効かなかった場合もクラッシュ・エラーには
    /// ならず、単に元々の5分後の自動消去がそのまま働く）。効果は実機での確認が必要
    private func dismissLingeringActivity(for scheduleId: String, ownerID: String, dateKey: String) async {
        guard let lingering = Activity<TimeManagerActivityAttributes>.activities.first(where: {
            $0.attributes.ownerID == ownerID && $0.attributes.scheduleId == scheduleId &&
                $0.attributes.dateKey == dateKey && !dismissingActivityIDs.contains($0.id)
        }) else { return }
        await lingering.end(ActivityContent(state: lingering.content.state, staleDate: nil), dismissalPolicy: .immediate)
    }

}

enum LiveActivityServiceError: Error {
    /// 呼び出し元はこれを無視してよい（エラー表示なし。FR-13 Step5）
    case activitiesDisabled
    case requestFailed(Error)
}
