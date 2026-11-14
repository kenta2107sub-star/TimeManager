import Foundation
import Combine

@MainActor
final class PrivateEventFormViewModel: ObservableObject {
    @Published var title: String
    @Published var date: String {
        didSet { if !hasExplicitEndDate { endDate = date } }
    }
    @Published private(set) var endDate: String
    @Published var colorHex: String
    private var hasExplicitEndDate: Bool
    @Published var memo: String
    @Published var frequency: PrivateEventRule.Frequency
    @Published var repeatWeekdays: [Int]
    @Published var endsOnDate: Bool
    @Published var repeatUntil: String
    @Published private(set) var validationErrors: [String: String] = [:]
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    private let event: PrivateEvent
    private let openedOccurrence: PrivateEventOccurrence?
    private let openedOwnerID: String?
    let isEditing: Bool
    private let service: FirestoreService
    var isSeries: Bool { event.privateRecurrence != nil }
    var isWholeSeriesContext: Bool { openedOccurrence?.isWholeSeriesContext == true }
    var originalStartDate: String? { isWholeSeriesContext ? nil : openedOccurrence?.originalStartDate }

    init(event: PrivateEvent? = nil, occurrence: PrivateEventOccurrence? = nil, initialDate: Date = Date(), service: FirestoreService = .shared) {
        self.event = occurrence?.source ?? event ?? PrivateEvent(id: UUID().uuidString, title: "", date: (try? PrivateEventDay(localDate: initialDate).raw) ?? initialDate.dateKey)
        openedOccurrence = occurrence
        if let owner = occurrence?.owner { openedOwnerID = owner.id }
        else { openedOwnerID = service.privateEventOwnerID }
        isEditing = event != nil || occurrence != nil
        let shown = occurrence?.event ?? self.event
        let rule = occurrence?.content.rule ?? self.event.privateRecurrence?.rule ?? .init()
        title = shown.title
        date = shown.date
        endDate = shown.effectiveEndDate
        colorHex = shown.effectiveColorHex
        hasExplicitEndDate = shown.endDate != nil
        memo = shown.memo ?? ""
        frequency = rule.frequency
        repeatWeekdays = rule.weekdays.isEmpty ? [(try? PrivateEventDay(shown.date).weekday) ?? 2] : rule.weekdays
        endsOnDate = rule.until != nil
        repeatUntil = rule.until?.raw ?? shown.date
        self.service = service
    }

    func setEndDate(_ value: String) {
        hasExplicitEndDate = true
        endDate = value
    }

    var dateRangeText: String { date == endDate ? date : "\(date)〜\(endDate)" }

    func clearError() { errorMessage = nil }

