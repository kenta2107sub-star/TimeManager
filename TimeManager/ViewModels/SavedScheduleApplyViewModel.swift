import Foundation
import Combine

@MainActor
final class SavedScheduleApplyViewModel: ObservableObject, Identifiable {
    let service: FirestoreService
    let ownerID: String
    let fixedDate: Date?

    @Published private(set) var source: SavedSchedule?
    @Published private(set) var rows: [SavedScheduleRow] = []
    @Published private(set) var editingRow: SavedScheduleRow?
    @Published private(set) var showRowValidation = false
    @Published var isWeekly = false { didSet { if isWeekly != oldValue { draftChanged() } } }
    @Published var selectedDate: Date { didSet { if selectedDate != oldValue { draftChanged() } } }
    @Published var weekdays: Set<Weekday> = [] { didSet { if weekdays != oldValue { draftChanged() } } }
    @Published private(set) var condition: WeeklyDayCondition = .includeHolidays
    @Published private(set) var weekendNotice: String?
    @Published var mode: SavedScheduleApplyMode = .keep { didSet { if mode != oldValue { draftChanged() } } }
    @Published private(set) var revision = UUID()
    @Published private(set) var plan: SavedScheduleApplyPlan?
    @Published private(set) var confirmation: SavedScheduleApplyPlan?
    @Published private(set) var confirmationChanged = false
    @Published private(set) var result: SavedScheduleApplyResult?
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?

    /// 土日を選んだために「祝日は休み」を外した。平日だけに戻したら入れ直す
    private var droppedHolidayRest = false
    private var addedRows: Set<String> = []
    private var lastAutoFill: String?
    private var reviewOperationID: String?
    private var pendingWrite: SavedScheduleApplyCommand?
    /// 結果が分からないまま、条件を変えた書込み
    private var unconfirmedWrite: SavedScheduleApplyCommand?
    /// 確認の画面をはさまず、1回で入れるか。やり直しも同じ道を通す
    private var appliesInOneStep = false
    private var retryStep: RetryStep = .preview
    private let now: () -> Date
    private var initialDate: Date

    private enum RetryStep { case preview, review, confirm }

    init(service: FirestoreService, ownerID: String, fixedDate: Date? = nil, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.ownerID = ownerID
        self.fixedDate = fixedDate
        self.now = now
        let date = fixedDate ?? now()
        selectedDate = date
        initialDate = date
    }

    var ownsSession: Bool { service.privateEventOwnerID == ownerID }
    var isRepeating: Bool { fixedDate == nil && isWeekly }
    var targetDate: Date { fixedDate ?? selectedDate }
    var today: Date { calendar.startOfDay(for: now()) }
    var hasNoWork: Bool { rows.isEmpty }
    var hasDraftChanges: Bool {
        guard let source else { return false }
        return rows != source.rows || isRepeating || mode != .keep || !weekdays.isEmpty
            || condition != .includeHolidays || !calendar.isDate(targetDate, inSameDayAs: initialDate)
    }
    var canSubmit: Bool { !isBusy && ownsSession && editingRow == nil && isValid(at: now()) && !allRowsElapsed }
    var canConfirm: Bool {
        !isBusy && ownsSession && confirmation?.overwriteNeedsHolidayStatus == false
            && (pendingWrite != nil || (isValid(at: now()) && !allRowsElapsed))
    }
    var allRowsElapsed: Bool {
        !isRepeating && !rows.isEmpty && plan?.elapsedRows.count == rows.count
    }

    var dateError: String? {
        !isRepeating && targetDay < dayKey(now()) ? "昨日以前には入れられません。今日からの日を選んでください" : nil
    }

    var weekdayError: String? {
        if condition == .businessDaysOnly && !weekdays.contains(where: \.isBusinessWeekday) {
            return WeeklyDayCondition.invalidBusinessDaysMessage
        }
        return weekdays.isEmpty ? "曜日を1つ以上選択してください" : nil
    }

