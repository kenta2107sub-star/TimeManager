import Foundation

/// 「今日」を表示したまま日付が変わったときだけ、新しい今日へ移る。別の日を見ているときは動かさない
/// （詳細設計13-4）。
struct TodayFollower {
    private var lastToday: Date

    init(today: Date) { lastToday = today }

    /// - Returns: 移る先の日付。移らないときは`nil`
    mutating func destination(displayed: Date, now: Date, calendar: Calendar = .current) -> Date? {
        let wasDisplayingToday = calendar.isDate(displayed, inSameDayAs: lastToday)
        let dayChanged = !calendar.isDate(now, inSameDayAs: lastToday)
        lastToday = now
        return wasDisplayingToday && dayChanged ? now : nil
    }
}
