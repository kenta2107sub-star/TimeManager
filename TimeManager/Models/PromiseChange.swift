import Foundation

/// 約束の変更を、今日から効かせる分と、明日から効かせる分に分ける（FR-32・詳細設計15-2）。
/// 補助を足す変更は今日から、時刻・曜日の変更と、補助を弱める変更は明日から効かせる。
struct PromiseChange {
    /// 今日の回に使う内容。元の約束に、足した補助だけを加えたもの
    let today: Schedule
    /// 今日の回には効かせられない変更を含むか
    let weakens: Bool

    init(from current: Schedule, to edited: Schedule) {
        let old = current.promiseSupport, new = edited.promiseSupport
        let merged = PromiseSupport(nag: Self.stronger(old.nag, new.nag), code: Self.kept(old.code, new.code),
                                    lock: Self.longer(old.lock, new.lock, in: current))
        var today = current
        today.preNotifyMinutesList += edited.preNotifyMinutesList.filter { !current.preNotifyMinutesList.contains($0) }
        today.followUpMinutesList += edited.followUpMinutesList.filter { !current.followUpMinutesList.contains($0) }
        if merged != old { today.support = merged }
        self.today = today
        weakens = !edited.isProtectedTime || current.startTime != edited.startTime || current.endTime != edited.endTime
            || !ScheduleEdit.hasSameRecurrence(current, edited) || merged != new
            || Set(today.preNotifyMinutesList) != Set(edited.preNotifyMinutesList)
            || Set(today.followUpMinutesList) != Set(edited.followUpMinutesList)
    }

    /// 今日の回で読む物。足すのは今日から、外す・別の物に替えるのは明日から。名前だけの違いは、同じ物として今日から
    private static func kept(_ old: PromiseCode?, _ new: PromiseCode?) -> PromiseCode? {
        guard let old, let new else { return old ?? new }
        return old.isSameItem(as: new) ? new : old
    }

    /// 今日の回のアプリ休み。足すのと延ばすのは今日から、切るのと短くするのは明日から。長さは今日の時刻で比べる
    private static func longer(_ old: PromiseLock?, _ new: PromiseLock?, in today: Schedule) -> PromiseLock? {
        guard let old, let new else { return old ?? new }
        func minutes(_ lock: PromiseLock) -> Int { lock.minutes(start: today.startTime, end: today.endTime) }
        return minutes(new) >= minutes(old) ? new : old
    }

    private static func stronger(_ old: PromiseNag?, _ new: PromiseNag?) -> PromiseNag? {
        guard let old, let new else { return old ?? new }
        return PromiseNag(everyMinutes: min(old.everyMinutes, new.everyMinutes), times: max(old.times, new.times))
    }
}

/// 今日の約束を守る期間。今日の回が約束で、今日作ったものでないときだけ作る
struct PromiseToday {
    let day: String
    let tomorrow: String
    /// 今日の回が始まっているか、記録がある
    let hasStarted: Bool
}

/// 今日1回だけの約束は、明日からの内容がないため、変更も削除もできない
struct PromiseTodayIsFixed: Error {}
