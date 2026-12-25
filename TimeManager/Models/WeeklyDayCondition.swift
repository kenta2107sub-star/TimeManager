import Foundation

enum WeeklyDayCondition: String, Codable, CaseIterable, Identifiable {
    case includeHolidays, businessDaysOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .includeHolidays: return "祝日も含める"
        case .businessDaysOnly: return "平日のみ"
        }
    }

    static let invalidBusinessDaysMessage = "「平日のみ」では月曜〜金曜から1日以上選択してください"
    static let unavailableHolidayMessage = "祝日を判定できないため、「平日のみ」の対象予定を表示できません"
    static let businessDaysDescription = "選んだ月曜〜金曜から、日本の祝日・休日（振替休日を含む）を除きます。"

    func allowsSelection(of day: Weekday) -> Bool {
        self != .businessDaysOnly || day.isBusinessWeekday
    }

    func excludedDaysLabel(in days: some Sequence<Weekday>) -> String? {
        let selected = Set(days)
        let excluded = Weekday.allCases.filter { selected.contains($0) && !allowsSelection(of: $0) }
        guard !excluded.isEmpty else { return nil }
        return excluded.map { $0.shortLabel + "曜" }.joined(separator: "・")
    }

    func removedDaysNotice(for days: some Sequence<Weekday>) -> String? {
        excludedDaysLabel(in: days).map { "平日のみのため、\($0)を外しました。" }
    }

    func legacyDaysNotice(for days: some Sequence<Weekday>) -> String? {
        excludedDaysLabel(in: days).map { "保存済みの設定に\($0)が含まれています。該当日には予定は入りません。" }
    }
}

enum WeeklyDayEvaluation: Equatable {
    case included, excluded, unresolved
}

extension Weekday {
    var isBusinessWeekday: Bool { self != .sat && self != .sun }

    init?(calendarWeekday: Int) {
        guard (1...7).contains(calendarWeekday) else { return nil }
        self = Self.allCases[(calendarWeekday + 5) % 7]
    }
}
