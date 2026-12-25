import Foundation
import Combine
import FamilyControls
import DeviceActivity
import ManagedSettings

/// FR-22。`AuthorizationCenter`への権限リクエスト、フォアグラウンド復帰時の枠ごとの前日
/// `delayMinutes`合計算出、`DeviceActivityCenter.startMonitoring`/`stopMonitoring`の呼び出し、
/// 枠（`AppLockFrame`）配列・枠ごとの今日の許容時間のApp Group書き出しを担当する（2026-07-29新規）。
/// Firebaseに依存せず（`TimeManagerWidget`・`TimeManagerScreenTimeMonitor`拡張と同じ方針）、
/// 呼び出し元（`RootView`）から`FirestoreService`由来のデータを引数で受け取る。
///
/// 2026-07-30：「今日ぶんの設定は変更不可・編集は翌日から反映」というユーザー要望に対応するため、
/// `settings.active`（今日ロック中の確定設定）と`settings.draft`（編集中の下書き設定）を分離した。
///
/// 2026-08-05：「ロック対象を複数の独立した枠として持てるようにしたい」というユーザー要望に対応する
/// ため、単一の対象アプリ・予算・ペナルティのセットから`AppLockFrame`の配列（最大10件）へ全面改訂。
/// 枠ごとに専用の`DeviceActivityName`・名前付き`ManagedSettingsStore`を割り当て、監視・シールドを
/// 独立させる（同一アプリを複数の枠に重複登録することは呼び出し側＝`AppLockViewModel`が
/// `hasDuplicateTokens(_:excludingFrameId:)`で事前に防ぐ）。
@MainActor
final class ScreenTimeService: ObservableObject {
    static let shared = ScreenTimeService()

    /// FamilyControlsのAuthorizationStatus（.notDetermined/.denied/.approved）
    @Published private(set) var authorizationStatus: AuthorizationStatus = .notDetermined
    /// SCR-12が読み書きする現在の設定値（UserDefaultsとミラーする）
    @Published private(set) var settings: ScreenTimeSettings
    /// SCR-12の各枠カードが表示する前日の「約束の時間」の遅れ内訳（2026-08-05：単一枠から
    /// 辞書に変更）。Firestore由来のデータから導出するmain app専用の値のためApp Group永続化は行わない
    @Published private(set) var yesterdayDelayBreakdownByFrameId: [UUID: [DelayBreakdownItem]] = [:]

    private let deviceActivityCenter = DeviceActivityCenter()
    private var authorizationStatusCancellable: AnyCancellable?

    /// 過去に一度でも「権限をリクエスト」を実行済みかどうか（2026-07-30追加。下記の既知の不具合
    /// 対応でのみ使う。App Groupではなく端末ローカルのUserDefaultsでよい）
    private static let hasRequestedAuthorizationKey = "hasRequestedScreenTimeAuthorization"

