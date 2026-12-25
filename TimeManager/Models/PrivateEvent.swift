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
    var privateRecurrence: PrivateEventRecurrence? = nil

    var effectiveEndDate: String { endDate ?? date }
    var effectiveColorHex: String { colorHex ?? "#6C496F" }
    var dateRangeText: String { date == effectiveEndDate ? date : "\(date)〜\(effectiveEndDate)" }
    var shortDateRangeText: String {
        guard let start = Date.mockDateFormatter.date(from: date),
              let end = Date.mockDateFormatter.date(from: effectiveEndDate) else { return dateRangeText }
        // 端末の暦が和暦でも、保存と同じ西暦で表示する
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let includeYear = calendar.component(.year, from: start) != calendar.component(.year, from: end)
        func text(_ value: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: value)
            return (includeYear ? "\(parts.year!)/" : "") + "\(parts.month!)/\(parts.day!)"
        }
        return date == effectiveEndDate ? text(start) : "\(text(start))~\(text(end))"
    }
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

extension PrivateEvent {
    enum CodingKeys: String, CodingKey { case id, title, date, endDate, colorHex, memo, createdAt, updatedAt, privateRecurrence }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        date = try c.decode(String.self, forKey: .date)
        endDate = try c.decodeIfPresent(String.self, forKey: .endDate)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        memo = try c.decodeIfPresent(String.self, forKey: .memo)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        privateRecurrence = try c.decodeIfPresent(PrivateEventRecurrence.self, forKey: .privateRecurrence)
        if privateRecurrence != nil { try validatePrivateEvent() }
    }
}
