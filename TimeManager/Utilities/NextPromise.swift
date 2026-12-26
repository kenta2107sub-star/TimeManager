import Foundation

/// ホームの上に出す「いま／次の約束」（詳細設計14-3）
struct NextPromise: Equatable {
    enum Phase: Equatable {
        /// まだ始まっていない。開始までの分数
        case next(minutes: Int)
        /// 予定の時間に入っていて、まだ開始していない
        case waiting
        /// 計測中
        case running
    }

    let occurrence: ScheduleOccurrence
    let phase: Phase

    /// 対象は、終わっていない「約束の時間」。開始していない回を先に出す。計測中の回は下のパネルにも出ているため、
    /// 開始していない回がないときだけ出す
    static func find(in occurrences: [ScheduleOccurrence], now: Date, status: (ScheduleOccurrence) -> RecordStatus) -> NextPromise? {
        let candidates = occurrences.filter { $0.schedule.isProtectedTime && $0.interval.end > now }
            .sorted { ($0.interval.start, $0.id) < ($1.interval.start, $1.id) }
        if let idle = candidates.first(where: { status($0) == .notStarted }) {
            let seconds = idle.interval.start.timeIntervalSince(now)
            return NextPromise(occurrence: idle, phase: seconds > 0 ? .next(minutes: Int((seconds / 60).rounded(.up))) : .waiting)
        }
        return candidates.last { status($0) == .inProgress }.map { NextPromise(occurrence: $0, phase: .running) }
    }
}
