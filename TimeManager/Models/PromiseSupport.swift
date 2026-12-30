import Foundation

/// 開始するまでの催促（FR-29）。開始時刻から`everyMinutes`分おきに`times`回まで知らせる
struct PromiseNag: Codable, Hashable {
    var everyMinutes: Int
    var times: Int

    static let standard = PromiseNag(everyMinutes: 5, times: 6)
    static let intervals = [3, 5, 10]
    static let counts = [3, 6]

    /// 催促する時刻。終了時刻になったら、終了後の通知に任せる
    func dates(in interval: DateInterval) -> [Date] {
        guard everyMinutes > 0, times > 0 else { return [] }
        return (1...times).map { interval.start.addingTimeInterval(Double($0 * everyMinutes) * 60) }.filter { $0 < interval.end }
    }
}

/// 約束の時間を守るための補助（詳細設計15-1）
struct PromiseSupport: Codable, Hashable {
    /// `nil`は、催促を切ってあることを表す
    var nag: PromiseNag?

    /// 補助を決めていない約束と、「いつもの日」から入れた約束に使う
    static let standard = PromiseSupport(nag: .standard)
}

extension Schedule {
    /// 実際に使う補助。約束でない予定には何もない
    var promiseSupport: PromiseSupport { isProtectedTime ? support ?? .standard : PromiseSupport(nag: nil) }
}
