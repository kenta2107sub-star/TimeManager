import Foundation

/// 1日を、時刻の順の表で見せるときの1行（基本設計14-4「いつもの日」）
struct DayTableRow: Identifiable, Equatable {
    /// いつもの日を入れたときに、その予定がどうなるか
    enum Mark { case added, removed, kept }

    let id: String
    let title: String
    let start: String
    let end: String
    let categoryID: String
    let isPromise: Bool
    var mark: Mark?

    var length: Int { ((ClockText.minutes(end) - ClockText.minutes(start)) % 1440 + 1440) % 1440 }
    /// 「12:00まで・3時間」
    var detail: String { (ClockText.minutes(end) <= ClockText.minutes(start) ? "翌" : "") + "\(ClockText.short(end))まで・\(ClockText.length(length))" }

    init(_ schedule: Schedule, mark: Mark? = nil) {
        id = schedule.id
        title = schedule.title
        start = schedule.startTime
        end = schedule.endTime
        categoryID = schedule.categoryId
        isPromise = schedule.isProtectedTime
        self.mark = mark
    }

    init(_ row: SavedScheduleRow) {
        id = row.id
        title = row.title
        start = row.startTime
        end = row.endTime
        categoryID = row.categoryId
        isPromise = row.isProtectedTime
    }

    static func sorted(_ rows: [DayTableRow]) -> [DayTableRow] {
        // 同じ時刻なら、外れる予定を先に出して、入れ替わることが分かるようにする
        func rank(_ row: DayTableRow) -> Int { row.mark == .removed ? 0 : 1 }
        return rows.sorted { ($0.start, rank($0), $0.end, $0.id) < ($1.start, rank($1), $1.end, $1.id) }
    }

    /// その行の後に空いている分数。30分より短いすき間は出さない。重なる予定と長い予定は、いちばん遅い終わりから数える
    static func gaps(_ rows: [DayTableRow]) -> [String: Int] {
        var latest = 0, gaps: [String: Int] = [:]
        for (row, next) in zip(rows, rows.dropFirst()) {
            latest = max(latest, ClockText.minutes(row.start) + row.length)
            let gap = ClockText.minutes(next.start) - latest
            if gap >= 30 { gaps[row.id] = gap }
        }
        return gaps
    }

    /// 入れる前と後を比べ、入る・外れる・そのままに分ける
    static func comparison(before: [Schedule], after: [Schedule]) -> [DayTableRow] {
        let old = Set(before.map(\.id)), new = Set(after.map(\.id))
        return sorted(after.map { DayTableRow($0, mark: old.contains($0.id) ? .kept : .added) }
            + before.filter { !new.contains($0.id) }.map { DayTableRow($0, mark: .removed) })
    }
}
