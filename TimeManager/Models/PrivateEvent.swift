import Foundation

struct PrivateEvent: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var date: String
    var memo: String?
    var createdAt: Date?
    var updatedAt: Date?

    static func isValidDate(_ value: String) -> Bool {
        guard value.count == 10, let date = Date.mockDateFormatter.date(from: value) else { return false }
        return date.dateKey == value
    }

    static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        let left = lhs.createdAt ?? .distantFuture
        let right = rhs.createdAt ?? .distantFuture
        return left == right ? lhs.id < rhs.id : left < right
    }
}
