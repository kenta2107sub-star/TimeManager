import Foundation

struct PrivateEvent: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var date: String
    var endDate: String?
    var colorHex: String?
    var memo: String?
    var createdAt: Date?
    var updatedAt: Date?

    var effectiveEndDate: String { endDate ?? date }
    var effectiveColorHex: String { colorHex ?? "#6C496F" }
    var dateRangeText: String { date == effectiveEndDate ? date : "\(date)〜\(effectiveEndDate)" }
    func contains(_ key: String) -> Bool { date <= key && key <= effectiveEndDate }

    static func isValidDate(_ value: String) -> Bool {
        guard value.count == 10, let date = Date.mockDateFormatter.date(from: value) else { return false }
        return date.dateKey == value
    }

    static func isValidColorHex(_ value: String) -> Bool {
        value.utf8.count == 7 && value.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
    }

    static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        if lhs.effectiveEndDate != rhs.effectiveEndDate { return lhs.effectiveEndDate > rhs.effectiveEndDate }
        let left = lhs.createdAt ?? .distantFuture
        let right = rhs.createdAt ?? .distantFuture
        return left == right ? lhs.id < rhs.id : left < right
    }
}