    var targetLabel: String {
        if isRepeating {
            let days = Weekday.allCases.filter(weekdays.contains).map(\.shortLabel).joined(separator: "・")
            return "今後の毎週\(days)曜"
        }
        return "\(Self.dateLabel(targetDate, includeWeekday: true))だけ"
    }

    /// ボタンに書く、入れる先
    var buttonLabel: String { isRepeating ? targetLabel : Self.dateLabel(targetDate, includeWeekday: true) }

    func resultMessage(_ result: SavedScheduleApplyResult) -> String {
        if result.added == 0 && result.removed == 0 && result.updated == 0 {
            return "同じ予定があるため変更はありません"
        }
        let target = isRepeating ? targetLabel : Self.dateLabel(targetDate)
        var counts: [String] = []
        if result.added > 0 { counts.append("\(result.added)件追加しました") }
        if result.updated > 0 { counts.append("\(result.updated)件更新しました") }
        var message = "\(target)に\(counts.joined(separator: "。"))"
        if result.removed > 0 {
            if !counts.isEmpty { message += "。\n" }
            message += "\(result.removed)件を外しました"
        }
        return message
    }

    static func dateLabel(_ date: Date, includeWeekday: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = includeWeekday ? "M月d日（EEE）" : "M月d日"
        return formatter.string(from: date)
    }

    func choose(_ source: SavedSchedule?) {
        self.source = source
        rows = source?.rows ?? []
        result = nil
        addedRows = []
        cancelRowEdit()
        initialDate = fixedDate ?? now()
        selectedDate = initialDate
        isWeekly = false
        weekdays = []
        condition = .includeHolidays
        droppedHolidayRest = false
        weekendNotice = nil
        mode = .keep
        draftChanged()
    }

    /// 今回の編集で、保存してある内容から変えた行があるか
    var hasEditedRows: Bool { source.map { rows != $0.rows } ?? false }

    /// 入れる日と入れ方はそのままで、別の「いつもの日」に替える
    func replaceSource(_ source: SavedSchedule) {
        self.source = source
        rows = source.rows
        result = nil
        addedRows = []
        cancelRowEdit()
        draftChanged()
    }

    // MARK: - 絵を押す操作（基本設計12-1「いつもの日」）

    /// 曜日を1つでも選んだら毎週、1つもなければ日を選んで1日だけにする。土日を選んでいる間は「祝日は休み」を使えない
    func selectDays(_ days: Set<Weekday>) {
        if condition == .businessDaysOnly, days.contains(where: { !$0.isBusinessWeekday }) {
            setCondition(.includeHolidays)
            droppedHolidayRest = true
        }
        weekdays = days
        isWeekly = !days.isEmpty
        if days.isEmpty {
            // 曜日を1つずつ選び替える途中で0個になっても、次に平日を選んだら「祝日は休み」を戻す
            if condition == .businessDaysOnly { droppedHolidayRest = true }
            setCondition(.includeHolidays)
        } else if droppedHolidayRest, canRestOnHolidays {
            setCondition(.businessDaysOnly)
            droppedHolidayRest = false
        }
    }

    /// 「祝日は休み」を選べるか。平日だけを選んでいるとき
    var canRestOnHolidays: Bool { isRepeating && !weekdays.isEmpty && weekdays.allSatisfy(\.isBusinessWeekday) }

    /// 比べて見せる日。毎週なら、明日から後で最初に当たる日（今日は、始まった予定などの例外が混ざるため使わない）。
    /// 「祝日は休み」では、予定が入らない祝日を飛ばす
    var sampleDate: Date {
        guard isRepeating else { return targetDate }
        return (1...28).lazy.compactMap { self.calendar.date(byAdding: .day, value: $0, to: self.today) }.first {
            self.weekdays.contains($0.weekday)
                && (self.condition == .includeHolidays || JapaneseHolidayProvider.shared.status(on: self.dayKey($0)) != .holiday)
        } ?? targetDate
    }

