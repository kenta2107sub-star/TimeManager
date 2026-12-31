import Foundation
import Combine
import FamilyControls

/// 枠カードに翌日反映待ちバッジを表示するための種別（2026-08-07新設）。
/// `AppLockViewModel.pendingChange(for:)`が算出し、`AppLockFrameInfoCard`が表示に使う
enum PendingFrameChange: Equatable {
    /// draft側の内容がactiveと異なる（編集済み・翌日反映予定）
    case edited
    /// draft側にこの枠が存在しない（削除済み・翌日削除予定）
    case pendingDeletion
}

/// FR-22。SCR-12（アプリロック画面）専用ViewModel。`ScreenTimeService.shared`をラップし、
/// `AppLockView`をイベントハンドラだけの薄いViewに保つ（2026-07-29新規）。
///
/// 2026-08-05：「ロック対象を複数の独立した枠として持てるようにしたい」というユーザー要望に対応する
/// ため、単一の`restrictedSelection`/`baseBudgetMinutes`/`missedPenaltyMinutes`を編集するAPIから、
/// 「枠を追加/編集」モーダル（`AppLockFrameEditSheet`）用の枠単位API
/// （`beginAddingFrame`/`selectMode`/`beginEditing`/`confirmEditingFrame`/`deleteEditingFrame`）に
/// 置き換えた。②設定ブロック（単一の要約）は①のカード一覧＋カードタップでの編集に置き換わる
/// （basic_design.md SCR-12参照）。
@MainActor
final class AppLockViewModel: ObservableObject {
    enum LockTab: Hashable {
        case usageLimit
        case scheduledLock
    }

    enum ScheduledLockRepeat: String, CaseIterable {
        case date = "日時指定"
        case weekdays = "曜日繰り返し"
    }

    private let screenTimeService: ScreenTimeService
    private let scheduledLockService: ScheduledLockService
    private let promiseLockService: PromiseLockService

