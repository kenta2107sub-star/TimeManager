import Foundation

/// 前日の結果から、「遅れた分を減らす」枠の減点を決める（詳細設計14-5）
enum DelayPenalty {
    /// 未実施1回の減点。その日に完了した回の一番大きい遅れより軽くしない。
    /// 軽いと、大きく遅れたときに記録しない方が得になる
    static func missedMinutes(configured: Int, completedDelays: [Int]) -> Int {
        max(configured, completedDelays.max() ?? 0)
    }
}

/// スクリーンタイムの許可を外した日と、戻した日の記録（詳細設計14-5）。この端末の中だけに持つ
struct AppLockRevocationLog: Codable, Equatable {
    static let maximumDays = 60

    private(set) var wasApproved = false
    private(set) var isRevoked = false
    /// 外れていることに気づいた日。新しい順
    private(set) var days: [String] = []
    /// 許可を戻した日
    private(set) var restoredOn: String?

    /// 復帰したときの状態を反映する。
    /// `.notDetermined`は、許可済みでも返る不具合がAppleにあるため、どちらにも数えない
    /// - Returns: いま許可が戻ったなら`true`
    @discardableResult
    mutating func update(isApproved: Bool, isDenied: Bool, today: String) -> Bool {
        if isApproved {
            let isRestored = isRevoked
            wasApproved = true
            isRevoked = false
            if isRestored { restoredOn = today }
            return isRestored
        }
        guard isDenied, wasApproved else { return false }
        isRevoked = true
        if !days.contains(today) {
            days = Array(([today] + days).prefix(Self.maximumDays))
        }
        return false
    }

    /// 許可を戻した翌日だけ、1回分を引く
    func isPenalized(yesterday: String) -> Bool { restoredOn == yesterday }
}

/// 「いまのロック」と、上限の計算の文（詳細設計14-5）
enum AppLockStatusText {
    /// - Parameter allowance: 今日の上限。今日が対象の曜日でなければ`nil`
    static func usageLimit(allowance: Int?, isReached: Bool, subtractsDelay: Bool) -> String {
        guard let allowance else { return "今日は対象の曜日ではありません" }
        if allowance == 0 { return subtractsDelay ? "きのうの遅れで、今日は使えません" : "今日は使えません" }
        return isReached ? "今日の\(allowance)分を使い切りました" : "今日は\(allowance)分まで使えます"
    }

    /// カードに出す、上限が減った理由。決まった上限との差だけを書くので、後から記録が変わっても食い違わない（詳細設計16-5）
    static func reduction(base: Int, allowance: Int, subtractsDelay: Bool) -> String? {
        guard subtractsDelay else { return nil }
        return allowance < base ? "きのうの遅れで、\(base - allowance)分へっています" : "きのうの遅れは引かれていません"
    }

    /// 「1時間30分」。残り時間の拡張でも使う
    static func length(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)分" }
        return "\(minutes / 60)時間" + (minutes % 60 > 0 ? "\(minutes % 60)分" : "")
    }

    /// 対象の曜日を短い文字にする
    static func weekdays(_ days: Set<Weekday>) -> String {
        if days.count == Weekday.allCases.count { return "毎日" }
        if days == [.mon, .tue, .wed, .thu, .fri] { return "月〜金" }
        return Weekday.allCases.filter(days.contains).map(\.shortLabel).joined(separator: "・")
    }

    /// 今日の上限の計算。上限は1日1回だけ決めるため、後から前日の記録が変わると計算と合わなくなる
    static func formula(base: Int, delay: Int, allowance: Int) -> String {
        max(0, base - delay) == allowance ? "\(base)分 − きのうの遅れ \(delay)分" : "今日最初に開いたときの記録で決まっています"
    }
}
