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

/// 約束を始めるときに読む物（FR-30）。値は本人の予定にだけ保存する
struct PromiseCode: Codable, Hashable {
    static let nameLimit = 20

    var name: String
    /// バーコードの種類（`AVMetadataObject.ObjectType`の値）
    var kind: String
    var value: String

    /// 名前が違っても、同じ物を指すか
    func isSameItem(as other: PromiseCode) -> Bool { kind == other.kind && value == other.value }
}

/// 読んだ値を、文字列にしたときに出さない（NF-04）。QRコードには個人の情報が入ることがある
extension PromiseCode: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "PromiseCode(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// 約束の間、選んだアプリを使えなくする（FR-31）。選んだアプリは端末の中だけに置く
struct PromiseLock: Codable, Hashable {
    /// 終わりの時刻（HH:mm）。`nil`は約束の終了まで
    var until: String?

    /// iOSに登録できる一番短い長さ（分）
    static let minimumMinutes = 15
    static let standardClock = "06:00"
    /// 「決めた時刻まで」で選べる時刻。4:00〜11:00の15分きざみ
    static let clocks = stride(from: 240, through: 660, by: 15).map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }

    func end(scheduleEnd: String) -> String { until ?? scheduleEnd }

    /// 休みの長さ（分）。決めた時刻は、開始の後に最初に来るその時刻とする
    func minutes(start: String, end scheduleEnd: String) -> Int {
        func minute(_ text: String) -> Int {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
        }
        return (minute(end(scheduleEnd: scheduleEnd)) - minute(start) + 24 * 60) % (24 * 60)
    }
}

/// 約束の時間を守るための補助（詳細設計15-1）
struct PromiseSupport: Codable, Hashable {
    /// `nil`は、催促を切ってあることを表す
    var nag: PromiseNag?
    /// 始めるときに読む物。`nil`なら読み取りは要らない
    var code: PromiseCode? = nil
    /// アプリ休み。`nil`なら休みにしない
    var lock: PromiseLock? = nil

    /// 補助を決めていない約束と、「いつもの日」から入れた約束に使う
    static let standard = PromiseSupport(nag: .standard)
}

extension Schedule {
    /// 実際に使う補助。約束でない予定には何もない
    var promiseSupport: PromiseSupport { isProtectedTime ? support ?? .standard : PromiseSupport(nag: nil) }

    /// この回のアプリ休みの始まりと終わり。休みがないか、短すぎて登録できなければ`nil`
    var lockTimes: (start: String, end: String)? {
        guard let lock = promiseSupport.lock, lock.minutes(start: startTime, end: endTime) >= PromiseLock.minimumMinutes else { return nil }
        return (startTime, lock.end(scheduleEnd: endTime))
    }

    /// どこかの回にアプリ休みがありうるか。先の日を調べる前の、早い見分けに使う
    var mayLockApps: Bool { support?.lock != nil || pastVersions?.contains { $0.support?.lock != nil } == true }
}
