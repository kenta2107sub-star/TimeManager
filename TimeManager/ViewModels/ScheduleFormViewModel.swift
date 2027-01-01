import Foundation
import Combine
import FamilyControls

enum EditScope {
    case thisOnly
    case all
}

enum ScheduleFormField: Hashable {
    case category
    case title
    case endTime
    case weekdays
    case lock
}

/// FR-03登録・FR-04編集・FR-18誓いカード生成呼び出し・バリデーション。
/// 2026-08-12：FR-12（自然言語解析）はGemini未接続のモックスタブのまま放置されていたため撤去した
/// （`naturalLanguageInput`・`parseWithAI()`等。`ScheduleFormView.swift`参照）。
@MainActor
final class ScheduleFormViewModel: ObservableObject {
    @Published var title = ""
    @Published var startTime = ScheduleFormViewModel.defaultStartTime
    @Published var endTime = ScheduleFormViewModel.defaultEndTime
    /// 繰り返す予定かどうか（2026-07-24追加）。falseの場合、保存時の`repeatType`は`.once`になり
    /// `onceDate`が対象日として使われる。この値自体は毎日／曜日指定のどちらを選んでいたかとは
    /// 独立して保持し、トグルがONの間だけ`repeatType`（`.daily`/`.weekly`のみ）を有効に使う。
    /// 新規作成時のデフォルトはOFF（2026-07-24：ユーザー要望によりON→OFFへ変更）
    @Published var repeatsEnabled = false
    @Published var repeatType: RepeatType = .daily
    @Published var repeatDays: Set<Weekday> = []
    @Published private(set) var weekdayCondition: WeeklyDayCondition = .includeHolidays
    @Published private(set) var weekdayConditionNotice: String?
    /// 単発予定（`repeatsEnabled == false`）の対象日（2026-07-24追加）
    @Published var onceDate = Date()
    @Published var categoryId: String
    @Published var isProtectedTime = false
    /// 事前通知の時刻リスト（開始の何分前か）。2026-08-04改訂：トグル＋回数＋等間隔を廃止し、
    /// 「＋」ボタンで1件ずつ追加する個別の配列に変更した（空＝事前通知なし）
    @Published var preNotifyMinutesList: [Int] = []
    /// フォローアップ通知の時刻リスト（終了の何分後か）。同上
    @Published var followUpMinutesList: [Int] = []
    /// 開始するまでの催促（FR-29）。`nil`は催促なし
    @Published var nag: PromiseNag? = .standard
    /// 始めるときに読む物（FR-30）。新しい約束では切っておく
    @Published var code: PromiseCode?
    /// アプリ休み（FR-31）。新しい約束では切っておく
    @Published var lock: PromiseLock? { didSet { validationErrors.removeValue(forKey: .lock) } }
    /// 休みにするアプリ。予定とは別に、この端末の中だけに保存する
    @Published var lockApps: FamilyActivitySelection { didSet { validationErrors.removeValue(forKey: .lock) } }
    @Published var motivationText = ""

    @Published var validationErrors: [ScheduleFormField: String] = [:]
    @Published var isSaving = false
    @Published private(set) var saveErrorMessage: String?
    @Published var pendingEditScopeSchedule: Schedule?
    /// 「今日」と「明日から」を並べて見せる画面（SCR-13）を出しているか
    @Published var isReviewingChange = false
    /// FR-04 Step4・ERR-11（2026-07-30追加）：編集対象のドキュメントが同時編集等で
    /// 既に削除されていた場合にtrueになる。Viewはこれをトリガーにアラートを表示し、
    /// 確認後に一覧へ戻す
    @Published var showDocumentNotFoundAlert = false
    @Published private(set) var categories: [Category] = []

    let editingSchedule: Schedule?
    let firestoreService: FirestoreService
    private let lockService: PromiseLockService
    private let openedLockApps: FamilyActivitySelection
    /// 「この回のみ」編集の対象日（ホーム画面からは今日、カレンダー画面からは選択日が渡される）
    private let targetDate: Date
    private let isPersonalizableAppliedSchedule: Bool
    private let openedOwnerID: String?
    private var manualSwitch: (draft: Schedule, replacement: Schedule, confirmedAt: Date)?
    /// 画面を開いた時点の内容。変えた項目だけを「今後すべて」へ反映するために使う（詳細設計13-2）
    private var openedDraft: Schedule?
    /// 保存スケジュールの上書きで、この先ずっと外れている曜日（FR-27）
    let excludedWeekdays: Set<Weekday>
    /// 「毎日」の予定で、戻すと選んだ曜日
    @Published private(set) var restoredDailyWeekdays: Set<Weekday> = []
    /// 長さを保つために覚えておく、直前の開始時刻
    private var previousStart = ""
    /// 切る前の補助。入れ直したら、同じ内容に戻す。予定の設定と約束の変更の両方で使う
    private var silencedNotices: (nag: PromiseNag?, before: [Int], after: [Int])?
    private var lastCode: PromiseCode?
    private var lastLock: PromiseLock?
    /// 開いたときに選ばれていた曜日
    private var openedDays: Set<Weekday> = []
    /// 「毎日」か「1回だけ」に変える前に選んでいた曜日
    private var lastWeekdays: Set<Weekday>?
    /// 土日を選んだために「祝日は休み」を外した。平日だけに戻したら入れ直す
    private var droppedHolidayRest = false
    /// 約束の変更の画面が手前にある間に、予定が消えていると分かった
    private var isMissingBehindReview = false
    private lazy var newScheduleID = "sch_\(UUID().uuidString.prefix(8))"

