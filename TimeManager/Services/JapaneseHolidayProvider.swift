import Foundation

/// Source: https://www8.cao.go.jp/chosei/shukujitsu/syukujitsu.csv (2026-09-30).
/// Bundled official dates only; no prediction or network access.
struct JapaneseHolidayProvider {
    static let shared = JapaneseHolidayProvider()
    private static let coveredDays = "1955-01-01"..."2027-11-23"
    private let names: [String: String]
    private let hasValidCSV: Bool

    init(csv: String? = nil) {
        let source = csv ?? Bundle.main.url(forResource: "JapaneseHolidays", withExtension: "csv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let lines = source.components(separatedBy: .newlines).filter { !$0.isEmpty }
        var result: [String: String] = [:]
        var valid = lines.first == "date,name" && lines.count > 1
        for line in lines.dropFirst() {
            let fields = line.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { valid = false; continue }
            let key = String(fields[0])
            let name = String(fields[1]).trimmingCharacters(in: .whitespaces)
            guard (try? PrivateEventDay(key)) != nil, !name.isEmpty, result[key] == nil else { valid = false; continue }
            result[key] = name
        }
        names = result
        hasValidCSV = valid && (csv != nil || (result[Self.coveredDays.lowerBound] != nil && result[Self.coveredDays.upperBound] != nil))
    }

    enum Status: Equatable { case holiday, ordinary, unavailable }

    func status(on day: String) -> Status {
        guard hasValidCSV, Self.coveredDays.contains(day), (try? PrivateEventDay(day)) != nil else { return .unavailable }
        return names[day] == nil ? .ordinary : .holiday
    }

    func status(on date: Date) -> Status {
        guard let day = try? PrivateEventDay(localDate: date) else { return .unavailable }
        return status(on: day.raw)
    }

    func holidayName(on date: Date) -> String? { names[date.dateKey] }
    /// 月のマスに1行で入る名前。読み上げには正式な名前を使う
    static func shortName(_ name: String) -> String {
        shortNames[name] ?? name
    }
    private static let shortNames = [
        "建国記念の日": "建国記念", "憲法記念日": "憲法記念", "勤労感謝の日": "勤労感謝", "天皇誕生日": "天皇誕生",
        "こどもの日": "こども", "みどりの日": "みどり", "スポーツの日": "スポーツ", "体育の日（スポーツの日）": "体育の日",
        "休日（祝日扱い）": "休日", "即位礼正殿の儀": "即位礼"
    ]
    func isHoliday(_ date: Date) -> Bool { holidayName(on: date) != nil }

    enum DayColor: Equatable { case regular, saturday, holiday }
    func dayColor(on date: Date) -> DayColor {
        if isHoliday(date) || date.weekday == .sun { return .holiday }
        return date.weekday == .sat ? .saturday : .regular
    }
}

func evaluateWeekly(startDay: String, weekdays: [Weekday], condition: WeeklyDayCondition?,
                    holidays: JapaneseHolidayProvider = .shared) -> WeeklyDayEvaluation {
    guard let day = try? PrivateEventDay(startDay), let weekday = Weekday(calendarWeekday: day.weekday),
          weekdays.contains(weekday) else { return .excluded }
    guard condition == .businessDaysOnly else { return .included }
    guard weekday.isBusinessWeekday else { return .excluded }
    switch holidays.status(on: startDay) {
    case .holiday: return .excluded
    case .ordinary: return .included
    case .unavailable: return .unresolved
    }
}
