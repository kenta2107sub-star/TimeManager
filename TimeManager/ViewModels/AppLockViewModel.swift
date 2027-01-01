import Foundation
import Combine
import FamilyControls
import ManagedSettings  // `ApplicationToken`などの型名を書くために要る

/// 枠カードに翌日反映待ちバッジを表示するための種別（2026-08-07新設）。
/// `AppLockViewModel.pendingChange(for:)`が算出し、`PendingChangeBadge`が表示に使う
enum PendingFrameChange: Equatable {
    /// draft側の内容がactiveと異なる（編集済み・翌日反映予定）
    case edited
    /// draft側にこの枠が存在しない（削除済み・翌日削除予定）
    case pendingDeletion
}

/// 休みの対象1つ。名前は読めないが、絵は`Label`で描ける
enum LockTarget: Hashable {
    case app(ApplicationToken), category(ActivityCategoryToken), website(WebDomainToken)
}

extension FamilyActivitySelection {
    var targets: Set<LockTarget> {
        Set(applicationTokens.map(LockTarget.app) + categoryTokens.map(LockTarget.category) + webDomainTokens.map(LockTarget.website))
    }
    /// 描き直しても入れ替わらない順
    var sortedTargets: [LockTarget] { targets.sorted { $0.hashValue < $1.hashValue } }
}

/// FR-22。SCR-12（アプリロック画面）専用ViewModel。`ScreenTimeService.shared`をラップし、
/// `AppLockView`をイベントハンドラだけの薄いViewに保つ（2026-07-29新規）。
///
/// 2026-08-05：「ロック対象を複数の独立した枠として持てるようにしたい」というユーザー要望に対応する
/// ため、単一の`restrictedSelection`/`baseBudgetMinutes`/`missedPenaltyMinutes`を編集するAPIから、
/// 「枠を追加/編集」モーダル（`UsageLimitEditSheet`）用の枠単位API
/// （`beginAddingFrame`/`beginEditing`/`confirmEditingFrame`/`deleteEditingFrame`）に
/// 置き換えた。②設定ブロック（単一の要約）は①のカード一覧＋カードタップでの編集に置き換わる
/// （basic_design.md SCR-12参照）。
@MainActor
final class AppLockViewModel: ObservableObject {
    /// 画面の一番上に出す、いまの状態
    enum Status: Equatable {
        case available
        case locked
        /// 許可がオフか、監視が外れて効かない休みがある
        case stopped
    }

    private let screenTimeService: ScreenTimeService
    private let scheduledLockService: ScheduledLockService
    private let promiseLockService: PromiseLockService
    private let monitoringStore: AppLockMonitoringStore
    /// 「時間の上限」の行の順番。残り時間の拡張も、保存した同じ順番を読む
    @Published private(set) var limitOrder: [UUID]

    init(
        screenTimeService: ScreenTimeService = .shared,
        scheduledLockService: ScheduledLockService = .shared,
        promiseLockService: PromiseLockService = .shared,
        monitoringStore: AppLockMonitoringStore = AppLockMonitoringStore()
    ) {
        self.screenTimeService = screenTimeService
        self.scheduledLockService = scheduledLockService
        self.promiseLockService = promiseLockService
        self.monitoringStore = monitoringStore
        limitOrder = monitoringStore.displayOrder
        promiseLockService.$entries.assign(to: &$promiseLocks)
        screenTimeService.$authorizationStatus.assign(to: &$authorizationStatus)
        screenTimeService.$settings.assign(to: &$settings)
        screenTimeService.$yesterdayDelayBreakdownByFrameId.assign(to: &$yesterdayDelayBreakdownByFrameId)
        screenTimeService.$registrationErrors.assign(to: &$usageLimitErrors)
        scheduledLockService.$settings.assign(to: &$scheduledLockSettings)
        scheduledLockService.$registrationError.assign(to: &$scheduledLockRegistrationError)
        scheduledLockService.$validationError.assign(to: &$scheduledLockValidationError)
    }

