import Foundation

/// 約束のアプリ休み（FR-31）のうち、同じ予定で時刻が同じ回のまとまり。1つを、iOSの監視1件にする（詳細設計15-5）。
/// 監視の拡張からも使うため、予定の型には触れない
struct PromiseLockGroup: Codable, Hashable, Identifiable {
    static let namePrefix = "promiseLock_"

    let scheduleID: String
    /// 始まりと終わり（HH:mm）。終わりが始まり以前なら翌日
    let startTime: String
    let endTime: String
    let ownerID: String
    /// 回が始まる日（YYYY-MM-DD）。昇順
    var days: [String]

    var id: String { "\(scheduleID)_\(startTime)_\(endTime)".replacingOccurrences(of: ":", with: "") }
    /// 監視とロックの名前。日が変わっても同じなので、登録し直さずに済む
    var name: String { Self.namePrefix + id }
    var endsNextDay: Bool { endTime <= startTime }
    /// 画面に出す時間帯
    var timeText: String { "\(startTime)〜\(endsNextDay ? "翌" : "")\(endTime)" }

    func interval(on day: String, timeZone: TimeZone = .current) -> DateInterval? {
        let date = day.split(separator: "-").compactMap { Int($0) }
        let start = startTime.split(separator: ":").compactMap { Int($0) }, end = endTime.split(separator: ":").compactMap { Int($0) }
        guard date.count == 3, start.count == 2, end.count == 2 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func time(_ parts: [Int], addingDays days: Int = 0) -> Date? {
            calendar.date(from: DateComponents(year: date[0], month: date[1], day: date[2] + days, hour: parts[0], minute: parts[1]))
        }
        guard let from = time(start), let to = time(end, addingDays: endsNextDay ? 1 : 0), from < to else { return nil }
        return DateInterval(start: from, end: to)
    }

    /// いま休みの最中なら、その回が始まった日
    func runningDay(at now: Date, timeZone: TimeZone = .current) -> String? {
        days.first { day in interval(on: day, timeZone: timeZone).map { $0.start <= now && now < $0.end } == true }
    }

    /// これから始まる最初の回の日
    func upcomingDay(after now: Date, timeZone: TimeZone = .current) -> String? {
        days.first { day in interval(on: day, timeZone: timeZone).map { now < $0.start } == true }
    }

    /// 終わった回を除く。残りがなければ`nil`
    func trimmed(at now: Date, timeZone: TimeZone = .current) -> PromiseLockGroup? {
        var result = self
        result.days = days.filter { day in interval(on: day, timeZone: timeZone).map { now < $0.end } == true }.sorted()
        return result.days.isEmpty ? nil : result
    }

    /// 「いまのロック」の文。今日に関わらなければ`nil`
    func statusText(at now: Date, timeZone: TimeZone = .current) -> String? {
        if runningDay(at: now, timeZone: timeZone) != nil { return "\(endTime)までロック中です" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let next = days.lazy.compactMap({ self.interval(on: $0, timeZone: timeZone) }).first(where: { now < $0.start }),
              calendar.isDate(next.start, inSameDayAs: now) else { return nil }
        return "\(timeText)にロックします"
    }

    /// 計測中のパネルに出す文。開始を早めに押すと、予定の開始時刻まではロックされない。その日の休みが終わっていれば`nil`
    func panelText(on day: String, at now: Date, timeZone: TimeZone = .current) -> String? {
        guard days.contains(day), let interval = interval(on: day, timeZone: timeZone), now < interval.end else { return nil }
        guard interval.start <= now else { return "\(startTime)からロック" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return (calendar.isDate(interval.end, inSameDayAs: now) ? "" : "翌") + "\(endTime)までロック中"
    }
}

enum PromiseLockPlan {
    /// 先の何日分を拡張に渡すか
    static let horizonDays = 60
    /// 1日の上限・時間帯・約束を合わせた、監視の上限（iOSの決まり）
    static let maximumActivities = 20
    /// 開始時刻よりわずかに早く呼ばれても、その日の回とみなす秒数
    static let startTolerance: TimeInterval = 5

    struct Occurrence {
        let scheduleID: String
        let day: String
        let startTime: String
        let endTime: String
    }

    /// 同じ予定で時刻が同じ回をまとめる。休みの最中のものと、始まりが近いものを先にする
    /// - Parameter running: 予定から計算し直さずに引き継ぐ、始まっている休み
    static func groups(_ occurrences: [Occurrence], continuing running: [PromiseLockGroup] = [], ownerID: String, now: Date,
                       timeZone: TimeZone = .current) -> [PromiseLockGroup] {
        var found = Dictionary(running.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in occurrences {
            let group = PromiseLockGroup(scheduleID: item.scheduleID, startTime: item.startTime, endTime: item.endTime, ownerID: ownerID, days: [item.day])
            found[group.id, default: group].days.append(item.day)
        }
        return found.values.compactMap { group in
            var group = group
            group.days = Array(Set(group.days))
            return group.trimmed(at: now, timeZone: timeZone)
        }
        .sorted { lhs, rhs in
            let left = lhs.interval(on: lhs.days[0], timeZone: timeZone)?.start ?? .distantFuture
            let right = rhs.interval(on: rhs.days[0], timeZone: timeZone)?.start ?? .distantFuture
            return left == right ? lhs.id < rhs.id : left < right
        }
    }
}

/// 弱める変更を明日から効かせるために、前の内容を日付と一緒に持つ値（FR-32）
struct DatedValue<Value: Codable & Equatable>: Codable, Equatable {
    struct Past: Codable, Equatable {
        /// この日より前の回に使う
        let until: String
        let value: Value
    }

    private(set) var current: Value
    /// `until`の昇順
    private(set) var past: [Past] = []

    init(_ value: Value) { current = value }

    func value(on day: String) -> Value { past.first { day < $0.until }?.value ?? current }

    /// - Parameter union: 今日の回から減らせないとき、今日の内容と新しい内容を合わせる
    mutating func change(to new: Value, today: String, tomorrow: String, union: ((Value, Value) -> Value)?) {
        // 前の日から続いている回は、いまの内容のまま変えない
        let before = past.first { today <= $0.until }?.value ?? current
        let kept = union.map { $0(value(on: today), new) } ?? new
        past = []
        if before != kept { past.append(Past(until: today, value: before)) }
        if kept != new { past.append(Past(until: tomorrow, value: kept)) }
        current = new
    }
}
