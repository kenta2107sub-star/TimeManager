import Foundation

enum PrivateEventRecurrenceError: Error {
    case invalidData, invalidScope, noOccurrences, displayLimitExceeded
    /// 毎月・毎年で、個別の変更や削除がある系列の日付は動かせない（該当する回を取り違えるため）
    case dateShiftWithIndividualChanges
    /// 「平日のみ」の曜日が、日付の移動で土日に当たる
    case dateShiftToWeekend
}

struct PrivateEventDay: Codable, Hashable, Comparable {
    let raw: String
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    init(_ raw: String) throws {
        let pieces = raw.split(separator: "-").compactMap { Int($0) }
        guard raw.count == 10, pieces.count == 3, (1...9999).contains(pieces[0]),
              (1...12).contains(pieces[1]), (1...Self.days(year: pieces[0], month: pieces[1])).contains(pieces[2]),
              raw == String(format: "%04d-%02d-%02d", pieces[0], pieces[1], pieces[2]) else { throw PrivateEventRecurrenceError.invalidData }
        self.raw = raw
    }
    init(year: Int, month: Int, day: Int) throws { try self.init(String(format: "%04d-%02d-%02d", year, month, day)) }
    var parts: [Int] { raw.split(separator: "-").map { Int($0)! } }
    var value: Date { Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))! }
    var weekday: Int { Self.calendar.component(.weekday, from: value) }
    func adding(_ days: Int) throws -> PrivateEventDay {
        guard (-3_652_058...3_652_058).contains(days) else { throw PrivateEventRecurrenceError.invalidData }
        guard let date = Self.calendar.date(byAdding: .day, value: days, to: value) else { throw PrivateEventRecurrenceError.invalidData }
        let c = Self.calendar.dateComponents([.year, .month, .day], from: date)
        return try PrivateEventDay(year: c.year!, month: c.month!, day: c.day!)
    }
    func distance(to other: PrivateEventDay) -> Int { Self.calendar.dateComponents([.day], from: value, to: other.value).day! }
    static func < (lhs: PrivateEventDay, rhs: PrivateEventDay) -> Bool { lhs.raw < rhs.raw }
    static func leap(_ year: Int) -> Bool { year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) }
    static func days(year: Int, month: Int) -> Int {
        month == 2 ? (leap(year) ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
    }
    init(from decoder: Decoder) throws { try self.init(decoder.singleValueContainer().decode(String.self)) }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(raw) }
}


struct PrivateEventRule: Codable, Hashable {
    enum Frequency: String, Codable, CaseIterable {
        case once, daily, weekly, monthly, yearly
        var label: String {
            switch self { case .once: return "繰り返しなし"; case .daily: return "毎日"; case .weekly: return "毎週"; case .monthly: return "毎月"; case .yearly: return "毎年" }
        }
    }
    var frequency: Frequency = .once
    var weekdays: [Int] = []
    var until: PrivateEventDay? = nil
    var weekdayCondition: WeeklyDayCondition? = nil
    init(frequency: Frequency = .once, weekdays: [Int] = [], until: PrivateEventDay? = nil,
         weekdayCondition: WeeklyDayCondition? = nil) {
        self.frequency = frequency; self.weekdays = Array(Set(weekdays)).sorted(); self.until = until
        self.weekdayCondition = weekdayCondition
    }
    /// 「毎週 火・木（3月31日まで）」。毎月と毎年は、最初の回の日にちを添える
    func text(from first: PrivateEventDay) -> String {
        let days = Weekday.allCases.filter { day in weekdays.contains { Weekday(calendarWeekday: $0) == day } }.map(\.shortLabel).joined(separator: "・")
        let base: String
        switch frequency {
        case .once, .daily: base = frequency.label
        case .weekly: base = "毎週 " + days + (weekdayCondition == .businessDaysOnly ? "（祝日は休み）" : "")
        case .monthly: base = "毎月 \(first.parts[2])日"
        case .yearly: base = "毎年 \(first.parts[1])月\(first.parts[2])日"
        }
        return base + (until.map { "　\($0.parts[0])年\($0.parts[1])月\($0.parts[2])日まで" } ?? "")
    }
    func validate() throws {
        guard weekdays.allSatisfy({ (1...7).contains($0) }), frequency != .weekly || !weekdays.isEmpty else { throw PrivateEventRecurrenceError.invalidData }
    }
    enum CodingKeys: String, CodingKey { case frequency, weekdays, until, weekdayCondition }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        frequency = try c.decode(Frequency.self, forKey: .frequency)
        weekdays = Array(Set(try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? [])).sorted()
        until = try c.decodeIfPresent(PrivateEventDay.self, forKey: .until)
        weekdayCondition = try c.decodeIfPresent(WeeklyDayCondition.self, forKey: .weekdayCondition)
        try validate()
    }
}