    @Published private(set) var authorizationStatus: AuthorizationStatus = .notDetermined
    @Published private(set) var settings: ScreenTimeSettings = .default
    /// SCR-12の各枠カードが表示する前日の遅れ内訳（2026-08-05：単一配列から辞書に変更）
    @Published private(set) var yesterdayDelayBreakdownByFrameId: [UUID: [DelayBreakdownItem]] = [:]
    /// 監視を登録できず、ロックされない利用上限の枠
    @Published private(set) var usageLimitErrors: [UUID: ScheduledLockRegistrationError] = [:]
    @Published private(set) var scheduledLockSettings: ScheduledLockSettings = .default
    /// 約束から作ったアプリ休み（FR-31）。時刻は予定に合わせて動くので、ここからは変えられない
    @Published private(set) var promiseLocks: [PromiseLockService.Entry] = []
    @Published var scheduledLockEditingFrame: ScheduledLockFrame?
    @Published var isScheduledLockEditorPresented = false
    @Published var isScheduledLockPickerPresented = false
    /// 曜日を1つも選ばない新しい時間帯で、休みを始める日と、延ばす日数
    @Published var reservationDay = Date()
    @Published private(set) var reservationExtraDays = 0
    @Published private(set) var scheduledLockRegistrationError: ScheduledLockRegistrationError?
    @Published private(set) var scheduledLockValidationError: ScheduledLockValidationError?
    /// 「枠を追加/編集」モーダルの表示制御・編集対象。nilなら非表示（2026-08-05新設）
    @Published var editingFrame: AppLockFrame?
    /// FamilyActivityPickerの表示制御（SwiftUIの`.familyActivityPicker(isPresented:selection:)`に渡す）
    @Published var isPickerPresented = false
    /// ERR-17：ピッカーが返した選択が他の枠と重複していた場合にtrue（2026-08-05新設）
    @Published private(set) var hasDuplicateSelectionError = false

    var isAuthorized: Bool { authorizationStatus == .approved }
    var isDenied: Bool { authorizationStatus == .denied }

    /// ①今日の状態ブロック：今日ロック中の枠一覧（2026-08-05：単一設定の参照から配列に変更）
    var activeFrames: [AppLockFrame] { settings.active }
    /// 枠一覧・枠追加モーダルが参照する編集中の枠一覧
    var draftFrames: [AppLockFrame] { settings.draft }
    /// 「＋ 枠を追加」ボタンの表示可否（ERR-18：10件到達で非表示。2026-08-05新設）
    /// 削除待ちの枠も今日は監視を使うため、今日有効な枠と編集中の枠の両方で数える
    var canAddFrame: Bool { max(settings.active.count, settings.draft.count) < 10 }
    var scheduledLockActiveFrames: [ScheduledLockFrame] { scheduledLockSettings.active }
    var scheduledLockDraftFrames: [ScheduledLockFrame] { scheduledLockSettings.draft }
    var nextScheduledLockReservationEnd: Date? {
        (scheduledLockActiveFrames + scheduledLockDraftFrames).compactMap { $0.dateRange?.end }.min()
    }
    var canAddScheduledLockFrame: Bool {
        scheduledLockSettings.active.count < ScheduledLockFrame.maximumCount
            && scheduledLockSettings.draft.count < ScheduledLockFrame.maximumCount
    }
    var canConfirmScheduledLockFrame: Bool { scheduledLockEditingFrame != nil && scheduledLockInputError == nil }

    var isNewScheduledLockFrame: Bool {
        guard let frame = scheduledLockEditingFrame else { return true }
        return !(scheduledLockActiveFrames + scheduledLockDraftFrames).contains { $0.id == frame.id }
    }
    /// 曜日を1つも選ばない新しい時間帯は、日を選ぶ1回だけの休みにする。今ある枠は、曜日が要る
    var isReservation: Bool { isNewScheduledLockFrame && scheduledLockEditingFrame?.activeWeekdays.isEmpty == true }
    var reservationInterval: DateInterval? { reservationInterval(addingDays: reservationExtraDays) }

    private func reservationInterval(addingDays days: Int) -> DateInterval? {
        scheduledLockEditingFrame.flatMap { LockDay.interval(start: $0.startTime, end: $0.endTime, on: reservationDay, addingDays: days) }
    }

