import Foundation

// アプリ休みの画面の計算（基本設計12-1「アプリ休み」）。アプリの選び方の型には触れず、時刻だけを扱う

/// 一覧の並べ方。選んだアプリの名前と、使った時間は本体から読めないので、その2つでは並べられない
enum LockSort: String, CaseIterable {
    /// 時刻は始まりの早い順。上限は、使い切ったものが先で、次に短い順
    case soon
    /// 作った順
    case made
}

/// 休み中のアプリが、次に使える時刻
enum LockRelease {
    /// 1つの休みと、その対象
    struct Span<Target: Hashable> {
        let targets: Set<Target>
        let interval: DateInterval
    }

    struct Entry<Target: Hashable>: Equatable {
        let target: Target
        let until: Date
    }

    /// 重なる休みと、すぐ後に続く休みは、つなげて数える。早く使えるものから並べる
    static func entries<Target: Hashable>(_ spans: [Span<Target>], at now: Date) -> [Entry<Target>] {
        let running = spans.filter { $0.interval.start <= now && now < $0.interval.end }
        return running.reduce(into: Set<Target>()) { $0.formUnion($1.targets) }.map { target in
            let own = spans.filter { $0.targets.contains(target) }.map(\.interval).sorted { $0.start < $1.start }
            let until = own.reduce(now) { $1.start <= $0 && $0 < $1.end ? $1.end : $0 }
            return Entry(target: target, until: until)
        }
        // 同じ時刻の中では、毎分の描き直しで入れ替わらないようにする
        .sorted { ($0.until, $0.target.hashValue) < ($1.until, $1.target.hashValue) }
    }

    /// 今日の上限を使い切った分。日付が変わるまで使えず、上限が0分の曜日が続けば、その後も使えない
    /// - Parameter closedDays: 明日からの、上限が0分の曜日。毎日なら、区間は8日後まで
    static func usedUp(at now: Date, closedDays: Set<Weekday>) -> DateInterval {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today.addingTimeInterval(Double(offset) * 86400) }
        let end = (1..<everyDay).first { !closedDays.contains(day($0).weekday) } ?? everyDay
        return DateInterval(start: today, end: day(end))
    }

    /// これより先まで続くものは、毎日使えないとみなす
    private static let everyDay = 8

    /// 「〜23:00」。明日なら「あす」、その先なら日付を添える
    static func text(_ until: Date, now: Date) -> (time: String, day: String?) {
        let calendar = Calendar.current, parts = calendar.dateComponents([.month, .day, .hour, .minute], from: until)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: until)).day ?? 0
        if days >= everyDay { return ("毎日", "休み") }
        return ("〜" + ClockText.text((parts.hour ?? 0) * 60 + (parts.minute ?? 0)),
                days <= 0 ? nil : days == 1 ? "あす" : "\(parts.month ?? 0)/\(parts.day ?? 0)")
    }
}

/// 時刻で決めた休み1件の、いまの状態
struct LockRowState: Equatable {
    enum Phase { case upcoming, running, finished, notToday }

    let phase: Phase
    /// 棒の長さ。0は始まる前、1は終わり
    let fraction: Double
    /// 早い順に並べるときの時刻
    let start: Date

    /// 今日はもう動かない
    var isDimmed: Bool { phase == .finished || phase == .notToday }

    /// - Parameter intervals: 前の日に始まった分から先の、休みの区間
    init(_ intervals: [DateInterval], at now: Date) {
        let sorted = intervals.sorted { $0.start < $1.start }, calendar = Calendar.current
        if let running = sorted.first(where: { $0.start <= now && now < $0.end }) {
            self.init(phase: .running, fraction: now.timeIntervalSince(running.start) / running.duration, start: running.start)
        } else if let today = sorted.first(where: { calendar.isDate($0.start, inSameDayAs: now) && now < $0.start }) {
            self.init(phase: .upcoming, fraction: 0, start: today.start)
        } else if let today = sorted.last(where: { $0.end <= now && (calendar.isDate($0.start, inSameDayAs: now) || calendar.isDate($0.end, inSameDayAs: now)) }) {
            self.init(phase: .finished, fraction: 1, start: today.start)
        } else {
            self.init(phase: .notToday, fraction: 0, start: sorted.first { now < $0.start }?.start ?? .distantFuture)
        }
    }

    private init(phase: Phase, fraction: Double, start: Date) {
        self.phase = phase
        self.fraction = fraction
        self.start = start
    }
}

extension LockSort {
    /// 「時間の上限」の並び。今日が対象の曜日でないものは後ろに置く
    func limits(_ items: [(id: UUID, minutes: Int, isLocked: Bool, isToday: Bool)]) -> [UUID] {
        guard self == .soon else { return items.map(\.id) }
        func rank(_ item: (id: UUID, minutes: Int, isLocked: Bool, isToday: Bool)) -> Int { item.isToday ? (item.isLocked ? 0 : 1) : 2 }
        return items.enumerated().sorted { (rank($0.element), $0.element.minutes, $0.offset) < (rank($1.element), $1.element.minutes, $1.offset) }.map(\.element.id)
    }

    /// 「時刻で休み」の並び。受け取った順が、作った順
    func times<Item>(_ items: [(item: Item, start: Date)]) -> [Item] {
        guard self == .soon else { return items.map(\.item) }
        return items.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element.item)
    }
}
