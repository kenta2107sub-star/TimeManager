import Foundation
import CryptoKit

enum SavedScheduleError: Int, Error, Equatable {
    case invalidInput
    case noChanges
    case stalePlan
    case conflict
    /// 今日の約束が外れる適用（ERR-43）
    case promiseToday
}

struct SavedSchedule: Identifiable, Equatable {
    let id: String
    let name: String
    let rows: [SavedScheduleRow]

    func validated() throws -> Self {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: id) != nil, !name.isEmpty, !rows.isEmpty else {
            throw SavedScheduleError.invalidInput
        }
        return try Self(id: id, name: name, rows: SavedScheduleRow.validated(rows))
    }
}

struct SavedScheduleRow: Codable, Hashable, Identifiable {
    var rowID: String
    var title: String
    var startTime: String
    var endTime: String
    var categoryId: String
    var isProtectedTime: Bool
    var preNotifyMinutesList: [Int]
    var followUpMinutesList: [Int]
    var id: String { rowID }

    init(rowID: String, title: String, startTime: String, endTime: String, categoryId: String,
         isProtectedTime: Bool, preNotifyMinutesList: [Int], followUpMinutesList: [Int]) {
        self.rowID = rowID
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.categoryId = categoryId
        self.isProtectedTime = isProtectedTime
        self.preNotifyMinutesList = preNotifyMinutesList
        self.followUpMinutesList = followUpMinutesList
    }

    init(_ schedule: Schedule, rowID: String) {
        self.init(rowID: rowID, title: schedule.title, startTime: schedule.startTime, endTime: schedule.endTime,
                  categoryId: schedule.categoryId, isProtectedTime: schedule.isProtectedTime,
                  preNotifyMinutesList: schedule.preNotifyMinutesList, followUpMinutesList: schedule.followUpMinutesList)
    }

    static func validated(_ rows: [Self]) throws -> [Self] {
        guard Set(rows.map(\.rowID)).count == rows.count else { throw SavedScheduleError.invalidInput }
        return try rows.map { try $0.validated() }
    }

    func validated() throws -> Self {
        var row = self
        row.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: rowID) != nil, (1...50).contains(row.title.count), !categoryId.isEmpty,
              ScheduleTiming.minutes(startTime) != nil, ScheduleTiming.minutes(endTime) != nil, startTime != endTime,
              preNotifyMinutesList.allSatisfy({ $0 > 0 }), followUpMinutesList.allSatisfy({ $0 > 0 }) else {
            throw SavedScheduleError.invalidInput
        }
        row.preNotifyMinutesList = Array(Set(preNotifyMinutesList)).sorted(by: >)
        row.followUpMinutesList = Array(Set(followUpMinutesList)).sorted()
        return row
    }
}

struct AppliedScheduleVersion: Codable, Hashable {
    let validFrom: String
    var validUntil: String? = nil
    let weekdayCondition: WeeklyDayCondition
    let content: SavedScheduleRow

    func includes(_ day: String) -> Bool {
        validFrom <= day && validUntil.map { day < $0 } != false
    }
}

private extension ScheduleOccurrenceExclusion {
    static func validate(_ exclusions: [Self]?) throws {
        for exclusion in exclusions ?? [] {
            guard let start = try? PrivateEventDay(exclusion.from) else { throw SavedScheduleError.invalidInput }
            if let until = exclusion.until {
                guard let end = try? PrivateEventDay(until), start < end else {
                    throw SavedScheduleError.invalidInput
                }
            }
        }
    }
}

extension Schedule {
    func validatedOccurrenceExclusions() throws -> Self {
        try ScheduleOccurrenceExclusion.validate(occurrenceExclusions)
        return self
    }
}

struct AppliedScheduleRow: Codable, Hashable, Identifiable {
    let sourceID: String
    let rowID: String
    let weekday: Weekday
    var versions: [AppliedScheduleVersion]
    var operationID: String? = nil
    var occurrenceExclusions: [ScheduleOccurrenceExclusion]? = nil

    var id: String {
        let base = Self.id(sourceID: sourceID, rowID: rowID, weekday: weekday)
        return operationID.map { base + "_" + $0 } ?? base
    }

    static func id(sourceID: String, rowID: String, weekday: Weekday) -> String {
        "applied_\(sourceID)_\(rowID)_\(weekday.rawValue)"
    }

