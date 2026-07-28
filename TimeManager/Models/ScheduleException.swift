import Foundation

struct ScheduleException: Identifiable, Codable, Hashable {
    var originalScheduleId: String
    var date: String
    /// `isDeleted`または各フィールドの上書き値をJSON文字列として保持する（Firestoreの`object`型に相当）
    var overrideFields: [String: String]

    var id: String { "\(originalScheduleId)_\(date)" }
}