enum PrivateEventEditScope: Hashable, CaseIterable { case thisOnly, future, all
    var label: String { switch self { case .thisOnly: return "この回だけ"; case .future: return "この回以降"; case .all: return "過去も含めてすべて" } }
}
struct PrivateEventSegment: Codable, Hashable { var from: PrivateEventDay; var template: PrivateEventTemplate; var shiftDays: Int }
struct PrivateEventException: Codable, Hashable { var originalStart: PrivateEventDay; var change: PrivateEventChange; var deleted: Bool }
struct PrivateEventRecurrence: Codable, Hashable {
    var rule: PrivateEventRule
    var originAnchor: PrivateEventDay
    var future: [PrivateEventSegment] = []
    var exceptions: [PrivateEventException] = []
    var deletedFrom: PrivateEventDay? = nil
    init(rule: PrivateEventRule, originAnchor: PrivateEventDay, future: [PrivateEventSegment] = [], exceptions: [PrivateEventException] = [], deletedFrom: PrivateEventDay? = nil) {
        self.rule = rule; self.originAnchor = originAnchor; self.future = future; self.exceptions = exceptions; self.deletedFrom = deletedFrom
    }
    enum CodingKeys: String, CodingKey { case rule, originAnchor, future, exceptions, deletedFrom }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rule = try c.decode(PrivateEventRule.self, forKey: .rule)
        originAnchor = try c.decode(PrivateEventDay.self, forKey: .originAnchor)
        future = try c.decodeIfPresent([PrivateEventSegment].self, forKey: .future) ?? []
        exceptions = try c.decodeIfPresent([PrivateEventException].self, forKey: .exceptions) ?? []
        deletedFrom = try c.decodeIfPresent(PrivateEventDay.self, forKey: .deletedFrom)
    }
}
struct PrivateEventOwnerContext: Hashable { let id: String? }

struct PrivateEventOccurrence: Identifiable, Hashable {
    let source: PrivateEvent
    let originalStart: PrivateEventDay
    let content: PrivateEventTemplate
    var owner: PrivateEventOwnerContext? = nil // Transient read context, never encoded in the series.
    var isWholeSeriesContext = false
    var seriesID: String { source.id }
    var originalStartDate: String { originalStart.raw }
    var id: String { seriesID + ":" + originalStart.raw }
    var end: PrivateEventDay { try! content.start.adding(content.span - 1) }
    var event: PrivateEvent {
        PrivateEvent(id: id, title: content.title, date: content.start.raw,
            endDate: content.span == 1 ? nil : end.raw, colorHex: content.color, memo: content.memo,
            createdAt: source.createdAt, updatedAt: source.updatedAt)
    }
}

struct PrivateEventDisplay {
    var occurrences: [PrivateEventOccurrence] = []
    var limited: [PrivateEventOccurrence] = []
    var hasUnresolvedHoliday = false
}

struct PrivateEventTemplate: Codable, Hashable {
    var start: PrivateEventDay
    var span: Int // Inclusive calendar-day count.
    var title: String
    var color: String
    var memo: String?
    var rule: PrivateEventRule
    func validate() throws {
        guard (1...3_652_059).contains(span), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 100,
              (memo?.count ?? 0) <= 1000, PrivateEvent.isValidColorHex(color) else { throw PrivateEventRecurrenceError.invalidData }
        _ = try start.adding(span - 1)
        try rule.validate()
    }
}