    func validated(documentID: String) throws -> Self {
        guard id == documentID, UUID(uuidString: sourceID) != nil, UUID(uuidString: rowID) != nil,
              operationID.map({ UUID(uuidString: $0) != nil }) != false else {
            throw SavedScheduleError.invalidInput
        }
        try ScheduleOccurrenceExclusion.validate(occurrenceExclusions)
        var normalized = self
        for index in versions.indices {
            let version = versions[index]
            guard version.content.rowID == rowID, (try? PrivateEventDay(version.validFrom)) != nil else {
                throw SavedScheduleError.invalidInput
            }
            if let until = version.validUntil {
                guard version.validFrom < until, (try? PrivateEventDay(until)) != nil else {
                    throw SavedScheduleError.invalidInput
                }
            }
            if index > 0 {
                guard let previousEnd = versions[index - 1].validUntil, previousEnd <= version.validFrom else {
                    throw SavedScheduleError.invalidInput
                }
            }
            normalized.versions[index] = try AppliedScheduleVersion(
                validFrom: version.validFrom, validUntil: version.validUntil,
                weekdayCondition: version.weekdayCondition, content: version.content.validated()
            )
        }
        return normalized
    }

    func schedule(for version: AppliedScheduleVersion) -> Schedule {
        let row = version.content
        return Schedule(id: id, title: row.title, startTime: row.startTime, endTime: row.endTime,
                        repeatType: .weekly, repeatDays: [weekday], date: nil, categoryId: row.categoryId,
                        isProtectedTime: row.isProtectedTime, preNotifyMinutesList: row.preNotifyMinutesList,
                        followUpMinutesList: row.followUpMinutesList, motivationText: nil, pledge: nil,
                        createdAt: nil, weekdayCondition: version.weekdayCondition,
                        occurrenceExclusions: occurrenceExclusions)
    }

    /// 終わる日が決まっている行の、その日。明日から普通の予定に切り替えたか、「今後すべて」で消した行にある
    var closedFrom: String? { versions.last?.validUntil }

    mutating func close(from boundary: String) {
        versions.removeAll { $0.validFrom >= boundary }
        if let index = versions.indices.last, versions[index].includes(boundary) {
            versions[index].validUntil = boundary
        }
    }
}

enum SavedScheduleApplyMode: String, Codable {
    case keep, overlap, all
}

struct SavedScheduleApplyCommand {
    let operationID: String
    let sourceID: String
    private(set) var rows: [SavedScheduleRow]
    private(set) var weekdays: Set<Weekday>
    private(set) var weekdayCondition: WeeklyDayCondition
    var confirmedAt: Date
    var timeZone: TimeZone = .current
    var targetDay: String? = nil
    var mode: SavedScheduleApplyMode? = nil

    var usesOccurrencePolicy: Bool { targetDay != nil || mode != nil }

    func oneTimeScheduleID(rowID: String) -> String {
        "saved_\(operationID)_\(rowID)"
    }

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
    var effectiveDay: String { ScheduleTiming.dateKey(confirmedAt, calendar: calendar) }

    func validated() throws -> Self {
        guard UUID(uuidString: operationID) != nil, UUID(uuidString: sourceID) != nil,
              confirmedAt.timeIntervalSinceReferenceDate.isFinite, (try? PrivateEventDay(effectiveDay)) != nil else {
            throw SavedScheduleError.invalidInput
        }
        var copy = self
        if let targetDay {
            guard let day = try? PrivateEventDay(targetDay), day.raw >= effectiveDay,
                  let weekday = Weekday(calendarWeekday: day.weekday) else { throw SavedScheduleError.invalidInput }
            copy.weekdays = [weekday]
            copy.weekdayCondition = .includeHolidays
        } else {
            if usesOccurrencePolicy && weekdayCondition == .businessDaysOnly {
                copy.weekdays = weekdays.filter(\.isBusinessWeekday)
            }
            guard !copy.weekdays.isEmpty,
                  weekdayCondition != .businessDaysOnly || copy.weekdays.contains(where: \.isBusinessWeekday) else {
                throw SavedScheduleError.invalidInput
            }
        }
        guard !usesOccurrencePolicy || !rows.isEmpty else { throw SavedScheduleError.invalidInput }
        copy.rows = try SavedScheduleRow.validated(rows)
        return copy
    }

