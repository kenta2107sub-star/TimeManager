import Foundation

/// 約束を始めるときの照合と、読めないときの待ち（FR-30・詳細設計15-4）
struct StartCheck {
    static let waitSeconds = 60.0

    let code: PromiseCode
    private(set) var waitingSince: Date?

    init(code: PromiseCode) { self.code = code }

    func matches(kind: String, value: String) -> Bool { !value.isEmpty && kind == code.kind && value == code.value }

    /// 「60秒待って始める」。もう一度押しても、数え直さない
    mutating func beginWaiting(at now: Date) { waitingSince = waitingSince ?? now }

    /// 画面を閉じたか、アプリを離れた。次は最初から数える
    mutating func reset() { waitingSince = nil }

    /// 残りの秒数。待っていなければ`nil`
    func secondsLeft(at now: Date) -> Int? {
        waitingSince.map { Int(min(Self.waitSeconds, max(0, Self.waitSeconds - now.timeIntervalSince($0))).rounded(.up)) }
    }

    func canStartWithoutCode(at now: Date) -> Bool { secondsLeft(at: now) == 0 }
}
