import Foundation
@MainActor final class FirestoreService {
    static let shared = FirestoreService()
    var activeRecordOwnerID: String?
    func record(scheduleId: String, date: String) -> Record? { nil }
    func reconcileWidgetRecord(_ pending: WidgetPendingRecord) async throws {}
}