    func digest() throws -> String {
        struct Input: Encodable {
            let sourceID: String
            let rows: [SavedScheduleRow]
            let weekdays: [Weekday]
            let weekdayCondition: WeeklyDayCondition
            let confirmedAt: Date
            let timeZone: String
            let effectiveDay: String
            let targetDay: String?
            let mode: SavedScheduleApplyMode?
        }
        let input = Input(sourceID: sourceID, rows: rows, weekdays: Weekday.allCases.filter(weekdays.contains),
                          weekdayCondition: weekdayCondition, confirmedAt: confirmedAt,
                          timeZone: timeZone.identifier, effectiveDay: effectiveDay, targetDay: targetDay, mode: mode)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(input)).map { String(format: "%02x", $0) }.joined()
    }
}

struct SavedScheduleRemoval: Equatable, Identifiable {
    let scheduleID: String
    let title: String
    let startTime: String
    let endTime: String
    let weekday: Weekday
    var day: String? = nil
    var id: String { day.map { scheduleID + "_" + $0 } ?? scheduleID }
}

struct SavedScheduleApplyResult: Codable, Equatable {
    var added = 0
    var updated = 0
    var removed = 0
    var unchanged = 0
    var skippedDuplicates = 0
    let weekdays: [Weekday]
    let weekdayCondition: WeeklyDayCondition
    var scheduleIDs: [String] = []
}

struct SavedScheduleApplyPlan {
    let revision: Int64
    let removals: [SavedScheduleRemoval]
    let result: SavedScheduleApplyResult
    let changes: [AppliedScheduleRow]
    var elapsedRows: [SavedScheduleRow] = []
    var hasCarryover = false
    var overwriteNeedsHolidayStatus = false
    var manualChanges: [Schedule] = []
}

struct SavedScheduleOperation: Codable {
    let sourceID: String
    let requestDigest: String
    let effectiveDay: String
    let result: SavedScheduleApplyResult
}

enum SavedSchedulePlanner {
    static func plan(_ command: SavedScheduleApplyCommand, revision: Int64, applied: [AppliedScheduleRow],
                     manual: [Schedule], boundaries: [String: String]) -> SavedScheduleApplyPlan {
        let days = Weekday.allCases.filter(command.weekdays.contains)
        let today = command.effectiveDay
        var result = SavedScheduleApplyResult(weekdays: days, weekdayCondition: command.weekdayCondition)
        var changes: [AppliedScheduleRow] = []
        var removals: [SavedScheduleRemoval] = []
        for weekday in days {
            var current = [String: AppliedScheduleRow]()
            for row in applied where row.operationID == nil && row.sourceID == command.sourceID && row.weekday == weekday {
                current[row.rowID] = row
            }
            let weekdayIndex = Weekday.allCases.firstIndex(of: weekday)!
            let todayIndex = (command.calendar.component(.weekday, from: command.confirmedAt) + 5) % 7
            let offset = (weekdayIndex - todayIndex + 7) % 7
            let firstDate = command.calendar.date(byAdding: .day, value: offset, to: command.confirmedAt) ?? command.confirmedAt
            let firstDay = ScheduleTiming.dateKey(firstDate, calendar: command.calendar)
            var duplicateCandidates = manual.filter { schedule in
                guard schedule.endedFrom == nil, schedule.repeatType == .weekly, schedule.repeatDays.contains(weekday),
                      (schedule.weekdayCondition ?? .includeHolidays) == command.weekdayCondition else { return false }
                return true
            }.sorted { $0.id < $1.id }
            let eligible = command.weekdayCondition == .businessDaysOnly && !weekday.isBusinessWeekday ? [] : command.rows
            for content in eligible {
                var row = current.removeValue(forKey: content.rowID) ?? AppliedScheduleRow(
                    sourceID: command.sourceID, rowID: content.rowID, weekday: weekday, versions: []
                )
                let boundary = boundaries[row.id] ?? today
                if let previous = row.versions.last, previous.validUntil.map({ $0 > max(boundary, firstDay) }) != false {
                    if previous.validUntil == nil, previous.content == content, previous.weekdayCondition == command.weekdayCondition {
                        result.unchanged += 1
                        result.scheduleIDs.append(row.id)
                        continue
                    }
                    result.updated += 1
                } else {
                    var candidateDate = firstDate
                    var firstEligibleDay = firstDay
                    while firstEligibleDay < boundary ||
                        (command.weekdayCondition == .businessDaysOnly && JapaneseHolidayProvider.shared.status(on: firstEligibleDay) == .holiday) {
                        guard let next = command.calendar.date(byAdding: .day, value: 7, to: candidateDate) else { break }
                        candidateDate = next
                        firstEligibleDay = ScheduleTiming.dateKey(next, calendar: command.calendar)
                    }
                    if let match = duplicateCandidates.firstIndex(where: { schedule in
                        let start = schedule.recurrenceStartDay ?? schedule.createdAt.map {
                            ScheduleTiming.dateKey($0, calendar: command.calendar)
                        }
                        return start.map { $0 <= firstEligibleDay } != false &&
                            (try? SavedScheduleRow(schedule, rowID: content.rowID).validated()) == content
                    }) {
                        duplicateCandidates.remove(at: match)
                        result.skippedDuplicates += 1
                        continue
                    }
                    result.added += 1
                }
                row.close(from: boundary)
                row.versions.append(AppliedScheduleVersion(validFrom: boundary, weekdayCondition: command.weekdayCondition, content: content))
                changes.append(row)
                result.scheduleIDs.append(row.id)
            }
            for var row in current.values.sorted(by: { $0.id < $1.id }) {
                let boundary = boundaries[row.id] ?? today
                guard let previous = row.versions.last,
                      previous.validUntil.map({ $0 > max(boundary, firstDay) }) != false else { continue }
                row.close(from: boundary)
                changes.append(row)
                result.removed += 1
                result.scheduleIDs.append(row.id)
                let item = previous.content
                removals.append(SavedScheduleRemoval(scheduleID: row.id, title: item.title, startTime: item.startTime,
                                                     endTime: item.endTime, weekday: weekday))
            }
        }
        return SavedScheduleApplyPlan(revision: revision, removals: removals, result: result, changes: changes)
    }
}

