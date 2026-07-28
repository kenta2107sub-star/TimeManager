import Foundation

/// FR-15未記録分の抽出・記録ロジック。
@MainActor
final class ExcuseViewModel: ObservableObject {
    struct Target: Identifiable {
        let scheduleId: String
        let date: String
        var id: String { "\(scheduleId)_\(date)" }
    }

    @Published private(set) var pendingTargets: [Target]
    @Published var selectedReason: ExcuseReason?
    @Published var reasonNote = ""
    @Published var validationErrorMessage: String?

    private let firestoreService: FirestoreService

    var currentTarget: Target? { pendingTargets.first }

    init(firestoreService: FirestoreService = .shared, targets: [(scheduleId: String, date: String)] = MockData.unrecordedExcuseTargets) {
        self.firestoreService = firestoreService
        pendingTargets = targets.map { Target(scheduleId: $0.scheduleId, date: $0.date) }
    }

    func scheduleTitle(for target: Target) -> String {
        firestoreService.schedules.first { $0.id == target.scheduleId }?.title ?? ""
    }

    func displayDate(for target: Target) -> String {
        guard let date = Date.mockDateFormatter.date(from: target.date) else { return target.date }
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter.string(from: date)
    }

    func selectReason(_ reason: ExcuseReason) {
        selectedReason = reason
        validationErrorMessage = nil
    }

    @discardableResult
    func recordCurrent() -> Bool {
        guard let target = currentTarget, let reason = selectedReason else { return false }
        if reason == .other && reasonNote.trimmingCharacters(in: .whitespaces).isEmpty {
            validationErrorMessage = "理由を入力してください"
            return false
        }
        firestoreService.setExcuse(
            scheduleId: target.scheduleId,
            date: target.date,
            reason: reason,
            reasonNote: reason == .other ? reasonNote : nil
        )
        pendingTargets.removeFirst()
        selectedReason = nil
        reasonNote = ""
        validationErrorMessage = nil
        return true
    }
}
