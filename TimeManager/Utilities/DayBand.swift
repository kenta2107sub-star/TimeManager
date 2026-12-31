import Foundation

/// 1日の帯（0:00〜24:00）の中の1本。単位は0:00からの分
struct DayBand: Equatable {
    let start: Int
    let end: Int
}

/// アプリ休みの時刻を、日付のある区間と1日の帯にする（基本設計12-1）
enum LockDay {
    /// `day`に始まる休みの区間。終わりが始まり以前なら翌日に終わる
    /// - Parameter extra: 何日も続ける休みで、さらに延ばす日数
    static func interval(start: String, end: String, on day: Date, addingDays extra: Int = 0) -> DateInterval? {
        guard let from = ScheduleTiming.minutes(start), let to = ScheduleTiming.minutes(end) else { return nil }
        let calendar = Calendar.current, first = calendar.startOfDay(for: day)
        func time(_ minutes: Int, addingDays days: Int) -> Date? {
            calendar.date(byAdding: .day, value: days, to: first)
                .flatMap { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }
        }
        guard let begins = time(from, addingDays: 0), let finishes = time(to, addingDays: extra + (to <= from ? 1 : 0)), begins < finishes else { return nil }
        return DateInterval(start: begins, end: finishes)
    }

    /// 曜日でくり返す休みのうち、`day`とその前の日に始まるもの。前の日の夜からの分も、朝まで続く
    static func repeating(start: String, end: String, weekdays: Set<Weekday>, around day: Date) -> [DateInterval] {
        [-1, 0].compactMap { offset in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: day), weekdays.contains(date.weekday) else { return nil }
            return interval(start: start, end: end, on: date)
        }
    }

    /// `day`の分だけを切り出し、重なる区間とつながる区間は1本にまとめる
    static func bands(_ intervals: [DateInterval], on day: Date) -> [DayBand] {
        let calendar = Calendar.current, from = calendar.startOfDay(for: day)
        guard let to = calendar.date(byAdding: .day, value: 1, to: from) else { return [] }
        func minute(_ date: Date) -> Int {
            if date <= from { return 0 }
            if date >= to { return 1440 }
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        return intervals.filter { $0.start < to && from < $0.end }
            .map { DayBand(start: minute($0.start), end: minute($0.end)) }
            .sorted { $0.start < $1.start }
            .reduce(into: []) { result, band in
                if let last = result.last, band.start <= last.end {
                    result[result.count - 1] = DayBand(start: last.start, end: max(last.end, band.end))
                } else {
                    result.append(band)
                }
            }
    }

    /// これから始められる最初の日
    static func firstDay(start: String, after now: Date) -> Date {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        guard let begins = interval(start: start, end: start, on: today)?.start, begins <= now else { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }
}