    private enum Operation {
        case save(EditScope?)
        case delete(EditScope)
    }

    private var failedOperation: Operation?
    private var rejectedMessage: String?
    /// 直近でカテゴリ選択によって自動入力した`title`の値。ユーザーが手動でこの値以外に編集した後は、
    /// 別カテゴリを選んでも`title`を上書きしない（2026-07-22追加）
    private var lastAutoFilledTitle: String?

    var isEditMode: Bool { editingSchedule != nil }
    /// 今の入力。開いたときと比べて、変えたまま閉じようとしているかを調べる
    var input: Schedule { buildSchedule(pledge: nil) }
    /// 範囲の選択で、1回だけを選ぶボタンの名前
    var singleScopeLabel: String {
        "この回だけ（\(targetDate.formatted(.dateTime.month().day().locale(Locale(identifier: "ja_JP"))))）"
    }

    init(editing schedule: Schedule? = nil, firestoreService: FirestoreService = .shared, targetDate: Date = Date(),
         allowsAppliedPersonalization: Bool = false, lockService: PromiseLockService? = nil,
         starting: PromiseDefaults = .load(), startsWithLock: Bool = false) {
        let lockService = lockService ?? .shared
        self.lockService = lockService
        openedLockApps = schedule.flatMap { lockService.selection(for: $0.id) } ?? FamilyActivitySelection()
        lockApps = openedLockApps
        editingSchedule = schedule
        self.firestoreService = firestoreService
        self.targetDate = targetDate
        isPersonalizableAppliedSchedule = allowsAppliedPersonalization && (schedule.map { firestoreService.isAppliedSchedule(id: $0.id) } ?? false)
        openedOwnerID = firestoreService.privateEventOwnerID
        excludedWeekdays = schedule.flatMap { opened in firestoreService.schedules.first { $0.id == opened.id } }?
            .indefinitelyExcludedWeekdays ?? []
        onceDate = targetDate
        // 2026-08-01：先頭カテゴリの自動選択をやめ、未選択（空文字）から始める
        // （ユーザー要望。保存時にvalidate()で未選択エラーとする）
        categoryId = schedule?.categoryId ?? ""
        previousStart = Self.hhmm(from: startTime)
        if let schedule {
            load(schedule)
        } else {
            // 新しい予定は、カテゴリを1つ選べば約束として保存できる形から始める（基本設計12-1）
            isProtectedTime = true
            preNotifyMinutesList = Self.defaultPreNotify
            followUpMinutesList = Self.defaultFollowUp
            nag = starting.nag
            setLength(starting.lengthMinutes)
            if startsWithLock { lock = PromiseLock() }
        }
        openedDraft = schedule.map { buildSchedule(pledge: $0.pledge) }
        openedDays = selectedDays
        firestoreService.$categories
            .receive(on: DispatchQueue.main)
            .assign(to: &$categories)
    }

    static let defaultPreNotify = [10]
    static let defaultFollowUp = [5]

    /// 保存済みの内容を入力欄に入れる
    private func load(_ schedule: Schedule) {
        title = schedule.title
        startTime = Self.date(fromHHmm: schedule.startTime)
        endTime = Self.date(fromHHmm: schedule.endTime)
        previousStart = schedule.startTime
        repeatsEnabled = schedule.repeatType != .once
        repeatType = schedule.repeatType == .once ? .daily : schedule.repeatType
        let condition = schedule.repeatType == .weekly ? (schedule.weekdayCondition ?? .includeHolidays) : .includeHolidays
        weekdayCondition = condition
        weekdayConditionNotice = condition.legacyDaysNotice(for: schedule.repeatDays)
        repeatDays = Set(schedule.repeatDays.filter(condition.allowsSelection(of:))).subtracting(excludedWeekdays)
        onceDate = schedule.date.flatMap(Date.mockDateFormatter.date(from:)) ?? targetDate
        categoryId = schedule.categoryId
        isProtectedTime = schedule.isProtectedTime
        preNotifyMinutesList = schedule.preNotifyMinutesList
        followUpMinutesList = schedule.followUpMinutesList
        // 約束でない予定を約束に変えたときは、最初の値から始める
        nag = schedule.isProtectedTime ? schedule.promiseSupport.nag : .standard
        code = schedule.promiseSupport.code
        lock = schedule.promiseSupport.lock
        motivationText = schedule.motivationText ?? ""
    }

    // MARK: - 絵を押す操作（基本設計12-1「予定の設定」）

    private var startMinutes: Int { ClockText.minutes(Self.hhmm(from: startTime)) }
    /// 予定の長さ（分）
    var lengthMinutes: Int { (ClockText.minutes(Self.hhmm(from: endTime)) - startMinutes + 1440) % 1440 }

    /// 開始を動かす。長さは保つ
    func moveStart(by minutes: Int) {
        startTime = Self.date(fromHHmm: ClockText.hhmm(startMinutes + minutes))
        startTimeDidChange()
    }