    /// 終わりの日を1日ずつ動かせるか。1週間まで
    func canMoveReservationEnd(by days: Int) -> Bool {
        let value = reservationExtraDays + days
        guard value >= 0, let interval = reservationInterval(addingDays: value) else { return false }
        return days < 0 || ScheduledLockDateRange(start: interval.start, end: interval.end).hasValidDuration
    }

    func moveReservationEnd(by days: Int) {
        if canMoveReservationEnd(by: days) { reservationExtraDays += days }
    }

    /// 保存する形。日を選んだ休みには、始まりと終わりの日時を入れる
    var scheduledLockFrameToSave: ScheduledLockFrame? {
        guard var frame = scheduledLockEditingFrame else { return nil }
        if isReservation, let interval = reservationInterval {
            frame.activeWeekdays = Set(Weekday.allCases)
            frame.dateRange = ScheduledLockDateRange(start: interval.start, end: interval.end)
        }
        return frame
    }

    /// 直す所のすぐ下に出す、いまの入力の誤り
    var scheduledLockInputError: ScheduledLockValidationError? {
        guard let frame = scheduledLockFrameToSave else { return nil }
        return frame.validationError ?? frame.dateRange?.inputError(at: Date())
    }

    /// この枠カードに翌日反映待ちの変更があるかどうか（2026-08-07新設）。draft側の同idの枠と
    /// 比較する：draftに存在しなければ削除待ち、内容が異なれば編集待ち。カードに表示するバッジ
    /// （「翌日反映予定」／「翌日削除予定」）の判定に使う
    func pendingChange(for activeFrame: AppLockFrame) -> PendingFrameChange? {
        guard let draftFrame = draftFrames.first(where: { $0.id == activeFrame.id }) else {
            return .pendingDeletion
        }
        return draftFrame == activeFrame ? nil : .edited
    }
    /// モーダルの「確定」ボタンの活性化条件（2026-08-05新設）。ERR-15（対象アプリ未選択）・
    /// ERR-17（重複）・ERR-19（対象曜日未選択。2026-08-07追加）のいずれにも該当しない場合のみtrue
    var canConfirmEditingFrame: Bool {
        guard let frame = editingFrame else { return false }
        return frame.restrictedSelection.hasTargets && !frame.activeWeekdays.isEmpty && !hasDuplicateSelectionError
    }

    /// この枠が今日ロック対象の曜日かどうか（2026-08-07新設）。`Date.weekday`
    /// （`Date+TimeManager.swift`拡張）が`frame.activeWeekdays`に含まれるかで判定する
    func isActiveToday(_ frame: AppLockFrame) -> Bool {
        frame.activeWeekdays.contains(Date().weekday)
    }

    /// 「いまのロック」の1行
    struct NowLock: Identifiable {
        let id: UUID
        let selection: FamilyActivitySelection
        let text: String
        let isLocked: Bool
        /// 監視が外れていて、時刻になっても効かない
        var isBroken = false
        /// 日付が変わった直後で、今日の上限がまだ決まっていない
        var isChecking = false
        var needsAttention: Bool { isLocked || isBroken }
    }

    /// 効いていないもの、ロック中、その他の順。1件しか出さない所で、効いていない知らせが隠れないようにする
    static func ordered(_ locks: [NowLock]) -> [NowLock] {
        locks.filter(\.isBroken) + locks.filter { $0.isLocked && !$0.isBroken } + locks.filter { !$0.needsAttention }
    }

    /// いまの状態と、止まっている理由。効いていない休みを、休み中より先に知らせる。休み中のアプリは`resting`で別に並べる
    static func status(_ locks: [NowLock]) -> (status: Status, reason: String?) {
        let broken = locks.filter(\.isBroken)
        if let first = broken.first { return (.stopped, first.text + (broken.count > 1 ? "（ほか\(broken.count - 1)件）" : "")) }
        return locks.contains(where: \.isLocked) ? (.locked, nil) : (.available, locks.first(where: \.isChecking)?.text)
    }

    // MARK: - 一番上の、休み中のアプリ

