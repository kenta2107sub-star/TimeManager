import Foundation

/// 計測中の回の、終了予定までの残りか超過（詳細設計14-1）
struct RemainingTime: Equatable {
    /// 画面に出す文。終了から30秒までは何も出さない
    let text: String?
    let isOver: Bool

    init(end: Date, now: Date) {
        let seconds = end.timeIntervalSince(now)
        // 超過は、記録後の「N分の遅れ」（Record.delayMinutes）と同じく四捨五入する。違う数え方だと、止めた瞬間に分数が変わる
        let overMinutes = Int((-seconds / 60).rounded())
        isOver = overMinutes >= 1
        if seconds >= 60 {
            // 残りは切り上げる。切り捨てると、止める時刻より早く「あと0分」になる
            text = "あと" + Self.duration(minutes: Int((seconds / 60).rounded(.up)))
        } else if seconds > 0 {
            text = "まもなく終了"
        } else if isOver {
            text = Self.duration(minutes: overMinutes) + "超過"
        } else {
            text = nil
        }
    }

    static func duration(minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes)分" }
        return "\(minutes / 60)時間" + (minutes % 60 == 0 ? "" : "\(minutes % 60)分")
    }
}