    func moveEnd(by minutes: Int) {
        let length = lengthMinutes + minutes
        guard length > 0, length < 1440 else { return }
        setLength(length)
    }

    func setLength(_ minutes: Int) {
        endTime = Self.date(fromHHmm: ClockText.hhmm(startMinutes + minutes))
        validationErrors.removeValue(forKey: .endTime)
    }

    /// くり返す曜日。1つもなければ1回だけの予定、7つすべてなら毎日
    var selectedDays: Set<Weekday> {
        guard repeatsEnabled else { return [] }
        return repeatType == .weekly ? repeatDays : Set(Weekday.allCases).subtracting(stillExcludedWeekdays)
    }

    /// 「毎日・曜日・1回だけ」のどれか。7日すべてを選ぶと毎日になる。
    /// いつもの日の上書きで全部の曜日が外れた予定も、くり返しのまま「曜日」とする
    var repeatChoice: RepeatType { !repeatsEnabled ? .once : selectedDays.count == Weekday.allCases.count ? .daily : .weekly }

    /// 「毎日・曜日・1回だけ」を選ぶ。「曜日」は、前に選んでいた曜日に戻す。なければ、いま開いている日の曜日から始める
    func chooseRepeat(_ choice: RepeatType) {
        let current = repeatChoice
        guard choice != current else { return }
        if current == .weekly, !selectedDays.isEmpty { lastWeekdays = selectedDays }
        switch choice {
        case .once: select([])
        case .daily: select(Set(Weekday.allCases))
        case .weekly: select(lastWeekdays ?? [(repeatsEnabled ? targetDate : onceDate).weekday])
        }
    }

    func toggleDay(_ day: Weekday) { select(selectedDays.symmetricDifference([day])) }