    /// 入れる前の予定
    var schedulesBefore: [Schedule] { service.schedules(on: sampleDate, calendar: calendar) }

    /// 入れた後の予定。適用の計画がまだないか、計算できなければ`nil`。残る予定だけを見せて、確定した結果と誤解させないため
    var schedulesAfter: [Schedule]? { plan.map { service.schedules(on: sampleDate, applying: $0, calendar: calendar) } }

    func setCondition(_ newCondition: WeeklyDayCondition) {
        guard condition != newCondition else { return }
        condition = newCondition
        weekendNotice = nil
        if newCondition == .businessDaysOnly {
            let removed = Weekday.allCases.filter { weekdays.contains($0) && !$0.isBusinessWeekday }
            if !removed.isEmpty {
                weekdays.subtract(removed)
                let days = removed.map { "\($0.shortLabel)曜" }.joined(separator: "・")
                weekendNotice = "平日のみのため、\(days)を外しました"
            }
        }
        draftChanged()
    }

    func toggleWeekday(_ day: Weekday) {
        guard condition != .businessDaysOnly || day.isBusinessWeekday else { return }
        if weekdays.contains(day) { weekdays.remove(day) } else { weekdays.insert(day) }
    }

    var editingRequiresCategory: Bool {
        guard let row = editingRow else { return false }
        return addedRows.contains(row.id) || !rows.contains(where: { $0.id == row.id })
    }

    func beginRowEdit(_ row: SavedScheduleRow? = nil) {
        guard editingRow == nil else { return }
        editingRow = row ?? SavedScheduleRow(rowID: UUID().uuidString, title: "", startTime: "07:00", endTime: "07:30",
                                             categoryId: "", isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
    }

    func edit(title: String? = nil, startTime: String? = nil, endTime: String? = nil, categoryID: String? = nil) {
        guard var row = editingRow else { return }
        if let title { row.title = title }
        if let categoryID {
            row.categoryId = categoryID
            if let category = service.categories.first(where: { $0.id == categoryID }),
               row.title.isEmpty || row.title == lastAutoFill {
                row.title = category.name
                lastAutoFill = category.name
            }
        }
        if let startTime, startTime != row.startTime {
            row.startTime = startTime
            if editingRequiresCategory, let start = ScheduleTiming.minutes(startTime) {
                let end = (start + 30) % (24 * 60)
                row.endTime = String(format: "%02d:%02d", end / 60, end % 60)
            }
        }
        if let endTime { row.endTime = endTime }
        editingRow = row
    }

    func finishRowEdit() {
        guard var row = editingRow else { return }
        showRowValidation = true
        guard titleError(row) == nil, timeError(row) == nil, categoryError(row) == nil else { return }
        row.title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            if rows[index] != row {
                rows[index] = row
                draftChanged()
            }
        } else {
            addedRows.insert(row.id)
            rows.append(row)
            draftChanged()
        }
        cancelRowEdit()
    }

    func cancelRowEdit() {
        editingRow = nil
        lastAutoFill = nil
        showRowValidation = false
    }

    func removeRow(_ id: String) {
        rows.removeAll { $0.id == id }
        addedRows.remove(id)
        draftChanged()
    }

