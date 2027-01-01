import Foundation

/// 時刻と長さを、画面に出す短い文字にする
enum ClockText {
    static func minutes(_ hhmm: String) -> Int { ScheduleTiming.minutes(hhmm) ?? 0 }

    private static func wrapped(_ minutes: Int) -> Int { ((minutes % 1440) + 1440) % 1440 }

    /// 日をまたいでも、0:00〜23:59にそろえる
    static func text(_ minutes: Int) -> String {
        let value = wrapped(minutes)
        return "\(value / 60):" + String(format: "%02d", value % 60)
    }

    static func hhmm(_ minutes: Int) -> String {
        let value = wrapped(minutes)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    static func short(_ hhmm: String) -> String { text(minutes(hhmm)) }

    static func length(_ minutes: Int) -> String { AppLockStatusText.length(minutes) }
}

extension Schedule {
    /// くり返しの短い文。1回だけの予定は日付
    var repeatText: String {
        switch repeatType {
        case .once:
            let parts = (date ?? "").split(separator: "-").compactMap { Int($0) }
            return parts.count == 3 ? "\(parts[1])月\(parts[2])日だけ" : "1回だけ"
        case .daily:
            return "毎日"
        case .weekly:
            let days = Set(repeatDays)
            if days.isEmpty { return "曜日なし" }
            if days.count == Weekday.allCases.count { return "毎日" }
            let isBusinessDays = days == Set(Weekday.allCases.filter(\.isBusinessWeekday))
            let text = isBusinessDays ? "平日" : Weekday.allCases.filter(days.contains).map(\.shortLabel).joined(separator: "・")
            return text + (weekdayCondition == .businessDaysOnly ? "（祝日は休み）" : "")
        }
    }
}

/// 予定の設定の一番下に出す、約束の流れ（基本設計14-3）。何がいつ起きるかを、文章の代わりに見せる
struct PromiseFlow: Equatable {
    struct Step: Equatable {
        enum Kind { case notice, start, nag, end, followUp }
        let kind: Kind
        let time: String
        /// 絵に添える短い言葉。「10分前」「5分おき」など
        let text: String
    }

    let steps: [Step]
    /// 始めるまでくり返す知らせの回数
    let nagTimes: Int
    let needsCode: Bool
    /// アプリ休みの終わり。休みがなければ`nil`
    let lockEnd: String?
    /// アプリ休みの帯を付ける行
    let lockRows: ClosedRange<Int>
    /// 読み上げに使う文
    let description: String

    init(_ schedule: Schedule) {
        let start = ClockText.minutes(schedule.startTime), end = ClockText.minutes(schedule.endTime)
        let support = schedule.promiseSupport
        var steps: [Step] = [], sentences = ["\(schedule.repeatText)、\(ClockText.text(start))に始まります。"]
        if let before = schedule.preNotifyMinutesList.max() {
            let times = Set(schedule.preNotifyMinutesList).sorted(by: >).map { "\($0)分前" }
            steps.append(Step(kind: .notice, time: ClockText.text(start - before), text: times.joined(separator: "・")))
            sentences.append("\(times.joined(separator: "と"))に知らせます。")
        }
        steps.append(Step(kind: .start, time: ClockText.text(start), text: "開始"))
        // 終わりの時刻から後は鳴らない（`PromiseNag.dates`と同じ決まり）
        let length = ((end - start) % 1440 + 1440) % 1440
        nagTimes = support.nag.map { $0.everyMinutes > 0 ? min($0.times, max(0, (length - 1) / $0.everyMinutes)) : 0 } ?? 0
        if let nag = support.nag, nagTimes > 0 {
            steps.append(Step(kind: .nag, time: ClockText.text(start + nag.everyMinutes), text: "\(nag.everyMinutes)分おき"))
            sentences.append("始めるまで、\(nag.everyMinutes)分おきに\(nagTimes)回まで知らせます。")
        }
        if let code = support.code { sentences.append("\(code.name)のバーコードを読むと、開始になります。") }
        steps.append(Step(kind: .end, time: ClockText.text(end), text: "ストップ"))
        if let after = schedule.followUpMinutesList.min() {
            steps.append(Step(kind: .followUp, time: ClockText.text(end + after), text: "確認"))
            sentences.append("終わりの\(Set(schedule.followUpMinutesList).sorted().map { "\($0)分後" }.joined(separator: "と"))にも知らせます。")
        }
        lockEnd = schedule.lockTimes.map { ClockText.short($0.end) }
        let first = steps.firstIndex { $0.kind == .start } ?? 0
        // 約束と一緒に終わる休みは、「ストップ」の行まで。それより長い休みは、一番下まで
        let last = schedule.lockTimes?.end == schedule.endTime ? steps.firstIndex { $0.kind == .end } ?? first : steps.count - 1
        lockRows = first...max(first, last)
        if let lockEnd { sentences.append("\(ClockText.text(start))から\(lockEnd)まで、選んだアプリを使えなくします。") }
        self.steps = steps
        needsCode = support.code != nil
        description = sentences.joined()
    }
}

/// 約束を直して保存する前に見せる、「今日」と「明日から」の違い（基本設計12-1・詳細設計15-2）
struct PromiseChangeSummary: Equatable {
    struct Side: Equatable {
        let start: String
        let end: String
        let days: String
        let isPromise: Bool
        let notifies: Bool
        let needsCode: Bool
        let locksApps: Bool