    private init() {
        settings = ScreenTimeSettings.loadFromAppGroup() ?? .default
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus

        // 2026-07-30追加：`AuthorizationCenter.shared.authorizationStatus`を一度だけ読む方式では、
        // 「許可済みなのに再起動するとnotDeterminedに戻る」「拒否してもnotDeterminedのまま」という
        // Apple側の既知の不具合（Apple Developer Forums thread #747915「Family Controls:
        // authorizationStatus and requestAuthorization beyond dysfunctional」で複数の開発者が報告・
        // 2025年時点で未修正）に対応できない。`AuthorizationCenter`自体が`@Published var
        // authorizationStatus`を持つObservableObjectであるため、継続的に購読し、フレームワーク側が
        // 後から正しい値を発行した場合に追従できるようにする（フォーラムで報告されている回避策の1つ）
        authorizationStatusCancellable = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.authorizationStatus = status
                if status == .approved { self?.registerTodayIfNeeded() }
            }
    }

    /// SCR-12「権限をリクエスト」タップ時
    func requestAuthorizationIfNeeded() async {
        UserDefaults.standard.set(true, forKey: Self.hasRequestedAuthorizationKey)
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            // 2026-07-30修正：上記の既知の不具合により、成功後も
            // `AuthorizationCenter.shared.authorizationStatus`の再読み込みが`.notDetermined`の
            // ままになることがあるため、成功したという事実そのものを正として`.approved`を直接設定する
            authorizationStatus = .approved
            registerTodayIfNeeded()
        } catch {
            // ユーザーが拒否した場合もここに来る。同じ理由で、例外が投げられた事実を正として
            // `.denied`を直接設定する（`AuthorizationCenter.shared.authorizationStatus`の
            // 再読み込みに頼らない。requirements.mdにエラー表示の定義がないため独自のエラー
            // メッセージは出さない）
            authorizationStatus = .denied
        }
    }

    /// 権限が後から確定したとき、当日の上限を計算済みなら監視を登録する。計算前なら何もしない
    /// （2026-12-26：以前は次の復帰まで前日の設定のままだった）
    private func registerTodayIfNeeded() {
        guard settings.activeDateKey == Date().dateKey else { return }
        Task { await applyTodayAllowances() }
    }

    /// アプリがフォアグラウンド復帰するたび（`RootView.onForegroundActive()`）に呼ぶ
    /// （2026-07-30追加）。上記の既知の不具合により、過去に一度でもリクエスト済みなのに
    /// `authorizationStatus`が`.notDetermined`を示している場合、サイレントに再リクエストして
    /// 自己修復を試みる。初回ユーザーには絶対に自動でシステムダイアログを表示しないよう、
    /// 「過去に一度でもリクエスト済みか」のフラグで確実にガードする
    func refreshAuthorizationStatusIfNeeded() async {
        guard UserDefaults.standard.bool(forKey: Self.hasRequestedAuthorizationKey),
              authorizationStatus == .notDetermined else { return }
        await requestAuthorizationIfNeeded()
    }

    /// 「枠を追加/編集」モーダルの「確定」タップ時（2026-08-05新設）。idが既存のdraft枠と
    /// 一致すれば更新、しなければ新規追加として末尾に追加する。draftのみ更新しUserDefaultsへ
    /// 即書き出す。今日のactive・監視には一切影響しない（2026-07-30の既存方針を踏襲）
    func upsertDraftFrame(_ frame: AppLockFrame) {
        if let index = settings.draft.firstIndex(where: { $0.id == frame.id }) {
            settings.draft[index] = frame
        } else {
            settings.draft.append(frame)
        }
        settings.saveToAppGroup()
    }

    /// 「枠を追加/編集」モーダルの「削除」タップ時（2026-08-05新設）
    func deleteDraftFrame(id: UUID) {
        settings.draft.removeAll { $0.id == id }
        settings.saveToAppGroup()
    }

    /// ERR-17の重複判定（2026-08-05新設）。`FamilyActivityPicker`が返した選択を、編集中の枠
    /// （`excludingFrameId`。新規追加中はnil）以外のdraft枠のトークン集合と突き合わせる。
    /// `FamilyActivityPicker`自体は事前フィルタできないため選択後にこの判定を呼び、trueなら
    /// ERR-17を表示し「確定」ボタンを無効化する（呼び出し元＝`AppLockViewModel`）
    func hasDuplicateTokens(_ selection: FamilyActivitySelection, excludingFrameId: UUID?) -> Bool {
        let otherFrames = settings.draft.filter { $0.id != excludingFrameId }
        let otherApps = otherFrames.reduce(into: Set<ApplicationToken>()) {
            $0.formUnion($1.restrictedSelection.applicationTokens)
        }
        let otherCategories = otherFrames.reduce(into: Set<ActivityCategoryToken>()) {
            $0.formUnion($1.restrictedSelection.categoryTokens)
        }
        return !selection.applicationTokens.isDisjoint(with: otherApps)
            || !selection.categoryTokens.isDisjoint(with: otherCategories)
    }

    /// 前日の「約束の時間」1件ぶんの完了/未完了と実際の遅れ分数（2026-08-07新設）。
    /// `recalculateAndReschedule`が算出し、`computeAllowance(for:)`/`computeDelayBreakdown(for:)`
    /// が枠ごとの計算に再利用する（`missedPenaltyMinutes`は枠固有のため、ここでは未完了時の
    /// 代入値そのものではなく「未完了だった」という事実のみを保持する）
    private struct YesterdayScheduleOutcome {
        var scheduleId: String
        var title: String
        /// 完了時：実際の遅れ分数（0以上）。未完了時：nil（呼び出し側が枠固有のmissedPenaltyMinutesを充てる）
        var completedDelayMinutes: Int?
    }
    /// 直近の`recalculateAndReschedule`で算出した前日の実施結果（2026-08-07新設）。
    /// 新規追加した枠を即座にactiveへ反映する際（`addFrameImmediately`）、RootViewから
    /// Firestoreデータを再度受け取らずに同じ「前日の遅れ」計算を再利用するためのキャッシュ
    private var yesterdayScheduleOutcomes: [YesterdayScheduleOutcome] = []

    /// FR-22 Step4：RootViewのscenePhase復帰時に呼び出す。Step4.0のdraft→active昇格判定 →
    /// 前日の実施結果をキャッシュ → 枠ごとに今日の許容時間・内訳を算出 →
    /// `applyTodayAllowances()`に委譲（2026-08-05：単一セットのループから枠単位のループへ全面改訂。
    /// 2026-08-07：前日データのキャッシュ化・枠ごとの計算を`computeAllowance(for:)`/
    /// `computeDelayBreakdown(for:)`に切り出し、新規追加時の即時反映（`addFrameImmediately`）と
    /// 処理を共通化した）。
    ///
    /// `schedules(on:)`の繰り返しパターン解決ロジックはFirestoreServiceにのみ存在し、
    /// ScreenTimeServiceはFirebase非依存の方針上それを複製しない。そのため呼び出し元
    /// （RootView）が`FirestoreService.shared.schedules(on: 前日)`で前日分をあらかじめ
    /// 絞り込んでから渡す設計とする（2026-07-29、実装時に確定した設計判断）。
    /// - Parameters:
    ///   - yesterdaysProtectedSchedules: 前日に該当する`isProtectedTime`のスケジュール
    ///   - yesterday: 前日の`Date`（`delayMinutes(on:)`に渡し、実際の開始・終了時刻と同じ暦日で
    ///     予定時刻を組み立てるために必要）
    ///   - records: `FirestoreService.records`（全件）
    func recalculateAndReschedule(yesterdaysProtectedSchedules: [Schedule], yesterday: Date, records: [Record], now: Date = Date()) async {
        // 2026-07-30追加：draft→active昇格判定。activeDateKeyが今日と異なる場合（初回起動で
        // nilの場合を含む）、draftをそのままactiveへ昇格する（配列まるごとコピー）。
        // 当日中に何度再計算してもactiveは変化しない
        let todayDateKey = now.dateKey
        if settings.activeDateKey != todayDateKey {
            settings.active = settings.draft
            settings.activeDateKey = todayDateKey
        }

        let yesterdayDateKey = yesterday.dateKey
        yesterdayScheduleOutcomes = yesterdaysProtectedSchedules.compactMap { schedule in
            let record = records.first { $0.scheduleId == schedule.id && $0.date == yesterdayDateKey }
            if record?.status != .done,
               let interval = ScheduleTiming.interval(startDate: yesterday, startTime: schedule.startTime, endTime: schedule.endTime),
               now < interval.end { return nil }
            let minutes = record?.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, on: yesterday)
            return YesterdayScheduleOutcome(scheduleId: schedule.id, title: schedule.title, completedDelayMinutes: minutes)
        }

        var allowances: [FrameAllowance] = []
        var breakdownByFrameId: [UUID: [DelayBreakdownItem]] = [:]
        let todayWeekday = now.weekday
        for frame in settings.active {
            // 2026-08-07追加：前日の遅れ内訳は曜日に関わらず常に算出する（前日の実施結果を示す
            // 情報のため）。今日の許容時間（FrameAllowance）は今日がactiveWeekdaysに含まれる
            // 場合のみ算出する。含まれない場合は追加しない＝applyTodayAllowances()が
            // 監視を開始せずシールドを解除する
            breakdownByFrameId[frame.id] = computeDelayBreakdown(for: frame)
            guard frame.activeWeekdays.contains(todayWeekday) else { continue }
            allowances.append(FrameAllowance(frameId: frame.id, todayAllowanceMinutes: computeAllowance(for: frame)))
        }

        yesterdayDelayBreakdownByFrameId = breakdownByFrameId
        settings.todayAllowanceByFrameId = allowances
        settings.saveToAppGroup()
        await applyTodayAllowances()
    }

    /// 枠1件ぶんの「今日の許容時間」を算出する（2026-08-07新設。`recalculateAndReschedule`の
    /// ループと`addFrameImmediately`の両方から呼ばれる共通ロジック）
    private func computeAllowance(for frame: AppLockFrame) -> Int {
        switch frame.mode {
        case .timeLimitOnly:
            // 前日の遅れは一切参照しない
            return frame.baseBudgetMinutes
        case .timeLimitWithDelay:
            let penalty = frame.missedPenaltyMinutes ?? 0
            let totalDelayMinutes = yesterdayScheduleOutcomes.reduce(0) { sum, outcome in
                // status: doneでない回（未実施）はこの枠自身のmissedPenaltyMinutesを計上する
                sum + (outcome.completedDelayMinutes ?? penalty)
            }
            return max(0, frame.baseBudgetMinutes - totalDelayMinutes)
        }
    }

    /// 枠1件ぶんの「前日の遅れ内訳」を算出する（2026-08-07新設。`timeLimitOnly`の枠には
    /// 内訳がないため空配列を返す）
    private func computeDelayBreakdown(for frame: AppLockFrame) -> [DelayBreakdownItem] {
        guard frame.mode == .timeLimitWithDelay else { return [] }
        let penalty = frame.missedPenaltyMinutes ?? 0
        return yesterdayScheduleOutcomes.map { outcome in
            DelayBreakdownItem(
                scheduleId: outcome.scheduleId,
                title: outcome.title,
                isCompleted: outcome.completedDelayMinutes != nil,
                delayMinutes: outcome.completedDelayMinutes ?? penalty
            )
        }
    }

    /// 枠ごとに算出済みの今日の許容時間に基づき、DeviceActivityCenterへの監視登録を枠ごとに
    /// 一括で行う共通処理（2026-07-29追加。`recalculateAndReschedule`からのみ呼ばれる。
    /// 2026-08-05：単一セットの処理から枠単位ループへ全面改訂。同日内の再登録ガードは
    /// 既存どおり全体で1つのまま維持する）
    ///
    /// 2026-07-31修正：本メソッドはフォアグラウンド復帰のたびに呼ばれるため、ガードなしでは
    /// 同じ日のうちに`startMonitoring`を何度も呼び直すことになっていた。Apple Developer Forums
    /// （thread #710410等）で複数報告されている既知の挙動により、同じアクティビティ名で
    /// `startMonitoring`を再登録するとDeviceActivityの内部しきい値カウンタがリセットされ、
    /// 実際には利用時間を使い切ってもeventDidReachThreshold（シールド適用）が発火しない
    /// 不具合が発生していた。同じ日（activeDateKey）に対しては1回だけ、全枠分をまとめて
    /// 登録するようにする
    private func applyTodayAllowances() async {
        cleanupStaleFrameMonitoring()
        guard authorizationStatus == .approved else { return }
        guard settings.monitoringRegisteredDateKey != settings.activeDateKey else { return }

        for frame in settings.active {
            guard let allowance = settings.todayAllowanceByFrameId.first(where: { $0.frameId == frame.id })?.todayAllowanceMinutes
            else {
                // 2026-08-07追加：今日がactiveWeekdaysに含まれない枠はFrameAllowanceが存在しない
                // （recalculateAndReschedule()参照）。対象アプリなしの枠と同様に扱い、既存の
                // シールドが残っていないか念のため明示的に解除する
                stopMonitoringAndRemoveShield(frameId: frame.id)
                continue
            }
            registerMonitoring(for: frame, todayAllowanceMinutes: allowance)
        }

        settings.monitoringRegisteredDateKey = settings.activeDateKey
        settings.saveToAppGroup()
    }

    /// FR-25の監視と合わせて20件上限を圧迫しないよう、FR-22のactiveから
    /// 削除済みの旧ActivityとStoreだけを停止・解除する。
    private func cleanupStaleFrameMonitoring() {
        let expectedNames = Set(settings.active.map { DeviceActivityName.forFrame($0.id) })
        let staleNames = deviceActivityCenter.activities.filter {
            $0.rawValue.hasPrefix("appLockFrame_") && !expectedNames.contains($0)
        }
        guard !staleNames.isEmpty else { return }

        deviceActivityCenter.stopMonitoring(staleNames)
        for activity in staleNames {
            guard let frameID = activity.frameId else { continue }
            let store = ManagedSettingsStore(named: .forFrame(frameID))
            store.clearAllSettings()
        }
    }

    /// 枠1件ぶんの監視登録（2026-08-07新設。旧`applyTodayAllowances()`内のループ本体を切り出し、
    /// `addFrameImmediately`の即時登録と共通化した）。対象アプリが空の枠は監視せずシールドを解除する
    ///
    /// ⚠️ 2026-08-18修正：ユーザーから「時間制限に達してもシールドがかからない」不具合の報告。
    /// 「新規登録直後は起きないが、既存枠を編集した後（＝翌日0:00の`applyTodayAllowances()`経由の
    /// 再登録を経た後）に起きる」という再現条件から、日をまたぐたびに同じ`DeviceActivityName`
    /// （`frame.id`は編集しても不変）へ`stopMonitoring`を挟まず`startMonitoring`を呼び直している
    /// 点を疑った。2026-07-31修正時点（Apple Developer Forums thread #710410）では「再登録が
    /// しきい値カウンタをリセットする」という報告のみ確認していたが、今回WebSearchで確認したところ
    /// `DeviceActivityMonitor`が再登録や時間経過を経て`eventDidReachThreshold`が発火しなくなる
    /// 「無効化」報告が複数の独立したスレッドで見つかった（thread #801035「DeviceActivityMonitor
    /// will automatically become invalid」、thread #743007「DeviceActivityMonitor unreliable」等）。
    /// 決定的な原因はApple非公開のまま未解決だが、複数の開発者コミュニティ記事が「既存の監視を
    /// `stopMonitoring`で明示的に停止してから`startMonitoring`で登録し直す」方式を採用している
    /// （`stopMonitoring`は監視されていない名前に対しても安全に呼べる）。確実に直る保証はない
    /// （Apple非公開の内部実装に起因するベストエフォートの対応）が、コード上唯一疑わしい導線
    /// （登録済みactivity名への無条件の再`startMonitoring`）のリスクを除去できるため実施する
    private func registerMonitoring(for frame: AppLockFrame, todayAllowanceMinutes: Int) {
        let hasTargets = !frame.restrictedSelection.applicationTokens.isEmpty
            || !frame.restrictedSelection.categoryTokens.isEmpty
        guard hasTargets else {
            stopMonitoringAndRemoveShield(frameId: frame.id)
            return
        }

        // 2026-08-18追加：既存の監視状態と衝突しないよう、再登録前に必ず一度停止する
        deviceActivityCenter.stopMonitoring([.forFrame(frame.id)])

        let activitySchedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )
        let event = DeviceActivityEvent(
            applications: frame.restrictedSelection.applicationTokens,
            categories: frame.restrictedSelection.categoryTokens,
            threshold: DateComponents(minute: todayAllowanceMinutes)
        )
        try? deviceActivityCenter.startMonitoring(
            .forFrame(frame.id),
            during: activitySchedule,
            events: [.budgetExceeded: event]
        )
    }

    /// requirements.md FR-22 Step2.3（2026-08-07改訂）：「枠を追加」モーダルで**新規**の枠を
    /// 確定したときに呼ぶ。既存枠の編集・削除（`upsertDraftFrame`/`deleteDraftFrame`）とは異なり、
    /// `draft.frames`だけでなく`active.frames`にも即座に追加し、その場で今日の許容時間を算出して
    /// 監視登録まで行う（他の既に登録済みの枠には一切影響しない）。制限を**増やすだけ**の操作の
    /// ため、翌日0:00までの反映待ちにしない（既存枠の編集・削除は制限を緩める／外しうるため、
    /// 引き続き`upsertDraftFrame`/`deleteDraftFrame`のみを使いdraftへの反映に留める）。
    /// `applyTodayAllowances()`の全体ガード（`monitoringRegisteredDateKey`）とは独立した経路のため、
    /// 同じ日に他の枠が既に登録済みかどうかに関わらず必ず実行される
    func addFrameImmediately(_ frame: AppLockFrame) {
        settings.draft.append(frame)
        settings.active.append(frame)
        yesterdayDelayBreakdownByFrameId[frame.id] = computeDelayBreakdown(for: frame)

        // 2026-08-07追加：今日がactiveWeekdaysに含まれない場合は許容時間の算出・監視登録を
        // 行わない（新規追加した枠でも、対象外の曜日ならその日は監視しない）
        guard frame.activeWeekdays.contains(Date().weekday) else {
            settings.saveToAppGroup()
            return
        }

        let allowance = computeAllowance(for: frame)
        settings.todayAllowanceByFrameId.append(FrameAllowance(frameId: frame.id, todayAllowanceMinutes: allowance))
        settings.saveToAppGroup()
        guard authorizationStatus == .approved else { return }
        registerMonitoring(for: frame, todayAllowanceMinutes: allowance)
    }

    /// 指定した1枠分の監視停止とシールド解除を必ず同時に行う（architecture.md 2.1で確定した
    /// 既知の不具合対策を枠単位に適用したもの。監視を止めてもシールドは自動解除されないという
    /// Appleフレームワークの仕様のため。2026-08-05：単一メソッドから枠id引数化）
    private func stopMonitoringAndRemoveShield(frameId: UUID) {
        deviceActivityCenter.stopMonitoring([.forFrame(frameId)])
        let store = ManagedSettingsStore(named: .forFrame(frameId))
        store.shield.applications = nil
        store.shield.applicationCategories = nil
    }

    /// active全枠分の監視停止とシールド解除。権限が取り消された場合等に使う
    /// （2026-08-05新設。旧`stopMonitoringAndRemoveShield()`の全枠版）
    func stopMonitoringAndRemoveAllShields() {
        for frame in settings.active {
            stopMonitoringAndRemoveShield(frameId: frame.id)
        }
    }
}

/// 前日の「約束の時間」1件ぶんの遅れ内訳（2026-07-30新設。SCR-12の各枠カードの表示専用）
struct DelayBreakdownItem: Identifiable {
    var id: String { scheduleId }
    var scheduleId: String
    var title: String
    var isCompleted: Bool
    /// 完了時：実際の遅れ分数（0以上）。未完了時：計上されたmissedPenaltyMinutes
    var delayMinutes: Int
}
