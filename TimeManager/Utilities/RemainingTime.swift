import Foundation

/// 計測中の回の、終了予定までの残りか超過（詳細設計14-1）
struct RemainingTime: Equatable {
    /// 画面に出す文。終了ちょうどから1分までは何も出さない
    let text: String?
    let isOver: Bool

    init(end: Date, now: Date) {
        let seconds = end.timeIntervalSince(now)
        isOver = seconds <= -60
        if seconds >= 60 {
            // 残りは切り上げる。切り捨てると、止める時刻より早く「あと0分」になる
            text = "あと" + Self.duration(minutes: Int((seconds / 60).rounded(.up)))
        } else if seconds > 0 {
            text = "まもなく終了"
        } else if isOver {
            // 超過は、記録後の「N分の遅れ」と同じく切り捨てる
            text = Self.duration(minutes: Int(-seconds / 60)) + "超過"
        } else {
            text = nil
        }
    }

    private static func duration(minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes)分" }
        return "\(minutes / 60)時間" + (minutes % 60 == 0 ? "" : "\(minutes % 60)分")
    }
}