    func save(scope: PrivateEventEditScope = .all) async -> Bool {
        guard !isSaving else { return false }
        var errors: [String: String] = [:]
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty { errors["title"] = "予定名を入力してください" }
        else if cleanTitle.count > 100 { errors["title"] = "予定名は100文字以内で入力してください" }
        if !PrivateEvent.isValidDate(date) { errors["date"] = "日付を選択してください" }
        if !PrivateEvent.isValidDate(endDate) { errors["endDate"] = "終了日を選択してください" }
        else if endDate < date { errors["endDate"] = "終了日は開始日以降に設定してください" }
        if !PrivateEvent.isValidColorHex(colorHex) { errors["colorHex"] = "不透明な6桁のRGB色を選択してください" }
        if memo.count > 1000 { errors["memo"] = "メモは1000文字以内で入力してください" }
        if frequency == .weekly && (repeatWeekdays.isEmpty || !repeatWeekdays.allSatisfy({ (1...7).contains($0) })) { errors["repeat"] = "曜日を1つ以上選択してください" }
        if endsOnDate && (try? PrivateEventDay(repeatUntil)) == nil { errors["repeatUntil"] = "繰返し終了日を選択してください" }
        validationErrors = errors
        guard errors.isEmpty else { return false }
        var saved = event
        saved.title = cleanTitle
        saved.date = date
        saved.endDate = endDate == date ? nil : endDate
        saved.colorHex = colorHex.uppercased()
        let cleanMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.memo = cleanMemo.isEmpty ? nil : cleanMemo
        return await perform {
            let owner = try service.requirePrivateEventOwner(openedOwnerID)
            let start = try PrivateEventDay(date), end = try PrivateEventDay(endDate)
            let oldRule = openedOccurrence?.content.rule ?? event.privateRecurrence?.rule ?? .init()
            let rule = PrivateEventRule(frequency: frequency, weekdays: frequency == .weekly ? repeatWeekdays : oldRule.weekdays,
                until: endsOnDate ? try PrivateEventDay(repeatUntil) : nil)
            if isSeries {
                guard let openedOccurrence else { throw PrivateEventRecurrenceError.invalidData }
                let opened = openedOccurrence.content
                let input = PrivateEventTemplate(start: start, span: start.distance(to: end) + 1, title: title,
                    color: colorHex.uppercased() == opened.color.uppercased() ? opened.color : colorHex,
                    memo: memo == (opened.memo ?? "") ? opened.memo : memo, rule: rule)
                var change = event.privateChange(from: opened, to: input)
                // Normalize changed fields after comparison; normalization is not a user edit.
                if change.title != nil { change.title = cleanTitle }
                if change.color != nil { change.color = colorHex.uppercased() }
                if change.memo != nil { change.memo = cleanMemo }
                saved = try event.editing(openedOccurrence, with: change, scope: scope)
                if let state = saved.privateRecurrence, state.rule.frequency == .once,
                   state.future.isEmpty, state.exceptions.isEmpty, state.deletedFrom == nil,
                   state.originAnchor.raw == saved.date,
                   state.rule.until.map({ state.originAnchor <= $0 }) ?? true {
                    saved.privateRecurrence = nil
                }
            } else if frequency != .once {
                saved.privateRecurrence = PrivateEventRecurrence(rule: rule, originAnchor: start)
            }
            if saved.privateRecurrence != nil, saved != event, try !saved.hasOccurrence() {
                throw PrivateEventRecurrenceError.noOccurrences
            }
            if saved.privateRecurrence != nil, saved != event, scope != .thisOnly {
                try saved.validatePrivateExpansion(changedFrom: event)
            }
            if isEditing { try await service.updatePrivateEvent(saved, ownerID: owner) }
            else { try await service.addPrivateEvent(saved, ownerID: owner) }
        }
    }

    func delete(scope: PrivateEventEditScope = .all) async -> Bool {
        guard isEditing, !isSaving else { return false }
        return await perform {
            let owner = try service.requirePrivateEventOwner(openedOwnerID)
            if isSeries {
                guard let openedOccurrence else { throw PrivateEventRecurrenceError.invalidData }
                if let saved = try event.deleting(openedOccurrence, scope: scope) {
                    try await service.updatePrivateEvent(saved, ownerID: owner)
                } else { try await service.deletePrivateEvent(id: event.id, ownerID: owner) }
            } else { try await service.deletePrivateEvent(id: event.id, ownerID: owner) }
        }
    }

    private func perform(_ operation: () async throws -> Void) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await operation()
            _ = try service.requirePrivateEventOwner(openedOwnerID)
            return true
        } catch PrivateEventRecurrenceError.invalidScope {
            errorMessage = isWholeSeriesContext ? "この画面ではシリーズ全体を変更できます。入力は残っています。"
                : "周期の変更は「以降すべて」または「すべて」を選んでください。入力は残っています。"
        } catch PrivateEventRecurrenceError.noOccurrences {
            let message = "この設定では表示される回がありません。開始日・曜日・繰返し終了日を確認してください。"
            if frequency != .once && endsOnDate { validationErrors["repeatUntil"] = message }
            else { errorMessage = message }
        } catch PrivateEventRecurrenceError.displayLimitExceeded {
            errorMessage = "1週間の表示に必要な繰返しの候補が多すぎます。期間を短くするか、周期や繰返し終了日を変更してください。入力は残っています。"
        } catch FirestoreServiceError.documentNotFound {
            errorMessage = "このプライベート予定は既に削除されています"
        } catch FirestoreServiceError.unauthenticated {
            errorMessage = "サインインしてからもう一度お試しください"
        } catch {
            errorMessage = "保存に失敗しました。入力は残っています。もう一度お試しください。"
        }
        return false
    }
}
