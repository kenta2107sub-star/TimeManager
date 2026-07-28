import Foundation

enum RepeatType: String, Codable, CaseIterable {
    case daily
    case weekly
    /// 繰り返さない単発予定（2026-07-24追加）。この場合`Schedule.date`が対象日を持つ
    case once
}

enum Weekday: String, Codable, CaseIterable, Identifiable {
    case mon, tue, wed, thu, fri, sat, sun

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .mon: return "月"
        case .tue: return "火"
        case .wed: return "水"
        case .thu: return "木"
        case .fri: return "金"
        case .sat: return "土"
        case .sun: return "日"
        }
    }
}

enum RecordStatus: String, Codable {
    case done
    case notDone
}

struct Schedule: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var startTime: String
    var endTime: String
    var repeatType: RepeatType
    var repeatDays: [Weekday]
    /// 単発予定（`repeatType == .once`）の対象日（`YYYY-MM-DD`）。それ以外はnil（2026-07-24追加）
    var date: String?
    var categoryId: String
    var isProtectedTime: Bool
    var preNotifyEnabled: Bool
    var preNotifyCount: Int?
    var preNotifyIntervalMinutes: Int?
    var followUpEnabled: Bool
    var followUpCount: Int?
    var followUpIntervalMinutes: Int?
    var motivationText: String?
    var pledge: String?
    /// 作成日時（`FieldValue.serverTimestamp()`で付与。2026-07-24追加）。繰り返し予定が
    /// 作成日より前の日には適用されないようにする判定に使う（`FirestoreService.schedules(on:)`参照）
    var createdAt: Date?
}
