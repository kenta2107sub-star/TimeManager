import Foundation

/// 「今後すべて」で変える前の内容。成績に関わる項目だけを持つ（詳細設計13-1）。
/// 名前と動機の文は期間を分けず、現在の内容を過去の回にも使う。通知と補助は、約束を弱めた変更でだけ分ける。
struct SchedulePastVersion: Codable, Hashable {
    /// この内容が有効だった期間の終わり。この日を含まない
    var until: String
    let startTime: String
    let endTime: String
    let repeatType: RepeatType
    let repeatDays: [Weekday]
    var date: String?
    var weekdayCondition: WeeklyDayCondition?
    var categoryId: String
    let isProtectedTime: Bool
    var recurrenceStartDay: String?
    /// 次の3つは、`nil`なら現在の内容を使う（詳細設計15-1）
    var support: PromiseSupport? = nil
    var preNotifyMinutesList: [Int]? = nil
    var followUpMinutesList: [Int]? = nil

    /// 約束の補助を、この期間だけの内容として残す
    fileprivate mutating func keepSupport(of schedule: Schedule) {
        support = schedule.promiseSupport
        preNotifyMinutesList = schedule.preNotifyMinutesList
        followUpMinutesList = schedule.followUpMinutesList
    }
}

extension Schedule {
    /// 保存スケジュールの「毎週」の上書きで、終わりを決めずに外れた曜日。祝日だけの除外は含めない
    var indefinitelyExcludedWeekdays: Set<Weekday> {
        Set((occurrenceExclusions ?? []).filter { $0.until == nil && $0.holidayScope != .holiday }.map(\.weekday))
    }

    /// 指定した開始日に有効だった内容。削除後の日は`nil`
    func effective(on dayKey: String) -> Schedule? {
        if let endedFrom, endedFrom <= dayKey { return nil }
        if let past = pastVersions?.first(where: { dayKey < $0.until }) {
            var result = self
            result.startTime = past.startTime
            result.endTime = past.endTime
            result.repeatType = past.repeatType
            result.repeatDays = past.repeatDays
            result.date = past.date
            result.weekdayCondition = past.weekdayCondition
            result.categoryId = past.categoryId
            result.isProtectedTime = past.isProtectedTime
            result.recurrenceStartDay = past.recurrenceStartDay
            result.support = past.support ?? support
            result.preNotifyMinutesList = past.preNotifyMinutesList ?? preNotifyMinutesList
            result.followUpMinutesList = past.followUpMinutesList ?? followUpMinutesList
            return result
        }
        return self
    }