/// Shared by application previews and the display/notification occurrence path.
struct ScheduleOccurrenceInputs {
    let manual: [Schedule]
    let applied: [AppliedScheduleRow]
    let exceptions: [String: ScheduleException]
    var recorded: Set<String>

    init(manual: [Schedule], applied: [AppliedScheduleRow], exceptions: [ScheduleException], records: [Record]) {
        self.manual = manual
        self.applied = applied
        self.exceptions = Dictionary(exceptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.recorded = Set(records.filter(\.hasRecordedActivity).map(\.id))
    }

    struct Occurrence {
        let schedule: Schedule
        let recurring: Bool
        let recorded: Bool
        let unresolved: Bool
    }

    func occurrences(on day: PrivateEventDay, calendar: Calendar, holiday: Bool? = nil) -> [Occurrence] {
        guard let weekday = Weekday(calendarWeekday: day.weekday) else { return [] }
        let dayKey = day.raw
        let status = holiday.map { $0 ? JapaneseHolidayProvider.Status.holiday : .ordinary }
            ?? JapaneseHolidayProvider.shared.status(on: dayKey)
        let candidates = manual.compactMap { $0.effective(on: dayKey) } + applied.compactMap { row in
            guard row.weekday == weekday,
                  let version = row.versions.last(where: { $0.includes(dayKey) }) else { return nil }
            return row.schedule(for: version)
        }
        return candidates.compactMap { schedule in
            switch schedule.repeatType {
            case .once:
                guard schedule.date == dayKey else { return nil }
            case .weekly:
                guard schedule.repeatDays.contains(weekday) else { return nil }
                if schedule.weekdayCondition == .businessDaysOnly && !weekday.isBusinessWeekday { return nil }
                fallthrough
            case .daily:
                let boundary = schedule.recurrenceStartDay ?? schedule.createdAt.map {
                    ScheduleTiming.dateKey($0, calendar: calendar)
                }
                guard boundary.map({ $0 <= dayKey }) != false else { return nil }
            }

            let key = schedule.id + "_" + dayKey
            let hasRecord = recorded.contains(key)
            let businessOnly = schedule.repeatType == .weekly && schedule.weekdayCondition == .businessDaysOnly
            func visible(isHoliday: Bool) -> Bool {
                if businessOnly && isHoliday { return false }
                if hasRecord { return true }
                return schedule.occurrenceExclusions?.contains {
                    $0.contains(dayKey, weekday: weekday, isHoliday: isHoliday)
                } != true
            }
            let possible: (ordinary: Bool, holiday: Bool)
            switch status {
            case .ordinary: possible = (visible(isHoliday: false), false)
            case .holiday: possible = (false, visible(isHoliday: true))
            case .unavailable: possible = (visible(isHoliday: false), visible(isHoliday: true))
            }
            guard possible.ordinary || possible.holiday,
                  let resolved = FirestoreService.resolving(exceptions[key], for: schedule) else { return nil }
            return Occurrence(schedule: resolved, recurring: schedule.repeatType != .once, recorded: hasRecord,
                              unresolved: status == .unavailable && possible.ordinary != possible.holiday)
        }
    }

    /// 「今後すべて」が効き始める日。確定日の回が始まっているか、計測・実績があれば翌日
    /// （要件定義書「2026-12-26 バグ修正に伴う仕様変更」3の細目）
    func changeBoundary(for schedule: Schedule, now: Date, calendar: Calendar) -> String {
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        var boundary = today
        if let day = try? PrivateEventDay(today), let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let occurrence = occurrences(on: day, calendar: calendar).first(where: { $0.schedule.id == schedule.id }) {
            let start = ScheduleTiming.interval(startDate: now, startTime: occurrence.schedule.startTime,
                                                endTime: occurrence.schedule.endTime, calendar: calendar)?.start
            if occurrence.recorded || start.map({ $0 <= now }) == true {
                boundary = ScheduleTiming.dateKey(tomorrow, calendar: calendar)
            }
        }
        return max(boundary, schedule.pastVersions?.last?.until ?? boundary)
    }

    /// 今日の回が約束で、今日作ったものでなければ、その回の内容を返す。今日は弱める変更ができない（詳細設計15-2）
    func fixedPromise(id: String, now: Date, calendar: Calendar) -> Schedule? {
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        guard let day = try? PrivateEventDay(today),
              let schedule = occurrences(on: day, calendar: calendar).first(where: { $0.schedule.id == id })?.schedule,
              schedule.isProtectedTime, createdDay(id: id, calendar: calendar) != today else { return nil }
        return schedule
    }

    /// 前の日に始まって、まだ終わっていない約束の回（詳細設計15-2の「0時をまたぐ約束」）
    func runningPromise(id: String, now: Date, calendar: Calendar) -> Schedule? {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
              let day = try? PrivateEventDay(ScheduleTiming.dateKey(yesterday, calendar: calendar)),
              let schedule = occurrences(on: day, calendar: calendar).first(where: { $0.schedule.id == id })?.schedule,
              schedule.isProtectedTime,
              let interval = ScheduleTiming.interval(startDate: yesterday, startTime: schedule.startTime, endTime: schedule.endTime, calendar: calendar),
              interval.end > now else { return nil }
        return schedule
    }

    /// 「今後すべて」の変更の結果。今日の約束と、前の日から続いている約束は弱めない（詳細設計15-2）
    func changing(_ stored: Schedule, to edited: Schedule, now: Date, calendar: Calendar, restoring: Set<Weekday> = []) throws -> Schedule {
        let boundary = changeBoundary(for: stored, now: now, calendar: calendar)
        let created = stored.createdAt.map { ScheduleTiming.dateKey($0, calendar: calendar) }
        if fixedPromise(id: stored.id, now: now, calendar: calendar) != nil, let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
            var current = stored
            current.pastVersions = nil   // 決まっている明日からの変更を除いて、今日の回だけで判断する
            let day = ScheduleTiming.dateKey(now, calendar: calendar)
            let today = PromiseToday(day: day, tomorrow: ScheduleTiming.dateKey(tomorrow, calendar: calendar),
                                     hasStarted: changeBoundary(for: current, now: now, calendar: calendar) > day)
            return try stored.changingPromise(to: edited, from: boundary, today: today, createdDay: created, restoring: restoring)
        }
        let weakensRunning = runningPromise(id: stored.id, now: now, calendar: calendar).map { PromiseChange(from: $0, to: edited).weakens } ?? false
        if weakensRunning, stored.repeatType == .once, edited.repeatType == .once { throw PromiseTodayIsFixed() }
        return stored.changingFuture(to: edited, from: boundary, createdDay: created, restoring: restoring, keepsSupport: weakensRunning)
    }