    init(
        screenTimeService: ScreenTimeService = .shared,
        scheduledLockService: ScheduledLockService = .shared,
        promiseLockService: PromiseLockService = .shared
    ) {
        self.screenTimeService = screenTimeService
        self.scheduledLockService = scheduledLockService
        self.promiseLockService = promiseLockService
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
    @Published var selectedTab: LockTab = .usageLimit
    @Published private(set) var scheduledLockRepeat: ScheduledLockRepeat = .weekdays
    @Published private(set) var scheduledLockSettings: ScheduledLockSettings = .default
    /// 約束から作ったアプリ休み（FR-31）。時刻は予定に合わせて動くので、ここからは変えられない
    @Published private(set) var promiseLocks: [PromiseLockService.Entry] = []
    @Published var scheduledLockEditingFrame: ScheduledLockFrame?
    @Published var isScheduledLockEditorPresented = false
    @Published var isScheduledLockPickerPresented = false
    @Published private(set) var scheduledLockRegistrationError: ScheduledLockRegistrationError?
    @Published private(set) var scheduledLockValidationError: ScheduledLockValidationError?
    /// 「枠を追加/編集」モーダルの表示制御・編集対象。nilなら非表示（2026-08-05新設）
    @Published var editingFrame: AppLockFrame?
    /// 「枠を追加」モーダルを開いた直後、まだモードを選んでいない状態（2026-08-05新設）
    @Published var isSelectingModeForNewFrame = false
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
    var visibleScheduledLockFrames: [ScheduledLockFrame] {
        scheduledLockActiveFrames.filter { ($0.dateRange != nil) == (scheduledLockRepeat == .date) }
    }
    var nextScheduledLockReservationEnd: Date? {
        (scheduledLockActiveFrames + scheduledLockDraftFrames).compactMap { $0.dateRange?.end }.min()
    }
    var canAddScheduledLockFrame: Bool {
        scheduledLockSettings.active.count < ScheduledLockFrame.maximumCount
            && scheduledLockSettings.draft.count < ScheduledLockFrame.maximumCount
    }
    var canConfirmScheduledLockFrame: Bool {
        guard let frame = scheduledLockEditingFrame else { return false }
        return frame.dateRange != nil || frame.validationError == nil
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
        var tab = LockTab.usageLimit
        /// 時間帯ロックの種類（日時指定か、曜日繰り返しか）
        var kind: ScheduledLockRepeat?
        /// 監視が外れていて、時刻になっても効かない
        var isBroken = false
        var needsAttention: Bool { isLocked || isBroken }
    }

    /// 効いていないもの、ロック中、その他の順。1件しか出さない所で、効いていない知らせが隠れないようにする
    static func ordered(_ locks: [NowLock]) -> [NowLock] {
        locks.filter(\.isBroken) + locks.filter { $0.isLocked && !$0.isBroken } + locks.filter { !$0.needsAttention }
    }

    /// 時間帯ロックのタブで、選んでいない種類の側にある、ロック中か効いていない枠
    static func hiddenLock(_ locks: [NowLock], selected: ScheduledLockRepeat) -> (lock: NowLock, others: Int)? {
        let hidden = locks.filter { $0.tab == .scheduledLock && $0.kind != selected && $0.needsAttention }
        return hidden.first.map { ($0, hidden.count - 1) }
    }

    /// 知らせを押したとき、その枠が見える所まで移る
    func show(_ lock: NowLock?, in tab: LockTab) {
        selectedTab = tab
        if let kind = lock?.kind {
            scheduledLockRepeat = kind
        } else if tab == .scheduledLock, visibleScheduledLockFrames.isEmpty, let frame = scheduledLockActiveFrames.first {
            scheduledLockRepeat = frame.dateRange == nil ? .weekdays : .date
        }
    }

    /// もう一方のタブのロックのうち先頭の1件と、残りの件数。同じ枠を1つの画面に2回出さない（詳細設計16-5）
    static func otherTabLock(_ locks: [NowLock], selectedTab: LockTab) -> (lock: NowLock, others: Int)? {
        let others = locks.filter { $0.tab != selectedTab }
        return others.first.map { ($0, others.count - 1) }
    }

    /// 時間帯ロックのカードに出す、いまの状態。ロック中か、効いていないときだけ
    static func notice(_ locks: [NowLock], for id: UUID) -> String? {
        locks.first { $0.id == id && $0.tab == .scheduledLock && $0.needsAttention }?.text
    }

    /// 今日に関わる枠だけを並べる。残り時間はAppleの制限で本体から読めないため、上限を書く
    func nowLocks(at date: Date, calendar: Calendar = .current) -> [NowLock] {
        guard isAuthorized else { return [] }
        let limits = activeFrames.filter { $0.activeWeekdays.contains(date.weekday) }.map { frame -> NowLock in
            // 日付が変わった直後は、今日の上限がまだ決まっていない
            guard settings.activeDateKey == date.dateKey else {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: "今日の上限を確認しています", isLocked: false)
            }
            if usageLimitErrors[frame.id] != nil {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: "まだロックされません。監視を登録できていません", isLocked: false, isBroken: true)
            }
            let allowance = todayAllowance(for: frame)
            let isReached = screenTimeService.isReachedToday(frame.id)
            return NowLock(id: frame.id, selection: frame.restrictedSelection,
                           text: AppLockStatusText.usageLimit(allowance: allowance, isReached: isReached,
                                                              subtractsDelay: frame.mode == .timeLimitWithDelay),
                           isLocked: allowance == 0 || isReached)
        }
        let schedules = scheduledLockActiveFrames.compactMap { frame -> NowLock? in
            guard let text = frame.statusText(at: date, calendar: calendar) else { return nil }
            let kind: ScheduledLockRepeat = frame.dateRange == nil ? .weekdays : .date
            // 許可を外して戻すと、始まっている予約の監視は登録し直せない
            guard scheduledLockService.isRegistered(frame) else {
                return NowLock(id: frame.id, selection: frame.restrictedSelection, text: "まだロックされません。監視が外れています", isLocked: false, tab: .scheduledLock, kind: kind, isBroken: true)
            }
            return NowLock(id: frame.id, selection: frame.restrictedSelection, text: text,
                           isLocked: shouldShield(frame: frame, now: date, calendar: calendar), tab: .scheduledLock, kind: kind)
        }
        let promises = promiseLocks.compactMap { entry -> NowLock? in
            guard let text = entry.group.statusText(at: date) else { return nil }
            return NowLock(id: UUID(), selection: promiseLockSelection(entry), text: entry.problem?.message ?? text,
                           isLocked: entry.problem == nil && entry.group.runningDay(at: date) != nil, tab: .scheduledLock, kind: .weekdays,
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

    /// 「＋ 枠を追加」タップ時（2026-08-05新設）。モード未選択の状態でモーダルを開く
    func beginAddingFrame() {
        editingFrame = nil
        isSelectingModeForNewFrame = true
        hasDuplicateSelectionError = false
    }

    /// モーダルでモードを選択した時（新規追加のみ）
    func selectMode(_ mode: AppLockMode) {
        editingFrame = .makeNew(mode: mode)
        isSelectingModeForNewFrame = false
    }

    /// 既存の枠カードタップ時（2026-08-05新設）。draft側の枠をそのままモーダルへ渡す
    func beginEditing(_ frame: AppLockFrame) {
        editingFrame = frame
        isSelectingModeForNewFrame = false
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
        isSelectingModeForNewFrame = false
        hasDuplicateSelectionError = false
    }

    func scheduledLockPendingChange(for activeFrame: ScheduledLockFrame) -> PendingFrameChange? {
        guard let draftFrame = scheduledLockDraftFrames.first(where: { $0.id == activeFrame.id }) else {
            return .pendingDeletion
        }
        return draftFrame == activeFrame ? nil : .edited
    }

    func selectScheduledLockRepeat(_ value: ScheduledLockRepeat) {
        scheduledLockRepeat = value
    }

    func beginAddingScheduledLockFrame() {
        guard canAddScheduledLockFrame else { return }
        scheduledLockService.clearErrors()
        var frame = ScheduledLockFrame.makeNew()
        if scheduledLockRepeat == .date {
            let start = startOfMinute(Date()).addingTimeInterval(120)
            frame.dateRange = ScheduledLockDateRange(start: start, end: start.addingTimeInterval(1_800))
        }
        scheduledLockEditingFrame = frame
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

    func changeScheduledLockDate(_ date: Date, at endpoint: WritableKeyPath<ScheduledLockDateRange, Date>) {
        scheduledLockEditingFrame?.dateRange?[keyPath: endpoint] = startOfMinute(date)
    }

    private func startOfMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60)
    }

    func changeScheduledLockWeekdays(_ weekdays: Set<Weekday>) {
        scheduledLockEditingFrame?.activeWeekdays = weekdays
    }

    func confirmScheduledLockFrame() async {
        guard canConfirmScheduledLockFrame, let frame = scheduledLockEditingFrame else { return }
        let isNew = !scheduledLockSettings.active.contains(where: { $0.id == frame.id })
            && !scheduledLockSettings.draft.contains(where: { $0.id == frame.id })
        guard isNew || frame.dateRange == nil else { return }
        if isNew {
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
