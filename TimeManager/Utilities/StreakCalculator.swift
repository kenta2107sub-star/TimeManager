import Foundation

/// FR-14：連続達成日数と自己ベスト
enum StreakCalculator {
    /// 昨日から過去へさかのぼる。達成には記録が要るため、最も古い記録の日より前は結果に影響しない。
    /// 以前は記録の量に関係なく3650日を走査し、画面が数秒止まっていた（2026-12-26）。
    /// - Parameter isAchieved: その日の達成。約束の時間がない日は`nil`（連続を途切れさせない）
    static func calculate(today: Date, calendar: Calendar, earliestRecordedDay: String?,
                          isAchieved: (Date) -> Bool?) -> (current: Int, best: Int) {
        var current = 0
        var best = 0
        var running = 0
        var isStillCounting = true
        guard let earliestRecordedDay,
              var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today)) else { return (0, 0) }
        while ScheduleTiming.dateKey(day, calendar: calendar) >= earliestRecordedDay {
            if let achieved = isAchieved(day) {
                if achieved {
                    running += 1
                    best = max(best, running)
                    if isStillCounting { current = running }
                } else {
                    running = 0
                    isStillCounting = false
                }
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return (current, best)
    }
}
