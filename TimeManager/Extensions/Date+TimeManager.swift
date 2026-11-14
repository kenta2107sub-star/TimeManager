import Foundation

enum SchedulePageNavigation {
    static func swipeOffset(x: Double, y: Double) -> Int? {
        guard abs(x) >= 40, abs(x) >= 1.5 * abs(y) else { return nil }
        return x < 0 ? 1 : -1
    }

    static func movingMonth(from date: Date, by offset: Int, calendar: Calendar = .current) -> Date? {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let destination = calendar.date(byAdding: .month, value: offset, to: month.start),
              let days = calendar.range(of: .day, in: .month, for: destination) else { return nil }
        return calendar.date(byAdding: .day, value: min(calendar.component(.day, from: date), days.count) - 1, to: destination)
    }
}

extension Date {
    /// FR-19共通ルール#2：端末のタイムゾーン・ローカルカレンダーを基準とする（固定タイムゾーンにしない）
    static let mockDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter
    }()

    var dateKey: String {
        Date.mockDateFormatter.string(from: self)
    }

    var weekday: Weekday {
        let calendar = Calendar(identifier: .gregorian)
        let component = calendar.component(.weekday, from: self)
        switch component {
        case 1: return .sun
        case 2: return .mon
        case 3: return .tue
        case 4: return .wed
        case 5: return .thu
        case 6: return .fri
        default: return .sat
        }
    }
}