    /// 休み中のアプリと、次に使える時刻。監視が外れていて効かない休みは入れない
    func resting(at now: Date) -> [LockRelease.Entry<LockTarget>] {
        guard isAuthorized else { return [] }
        let limits = activeFrames.filter { isUsedUp($0, at: now) }.map { frame -> LockRelease.Span<LockTarget> in
            // 明日からは、直した後の内容で決まる。0分にした曜日は、次の日も使えない
            let later = draftFrames.first { $0.id == frame.id }
            return LockRelease.Span(targets: frame.restrictedSelection.targets,
                                    interval: LockRelease.usedUp(at: now, closedDays: later?.baseBudgetMinutes == 0 ? later?.activeWeekdays ?? [] : []))
        }
        let frames = scheduledLockActiveFrames.filter { scheduledLockService.isRegistered($0) }.flatMap { frame in
            Self.intervals(frame, around: now).map { LockRelease.Span(targets: frame.restrictedSelection.targets, interval: $0) }
        }
        let promises = promiseLocks.filter { $0.problem == nil }.flatMap { entry in
            Self.days(entry.group, around: now).compactMap { day -> LockRelease.Span<LockTarget>? in
                // アプリの選び直しは明日から効くことがあるので、日ごとに読む
                guard let interval = entry.group.interval(on: day),
                      let selection = promiseLockService.selection(for: entry.group.scheduleID, on: day) else { return nil }
                return LockRelease.Span(targets: selection.targets, interval: interval)
            }
        }
        return LockRelease.entries(limits + frames + promises, at: now)
    }

    /// 今日の上限を使い切って、ロックが掛かっているか
    private func isUsedUp(_ frame: AppLockFrame, at now: Date) -> Bool {
        guard settings.activeDateKey == now.dateKey, usageLimitErrors[frame.id] == nil, frame.activeWeekdays.contains(now.weekday) else { return false }
        return todayAllowance(for: frame) == 0 || screenTimeService.isReachedToday(frame.id)
    }

    /// 前の日に始まった分から、1週間先までの区間
    private static func intervals(_ frame: ScheduledLockFrame, around now: Date) -> [DateInterval] {
        guard frame.validationError == nil else { return [] }
        return frame.dateRange.map { [DateInterval(start: $0.start, end: $0.end)] }
            ?? LockDay.repeating(start: frame.startTime, end: frame.endTime, weekdays: frame.activeWeekdays, around: now, days: -1...7)
    }

    /// 約束の回のうち、前の日から1週間先まで。近くになければ、次の回だけ
    private static func days(_ group: PromiseLockGroup, around now: Date) -> [String] {
        func key(_ days: Int) -> String { (Calendar.current.date(byAdding: .day, value: days, to: now) ?? now).dateKey }
        let first = key(-1), last = key(7), near = group.days.filter { first <= $0 && $0 <= last }
        return near.isEmpty ? group.upcomingDay(after: now).map { [$0] } ?? [] : near
    }

    // MARK: - 2つの一覧

    /// 「時間の上限」の行。並びは、残り時間を描く拡張と必ずそろえる
    var arrangedFrames: [AppLockFrame] { AppLockMonitoring.arranged(activeFrames, by: limitOrder, id: \.id) }

    /// 「時間の上限」を並べ直す。拡張が古い順で描かないよう、画面を変える前に書いておく
    func arrangeLimits(_ sort: LockSort, at now: Date = Date()) {
        let order = sort.limits(activeFrames.map {
            (id: $0.id, minutes: todayAllowance(for: $0) ?? $0.baseBudgetMinutes, isLocked: isUsedUp($0, at: now), isToday: $0.activeWeekdays.contains(now.weekday))
        })
        guard order != limitOrder else { return }
        monitoringStore.setDisplayOrder(order)
        limitOrder = order
    }

    /// 「時刻で休み」の1行
    struct TimeRow: Identifiable {
        enum Lock {
            case frame(ScheduledLockFrame)
            case promise(PromiseLockService.Entry)
        }