/// Explicit fields, not a generic patch DSL. nil = untouched; empty memo = clear.
struct PrivateEventChange: Codable, Hashable {
    var start: PrivateEventDay? = nil
    var span: Int? = nil
    var title: String? = nil
    var color: String? = nil
    var memo: String? = nil
    var frequency: PrivateEventRule.Frequency? = nil
    var weekdays: [Int]? = nil
    var until: PrivateEventDay? = nil
    var clearUntil = false
    var weekdayCondition: WeeklyDayCondition? = nil
    var changesRule: Bool { frequency != nil || weekdays != nil || until != nil || clearUntil || weekdayCondition != nil }
    func applying(to base: PrivateEventTemplate) -> PrivateEventTemplate {
        var value = base
        if let start { value.start = start }
        if let span { value.span = span }
        if let title { value.title = title }
        if let color { value.color = color }
        if let memo { value.memo = memo.isEmpty ? nil : memo }
        if let frequency { value.rule.frequency = frequency }
        if let weekdays { value.rule.weekdays = weekdays }
        if let until { value.rule.until = until }
        if clearUntil { value.rule.until = nil }
        if value.rule.frequency != .weekly { value.rule.weekdayCondition = nil }
        else if let weekdayCondition { value.rule.weekdayCondition = weekdayCondition }
        return value
    }
    mutating func merge(_ next: PrivateEventChange) {
        if let value = next.start { start = value }
        if let value = next.span { span = value }
        if let value = next.title { title = value }
        if let value = next.color { color = value }
        if let value = next.memo { memo = value }
    }
}


extension PrivateEvent {
    static let privateOccurrenceDisplayLimit = 256

    var segments: [PrivateEventSegment] {
        get throws {
            let start = try PrivateEventDay(date), end = try PrivateEventDay(effectiveEndDate)
            let anchor = privateRecurrence?.originAnchor ?? start
            return [PrivateEventSegment(from: anchor, template: PrivateEventTemplate(start: start, span: start.distance(to: end) + 1,
                title: title, color: effectiveColorHex, memo: memo,
                rule: privateRecurrence?.rule ?? PrivateEventRule(frequency: .once)), shiftDays: anchor.distance(to: start))]
                + (privateRecurrence?.future ?? []).sorted { $0.from < $1.from }
        }
    }
    func segment(at original: PrivateEventDay) throws -> PrivateEventSegment? {
        try Self.segment(at: original, in: segments)
    }