    private func createdDay(id: String, calendar: Calendar) -> String? {
        if let schedule = manual.first(where: { $0.id == id }) {
            return schedule.createdAt.map { ScheduleTiming.dateKey($0, calendar: calendar) }
        }
        return applied.first { $0.id == id }?.versions.first?.validFrom
    }

    func boundaries(from start: PrivateEventDay, calendar: Calendar) -> [PrivateEventDay] {
        var keys: Set<String> = [start.raw]
        var dates: Set<PrivateEventDay> = [start]
        func addBoundary(_ raw: String?, singleDay: Bool = false) {
            guard let raw, keys.insert(raw).inserted, let day = try? PrivateEventDay(raw) else { return }
            dates.insert(day)
            if singleDay, let next = try? day.adding(1) { dates.insert(next) }
        }
        if let tomorrow = try? start.adding(1) { dates.insert(tomorrow) }
        for schedule in manual {
            addBoundary(schedule.date, singleDay: schedule.repeatType == .once)
            addBoundary(schedule.recurrenceStartDay ?? schedule.createdAt.map { ScheduleTiming.dateKey($0, calendar: calendar) })
            for past in schedule.pastVersions ?? [] { addBoundary(past.until) }
            addBoundary(schedule.endedFrom)
        }
        for row in applied {
            for version in row.versions {
                addBoundary(version.validFrom)
                addBoundary(version.validUntil)
            }
        }
        for exclusion in manual.flatMap({ $0.occurrenceExclusions ?? [] }) + applied.flatMap({ $0.occurrenceExclusions ?? [] }) {
            addBoundary(exclusion.from)
            addBoundary(exclusion.until)
        }
        for exception in exceptions.values { addBoundary(exception.date, singleDay: true) }
        for id in recorded { addBoundary(String(id.suffix(10)), singleDay: true) }
        for date in Array(dates) {
            if let next = try? date.adding(1) { dates.insert(next) }
        }
        return dates.filter { $0 >= start }.sorted()
    }
}