        let lock: Lock
        let state: LockRowState
        /// 時刻になっても掛からない休みなら、その理由
        let brokenReason: String?
        var id: String {
            switch lock {
            case .frame(let frame): return frame.id.uuidString
            case .promise(let entry): return entry.id
            }
        }
    }

    func timeRows(at now: Date, sort: LockSort) -> [TimeRow] {
        let frames = scheduledLockActiveFrames.map { frame -> TimeRow in
            let state = LockRowState(Self.intervals(frame, around: now), at: now)
            // 終わった1回だけの休みは、監視がないのが正しい
            let isOver = frame.dateRange != nil && state.phase == .finished
            return TimeRow(lock: .frame(frame), state: state,
                           brokenReason: isAuthorized && !isOver && !scheduledLockService.isRegistered(frame) ? Self.unregisteredText : nil)
        }
        let promises = promiseLocks.map { entry in
            TimeRow(lock: .promise(entry), state: LockRowState(Self.days(entry.group, around: now).compactMap { entry.group.interval(on: $0) }, at: now),
                    brokenReason: isAuthorized ? entry.problem?.message : nil)
        }
        return sort.times((frames + promises).map { (item: $0, start: $0.state.start) })
    }

    private static let unregisteredText = "まだロックされません。監視が外れています"

