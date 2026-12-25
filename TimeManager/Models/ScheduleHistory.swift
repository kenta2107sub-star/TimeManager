import Foundation

/// 「今後すべて」で変える前の内容。成績に関わる項目だけを持つ（詳細設計13-1）。
/// 名前・通知・動機の文は期間を分けず、現在の内容を過去の回にも使う。
struct SchedulePastVersion: Codable, Hashable {
    /// この内容が有効だった期間の終わり。この日を含まない
    let until: String
    let startTime: String
    let endTime: String
    let repeatType: RepeatType
    let repeatDays: [Weekday]
    var date: String?
    var weekdayCondition: WeeklyDayCondition?
    let categoryId: String
    let isProtectedTime: Bool
    var recurrenceStartDay: String?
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
    func changingFuture(to edited: Schedule, from boundary: String, createdDay: String?,
                        restoring: Set<Weekday> = []) -> Schedule {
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
        guard !hasSameResultFields(as: result), mayHaveOccurrences(before: boundary, createdDay: createdDay) else { return result }
        if result.repeatType != .once { result.recurrenceStartDay = max(result.recurrenceStartDay ?? boundary, boundary) }
        if let last = pastVersions?.last, last.until >= boundary { return result }
        result.pastVersions = (pastVersions ?? []) + [SchedulePastVersion(
            until: boundary, startTime: startTime, endTime: endTime, repeatType: repeatType, repeatDays: repeatDays,
            date: date, weekdayCondition: weekdayCondition, categoryId: categoryId, isProtectedTime: isProtectedTime,
            recurrenceStartDay: recurrenceStartDay
        )]
        return result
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