extension SavedSchedulePlanner {
    static func occurrencePlan(_ command: SavedScheduleApplyCommand, revision: Int64, inputs: ScheduleOccurrenceInputs) throws -> SavedScheduleApplyPlan {
        let today = try PrivateEventDay(command.effectiveDay)
        let weekdays = Weekday.allCases.filter(command.weekdays.contains)
        let target = try command.targetDay.map(PrivateEventDay.init)
        let granularity = ScheduleTiming.currentMinute(on: command.confirmedAt, at: command.confirmedAt, calendar: command.calendar)
        var result = SavedScheduleApplyResult(weekdays: weekdays, weekdayCondition: command.weekdayCondition)
        var exclusions: [String: [ScheduleOccurrenceExclusion]] = [:]
        var removals: [SavedScheduleRemoval] = []
        var added = Set<String>()
        var skipped = Set<String>()
        var elapsed = Set<String>()
        var hasCarryover = false
        var overwriteNeedsHolidayStatus = false
        var newManual: [Schedule] = []
        var newApplied: [AppliedScheduleRow] = []

        func exclude(_ id: String, from: PrivateEventDay, until: PrivateEventDay?, weekday: Weekday,
                     scope: ScheduleOccurrenceExclusion.HolidayScope) {
            exclusions[id, default: []].append(ScheduleOccurrenceExclusion(from: from.raw, until: until?.raw,
                                                                           weekday: weekday, holidayScope: scope))
        }
        func hasOvernight(on day: PrivateEventDay, holiday: Bool? = nil) -> Bool {
            guard let previous = try? day.adding(-1) else { return false }
            return inputs.occurrences(on: previous, calendar: command.calendar, holiday: holiday).contains {
                guard !$0.unresolved, let start = ScheduleTiming.minutes($0.schedule.startTime),
                      let end = ScheduleTiming.minutes($0.schedule.endTime) else { return false }
                return end > 0 && end < start
            }
        }

        let boundaries = target.map { [$0] } ?? inputs.boundaries(from: today, calendar: command.calendar)
        for weekday in weekdays {
            let weekdayIndex = Weekday.allCases.firstIndex(of: weekday)!
            let rows = command.rows.map { content -> (content: SavedScheduleRow, id: String) in
                let row = AppliedScheduleRow(sourceID: command.sourceID, rowID: content.rowID, weekday: weekday,
                                             versions: [], operationID: command.operationID)
                let onceID = command.oneTimeScheduleID(rowID: content.rowID)
                return (content, target == nil ? row.id : onceID)
            }

            for index in boundaries.indices {
                let from = boundaries[index]
                let until = target == nil ? (index + 1 < boundaries.count ? boundaries[index + 1] : nil) : try? from.adding(1)
                let offset = (weekdayIndex - (from.weekday + 5) % 7 + 7) % 7
                guard let first = try? from.adding(offset), until.map({ first < $0 }) != false else { continue }

                // Recurrence and exception inputs are constant within each interval. The two
                // holiday classes cover all future dates without materializing weekly exceptions.
                let samples: [(day: PrivateEventDay, holiday: Bool?)]
                if target != nil {
                    samples = [(first, nil)]
                } else {
                    var ordinary: PrivateEventDay?
                    var holiday: PrivateEventDay?
                    var candidate = first
                    while until.map({ candidate < $0 }) != false {
                        let status = JapaneseHolidayProvider.shared.status(on: candidate.raw)
                        if status != .holiday, ordinary == nil { ordinary = candidate }
                        if status != .ordinary, holiday == nil { holiday = candidate }
                        if !hasCarryover, (command.weekdayCondition != .businessDaysOnly || status == .ordinary) {
                            hasCarryover = hasOvernight(on: candidate)
                        }
                        if ordinary != nil && holiday != nil { break }
                        guard let next = try? candidate.adding(7) else { break }
                        candidate = next
                    }
                    var days: [(PrivateEventDay, Bool?)] = []
                    if let ordinary { days.append((ordinary, false)) }
                    if command.weekdayCondition == .includeHolidays, let holiday { days.append((holiday, true)) }
                    samples = days
                }

                for (day, holiday) in samples {
                    if target != nil { hasCarryover = hasOvernight(on: day) }
                    let available = inputs.occurrences(on: day, calendar: command.calendar, holiday: holiday)
                    let candidates = available.filter { !$0.unresolved }.sorted { $0.schedule.id < $1.schedule.id }
                    let scope: ScheduleOccurrenceExclusion.HolidayScope = holiday.map { $0 ? .holiday : .ordinary } ?? .any
                    var matched = Set<String>()
                    var eligible: [SavedScheduleRow] = []
                    for row in rows {
                        if day == today, let granularity, row.content.startTime < minuteString(granularity) {
                            elapsed.insert(row.content.id)
                            if target == nil { exclude(row.id, from: from, until: until, weekday: weekday, scope: scope) }
                            continue
                        }
                        eligible.append(row.content)
                        if let match = candidates.first(where: { !matched.contains($0.schedule.id) && exact(row.content, $0.schedule) }) {
                            matched.insert(match.schedule.id)
                            skipped.insert(row.id)
                            if target == nil { exclude(row.id, from: from, until: until, weekday: weekday, scope: scope) }
                        } else {
                            added.insert(row.id)
                        }
                    }
                    guard !eligible.isEmpty, command.mode == .all || command.mode == .overlap else { continue }
                    // 指定日の上書き対象に含まれるか判定できない回だけ、確定を保留する。
                    if target != nil, available.contains(where: { occurrence in
                        guard occurrence.unresolved, !occurrence.recorded,
                              day != today || granularity.map({ occurrence.schedule.startTime > minuteString($0) }) != false
                        else { return false }
                        return command.mode == .all || eligible.contains { overlaps($0, occurrence.schedule) }
                    }) {
                        overwriteNeedsHolidayStatus = true
                    }
                    for candidate in candidates {
                        let schedule = candidate.schedule
                        guard (target != nil || candidate.recurring), !candidate.recorded, !matched.contains(schedule.id),
                              day != today || granularity.map({ schedule.startTime > minuteString($0) }) != false,
                              command.mode == .all || eligible.contains(where: { overlaps($0, schedule) }) else { continue }
                        // 今日の約束は外さない。毎週の適用では、明日からの回だけを外す
                        if day == today, inputs.fixedPromise(id: schedule.id, now: command.confirmedAt, calendar: command.calendar) != nil {
                            if target != nil { throw SavedScheduleError.promiseToday }
                            continue
                        }
                        exclude(schedule.id, from: from, until: until, weekday: weekday, scope: scope)
                        if !removals.contains(where: {
                            $0.scheduleID == schedule.id && $0.weekday == weekday && $0.title == schedule.title &&
                                $0.startTime == schedule.startTime && $0.endTime == schedule.endTime
                        }) {
                            removals.append(SavedScheduleRemoval(scheduleID: schedule.id, title: schedule.title, startTime: schedule.startTime,
                                                                 endTime: schedule.endTime, weekday: weekday, day: day.raw))
                        }
                    }
                }
            }
            for row in rows where added.contains(row.id) {
                if let target {
                    let content = row.content
                    newManual.append(Schedule(id: row.id, title: content.title, startTime: content.startTime, endTime: content.endTime,
                                              repeatType: .once, repeatDays: [], date: target.raw, categoryId: content.categoryId,
                                              isProtectedTime: content.isProtectedTime, preNotifyMinutesList: content.preNotifyMinutesList,
                                              followUpMinutesList: content.followUpMinutesList, motivationText: nil, pledge: nil, createdAt: nil))
                } else {
                    let version = AppliedScheduleVersion(validFrom: today.raw, weekdayCondition: command.weekdayCondition, content: row.content)
                    newApplied.append(AppliedScheduleRow(sourceID: command.sourceID, rowID: row.content.id, weekday: weekday,
                                                         versions: [version], operationID: command.operationID,
                                                         occurrenceExclusions: exclusions[row.id].map { coalesced($0) }))
                }
            }
        }
        let manualChanges = inputs.manual.compactMap { schedule -> Schedule? in
            guard let blocked = exclusions[schedule.id] else { return nil }
            var updated = schedule
            updated.occurrenceExclusions = coalesced((schedule.occurrenceExclusions ?? []) + blocked)
            return updated
        } + newManual
        let changes = inputs.applied.compactMap { row -> AppliedScheduleRow? in
            guard let blocked = exclusions[row.id] else { return nil }
            var updated = row
            updated.occurrenceExclusions = coalesced((row.occurrenceExclusions ?? []) + blocked)
            return updated
        } + newApplied
        result.added = added.count
        result.skippedDuplicates = skipped.subtracting(added).count
        // 通常回と個別変更回は明細に残し、件数は同じ予定・曜日につき1件。
        result.removed = Dictionary(grouping: removals, by: \.scheduleID).values.reduce(0) {
            $0 + Set($1.map(\.weekday)).count
        }
        result.scheduleIDs = Set(added).union(removals.map(\.scheduleID)).sorted()
        removals.sort { ($0.day ?? "", $0.startTime, $0.scheduleID) < ($1.day ?? "", $1.startTime, $1.scheduleID) }
        return SavedScheduleApplyPlan(revision: revision, removals: removals, result: result,
                                      changes: changes.sorted { $0.id < $1.id },
                                      elapsedRows: command.rows.filter { elapsed.contains($0.id) }, hasCarryover: hasCarryover,
                                      overwriteNeedsHolidayStatus: overwriteNeedsHolidayStatus,
                                      manualChanges: manualChanges.sorted { $0.id < $1.id })
    }