    /// 今日に関わる枠だけを並べる。残り時間はAppleの制限で本体から読めないため、上限を書く
    func nowLocks(at date: Date, calendar: Calendar = .current) -> [NowLock] {
        guard isAuthorized else { return [] }
        let limits = activeFrames.filter { $0.activeWeekdays.contains(date.weekday) }.map { frame -> NowLock in
            // 日付が変わった直後は、今日の上限がまだ決まっていない
            guard settings.activeDateKey == date.dateKey else {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: "今日の上限を確認しています", isLocked: false, isChecking: true)
            }
            if usageLimitErrors[frame.id] != nil {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: "まだロックされません。監視を登録できていません", isLocked: false, isBroken: true)
            }
            let allowance = todayAllowance(for: frame)
            let isReached = screenTimeService.isReachedToday(frame.id)
            return NowLock(id: frame.id, selection: frame.restrictedSelection,
                           text: AppLockStatusText.usageLimit(allowance: allowance, isReached: isReached,
                                                              subtractsDelay: frame.losesTimeToDelay),
                           isLocked: allowance == 0 || isReached)
        }
        let schedules = scheduledLockActiveFrames.compactMap { frame -> NowLock? in
            guard let text = frame.statusText(at: date, calendar: calendar) else { return nil }
            // 許可を外して戻すと、始まっている予約の監視は登録し直せない
            guard scheduledLockService.isRegistered(frame) else {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: Self.unregisteredText, isLocked: false, isBroken: true)
            }
            return NowLock(id: frame.id, selection: frame.restrictedSelection, text: text,
                           isLocked: shouldShield(frame: frame, now: date, calendar: calendar))
        }
        let promises = promiseLocks.compactMap { entry -> NowLock? in
            guard let text = entry.group.statusText(at: date) else { return nil }
            return NowLock(id: UUID(), selection: promiseLockSelection(entry), text: entry.problem?.message ?? text,
                           isLocked: entry.problem == nil && entry.group.runningDay(at: date) != nil,
                           isBroken: entry.problem != nil)
        }
        return Self.ordered(limits + schedules + promises)
    }

    func promiseLockSelection(_ entry: PromiseLockService.Entry) -> FamilyActivitySelection {
        entry.group.days.first.flatMap { promiseLockService.selection(for: entry.group.scheduleID, on: $0) } ?? FamilyActivitySelection()
    }

    func todayAllowance(for frame: AppLockFrame) -> Int? {
        settings.todayAllowanceByFrameId.first { $0.frameId == frame.id }?.todayAllowanceMinutes
    }

    /// 原因が複数あっても、直し方を1つずつ案内する
    var usageLimitErrorMessage: String? {
        activeFrames.lazy.compactMap { self.usageLimitErrors[$0.id] }.first?.usageLimitMessage
    }

    func retryUsageLimitRegistration() {
        screenTimeService.retryRegistration()
    }

    func requestAuthorization() {
        Task { await screenTimeService.requestAuthorizationIfNeeded() }
    }

    /// 「1日の上限」を足す。見本と同じく、1時間・遅れた分を減らす形から始める
    func beginAddingFrame() {
        guard canAddFrame else { return }
        editingFrame = .makeNew(mode: .timeLimitWithDelay)
        hasDuplicateSelectionError = false
    }

    /// 既存の枠カードタップ時（2026-08-05新設）。draft側の枠をそのままモーダルへ渡す
    func beginEditing(_ frame: AppLockFrame) {
        editingFrame = frame
        // 削除待ちの枠を開き直す間に、同じアプリが別の枠へ登録されていることがある
        hasDuplicateSelectionError = screenTimeService.hasDuplicateTokens(frame.restrictedSelection, excludingFrameId: frame.id)
    }

    /// モーダル内でmodeを変更した時（編集中も変更可能）。timeLimitOnlyへ変更した場合は
    /// missedPenaltyMinutesをnilに戻す
    func changeEditingMode(_ mode: AppLockMode) {
        editingFrame?.mode = mode
        if mode == .timeLimitOnly {
            editingFrame?.missedPenaltyMinutes = nil
        } else if editingFrame?.missedPenaltyMinutes == nil {
            editingFrame?.missedPenaltyMinutes = 60
        }
    }

    /// モーダル内で1日の許容時間を変更した時
    func changeEditingBudget(_ minutes: Int) {
        editingFrame?.baseBudgetMinutes = minutes
    }

    /// モーダル内で未実施ペナルティを変更した時（modeがtimeLimitWithDelayの場合のみ意味を持つ）
    func changeEditingPenalty(_ minutes: Int) {
        editingFrame?.missedPenaltyMinutes = minutes
    }

    /// モーダル内で`WeekdaySelector`の選択が変わった時（2026-08-07新設）
    func changeEditingWeekdays(_ weekdays: Set<Weekday>) {
        editingFrame?.activeWeekdays = weekdays
    }

    /// FamilyActivityPicker確定時（2026-08-05新設）。ERR-17の重複判定を行い、重複があれば
    /// hasDuplicateSelectionErrorをtrueにして「確定」を無効化する（選択自体は反映する。
    /// ユーザーがピッカーを開き直して修正できるようにするため）
    func onPickerSelectionChanged(_ selection: FamilyActivitySelection) {
        guard var frame = editingFrame else { return }
        frame.restrictedSelection = selection
        editingFrame = frame
        hasDuplicateSelectionError = screenTimeService.hasDuplicateTokens(selection, excludingFrameId: frame.id)
    }

    /// モーダルの「確定」タップ時（2026-08-05新設）。Viewは`canConfirmEditingFrame`が`false`の間
    /// ボタン自体を無効化するため、ここでも同条件を再ガードする。
    ///
    /// 2026-08-07改訂：`draft.frames`にまだ存在しないid（＝新規追加）の場合は
    /// `screenTimeService.addFrameImmediately(_:)`を呼び、`active.frames`にも即座に反映する
    /// （制限を増やすだけの操作のため、翌日を待たずに今すぐ効かせる）。既にdraft側に存在するid
    /// （＝既存枠の編集）の場合は従来どおり`upsertDraftFrame(_:)`のみを呼び、翌日0:00の昇格
    /// 判定を待つ（編集は制限を緩めうる操作のため。requirements.md FR-22 Step2.3/Step3参照）
    ///
    /// ⚠️ 2026-08-19修正（Phase 7ループ2周目・コードレビュー🔴1件目）：「draftに存在するか」だけの
    /// 判定だと、「翌日削除予定」（`deleteDraftFrame`でdraftからのみ削除済み・activeにはまだ残って
    /// いる）枠を同日中に再度開いて確定し直した際、新規追加と誤判定され`addFrameImmediately`が
    /// 呼ばれてactive配列にid重複が発生していた。「draftにもactiveにも存在しないか」（和集合の
    /// 否定）に修正し、この場合は既存枠の編集として扱う（結果的に削除が取り消される）
    func confirmEditingFrame() {
        guard canConfirmEditingFrame, let frame = editingFrame else { return }
        let isNewFrame = !screenTimeService.settings.draft.contains(where: { $0.id == frame.id })
            && !screenTimeService.settings.active.contains(where: { $0.id == frame.id })
        if isNewFrame {
            _ = screenTimeService.addFrameImmediately(frame)
        } else {
            screenTimeService.upsertDraftFrame(frame)
        }
        closeEditSheet()
    }

    /// モーダルの「削除」タップ時（2026-08-05新設）
    func deleteEditingFrame() {
        guard let frame = editingFrame else { return }
        screenTimeService.deleteDraftFrame(id: frame.id)
        closeEditSheet()
    }

    /// モーダルの「キャンセル」タップ時、および確定・削除後のクローズ処理
    func closeEditSheet() {
        editingFrame = nil
        hasDuplicateSelectionError = false
    }

    func scheduledLockPendingChange(for activeFrame: ScheduledLockFrame) -> PendingFrameChange? {
        guard let draftFrame = scheduledLockDraftFrames.first(where: { $0.id == activeFrame.id }) else {
            return .pendingDeletion
        }
        return draftFrame == activeFrame ? nil : .edited
    }

    func beginAddingScheduledLockFrame() {
        guard canAddScheduledLockFrame else { return }
        scheduledLockService.clearErrors()
        reservationExtraDays = 0
        scheduledLockEditingFrame = .makeNew()
        isScheduledLockEditorPresented = true
    }

    func beginEditingScheduledLockFrame(_ activeFrame: ScheduledLockFrame) {
        guard activeFrame.dateRange == nil else { return }
        scheduledLockService.clearErrors()
        scheduledLockEditingFrame = scheduledLockDraftFrames.first(where: { $0.id == activeFrame.id })
            ?? activeFrame
        isScheduledLockEditorPresented = true
    }

    func changeScheduledLockSelection(_ selection: FamilyActivitySelection) {
        scheduledLockEditingFrame?.restrictedSelection = selection
    }

    func changeScheduledLockStartTime(_ value: String) {
        scheduledLockEditingFrame?.startTime = value
    }

    func changeScheduledLockEndTime(_ value: String) {
        scheduledLockEditingFrame?.endTime = value
    }

    func changeScheduledLockWeekdays(_ weekdays: Set<Weekday>) {
        scheduledLockEditingFrame?.activeWeekdays = weekdays
        if isReservation, let frame = scheduledLockEditingFrame {
            reservationDay = LockDay.firstDay(start: frame.startTime, after: Date())
        }
    }

    func confirmScheduledLockFrame() async {
        guard canConfirmScheduledLockFrame, let frame = scheduledLockFrameToSave else { return }
        if isNewScheduledLockFrame {
            guard await scheduledLockService.add(frame) else { return }
        } else {
            do {
                try scheduledLockService.updateDraft(frame)
            } catch {
                return
            }
        }
        closeScheduledLockEditor()
    }

    func deleteScheduledLockEditingFrame() {
        guard let frame = scheduledLockEditingFrame else { return }
        do {
            try scheduledLockService.deleteDraft(id: frame.id)
            closeScheduledLockEditor()
        } catch {
            return
        }
    }

    /// 翌日に消える予定の枠を、元のまま残す
    func restoreScheduledLockFrame(_ frame: ScheduledLockFrame) {
        do {
            try scheduledLockService.updateDraft(frame)
        } catch {
            return
        }
    }

    func cancelScheduledLockReservation(_ frame: ScheduledLockFrame) {
        guard scheduledLockService.settings.active.contains(where: { $0.id == frame.id }) else { return }
        scheduledLockService.cancelReservation(id: frame.id)
    }

    func reconcileWhenScheduledLockReservationEnds(at end: Date) async {
        await scheduledLockService.reconcileWhenReservationEnds(at: end)
    }

    func closeScheduledLockEditor() {
        scheduledLockEditingFrame = nil
        isScheduledLockEditorPresented = false
        isScheduledLockPickerPresented = false
    }

    func clearScheduledLockRegistrationError() {
        scheduledLockService.clearErrors()
    }
}
