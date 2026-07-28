import Foundation

enum ExcuseReason: String, Codable, CaseIterable {
    case busy
    case forgot
    case notMotivated
    case other

    var label: String {
        switch self {
        case .busy: return "忙しかった"
        case .forgot: return "忘れていた"
        case .notMotivated: return "やる気が出なかった"
        case .other: return "その他"
        }
    }
}

struct Record: Identifiable, Codable, Hashable {
    var scheduleId: String
    var date: String
    var status: RecordStatus
    var reason: ExcuseReason?
    var reasonNote: String?
    /// 「済」マークを押した時刻（FR-10「誓いの草木」の遅れ算出で使用。2026-07-23追加）
    var completedAt: Date?

    var id: String { "\(scheduleId)_\(date)" }
}
