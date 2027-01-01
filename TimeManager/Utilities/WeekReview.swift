import Foundation

/// 今日までの7日の約束と、直したほうがいい約束（基本設計14-5「この1週間」）
struct WeekReview: Equatable {
    struct Day: Equatable, Identifiable {
        let date: Date
        let done: Int
        let total: Int
        /// まだ終わっていない約束があるか。今日のほか、昨日の夜から続く回があるときも立つ
        let isOpen: Bool
        let isToday: Bool
        var id: String { date.dateKey }
        /// その日の約束が全部できたか
        var isPerfect: Bool { total > 0 && done == total }
    }

    /// 続けて遅れているか、できていない約束
    struct Suggestion: Equatable {
        /// 予定のID。いつもの日から毎週で入れた約束は、曜日ごとに別のIDになるので、いくつも入る
        let scheduleIDs: Set<String>
        let title: String
        /// いちばん新しい回の、始まりの時刻
        let start: String
        /// 終わった回の数と、そのうち遅れて始めた回・できなかった回
        let counted: Int
        let late: Int
        let missed: Int
        /// 遅れて始めた回の、遅れの平均（分）
        let averageDelay: Int

        /// 何分遅くするとよいか。平均の遅れを15分の単位に切り上げ、1時間までにする。次のときは勧めない（`nil`）
        /// - 遅れて始めた回がない
        /// - 曜日ごとに別の予定になっている（1つを直しても、その曜日しか変わらない）
        /// - 始まりが次の日になる（曜日がずれて、1日早い予定になってしまう）
        var shift: Int? {
            let minutes = min(60, max(15, (averageDelay + 14) / 15 * 15))
            return late > 0 && scheduleIDs.count == 1 && ClockText.minutes(start) + minutes < 1440 ? minutes : nil
        }
        var message: String {
            var parts: [String] = []
            if late > 0 { parts.append("\(late)回、始めるのが遅れました（平均\(averageDelay)分）") }
            if missed > 0 { parts.append("\(missed)回、できませんでした") }
            return "この1週間の\(counted)回のうち、" + parts.joined(separator: "。") + "。"
        }
    }

    /// これより短い遅れは、遅れて始めたとみなさない（分）
    static let lateMinutes = 5

    let days: [Day]
    /// 2回以上、かつ半分以上で遅れたか、できなかった約束。多い順
    let suggestions: [Suggestion]

    /// - Parameters:
    ///   - schedules: その日に始まる予定
    ///   - record: 予定のIDと日付から、その回の記録
    ///   - group: 同じ約束とみなす目印。いつもの日から入れた予定は、曜日が違っても同じにする
    init(now: Date, calendar: Calendar = .current, schedules: (Date) -> [Schedule], record: (String, String) -> Record?,
         group: (Schedule) -> String = { $0.id }) {
        struct Count {
            var ids = Set<String>(), title = "", start = "", counted = 0, missed = 0
            var delays: [Int] = []
            var bad: Int { missed + delays.count }
        }
        var counts: [String: Count] = [:], days: [Day] = []
        for offset in -6...0 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { continue }
            var done = 0, total = 0, isOpen = offset == 0
            for schedule in schedules(date) where schedule.isProtectedTime {
                guard let interval = ScheduleTiming.interval(startDate: date, startTime: schedule.startTime, endTime: schedule.endTime, calendar: calendar) else { continue }
                let record = record(schedule.id, date.dateKey)
                total += 1
                if record?.status == .done { done += 1 }
                // 終わった回だけで判断する。計測中と、まだの回は数えない
                guard record?.status == .done || (interval.end <= now && record?.status != .inProgress) else {
                    isOpen = true
                    continue
                }
                var count = counts[group(schedule)] ?? Count()
                count.ids.insert(schedule.id)
                count.title = schedule.title
                count.start = schedule.startTime
                count.counted += 1
                if record?.status != .done {
                    count.missed += 1
                } else if let start = record?.actualStartAt, case let delay = Int(start.timeIntervalSince(interval.start) / 60), delay >= Self.lateMinutes {
                    count.delays.append(delay)
                }
                counts[group(schedule)] = count
            }
            days.append(Day(date: date, done: done, total: total, isOpen: isOpen, isToday: offset == 0))
        }
        self.days = days
        suggestions = counts.filter { $0.value.bad >= 2 && $0.value.bad * 2 >= $0.value.counted }
            .sorted { ($1.value.bad, $1.value.delays.reduce(0, +), $0.key) < ($0.value.bad, $0.value.delays.reduce(0, +), $1.key) }
            .map { _, count in
                Suggestion(scheduleIDs: count.ids, title: count.title, start: count.start, counted: count.counted, late: count.delays.count, missed: count.missed,
                           averageDelay: count.delays.isEmpty ? 0 : Int((Double(count.delays.reduce(0, +)) / Double(count.delays.count)).rounded()))
            }
    }
}