    /// 境界より前に回がありうるか。作成日が分からない旧データは、あるものとして扱う。
    private func mayHaveOccurrences(before boundary: String, createdDay: String?) -> Bool {
        if pastVersions?.isEmpty == false { return true }
        if repeatType == .once { return date.map { $0 < boundary } ?? false }
        guard let first = recurrenceStartDay ?? createdDay else { return true }
        guard repeatType == .weekly else { return first < boundary }
        // 毎週は、選んだ曜日が境界までに1度も来ていないことがある。最初の7日を見れば分かる
        guard let start = Date.mockDateFormatter.date(from: first) else { return true }
        return (0..<7).contains { offset in
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: start) else { return true }
            return day.dateKey < boundary && repeatDays.contains(day.weekday)
        }
    }

    private func hasSameResultFields(as other: Schedule) -> Bool {
        startTime == other.startTime && endTime == other.endTime && repeatType == other.repeatType
            && Set(repeatDays) == Set(other.repeatDays) && date == other.date
            && (weekdayCondition ?? .includeHolidays) == (other.weekdayCondition ?? .includeHolidays)
            && categoryId == other.categoryId && isProtectedTime == other.isProtectedTime
    }

    /// 「今後すべて」の変更。境界より前の回は、元の時刻・曜日・カテゴリのまま残す。
    /// - Parameters:
    ///   - edited: 変更後の内容（IDは同じ）
    ///   - boundary: 変更が効き始める日
    ///   - createdDay: 作成日
    ///   - restoring: 上書きで外れた曜日のうち、利用者が選び直したもの
    ///   - keepsSupport: 境界より前の回に、変更前の補助と通知を残す（約束を弱めるとき）
    func changingFuture(to edited: Schedule, from boundary: String, createdDay: String?,
                        restoring: Set<Weekday> = [], keepsSupport: Bool = false) -> Schedule {
        var result = edited
        result.id = id
        result.createdAt = createdAt
        result.pastVersions = pastVersions
        result.endedFrom = endedFrom
        result.occurrenceExclusions = occurrenceExclusions?.compactMap { exclusion in
            guard restoring.contains(exclusion.weekday) else { return exclusion }
            guard exclusion.from < boundary else { return nil }
            var trimmed = exclusion
            trimmed.until = min(exclusion.until ?? boundary, boundary)
            return trimmed
        }
        if result.repeatType == .once {
            result.recurrenceStartDay = nil
        } else if repeatType == .once {
            // 単発から繰り返しへ：作成日まではさかのぼらず、元の対象日より前にも始めない
            result.recurrenceStartDay = max(boundary, date ?? boundary)
        } else {
            result.recurrenceStartDay = recurrenceStartDay
        }
        // 単発どうしの変更は、その1回の訂正として扱う
        if repeatType == .once && result.repeatType == .once { return result }
        guard keepsSupport || !hasSameResultFields(as: result), mayHaveOccurrences(before: boundary, createdDay: createdDay) else { return result }
        if result.repeatType != .once { result.recurrenceStartDay = max(result.recurrenceStartDay ?? boundary, boundary) }
        var history = pastVersions ?? []
        // 補助を残していない古い版は、弱めた後の内容を使ってしまう。前の日から続いている回のために、弱める前に埋める
        if keepsSupport, let index = history.indices.last, history[index].isProtectedTime, history[index].support == nil {
            history[index].keepSupport(of: self)
            result.pastVersions = history
        }
        if let last = history.last, last.until >= boundary { return result }
        var past = SchedulePastVersion(
            until: boundary, startTime: startTime, endTime: endTime, repeatType: repeatType, repeatDays: repeatDays,
            date: date, weekdayCondition: weekdayCondition, categoryId: categoryId, isProtectedTime: isProtectedTime,
            recurrenceStartDay: recurrenceStartDay
        )
        if keepsSupport || isProtectedTime { past.keepSupport(of: self) }
        result.pastVersions = history + [past]
        return result
    }

    /// 今日の回が約束である予定の「今後すべて」の変更。弱める変更は明日から効かせ、今日の回には足した補助だけを加える
    /// （詳細設計15-2）。`boundary`は`changeBoundary`の値で、ほかの引数は`changingFuture`と同じ。
    func changingPromise(to edited: Schedule, from boundary: String, today: PromiseToday, createdDay: String?,
                         restoring: Set<Weekday> = []) throws -> Schedule {
        guard let current = effective(on: today.day) else { throw PromiseTodayIsFixed() }
        let change = PromiseChange(from: current, to: edited)
        if let pending = pastVersions?.last, pending.until > today.day {
            var base = self
            base.pastVersions?.removeLast()
            // 明日からの変更を取りやめて、今日と同じ内容に戻した
            if !change.weakens, current.hasSameResultFields(as: edited) {
                if base.pastVersions?.isEmpty == true { base.pastVersions = nil }
                base.recurrenceStartDay = pending.recurrenceStartDay
                var result = base.changingFuture(to: edited, from: boundary, createdDay: createdDay, restoring: restoring)
                result.pastVersions = base.pastVersions
                result.recurrenceStartDay = pending.recurrenceStartDay
                return result
            }
            var kept = pending
            kept.keepSupport(of: change.today)
            if !today.hasStarted, edited.categoryId != categoryId {
                // この版は過去の回も受け持つ。昨日までを元のカテゴリの版に分けてから、今日の分だけを替える
                if pending.repeatType != .once, base.pastVersions?.last?.until != today.day {
                    var earlier = pending
                    earlier.until = today.day
                    base.pastVersions?.append(earlier)
                    kept.recurrenceStartDay = max(pending.recurrenceStartDay ?? today.day, today.day)
                }
                kept.categoryId = edited.categoryId
            }
            base.pastVersions?.append(kept)
            return base.changingFuture(to: edited, from: boundary, createdDay: createdDay, restoring: restoring)
        }
        guard change.weakens else {
            // 始まった後は今日の内容が版に残るので、足した補助を含めた内容を土台にする
            return change.today.changingFuture(to: edited, from: boundary, createdDay: createdDay, restoring: restoring)
        }
        if current.repeatType == .once && edited.repeatType == .once { throw PromiseTodayIsFixed() }
        var base = change.today
        if boundary <= today.day {
            // 名前・カテゴリ・メモと、足した補助は、今日から効かせる
            var immediate = change.today
            immediate.title = edited.title
            immediate.categoryId = edited.categoryId
            immediate.motivationText = edited.motivationText
            immediate.pledge = edited.pledge
            base = changingFuture(to: immediate, from: boundary, createdDay: createdDay)
        }
        return base.changingFuture(to: edited, from: today.tomorrow, createdDay: createdDay, restoring: restoring, keepsSupport: true)
    }

    /// 「今後すべて」の削除。過去の回が1つもなければ`nil`（文書ごと消す）
    func endingFuture(from boundary: String, createdDay: String?) -> Schedule? {
        if repeatType == .once && pastVersions?.isEmpty != false { return nil }
        guard mayHaveOccurrences(before: boundary, createdDay: createdDay) else { return nil }
        var result = self
        // 削除済みの予定を過去の日からもう一度削除しても、終わりの日を後ろへ動かさない
        result.endedFrom = min(endedFrom ?? boundary, boundary)
        return result
    }
}