    private static func minuteString(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    private static func exact(_ row: SavedScheduleRow, _ schedule: Schedule) -> Bool {
        row.title == schedule.title.trimmingCharacters(in: .whitespacesAndNewlines) && row.startTime == schedule.startTime && row.endTime == schedule.endTime &&
            row.categoryId == schedule.categoryId && row.isProtectedTime == schedule.isProtectedTime &&
            Set(row.preNotifyMinutesList) == Set(schedule.preNotifyMinutesList) &&
            Set(row.followUpMinutesList) == Set(schedule.followUpMinutesList)
    }

    private static func overlaps(_ row: SavedScheduleRow, _ schedule: Schedule) -> Bool {
        let newEnd = row.endTime < row.startTime ? "24:00" : row.endTime
        let oldEnd = schedule.endTime < schedule.startTime ? "24:00" : schedule.endTime
        return row.startTime < oldEnd && schedule.startTime < newEnd
    }

    private static func coalesced(_ exclusions: [ScheduleOccurrenceExclusion]) -> [ScheduleOccurrenceExclusion] {
        var merged: [ScheduleOccurrenceExclusion] = []
        for exclusion in Set(exclusions).sorted(by: {
            ($0.weekday.rawValue, $0.holidayScope.rawValue, $0.from) < ($1.weekday.rawValue, $1.holidayScope.rawValue, $1.from)
        }) {
            if let last = merged.last, last.weekday == exclusion.weekday, last.holidayScope == exclusion.holidayScope,
               last.until.map({ exclusion.from <= $0 }) != false {
                merged[merged.count - 1].until = last.until.flatMap { end in exclusion.until.map { max(end, $0) } }
            } else {
                merged.append(exclusion)
            }
        }
        return merged
    }
}