    func titleError(_ row: SavedScheduleRow) -> String? {
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return "予定名を入力してください" }
        if title.count > 50 { return "予定名は50文字以内で入力してください" }
        return nil
    }

    func timeError(_ row: SavedScheduleRow) -> String? {
        guard let start = ScheduleTiming.minutes(row.startTime), let end = ScheduleTiming.minutes(row.endTime) else {
            return "有効な時刻を選択してください"
        }
        return start == end ? "開始時刻と終了時刻は異なる時刻にしてください" : nil
    }

    func categoryError(_ row: SavedScheduleRow) -> String? {
        row.categoryId.isEmpty ? "カテゴリを選択してください" : nil
    }

    func loadPreview() async {
        guard let command = makeRequest(), !isBusy, confirmation == nil else { return }
        let requestedRevision = revision
        do {
            let newPlan = try await service.draftSavedScheduleApplication(command, ownerID: ownerID)
            guard requestedRevision == revision, ownsSession, !Task.isCancelled, !isBusy, confirmation == nil else { return }
            plan = newPlan
            errorMessage = nil
        } catch {
            guard requestedRevision == revision, ownsSession, !Task.isCancelled, !isBusy, confirmation == nil else { return }
            fail(at: .preview, error)
        }
    }

    func submit() async {
        guard !isBusy, confirmation == nil, editingRow == nil, let command = makeRequest() else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let current = try await service.previewSavedScheduleApplication(command, ownerID: ownerID)
            guard ownsSession else { return }
            plan = current
            if !allRowsElapsed {
                reviewOperationID = command.operationID
                confirmation = current
            }
        } catch {
            fail(at: .review, error)
        }
    }

    /// 表で見せている内容のまま入れる。サーバーの予定が変わっていて、外れる予定や件数が違うときは、入れずに新しい表を見せる
    func apply() async {
        appliesInOneStep = true
        if let confirmation { return await confirm(confirmation) }
        guard await settleUnconfirmedWrite(), let shown = plan else { return }
        await submit()
        guard let checked = confirmation else { return }
        if showsSameImpact(checked, shown) { await confirm(checked) } else { confirmationChanged = true }
    }

    /// 前に押した分の結果が分からないまま条件を変えたときは、入っていたかを先に確かめる。確かめずに進むと、両方が入ることがある
    /// - Returns: 続けて入れてよいか
    private func settleUnconfirmedWrite() async -> Bool {
        guard let write = unconfirmedWrite else { return true }
        guard !isBusy else { return false }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let completed = try await service.completedSavedScheduleApplication(write, ownerID: ownerID)
            guard ownsSession else { return false }
            unconfirmedWrite = nil
            guard completed != nil else { return true }
            // 前に押した分が、もう入っていた。表を作り直して、もう一度押してもらう
            plan = nil
            confirmationChanged = true
            revision = UUID()
        } catch {
            fail(at: .review, error)
        }
        return false
    }

    /// 本人に見える違いがないか。作る予定のIDは計画のたびに変わるので比べない
    private func showsSameImpact(_ first: SavedScheduleApplyPlan, _ second: SavedScheduleApplyPlan) -> Bool {
        func removals(_ plan: SavedScheduleApplyPlan) -> [SavedScheduleRemoval] { plan.removals.sorted { $0.id < $1.id } }
        func counts(_ plan: SavedScheduleApplyPlan) -> [Int] {
            [plan.result.added, plan.result.updated, plan.result.removed, plan.result.skippedDuplicates]
        }
        return removals(first) == removals(second) && counts(first) == counts(second) && Set(first.elapsedRows) == Set(second.elapsedRows)
            && first.overwriteNeedsHolidayStatus == second.overwriteNeedsHolidayStatus
    }

    func cancelConfirmation() {
        confirmation = nil
        confirmationChanged = false
        reviewOperationID = nil
        pendingWrite = nil
        errorMessage = nil
    }

    func confirm(_ reviewed: SavedScheduleApplyPlan) async {
        guard !isBusy, confirmation != nil, let reviewOperationID, ownsSession else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            if let pendingWrite {
                if let completed = try await service.completedSavedScheduleApplication(pendingWrite, ownerID: ownerID) {
                    finish(completed)
                    return
                }
                self.pendingWrite = nil
            }
            guard let command = makeRequest(operationID: reviewOperationID) else {
                cancelConfirmation()
                return
            }
            let current = try await service.previewSavedScheduleApplication(command, ownerID: ownerID)
            guard ownsSession else { return }
            if !matchesReview(current, reviewed) {
                updateConfirmation(current)
            } else if !allRowsElapsed && !current.overwriteNeedsHolidayStatus {
                try await commit(command, plan: current)
            }
        } catch SavedScheduleError.stalePlan {
            pendingWrite = nil
            guard let refreshed = makeRequest(operationID: reviewOperationID) else {
                cancelConfirmation()
                return
            }
            do {
                let current = try await service.previewSavedScheduleApplication(refreshed, ownerID: ownerID)
                guard ownsSession else { return }
                updateConfirmation(current)
            } catch {
                fail(at: .confirm, error)
            }
        } catch {
            fail(at: .confirm, error)
        }
    }

    func retry() async {
        switch retryStep {
        case .preview: await loadPreview()
        case .review: if appliesInOneStep { await apply() } else { await submit() }
        case .confirm:
            if let confirmation { await confirm(confirmation) }
        }
    }

    func clearError() { errorMessage = nil }

    private var calendar: Calendar { Calendar(identifier: .gregorian) }
    private var targetDay: String { dayKey(targetDate) }

    private func dayKey(_ date: Date) -> String {
        ScheduleTiming.dateKey(date, calendar: calendar)
    }

    private func isValid(at date: Date) -> Bool {
        guard source != nil, !rows.isEmpty, isRepeating ? weekdayError == nil : targetDay >= dayKey(date) else { return false }
        return rows.allSatisfy { titleError($0) == nil && timeError($0) == nil && categoryError($0) == nil }
    }

    private func makeRequest(operationID: String = UUID().uuidString) -> SavedScheduleApplyCommand? {
        let instant = now()
        guard let source, ownsSession, isValid(at: instant) else { return nil }
        return SavedScheduleApplyCommand(operationID: operationID, sourceID: source.id, rows: rows,
                                         weekdays: isRepeating ? weekdays : [targetDate.weekday],
                                         weekdayCondition: isRepeating ? condition : .includeHolidays, confirmedAt: instant,
                                         targetDay: isRepeating ? nil : targetDay, mode: mode)
    }

    private func draftChanged() {
        if let pendingWrite { unconfirmedWrite = pendingWrite }
        cancelConfirmation()
        plan = nil
        revision = UUID()
    }

    private func matchesReview(_ current: SavedScheduleApplyPlan, _ reviewed: SavedScheduleApplyPlan) -> Bool {
        current.removals == reviewed.removals && current.elapsedRows == reviewed.elapsedRows
            && current.overwriteNeedsHolidayStatus == reviewed.overwriteNeedsHolidayStatus
            && current.hasCarryover == reviewed.hasCarryover && current.result == reviewed.result
            && current.changes == reviewed.changes && current.manualChanges == reviewed.manualChanges
    }

    private func updateConfirmation(_ current: SavedScheduleApplyPlan) {
        plan = current
        confirmation = current
        confirmationChanged = true
    }

    private func commit(_ command: SavedScheduleApplyCommand, plan: SavedScheduleApplyPlan) async throws {
        pendingWrite = command
        let committed = try await service.applySavedSchedule(command, confirming: plan, ownerID: ownerID)
        finish(committed)
    }

    private func finish(_ committed: SavedScheduleApplyResult) {
        guard ownsSession else { return }
        pendingWrite = nil
        result = committed
        if !service.isMemoryOnly { NotificationService.shared.refreshSchedules() }
    }

    private func fail(at step: RetryStep, _ error: Error) {
        guard ownsSession else { return }
        retryStep = step
        switch error {
        case SavedScheduleError.promiseToday: errorMessage = "今日の約束は外せません。明日からの日を選んでください"
        default:
            let isGone = service.savedScheduleLoadState == .loaded && appliesInOneStep && !service.savedSchedules.contains { $0.id == source?.id }
            errorMessage = isGone ? "この「いつもの日」は、もうありません。前の画面に戻って選び直してください" : "いつもの日を適用できませんでした。もう一度お試しください"
        }
    }
}