        init(_ schedule: Schedule) {
            let support = schedule.promiseSupport
            start = ClockText.short(schedule.startTime)
            end = ClockText.short(schedule.endTime)
            days = schedule.repeatText
            isPromise = schedule.isProtectedTime
            notifies = schedule.isProtectedTime
                && (support.nag != nil || !schedule.preNotifyMinutesList.isEmpty || !schedule.followUpMinutesList.isEmpty)
            needsCode = support.code != nil
            locksApps = support.lock != nil
        }
    }

    let today: Side
    let tomorrow: Side
    /// 絵だけでは分からない違い
    let details: [String]
    /// 今日の回から入る、足した補助の名前
    let addedToday: [String]

    /// 明日から変わる所があるか
    var changesLater: Bool { today != tomorrow || !details.isEmpty }

    /// 何がいつから変わるかの文
    var message: String {
        guard !addedToday.isEmpty else { return changesLater ? "今日は変わりません。明日から変わります" : "今日の分は変更できません" }
        return "\(addedToday.joined(separator: "と"))は今日から入ります" + (changesLater ? "。ほかは明日から変わります" : "")
    }

    /// - Parameters:
    ///   - current: 今日の回の内容
    ///   - edited: 明日からの内容
    ///   - addsApps: 休みにするアプリを増やすか
    ///   - removesApps: 休みにするアプリを減らすか
    ///   - addsToday: 足した補助を今日から効かせられるか。「いつもの日」から入れた約束を弱めると、明日から普通の予定に
    ///     切り替わり、今日の回には何も足せない
    init(today current: Schedule, edited: Schedule, addsApps: Bool = false, removesApps: Bool = false, addsToday: Bool = true) {
        // 足した補助は今日から効くので、今日の側にも入れる
        let merged = addsToday ? PromiseChange(from: current, to: edited).today : current
        today = Side(merged)
        tomorrow = Side(edited)
        let before = current.promiseSupport, old = merged.promiseSupport, new = edited.promiseSupport
        var added: [String] = []
        if before.nag != old.nag || Set(current.preNotifyMinutesList) != Set(merged.preNotifyMinutesList)
            || Set(current.followUpMinutesList) != Set(merged.followUpMinutesList) { added.append(today == Side(current) ? "増やした通知" : "通知") }
        if before.code == nil, old.code != nil { added.append("バーコード") }
        if before.lock != old.lock {
            added.append(before.lock == nil ? "アプリ休み" : "延ばしたアプリ休み")
        } else if addsApps, addsToday {
            added.append("増やしたアプリの休み")
        }
        addedToday = added
        guard edited.isProtectedTime else {
            details = ["約束ではなくなります"]
            return
        }
        func minutes(_ list: [Int], _ suffix: String) -> String { list.isEmpty ? "なし" : Set(list).sorted().map { "\($0)分\(suffix)" }.joined(separator: "・") }
        func nag(_ value: PromiseNag?) -> String { value.map { "\($0.everyMinutes)分おきに\($0.times)回" } ?? "なし" }
        func lock(_ support: PromiseSupport, _ schedule: Schedule) -> String {
            support.lock.map { ClockText.short($0.end(scheduleEnd: schedule.endTime)) + "まで" } ?? "なし"
        }
        var details: [String] = []
        func add(_ name: String, _ before: String, _ after: String) { if before != after { details.append("\(name)：\(before) → \(after)") } }
        add("くり返す通知", nag(old.nag), nag(new.nag))
        add("開始前の通知", minutes(merged.preNotifyMinutesList, "前"), minutes(edited.preNotifyMinutesList, "前"))
        add("終了後の通知", minutes(merged.followUpMinutesList, "後"), minutes(edited.followUpMinutesList, "後"))
        if let before = old.code, let after = new.code, before.name == after.name, !before.isSameItem(as: after) {
            details.append("バーコード：同じ名前の、別の「\(after.name)」に替えます")
        }
        add("バーコード", old.code?.name ?? "なし", new.code?.name ?? "なし")
        add("アプリ休み", lock(old, merged), lock(new, edited))
        if addsApps, !addsToday { details.append("アプリ休みのアプリを増やします") }
        if removesApps { details.append("アプリ休みのアプリを減らします") }
        self.details = details
    }
}
