import Foundation

/// Source: https://www8.cao.go.jp/chosei/shukujitsu/syukujitsu.csv (2026-09-30).
/// Bundled official dates only; no prediction or network access.
struct JapaneseHolidayProvider {
    static let shared = JapaneseHolidayProvider()
    private let names: [String: String]

    init(csv: String? = nil) {
        let source = csv ?? Bundle.main.url(forResource: "JapaneseHolidays", withExtension: "csv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        var result: [String: String] = [:]
        for line in source.components(separatedBy: .newlines) {
            let fields = line.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let key = String(fields[0])
            let name = String(fields[1]).trimmingCharacters(in: .whitespaces)
            guard PrivateEvent.isValidDate(key), !name.isEmpty, result[key] == nil else { continue }
            result[key] = name
        }
        names = result
    }

    func holidayName(on date: Date) -> String? { names[date.dateKey] }
    func isHoliday(_ date: Date) -> Bool { holidayName(on: date) != nil }

    enum DayColor: Equatable { case regular, saturday, holiday }
    func dayColor(on date: Date) -> DayColor {
        if isHoliday(date) || date.weekday == .sun { return .holiday }
        return date.weekday == .sat ? .saturday : .regular
    }
}