/// 編集画面で変えた項目だけを、保存済みの内容へ反映する（詳細設計13-2）。
/// 「この回のみ」で変えた日を開いても、その日だけの内容をほかの日へ広げないために使う。
struct ScheduleEdit {
    let schedule: Schedule
    /// 今回変えた項目の`overrideFields`のキー
    let changedKeys: Set<String>
    let changesRecurrence: Bool

    /// - Parameters:
    ///   - stored: 保存済みの現在の内容
    ///   - opened: 画面を開いた時点の内容
    ///   - draft: 保存時の内容
    init(stored: Schedule, opened: Schedule, draft: Schedule) {
        var result = stored
        var keys = Set<String>()
        func apply<Value: Equatable>(_ path: WritableKeyPath<Schedule, Value>, _ key: String) {
            guard opened[keyPath: path] != draft[keyPath: path] else { return }
            result[keyPath: path] = draft[keyPath: path]
            keys.insert(key)
        }
        apply(\.title, "title")
        apply(\.startTime, "startTime")
        apply(\.endTime, "endTime")
        apply(\.categoryId, "categoryId")
        apply(\.isProtectedTime, "isProtectedTime")
        apply(\.preNotifyMinutesList, "preNotifyMinutesList")
        apply(\.followUpMinutesList, "followUpMinutesList")
        apply(\.motivationText, "motivationText")
        apply(\.support, "support")
        result.pledge = draft.pledge
        changesRecurrence = !Self.hasSameRecurrence(opened, draft)
        if changesRecurrence {
            result.repeatType = draft.repeatType
            result.repeatDays = draft.repeatDays
            result.weekdayCondition = draft.weekdayCondition
            result.date = draft.date
        }
        schedule = result
        changedKeys = keys
    }

    static func hasSameRecurrence(_ lhs: Schedule, _ rhs: Schedule) -> Bool {
        lhs.repeatType == rhs.repeatType && Set(lhs.repeatDays) == Set(rhs.repeatDays) && lhs.date == rhs.date
            && (lhs.weekdayCondition ?? .includeHolidays) == (rhs.weekdayCondition ?? .includeHolidays)
    }
}
