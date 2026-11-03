import Foundation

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
    @Published private(set) var validationErrors: [String: String] = [:]
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    private let event: PrivateEvent
    let isEditing: Bool
    private let service: FirestoreService

    init(event: PrivateEvent? = nil, initialDate: Date = Date(), service: FirestoreService = .shared) {
        self.event = event ?? PrivateEvent(id: UUID().uuidString, title: "", date: initialDate.dateKey)
        isEditing = event != nil
        title = self.event.title
        date = self.event.date
        endDate = self.event.effectiveEndDate
        colorHex = self.event.effectiveColorHex
        hasExplicitEndDate = self.event.endDate != nil
        memo = self.event.memo ?? ""
        self.service = service
    }

    func setEndDate(_ value: String) {
        hasExplicitEndDate = true
        endDate = value
    }

    var dateRangeText: String { date == endDate ? date : "\(date)〜\(endDate)" }

    func clearError() { errorMessage = nil }

    func save() async -> Bool {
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
            if isEditing { try await service.updatePrivateEvent(saved) }
            else { try await service.addPrivateEvent(saved) }
        }
    }

    func delete() async -> Bool {
        guard isEditing, !isSaving else { return false }
        return await perform { try await service.deletePrivateEvent(id: event.id) }
    }

    private func perform(_ operation: () async throws -> Void) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await operation()
            return true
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