    private static func segment(at original: PrivateEventDay, in segments: [PrivateEventSegment]) -> PrivateEventSegment? {
        var lower = 0
        var upper = segments.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if segments[middle].from <= original { lower = middle + 1 }
            else { upper = middle }
        }
        return lower > 0 ? segments[lower - 1] : nil
    }

    func resolve(_ original: PrivateEventDay) throws -> PrivateEventOccurrence? {
        guard privateRecurrence?.deletedFrom.map({ original < $0 }) ?? true,
              let segment = try segment(at: original) else { return nil }
        let exception = privateRecurrence?.exceptions.first { $0.originalStart == original }
        guard let result = try resolve(original, segment: segment, exception: exception, holidays: .shared),
              result.evaluation == .included else { return nil }
        return result.occurrence
    }

    private func resolve(_ original: PrivateEventDay, segment: PrivateEventSegment,
                         exception: PrivateEventException?, holidays: JapaneseHolidayProvider) throws
        -> (occurrence: PrivateEventOccurrence, evaluation: WeeklyDayEvaluation)? {
        if exception?.deleted == true { return nil }
        let actual = try original.adding(segment.shiftDays)
        let isGenerated = segment.template.matches(actual)
        guard isGenerated || exception != nil else { return nil }
        var content = segment.template
        content.start = actual
        if let exception { content = exception.change.applying(to: content) }
        try content.validate()
        let evaluation: WeeklyDayEvaluation = exception?.change.start != nil
            ? .included : segment.template.holidayEvaluation(on: actual, holidays: holidays)
        return (PrivateEventOccurrence(source: self, originalStart: original, content: content), evaluation)
    }

    func occurrences(from lower: PrivateEventDay, through upper: PrivateEventDay) throws -> [PrivateEventOccurrence] {
        try occurrenceDisplay(from: lower, through: upper).occurrences
    }

    func occurrenceDisplay(from lower: PrivateEventDay, through upper: PrivateEventDay,
                           holidays: JapaneseHolidayProvider = .shared) throws -> PrivateEventDisplay {
        try validatePrivateEvent()
        var display = PrivateEventDisplay()
        guard lower <= upper else { return display }
        let all = try segments
        let exceptions = privateRecurrence?.exceptions ?? []
        let exceptionDays = Set(exceptions.map(\.originalStart))
        var examined = 0
        for (index, segment) in all.enumerated() {
            let template = segment.template
            var search = max(lower.clampedAdding(-(template.span - 1)), try segment.from.adding(segment.shiftDays))
            let boundary = endBoundary(after: index, in: all)
            while let actual = template.firstStart(onOrAfter: search), actual <= upper {
                guard let original = try? actual.adding(-segment.shiftDays),
                      boundary.map({ original < $0 }) ?? true,
                      (try? actual.adding(template.span - 1)) != nil else { break }
                examined += 1
                guard examined <= Self.privateOccurrenceDisplayLimit else { throw PrivateEventRecurrenceError.displayLimitExceeded }
                if !exceptionDays.contains(original) {
                    switch template.holidayEvaluation(on: actual, holidays: holidays) {
                    case .included:
                        var content = template
                        content.start = actual
                        display.occurrences.append(PrivateEventOccurrence(source: self, originalStart: original, content: content))
                    case .unresolved: display.hasUnresolvedHoliday = true
                    case .excluded: break
                    }
                }
                guard let next = try? actual.adding(1) else { break }
                search = next
            }
        }
        for exception in exceptions where !exception.deleted {
            let original = exception.originalStart
            guard privateRecurrence?.deletedFrom.map({ original < $0 }) ?? true,
                  let segment = Self.segment(at: original, in: all),
                  let result = try resolve(original, segment: segment, exception: exception, holidays: holidays),
                  result.occurrence.content.start <= upper, result.occurrence.end >= lower else { continue }
            switch result.evaluation {
            case .included:
                guard display.occurrences.count < Self.privateOccurrenceDisplayLimit else { throw PrivateEventRecurrenceError.displayLimitExceeded }
                display.occurrences.append(result.occurrence)
            case .unresolved: display.hasUnresolvedHoliday = true
            case .excluded: break
            }
        }
        display.occurrences.sort { $0.content.start == $1.content.start ? $0.id < $1.id : $0.content.start < $1.content.start }
        return display
    }

    private func endBoundary(after index: Int, in segments: [PrivateEventSegment]) -> PrivateEventDay? {
        let cut = privateRecurrence?.deletedFrom
        guard index + 1 < segments.count else { return cut }
        let next = segments[index + 1].from
        return min(next, cut ?? next)
    }

    /// Reject a changed segment only when its candidates overflow a Monday–Sunday week.
    func validatePrivateExpansion(changedFrom previous: PrivateEvent) throws {
        let all = try segments
        let old = (try? previous.segments) ?? []
        let oldIndices = Dictionary(old.enumerated().map { ($0.element.from, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for (index, segment) in all.enumerated() {
            let template = segment.template
            guard template.span + 6 > Self.privateOccurrenceDisplayLimit else { continue }
            let boundary = endBoundary(after: index, in: all)
            if let oldIndex = oldIndices[segment.from] {
                let prior = old[oldIndex]
                if prior.template.start == template.start, prior.template.span == template.span,
                   prior.template.rule == template.rule, prior.shiftDays == segment.shiftDays {
                    let oldBoundary = previous.endBoundary(after: oldIndex, in: old)
                    // Truncating earlier history creates no additional starts there.
                    if oldBoundary == boundary || (boundary.map { $0 <= (oldBoundary ?? .maximum) } ?? false) { continue }
                }
            }
            let search = try segment.from.adding(segment.shiftDays)
            guard let first = template.firstStart(onOrAfter: search) else { continue }
            var candidate = first
            var ends: [PrivateEventDay] = []
            // Check the first batch, then at most six more starts for weekday alignment.
            for index in 0..<(Self.privateOccurrenceDisplayLimit + 7) {
                guard let original = try? candidate.adding(-segment.shiftDays),
                      boundary.map({ original < $0 }) ?? true,
                      let end = try? candidate.adding(template.span - 1) else { break }
                ends.append(end)
                if index >= Self.privateOccurrenceDisplayLimit {
                    let firstEnd = ends[index - Self.privateOccurrenceDisplayLimit]
                    let daysUntilSunday = 6 - (firstEnd.weekday + 5) % 7
                    // Every earlier candidate ends on or after that week's Monday.
                    if candidate <= firstEnd.clampedAdding(daysUntilSunday) {
                        throw PrivateEventRecurrenceError.displayLimitExceeded
                    }
                }
                guard let next = try? candidate.adding(1),
                      let match = template.firstStart(onOrAfter: next) else { break }
                candidate = match
            }
        }
    }

    func privateSeriesEditingContext(owner: PrivateEventOwnerContext) throws -> PrivateEventOccurrence? {
        guard privateRecurrence != nil, let root = try segments.first else { return nil }
        var context = PrivateEventOccurrence(source: self, originalStart: root.from, content: root.template)
        context.owner = owner
        context.isWholeSeriesContext = true
        return context
    }

    /// くり返しの予定の一覧に出す、いま効いている名前と決まり。「この回以降」で変えた後は、変えた内容を出す
    /// `isChangedMidway`は、途中から名前か決まりを変えたか。直す画面は最初の内容で開くので、一覧と食い違う
    func seriesSummary(on today: PrivateEventDay) -> (title: String, rule: String, isOver: Bool, isChangedMidway: Bool)? {
        guard let recurrence = privateRecurrence, let all = try? segments, let first = all.first else { return nil }
        let current = (Self.segment(at: today, in: all) ?? first).template
        func shown(_ template: PrivateEventTemplate) -> [String] { [template.title, template.rule.text(from: template.start)] }
        return (current.title, current.rule.text(from: current.start),
                recurrence.deletedFrom.map { $0 <= today } == true || current.rule.until.map { $0 < today } == true, shown(current) != shown(first.template))
    }

    /// - Parameter from: 指定した元日以降の回だけを調べる
    func hasOccurrence(from lower: PrivateEventDay? = nil) throws -> Bool {
        let exceptions = privateRecurrence?.exceptions ?? []
        let all = try segments
        for exception in exceptions where !exception.deleted && lower.map({ $0 <= exception.originalStart }) != false {
            let original = exception.originalStart
            if privateRecurrence?.deletedFrom.map({ original < $0 }) ?? true,
               let segment = Self.segment(at: original, in: all),
               let result = try resolve(original, segment: segment, exception: exception, holidays: .shared),
               result.evaluation != .excluded { return true }
        }

        let deleted = Set(exceptions.filter(\.deleted).map(\.originalStart))
        for (index, segment) in all.enumerated() {
            let nextBoundary = index + 1 < all.count ? all[index + 1].from : nil
            let template = segment.template
            if let lower, let nextBoundary, nextBoundary <= lower { continue }
            var search = max(template.start, try max(segment.from, lower ?? segment.from).adding(segment.shiftDays))
            while let start = template.firstStart(onOrAfter: search) {
                guard let original = try? start.adding(-segment.shiftDays), original >= segment.from,
                      nextBoundary.map({ original < $0 }) ?? true,
                      privateRecurrence?.deletedFrom.map({ original < $0 }) ?? true,
                      (try? start.adding(template.span - 1)) != nil else { break }
                if !deleted.contains(original), template.holidayEvaluation(on: start, holidays: .shared) != .excluded { return true }
                guard let next = try? start.adding(1), next > start else { break }
                search = next
            }
        }
        return false
    }

    func editing(_ opened: PrivateEventOccurrence, with change: PrivateEventChange, scope: PrivateEventEditScope) throws -> PrivateEvent {
        guard opened.seriesID == id else { throw PrivateEventRecurrenceError.invalidData }
        guard !opened.isWholeSeriesContext || scope == .all else { throw PrivateEventRecurrenceError.invalidScope }
        guard change != PrivateEventChange() else { return self }
        var copy = self
        var values = try segments
        var state = try privateRecurrence ?? PrivateEventRecurrence(rule: PrivateEventRule(frequency: .once), originAnchor: PrivateEventDay(date))
        state.originAnchor = values[0].from
        if scope == .thisOnly {
            guard !change.changesRule else { throw PrivateEventRecurrenceError.invalidScope }
            var exception = state.exceptions.first { $0.originalStart == opened.originalStart }
                ?? PrivateEventException(originalStart: opened.originalStart, change: PrivateEventChange(), deleted: false)
            exception.change.merge(change)
            exception.deleted = false
            state.exceptions.removeAll { $0.originalStart == opened.originalStart }
            state.exceptions.append(exception)
            copy.privateRecurrence = state
            try copy.resolve(opened.originalStart)?.content.validate()
            return copy
        }
        let cut = scope == .all ? values[0].from : opened.originalStart
        guard let containing = values.last(where: { $0.from <= cut }) else { throw PrivateEventRecurrenceError.invalidData }
        if !values.contains(where: { $0.from == cut }) {
            // A field-only split preserves the old phase; it does not invent a new month-day.
            values.append(PrivateEventSegment(from: cut, template: containing.template, shiftDays: containing.shiftDays))
            values.sort { $0.from < $1.from }
        }
        let delta = change.start.map { opened.content.start.distance(to: $0) } ?? 0
        let anchorBefore = scope == .all ? values[0].template.start : try cut.adding(containing.shiftDays)
        let shiftBefore = scope == .all ? values[0].shiftDays : containing.shiftDays
        let rephase = change.frequency != nil || change.weekdays != nil || (scope == .future && change.start != nil)
        let anchorAfter = try anchorBefore.adding(delta)
        let movesOnlyTheDate = delta != 0 && change.frequency == nil && change.weekdays == nil
        for index in values.indices where values[index].from >= cut {
            var fields = change
            fields.start = nil
            values[index].template = fields.applying(to: values[index].template)
            if movesOnlyTheDate { try Self.shiftDate(of: &values[index].template.rule, by: delta, in: state, from: cut) }
            values[index].shiftDays += delta
            if rephase {
                values[index].template.start = try anchorAfter.adding(values[index].shiftDays - (shiftBefore + delta))
            } else if change.start != nil {
                values[index].template.start = try values[index].template.start.adding(delta)
            }
            try values[index].template.validate()
        }
        let base = values.removeFirst().template
        copy.title = base.title
        copy.date = base.start.raw
        copy.endDate = base.span == 1 ? nil : try base.start.adding(base.span - 1).raw
        copy.colorHex = base.color
        copy.memo = base.memo
        state.rule = base.rule
        state.future = values
        copy.privateRecurrence = state
        return copy
    }

    /// 日付だけを動かしたとき、周期を同じ日数だけずらす（要件定義書「2026-12-26 バグ修正に伴う仕様変更」2）。
    /// 以前は毎週の曜日が元のまま残り、動かした回が消えたり、削除した回が復活したりしていた。
    private static func shiftDate(of rule: inout PrivateEventRule, by days: Int, in state: PrivateEventRecurrence,
                                  from cut: PrivateEventDay) throws {
        switch rule.frequency {
        case .once, .daily:
            return
        case .weekly:
            rule.weekdays = rule.weekdays.map { (($0 - 1 + days) % 7 + 7) % 7 + 1 }.sorted()
            if rule.weekdayCondition == .businessDaysOnly, rule.weekdays.contains(where: { $0 == 1 || $0 == 7 }) {
                throw PrivateEventRecurrenceError.dateShiftToWeekend
            }
        case .monthly, .yearly:
            // 月の日数が違うため、元日で覚えた個別の変更・削除・境界を、同じ日数の移動では引き継げない
            guard !state.exceptions.contains(where: { $0.originalStart >= cut }), !state.future.contains(where: { $0.from > cut }),
                  state.deletedFrom == nil else { throw PrivateEventRecurrenceError.dateShiftWithIndividualChanges }
        }
    }

    func deleting(_ opened: PrivateEventOccurrence, scope: PrivateEventEditScope) throws -> PrivateEvent? {
        guard opened.seriesID == id else { throw PrivateEventRecurrenceError.invalidData }
        guard !opened.isWholeSeriesContext || scope == .all else { throw PrivateEventRecurrenceError.invalidScope }
        if scope == .all { return nil }
        var copy = self
        var state = try privateRecurrence ?? PrivateEventRecurrence(rule: PrivateEventRule(frequency: .once), originAnchor: PrivateEventDay(date))
        if scope == .future { state.deletedFrom = min(state.deletedFrom ?? opened.originalStart, opened.originalStart) }
        else {
            state.exceptions.removeAll { $0.originalStart == opened.originalStart }
            state.exceptions.append(PrivateEventException(originalStart: opened.originalStart, change: PrivateEventChange(), deleted: true))
        }
        copy.privateRecurrence = state
        return copy
    }
}

extension PrivateEventDay {
    static let minimum = try! PrivateEventDay("0001-01-01")
    static let maximum = try! PrivateEventDay("9999-12-31")
    init(localDate: Date) throws {
        var calendar = Self.calendar; calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: localDate)
        try self.init(year: c.year!, month: c.month!, day: c.day!)
    }
    var localDate: Date {
        var calendar = Self.calendar; calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }
    func clampedAdding(_ days: Int) -> Self { (try? adding(days)) ?? (days < 0 ? .minimum : .maximum) }
}
extension PrivateEventTemplate {
    fileprivate func holidayEvaluation(on day: PrivateEventDay, holidays: JapaneseHolidayProvider) -> WeeklyDayEvaluation {
        // Existing individual exceptions keep their dates when the ordinary weekly rule is edited.
        guard rule.frequency == .weekly, rule.weekdayCondition == .businessDaysOnly else { return .included }
        return evaluateWeekly(startDay: day.raw, weekdays: Weekday.allCases,
                              condition: rule.weekdayCondition, holidays: holidays)
    }

    func matches(_ day: PrivateEventDay) -> Bool {
        guard day >= start, rule.until.map({ day <= $0 }) ?? true else { return false }
        switch rule.frequency {
        case .once: return day == start
        case .daily: return true
        case .weekly:
            guard rule.weekdays.contains(day.weekday) else { return false }
            return rule.weekdayCondition != .businessDaysOnly || Weekday(calendarWeekday: day.weekday)?.isBusinessWeekday == true
        case .monthly: return day.parts[2] == start.parts[2]
        case .yearly: return day.parts[1] == start.parts[1] && day.parts[2] == start.parts[2]
        }
    }

    fileprivate func firstStart(onOrAfter day: PrivateEventDay) -> PrivateEventDay? {
        let lower = max(day, start)
        guard rule.until.map({ lower <= $0 }) ?? true else { return nil }
        func accepts(_ candidate: PrivateEventDay) -> Bool { candidate >= lower && matches(candidate) }

        switch rule.frequency {
        case .once, .daily:
            return accepts(lower) ? lower : nil
        case .weekly:
            for offset in 0..<7 {
                if let candidate = try? lower.adding(offset), accepts(candidate) { return candidate }
            }
        case .monthly:
            let parts = lower.parts
            let anchorDay = start.parts[2]
            // A month with the anchor day exists within the next two months.
            for offset in 0...2 {
                let month = parts[1] - 1 + offset
                if let candidate = try? PrivateEventDay(year: parts[0] + month / 12, month: month % 12 + 1, day: anchorDay),
                   accepts(candidate) { return candidate }
            }
        case .yearly:
            let year = lower.parts[0]
            let anchor = start.parts
            // The longest gap between leap days is eight years at a non-leap century.
            for offset in 0...8 {
                if let candidate = try? PrivateEventDay(year: year + offset, month: anchor[1], day: anchor[2]),
                   accepts(candidate) { return candidate }
            }
        }
        return nil
    }
}
extension PrivateEventChange {
    enum CodingKeys: String, CodingKey { case start, span, title, color, memo, frequency, weekdays, until, clearUntil, weekdayCondition }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decodeIfPresent(PrivateEventDay.self, forKey: .start)
        span = try c.decodeIfPresent(Int.self, forKey: .span)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        memo = try c.decodeIfPresent(String.self, forKey: .memo)
        frequency = try c.decodeIfPresent(PrivateEventRule.Frequency.self, forKey: .frequency)
        weekdays = try c.decodeIfPresent([Int].self, forKey: .weekdays)
        until = try c.decodeIfPresent(PrivateEventDay.self, forKey: .until)
        clearUntil = try c.decodeIfPresent(Bool.self, forKey: .clearUntil) ?? false
        weekdayCondition = try c.decodeIfPresent(WeeklyDayCondition.self, forKey: .weekdayCondition)
    }
}
extension PrivateEvent {
    func validatePrivateEvent() throws {
        guard !id.isEmpty, !id.contains("/") else { throw PrivateEventRecurrenceError.invalidData }
        let start = try PrivateEventDay(date), end = try PrivateEventDay(effectiveEndDate)
        let root = PrivateEventTemplate(start: start, span: start.distance(to: end) + 1, title: title,
            color: effectiveColorHex, memo: memo, rule: privateRecurrence?.rule ?? .init())
        try root.validate()
        guard let state = privateRecurrence else { return }
        guard state.future.allSatisfy({ $0.from > state.originAnchor }),
              zip(state.future, state.future.dropFirst()).allSatisfy({ $0.from < $1.from }),
              Set(state.exceptions.map(\.originalStart)).count == state.exceptions.count,
              state.exceptions.allSatisfy({ $0.originalStart >= state.originAnchor }),
              state.deletedFrom.map({ $0 >= state.originAnchor }) ?? true else { throw PrivateEventRecurrenceError.invalidData }
        let all = try segments
        for segment in all {
            guard (-3_652_058...3_652_058).contains(segment.shiftDays) else { throw PrivateEventRecurrenceError.invalidData }
            _ = try segment.from.adding(segment.shiftDays)
            try segment.template.validate()
        }
        for exception in state.exceptions {
            guard !exception.change.changesRule, let segment = Self.segment(at: exception.originalStart, in: all) else { throw PrivateEventRecurrenceError.invalidData }
            var base = segment.template; base.start = try exception.originalStart.adding(segment.shiftDays)
            try exception.change.applying(to: base).validate()
        }
    }
    func privateChange(from opened: PrivateEventTemplate, to input: PrivateEventTemplate) -> PrivateEventChange {
        let currentCondition = opened.rule.weekdayCondition ?? .includeHolidays
        let selectedCondition = input.rule.weekdayCondition ?? .includeHolidays
        return PrivateEventChange(start: input.start == opened.start ? nil : input.start,
            span: input.span == opened.span ? nil : input.span, title: input.title == opened.title ? nil : input.title,
            color: input.color == opened.color ? nil : input.color,
            memo: input.memo == opened.memo ? nil : input.memo ?? "",
            frequency: input.rule.frequency == opened.rule.frequency ? nil : input.rule.frequency,
            weekdays: Set(input.rule.weekdays) == Set(opened.rule.weekdays) ? nil : input.rule.weekdays,
            until: input.rule.until == opened.rule.until ? nil : input.rule.until,
            clearUntil: input.rule.until != opened.rule.until && input.rule.until == nil,
            weekdayCondition: input.rule.frequency == .weekly && selectedCondition != currentCondition ? selectedCondition : nil)
    }
}