    private func select(_ days: Set<Weekday>) {
        weekdayConditionNotice = nil
        validationErrors.removeValue(forKey: .weekdays)
        // 土日を選んでいる間は「祝日は休み」を使えない
        if days.contains(where: { !weekdayCondition.allowsSelection(of: $0) }) {
            weekdayCondition = .includeHolidays
            droppedHolidayRest = true
        } else if droppedHolidayRest, !days.isEmpty, days.allSatisfy(\.isBusinessWeekday) {
            weekdayCondition = .businessDaysOnly
            droppedHolidayRest = false
        }
        repeatsEnabled = !days.isEmpty
        repeatDays = days
        if let openedDraft, days == openedDays, !days.isEmpty,
           weekdayCondition == (openedDraft.weekdayCondition ?? .includeHolidays) {
            // 開いたときと同じ曜日に戻したら、くり返しの形も元に戻す。戻さないと、変えていないのに変更ありになる。
            // 「祝日は休み」を変えていたら戻さない。「毎日」に戻すと、その選択が黙って消える
            repeatType = openedDraft.repeatType
            restoredDailyWeekdays = []
        } else if days.count == Weekday.allCases.count {
            repeatType = .daily
            restoredDailyWeekdays = excludedWeekdays
        } else {
            repeatType = days.isEmpty ? .daily : .weekly
        }
        // 今日の約束は残るので、くり返しを1回だけの予定に変えるなら明日以降の日にする
        if days.isEmpty, let editingSchedule, editingSchedule.repeatType != .once, firestoreService.fixedPromiseToday(id: editingSchedule.id) != nil,
           let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()), onceDate < tomorrow { onceDate = tomorrow }
    }

    /// 「祝日は休み」を選べるか。平日だけを選んでいるとき
    var canRestOnHolidays: Bool { repeatsEnabled && repeatType == .weekly && !repeatDays.isEmpty && repeatDays.allSatisfy(\.isBusinessWeekday) }

    /// 知らせがどれか1つでも入っているか
    var notifies: Bool { nag != nil || !preNotifyMinutesList.isEmpty || !followUpMinutesList.isEmpty }

    /// 「知らせる」の入り切り。切る前の内容を覚えておき、入れ直したら戻す
    func toggleNotifies() {
        if notifies {
            silencedNotices = (nag, preNotifyMinutesList, followUpMinutesList)
            (nag, preNotifyMinutesList, followUpMinutesList) = (nil, [], [])
        } else {
            (nag, preNotifyMinutesList, followUpMinutesList) = silencedNotices ?? (.standard, Self.defaultPreNotify, Self.defaultFollowUp)
        }
    }

    /// 「バーコード」の入り切り
    /// - Parameter registered: 登録してある物。前に選んだ物がなければ、先頭を使う
    func toggleCode(registered: [PromiseCode]) {
        if let code { lastCode = code }
        code = code == nil ? lastCode ?? editingSchedule?.promiseSupport.code ?? registered.first : nil
    }

    /// 「アプリ休み」の入り切り
    func toggleLock() {
        if let lock { lastLock = lock }
        lock = lock == nil ? lastLock ?? editingSchedule?.promiseSupport.lock ?? PromiseLock() : nil
    }

    /// 開いたときの内容に戻す
    func revert() {
        guard let openedDraft else { return }
        load(openedDraft)
        droppedHolidayRest = false
        lockApps = openedLockApps
        restoredDailyWeekdays = []
        validationErrors.removeAll()
        clearOperationError()
    }

    /// 「今日」と「明日から」の違い。今日の回が約束でなければ`nil`
    var changeSummary: PromiseChangeSummary? {
        guard let editingSchedule, let today = firestoreService.fixedPromiseToday(id: editingSchedule.id) else { return nil }
        let edited = futureEdit(of: editingSchedule, draft: buildSchedule(pledge: nil)).schedule
        return PromiseChangeSummary(today: today, edited: edited, addsApps: changesLockApps && lockApps.adding(openedLockApps) != openedLockApps,
                                    removesApps: removesLockAppsFromTomorrow,
                                    addsToday: !(switchesAppliedScheduleToManual && changesPromiseFromTomorrow))
    }

    /// 約束の変更の画面で「この回だけ」を出すか。今日の回は、1回だけでも弱められない
    var offersSingleOccurrenceInReview: Bool { !isToday && allowsSingleOccurrenceEdit }

    /// 予定が消えていた（ERR-11）。約束の変更の画面が手前にある間は知らせを出せないので、閉じるまで待つ
    private func reportMissingDocument() {
        if isReviewingChange { isMissingBehindReview = true } else { showDocumentNotFoundAlert = true }
    }

    /// 約束の変更の画面が閉じ終わったときに呼ぶ
    func reviewDidClose() {
        guard isMissingBehindReview else { return }
        isMissingBehindReview = false
        showDocumentNotFoundAlert = true
    }

    /// カテゴリ選択欄からの選択を反映する。`title`が空、またはユーザーが未編集（直近の自動入力値のまま）
    /// の場合に限り、`title`へカテゴリ名をデフォルト入力する（2026-07-22追加）
    func selectCategory(_ id: String) {
        categoryId = id
        guard let category = categories.first(where: { $0.id == id }) else { return }
        if title.isEmpty || title == lastAutoFilledTitle {
            title = category.name
            lastAutoFilledTitle = category.name
        }
    }

    /// 開始時刻を変えた後に呼び、長さを保つように終了時刻を動かす。
    /// 長さは別のボタンで選ぶので、新しい予定でも30分に戻さない（2026-12-31）
    func startTimeDidChange() {
        let newStart = Self.hhmm(from: startTime)
        if let end = ScheduleTiming.end(afterMovingStartFrom: previousStart, end: Self.hhmm(from: endTime), to: newStart) {
            endTime = Self.date(fromHHmm: end)
        }
        previousStart = newStart
    }

    func setWeekdayCondition(_ value: WeeklyDayCondition) {
        guard value != weekdayCondition else { return }
        weekdayConditionNotice = value.removedDaysNotice(for: repeatDays)
        repeatDays = repeatDays.filter(value.allowsSelection(of:))
        weekdayCondition = value
        validationErrors.removeValue(forKey: .weekdays)
    }

    var businessDaysError: String? {
        guard repeatsEnabled, repeatType == .weekly, weekdayCondition == .businessDaysOnly,
              !repeatDays.contains(where: \.isBusinessWeekday) else { return nil }
        return WeeklyDayCondition.invalidBusinessDaysMessage
    }

    /// 2026-08-01：事前通知・フォローアップ通知の回数・間隔がホイールピッカー入力になったため、
    /// 0以下・非整数の値が構造上発生しなくなり、count/intervalのバリデーションは不要になった
    /// （SCR-12 FR-22のホイールピッカー化・ERR-16廃止と同じ理由）。2026-08-04：`preNotifyMinutesList`／
    /// `followUpMinutesList`も同じくプリセット（5〜60分・5分刻み）からしか値が入らないため、
    /// この方針は配列化後も変わらず有効
    var resolvedInterval: DateInterval? {
        ScheduleTiming.interval(startDate: repeatsEnabled ? targetDate : onceDate, startTime: Self.hhmm(from: startTime), endTime: Self.hhmm(from: endTime))
    }

    @discardableResult
    func validate() -> Bool {
        validationErrors.removeAll()
        // 削除済みのカテゴリを指したまま保存すると、サーバーが「予定がない」場合と同じ理由で断る
        let categories = firestoreService.categories
        if categoryId.isEmpty || (!categories.isEmpty && !categories.contains { $0.id == categoryId }) {
            validationErrors[.category] = "カテゴリを選択してください"
        }
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            validationErrors[.title] = "予定名を入力してください"
        } else if title.count > 50 {
            // NF-03：スケジュールタイトルは1〜50文字（2026-07-30：上限チェック未実装だった箇所を追加）
            validationErrors[.title] = "予定名は50文字以内で入力してください"
        }
        if Self.hhmm(from: endTime) == Self.hhmm(from: startTime) {
            validationErrors[.endTime] = "開始時刻と終了時刻は別の時刻にしてください"
        }
        if repeatsEnabled && repeatType == .weekly {
            if let businessDaysError {
                validationErrors[.weekdays] = businessDaysError
            } else if repeatDays.isEmpty {
                validationErrors[.weekdays] = "曜日を1つ以上選択してください"
            }
        }
        if let lockError { validationErrors[.lock] = lockError }
        return validationErrors.isEmpty
    }

    private var lockError: String? {
        guard isProtectedTime, lock != nil else { return nil }
        // 1回だけなら短くできる（その回は休みにしない）。「今後すべて」を選んだ後に、もう一度確かめる
        let canBeSingle = isEditMode && repeatsEnabled && editingSchedule?.repeatType != .once && !switchesAppliedScheduleToManual
            && allowsSingleOccurrenceEdit
        if !canBeSingle, isLockTooShort { return Self.shortLockMessage }
        // 入れ直した後や別のiPhoneで、休みに関わらない変更まで止めない
        let isNew = editingSchedule?.promiseSupport.lock == nil
        if isNew || changesLockApps, !lockApps.hasTargets { return "休みにするアプリを選んでください" }
        if isNew, !lockService.hasRoom(for: editingSchedule?.id ?? newScheduleID) {
            return "アプリ休みは合計20件までです。ほかの休みを減らしてください"
        }
        return nil
    }

    static let shortLockMessage = "アプリ休みは15分以上にしてください。「決めた時刻まで」を選ぶと、長くできます"

    /// 「今後すべて」で保存する内容の休みが、短すぎて登録できないか。1回だけ短くした回を開いて名前を直すときは当たらない
    private var isLockTooShort: Bool {
        let draft = buildSchedule(pledge: nil)
        let saved = editingSchedule.map { futureEdit(of: $0, draft: draft).schedule } ?? draft
        return saved.promiseSupport.lock != nil && saved.lockTimes == nil
    }

    static let skipsLockMessage = "15分より短いので、「この回だけ」にすると、その日はアプリ休みになりません。"

    /// 「この回だけ」で保存すると、短すぎてその日の休みが掛からなくなるか
    var singleOccurrenceSkipsLock: Bool {
        let draft = buildSchedule(pledge: nil)
        return allowsSingleOccurrenceEdit && draft.promiseSupport.lock != nil && draft.lockTimes == nil
    }

    /// 休みにするアプリを選び直したか。予定の内容には表れない
    var changesLockApps: Bool { isProtectedTime && lock != nil && lockApps != openedLockApps }

    /// 今日の休みから減らせないアプリがあるか
    private var keepsLockAppsToday: Bool {
        editingSchedule.flatMap { firestoreService.fixedPromiseToday(id: $0.id) }?.promiseSupport.lock != nil
    }

    /// 開いたときに選んでいたアプリを外したか。今日の約束の休みでは、明日から外れる
    private var removesLockAppsFromTomorrow: Bool {
        changesLockApps && lockApps.adding(openedLockApps) != lockApps && keepsLockAppsToday
    }

    var allowsSingleOccurrenceEdit: Bool {
        // 周期・曜日・祝日の条件の変更は、1回だけの変更に含めない（FR-04）
        guard let openedDraft, repeatsEnabled else { return true }
        guard restoredWeekdays.isEmpty, !changesLockApps else { return false }
        let draft = buildSchedule(pledge: nil)
        // 補助は1回だけの変更に含めない。今日の約束を1回だけ弱めることもできない（FR-32）
        guard !draft.isProtectedTime || draft.support == openedDraft.support, !(isToday && changesPromiseFromTomorrow) else { return false }
        return ScheduleEdit.hasSameRecurrence(openedDraft, draft)
    }

    var allowsSingleOccurrenceDelete: Bool { !(isToday && deletesPromiseFromTomorrow) }
    private var isToday: Bool { Calendar.current.isDateInToday(targetDate) }

    /// 上書きで外れていて、選び直した曜日
    private var restoredWeekdays: Set<Weekday> {
        guard repeatsEnabled else { return [] }
        return repeatType == .weekly ? repeatDays.intersection(excludedWeekdays) : restoredDailyWeekdays
    }

    /// 上書きで外れたままの曜日
    var stillExcludedWeekdays: [Weekday] {
        guard repeatsEnabled else { return [] }
        return Weekday.allCases.filter { excludedWeekdays.contains($0) && !restoredWeekdays.contains($0) }
    }

    var excludedWeekdayNotice: String? {
        func names(_ days: [Weekday]) -> String { days.map(\.shortLabel).joined(separator: "・") + "曜" }
        if !stillExcludedWeekdays.isEmpty {
            let guide = repeatType == .weekly ? "選ぶと、保存した日から戻ります。" : ""
            return "\(names(stillExcludedWeekdays))は、いつもの日の上書きで外れています。\(guide)"
        }
        let restored = Weekday.allCases.filter(restoredWeekdays.contains)
        return restored.isEmpty ? nil : "\(names(restored))は、保存した日から戻ります。"
    }

    func restoreExcludedWeekdays() {
        restoredDailyWeekdays = excludedWeekdays
    }

    /// 開いた回の個別変更を除いた保存済みの内容に、今回変えた項目だけを載せる
    private func futureEdit(of schedule: Schedule, draft: Schedule) -> ScheduleEdit {
        ScheduleEdit(stored: firestoreService.storedSchedule(id: schedule.id) ?? schedule, opened: openedDraft ?? schedule, draft: draft)
    }

    private var switchesAppliedScheduleToManual: Bool {
        guard let editingSchedule else { return false }
        // 適用した予定は補助を保存できないため、普通の予定に切り替える（詳細設計15-1）
        if buildSchedule(pledge: nil).support != nil, firestoreService.isAppliedSchedule(id: editingSchedule.id) { return true }
        guard isPersonalizableAppliedSchedule else { return false }
        let selectedType = repeatsEnabled ? repeatType : .once
        return selectedType != editingSchedule.repeatType
            || (selectedType == .weekly && repeatDays != Set(editingSchedule.repeatDays))
    }

    /// 保存を実行する。既存スケジュールの編集時は`scope`未指定のまま呼び出し、
    /// Viewが`pendingEditScopeSchedule`の非nil化を検知して`EditScopeActionSheet`を表示したうえで
    /// 再度`scope`を指定して呼び出す。
    /// 単発予定（`repeatsEnabled == false`、または編集前の元の予定が単発だった場合）には
    /// 「この回のみ／今後すべて」の区別が無いため、この選択をスキップして直接保存する
    /// （`.all`と同じ扱い。2026-07-24追加）。
    ///
    /// 2026-07-24修正：「元が単発・変更後は繰り返し」のケースでも選択をスキップする必要がある。
    /// 元が単発のまま`editingSchedule?.repeatType != .once`を見ずに`repeatsEnabled`（変更後の値）
    /// だけで判定していたため、単発→繰り返しへの変更時に誤って「この回のみ」を選べてしまい、
    /// `scheduleExceptions`に日付限定の上書きが作られるだけで元のスケジュール自体（`repeatType`）は
    /// 更新されず、結果的に「繰り返しに変更したのに反映されない」不具合があった
    @discardableResult
    func save(scope: EditScope? = nil) async -> Bool {
        guard !isSaving else { return false }
        clearOperationError()
        guard validate() else { return false }

        let switchesToManual = switchesAppliedScheduleToManual
        // 今日の約束は変わらないことを、保存する前に見せる。1回だけの約束は明日の分がないので、断る文を出す
        if isEditMode, scope == nil, editingSchedule?.repeatType != .once, changesPromiseFromTomorrow {
            isReviewingChange = true
            return false
        }
        // 「いつもの日」から入れた予定を普通の予定に切り替えるときも、黙って今後すべてを変えない
        if isEditMode, scope == nil, repeatsEnabled, editingSchedule?.repeatType != .once {
            pendingEditScopeSchedule = editingSchedule
            return false
        }
        if scope != .thisOnly, isLockTooShort {
            pendingEditScopeSchedule = nil
            validationErrors[.lock] = Self.shortLockMessage
            return false
        }

        isSaving = true
        // 保存直後にアプリがバックグラウンドに回っても、Firestoreへの書き込みと通知の
        // 再スケジューリングがOSに中断されず完了するよう保護する（2026-07-24。
        // HomeViewModel.toggleStatusと同種の不具合対策）
        let savedTitle = title
        let startsTomorrow = scope != .thisOnly && changesPromiseFromTomorrow
        // 弱める変更と一緒に足した補助は、今日から効く
        let startsTodayToo = startsTomorrow ? changeSummary.flatMap { $0.addedToday.isEmpty ? nil : $0.message } : nil
        // 保存すると今日の回の見え方が変わることがあるので、先に調べておく
        let savesLockApps = scope != .thisOnly && changesLockApps, keepsLockApps = keepsLockAppsToday
        let didSucceed = await BackgroundTaskRunner.withProtection(name: "ScheduleForm.save", enabled: !firestoreService.isMemoryOnly) {
            guard canWriteForOpenedOwner else { return false }
            let didWrite: Bool
            if switchesToManual, let editingSchedule {
                // 切り替えると、この先の回がすべて変わる
                guard scope != .thisOnly else { return false }
                didWrite = await saveManualReplacement(for: editingSchedule)
            } else {
                let generatedPledge = firestoreService.isMemoryOnly ? editingSchedule?.pledge : await PledgeService.shared.generatePledge(
                    motivationText: motivationText.isEmpty ? nil : motivationText
                )
                guard canWriteForOpenedOwner else { return false }
                let schedule = buildSchedule(pledge: generatedPledge)
                didWrite = await write(schedule, scope: scope)
            }
            guard didWrite, canWriteForOpenedOwner else { return false }
            if savesLockApps {
                // 「いつもの日」から切り替えた予定は、新しいIDになる
                let id = switchesToManual ? manualSwitch?.replacement.id : editingSchedule?.id ?? newScheduleID
                if let id { lockService.setSelection(lockApps, for: id, keepsToday: keepsLockApps) }
            }
            lockService.refresh(from: firestoreService)
            if !firestoreService.isMemoryOnly { NotificationService.shared.refreshSchedules() }
            return true
        }

        isSaving = false
        pendingEditScopeSchedule = nil
        // 画面を見れば分かる保存では知らせない。今日の回が変わらないことは画面では分からないので、そのときだけ出す（詳細設計16-4）
        if didSucceed {
            if startsTomorrow { OperationBanner.success("「\(savedTitle)」：" + (startsTodayToo ?? "今日の約束はそのままで、明日から変わります")) }
        } else if !showDocumentNotFoundAlert, !isMissingBehindReview {
            // 入力を直せば保存できる場合は、同じ内容の再試行を出さない
            if rejectedMessage == nil { failedOperation = .save(scope) }
            saveErrorMessage = rejectedMessage ?? "保存に失敗しました。入力は残っています。もう一度お試しください。"
        }
        return didSucceed
    }

    /// 今の入力を「今後すべて」で保存したとき、今日の約束が変わらず、明日から変わるか
    var changesPromiseFromTomorrow: Bool {
        guard let editingSchedule else { return false }
        if removesLockAppsFromTomorrow { return true }
        let edit = futureEdit(of: editingSchedule, draft: buildSchedule(pledge: nil))
        // 名前・カテゴリ・メモは今日から効く。明日からの変更が既に決まっていても、それを今回の変更とみなさない
        guard edit.changesRecurrence || !edit.changedKeys.isSubset(of: ["title", "categoryId", "motivationText"]) else { return false }
        return firestoreService.weakensPromiseToday(id: editingSchedule.id, to: edit.schedule)
    }

    /// 「今後すべて」で削除したとき、今日の約束が残るか
    var deletesPromiseFromTomorrow: Bool {
        editingSchedule.map { firestoreService.weakensPromiseToday(id: $0.id, to: nil) } ?? false
    }

    private var canWriteForOpenedOwner: Bool {
        if let openedOwnerID { return openedOwnerID == firestoreService.privateEventOwnerID }
        return firestoreService.isMemoryOnly && firestoreService.privateEventOwnerID == nil
    }

    func clearOperationError() {
        failedOperation = nil
        rejectedMessage = nil
        saveErrorMessage = nil
    }

    func retryFailedOperation() async -> Bool {
        switch failedOperation {
        case .save(let scope): return await save(scope: scope)
        case .delete(let scope): return await delete(scope: scope)
        case nil: return false
        }
    }

    private func write(_ schedule: Schedule, scope: EditScope?) async -> Bool {
        do {
            if let editingSchedule {
                switch scope ?? .all {
                case .thisOnly:
                    guard allowsSingleOccurrenceEdit else { return false }
                    try await firestoreService.addScheduleException(
                        ScheduleException(
                            originalScheduleId: editingSchedule.id,
                            date: targetDate.dateKey,
                            overrideFields: FirestoreService.overrideFields(from: schedule)
                        )
                    )
                case .all:
                    let edit = futureEdit(of: editingSchedule, draft: schedule)
                    try await firestoreService.updateSchedule(edit.schedule, context: .init(
                        openedDay: targetDate.dateKey, changedKeys: edit.changedKeys, restoring: restoredWeekdays
                    ))
                }
            } else {
                try await firestoreService.addSchedule(schedule)
            }
            return true
        } catch FirestoreServiceError.dateBeforeChangeTakesEffect(let start) {
            let parts = start.split(separator: "-").compactMap { Int($0) }
            rejectedMessage = "この変更は\(parts[1])月\(parts[2])日から効きます。その日以降の日付を選んでください"
            return false
        } catch FirestoreServiceError.promiseTodayIsFixed {
            rejectedMessage = Self.fixedPromiseMessage(isRepeating: editingSchedule?.repeatType != .once)
            return false
        } catch FirestoreServiceError.alreadyEnds {
            rejectedMessage = Self.endsTomorrowMessage
            return false
        } catch FirestoreServiceError.documentNotFound where editingSchedule != nil && scope != .thisOnly {
            reportMissingDocument()
            return false
        } catch {
            return false
        }
    }

    /// 終わる日が決まっている予定を「今後すべて」で変えようとしたとき（ERR-44）
    static let endsTomorrowMessage = "この予定は今日で終わります。明日からの予定があれば、そちらを開いて変えてください"

    private static func fixedPromiseMessage(isRepeating: Bool) -> String {
        "今日の約束は変更できません。" + (isRepeating ? "「今後すべて」を選ぶと、明日から変わります。" : "明日からの予定として追加してください。")
    }

    private func saveManualReplacement(for original: Schedule) async -> Bool {
        guard let ownerID = openedOwnerID, ownerID == firestoreService.privateEventOwnerID else { return false }
        let draft = futureEdit(of: original, draft: buildSchedule(pledge: nil)).schedule
        if manualSwitch?.draft != draft {
            let confirmedAt = Date()
            var replacement = draft
            replacement.id = UUID().uuidString
            replacement.createdAt = nil
            replacement.recurrenceStartDay = nil
            replacement.pledge = original.pledge
            manualSwitch = (draft, replacement, confirmedAt)
        }
        guard let request = manualSwitch else { return false }
        do {
            try await firestoreService.switchAppliedScheduleToManual(original: original, replacement: request.replacement,
                ownerID: ownerID, confirmedAt: request.confirmedAt, originalDay: targetDate)
            return ownerID == firestoreService.privateEventOwnerID
        } catch FirestoreServiceError.promiseTodayIsFixed {
            rejectedMessage = Self.fixedPromiseMessage(isRepeating: false)
            return false
        } catch FirestoreServiceError.alreadyEnds {
            rejectedMessage = Self.endsTomorrowMessage
            return false
        } catch FirestoreServiceError.documentNotFound {
            reportMissingDocument()
            return false
        } catch {
            return false
        }
    }

    /// 削除を実行する（編集モードのみ）。SCR-08廃止に伴いScheduleDetailViewから移設した
    /// （2026-07-22）。「この回のみ」はscheduleExceptionsへの追加、「今後すべて」は
    /// ドキュメント自体の削除として扱う。いずれも対応する通知の再計算・取消を行う。
    /// 削除直後にアプリがバックグラウンドに回っても中断されず完了するよう保護する（2026-07-24）
    func delete(scope: EditScope) async -> Bool {
        guard let editingSchedule, !isSaving else { return false }
        // 応答が切れただけで削除は済んでいたとき、やり直しを失敗にしない
        var isRetry = false
        if case .delete = failedOperation { isRetry = true }
        clearOperationError()
        // 前の保存で出た入力の誤りは、削除には関係ない。残すと、約束の変更の画面が閉じない
        validationErrors.removeAll()
        isSaving = true
        defer { isSaving = false }
        let endsTomorrow = scope == .all && deletesPromiseFromTomorrow
        let didSucceed = await BackgroundTaskRunner.withProtection(name: "ScheduleForm.delete", enabled: !firestoreService.isMemoryOnly) {
            guard canWriteForOpenedOwner else { return false }
            do {
                switch scope {
                case .thisOnly:
                    try await firestoreService.addScheduleException(
                        ScheduleException(originalScheduleId: editingSchedule.id, date: targetDate.dateKey, overrideFields: ["isDeleted": "true"])
                    )
                case .all:
                    try await firestoreService.deleteSchedule(id: editingSchedule.id)
                }
                guard canWriteForOpenedOwner else { return false }
                lockService.refresh(from: firestoreService)
                if !firestoreService.isMemoryOnly { NotificationService.shared.refreshSchedules() }
                return true
            } catch FirestoreServiceError.documentNotFound {
                reportMissingDocument()
                return false
            } catch FirestoreServiceError.promiseTodayIsFixed {
                rejectedMessage = "今日の約束は、今日は削除できません"
                return false
            } catch FirestoreServiceError.alreadyEnds {
                if isRetry { return true }
                rejectedMessage = Self.endsTomorrowMessage
                return false
            } catch {
                return false
            }
        }
        if didSucceed {
            if endsTomorrow { OperationBanner.success("「\(editingSchedule.title)」：今日の約束は残り、明日からなくなります") }
        } else if let rejectedMessage {
            saveErrorMessage = rejectedMessage
        } else if !showDocumentNotFoundAlert, !isMissingBehindReview {
            failedOperation = .delete(scope)
            saveErrorMessage = "削除に失敗しました。もう一度お試しください。"
        }
        return didSucceed
    }

    private func buildSchedule(pledge: String?) -> Schedule {
        let selectedType = repeatsEnabled ? repeatType : .once
        var schedule = Schedule(
            id: editingSchedule?.id ?? newScheduleID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            startTime: Self.hhmm(from: startTime),
            endTime: Self.hhmm(from: endTime),
            repeatType: selectedType,
            repeatDays: [],
            date: repeatsEnabled ? nil : onceDate.dateKey,
            categoryId: categoryId,
            isProtectedTime: isProtectedTime,
            preNotifyMinutesList: isProtectedTime ? preNotifyMinutesList : [],
            followUpMinutesList: isProtectedTime ? followUpMinutesList : [],
            motivationText: motivationText.isEmpty ? nil : motivationText,
            pledge: pledge,
            // 編集時は元の作成日時をそのまま引き継ぐ（新規作成時はnilのままFirestore書き込み時に
            // サーバータイムスタンプが付与される。2026-07-24追加）
            createdAt: editingSchedule?.createdAt
        )
        if selectedType == .weekly {
            let selectedDays = Weekday.allCases.filter { repeatDays.contains($0) && weekdayCondition.allowsSelection(of: $0) }
            schedule.repeatDays = selectedDays
            schedule.weekdayCondition = weekdayCondition
            if let original = editingSchedule, original.repeatType == .weekly,
               weekdayCondition == (original.weekdayCondition ?? .includeHolidays) {
                schedule.weekdayCondition = original.weekdayCondition
                let originalSelectableDays = original.repeatDays.filter(weekdayCondition.allowsSelection(of:))
                if Set(selectedDays) == Set(originalSelectableDays) {
                    schedule.repeatDays = original.repeatDays
                }
            }
        }
        schedule.recurrenceStartDay = schedule.repeatType == .once ? nil : editingSchedule?.recurrenceStartDay
        if isProtectedTime {
            // 変えていなければ、保存済みの形のままにする。開いただけの約束に、変更ありとしない
            let opened = editingSchedule?.support, support = PromiseSupport(nag: nag, code: code, lock: lock)
            schedule.support = support == opened ?? .standard ? opened : support
        }
        return schedule
    }

    private static let defaultStartTime = date(fromHHmm: "07:00")
    private static let defaultEndTime = date(fromHHmm: "07:30")

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter
    }()

    static func date(fromHHmm string: String) -> Date {
        timeFormatter.date(from: string) ?? Date()
    }

    static func hhmm(from date: Date) -> String {
        timeFormatter.string(from: date)
    }

}
