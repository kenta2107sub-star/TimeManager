import Foundation
import DeviceActivity
import FamilyControls
import ManagedSettings

struct ScheduledLockDateRange: Codable, Equatable {
    var start: Date
    var end: Date

    var hasValidDuration: Bool {
        (TimeInterval(ScheduledLockFrame.minimumDurationMinutes * 60)...604_800)
            .contains(end.timeIntervalSince(start))
    }

    func contains(_ date: Date) -> Bool {
        start <= date && date < end
    }

    /// これから登録する休みとして受け付けられない理由
    func inputError(at now: Date) -> ScheduledLockValidationError? {
        hasValidDuration ? (start <= now ? .startNotFuture : nil) : .invalidDateRange
    }
}

struct ScheduledLockFrame: Codable, Identifiable, Equatable {
    var id: UUID
    var restrictedSelection: FamilyActivitySelection
    var startTime: String
    var endTime: String
    var activeWeekdays: Set<Weekday>
    var dateRange: ScheduledLockDateRange?

    static let maximumCount = 10
    static let minimumDurationMinutes = 15
    static let activityPrefix = "scheduledLockFrame_"

    static func makeNew() -> ScheduledLockFrame {
        ScheduledLockFrame(
            id: UUID(),
            restrictedSelection: FamilyActivitySelection(),
            startTime: "22:00",
            endTime: "07:00",
            activeWeekdays: Set(Weekday.allCases)
        )
    }

    var activityName: DeviceActivityName {
        DeviceActivityName(Self.activityPrefix + id.uuidString)
    }

    var storeName: ManagedSettingsStore.Name {
        ManagedSettingsStore.Name(Self.activityPrefix + id.uuidString)
    }

    static func id(from activity: DeviceActivityName) -> UUID? {
        guard activity.rawValue.hasPrefix(activityPrefix) else { return nil }
        return UUID(uuidString: String(activity.rawValue.dropFirst(activityPrefix.count)))
    }

    var validationError: ScheduledLockValidationError? {
        let hasTargets = restrictedSelection.hasTargets
        if let dateRange {
            guard hasTargets else { return .missingTargets }
            return dateRange.hasValidDuration ? nil : .invalidDateRange
        }
        return scheduledLockValidationError(
            hasTargets: hasTargets,
            activeWeekdays: activeWeekdays,
            startTime: startTime,
            endTime: endTime
        )
    }
}

extension ScheduledLockFrame {
    /// 「いまのロック」の文。今日に関わらない枠は`nil`
    func statusText(at now: Date, calendar: Calendar) -> String? {
        if let dateRange {
            guard dateRange.hasValidDuration, now < dateRange.end else { return nil }
            func text(_ date: Date) -> String {
                // 端末が12時間表示でも午前と午後を取り違えないよう、24時間で書く
                let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
                let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
                return calendar.isDate(date, inSameDayAs: now) ? time : "\(parts.month ?? 0)月\(parts.day ?? 0)日 \(time)"
            }
            if dateRange.contains(now) { return "\(text(dateRange.end))までロック中です" }
            return calendar.isDate(dateRange.start, inSameDayAs: now) ? "\(text(dateRange.start))〜\(text(dateRange.end))にロックします" : nil
        }
        guard let start = ScheduledLockTime(hhmm: startTime), let end = ScheduledLockTime(hhmm: endTime) else { return nil }
        if shouldShield(frame: self, now: now, calendar: calendar) { return "\(endTime)までロック中です" }
        let components = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        guard activeWeekdays.contains(scheduledLockWeekday(for: now, calendar: calendar)), minute < start.minutesFromMidnight else { return nil }
        return "\(startTime)〜\(end < start ? "翌" : "")\(endTime)にロックします"
    }
}

struct ScheduledLockSettings: Codable, Equatable {
    var active: [ScheduledLockFrame]
    var draft: [ScheduledLockFrame]
    var activeDateKey: String
    var monitoringGeneration: Int
    var registeredTimeZoneIdentifier: String

    static let `default` = ScheduledLockSettings(
        active: [],
        draft: [],
        activeDateKey: "",
        monitoringGeneration: 0,
        registeredTimeZoneIdentifier: TimeZone.current.identifier
    )
}

enum ScheduledLockValidationError: Error, Equatable, Identifiable {
    case missingTargets
    case missingWeekdays
    case invalidInterval
    case startNotFuture
    case invalidDateRange
    case maximumFrames

    var id: String { code }

    var code: String {
        switch self {
        case .missingTargets: return "ERR-20"
        case .missingWeekdays: return "ERR-21"
        case .invalidInterval, .startNotFuture, .invalidDateRange: return "ERR-22"
        case .maximumFrames: return "ERR-23"
        }
    }

    var message: String {
        switch self {
        case .missingTargets:
            return "対象のアプリ・カテゴリ・ウェブサイトを1件以上選択してください"
        case .missingWeekdays:
            return "対象曜日を1日以上選択してください"
        case .invalidInterval:
            return "開始時刻と終了時刻は異なる時刻にし、時間帯は15分以上にしてください"
        case .startNotFuture:
            return "開始日時は現在より後にしてください"
        case .invalidDateRange:
            return "終了日時は開始より後にし、時間帯は15分以上1週間以内にしてください"
        case .maximumFrames:
            return "時間帯の休みは10件まで作れます"
        }
    }
}

func scheduledLockValidationError(
    hasTargets: Bool,
    activeWeekdays: Set<Weekday>,
    startTime: String,
    endTime: String
) -> ScheduledLockValidationError? {
    guard hasTargets else { return .missingTargets }
    guard !activeWeekdays.isEmpty else { return .missingWeekdays }
    guard let start = ScheduledLockTime(hhmm: startTime),
          let end = ScheduledLockTime(hhmm: endTime),
          start != end,
          durationMinutes(start: start, end: end) >= ScheduledLockFrame.minimumDurationMinutes
    else { return .invalidInterval }
    return nil
}

struct ScheduledLockTime: Equatable, Comparable {
    let hour: Int
    let minute: Int

    init?(hhmm: String) {
        let parts = hhmm.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].count == 2,
              parts[1].count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute)
        else { return nil }
        self.hour = hour
        self.minute = minute
    }

    var hhmm: String { String(format: "%02d:%02d", hour, minute) }
    var minutesFromMidnight: Int { hour * 60 + minute }
    var dateComponents: DateComponents { DateComponents(hour: hour, minute: minute) }

    static func < (lhs: ScheduledLockTime, rhs: ScheduledLockTime) -> Bool {
        lhs.minutesFromMidnight < rhs.minutesFromMidnight
    }
}

func durationMinutes(start: ScheduledLockTime, end: ScheduledLockTime) -> Int {
    let difference = end.minutesFromMidnight - start.minutesFromMidnight
    return difference >= 0 ? difference : difference + 24 * 60
}

struct ScheduledLockIntervalState: Equatable {
    var isWithinInterval: Bool
    var logicalStartDate: Date?
    var logicalStartWeekday: Weekday?
}

func intervalState(
    for frame: ScheduledLockFrame,
    now: Date,
    calendar: Calendar
) -> ScheduledLockIntervalState {
    guard let start = ScheduledLockTime(hhmm: frame.startTime),
          let end = ScheduledLockTime(hhmm: frame.endTime),
          start != end
    else {
        return ScheduledLockIntervalState(
            isWithinInterval: false,
            logicalStartDate: nil,
            logicalStartWeekday: nil
        )
    }

    let components = calendar.dateComponents([.hour, .minute], from: now)
    guard let hour = components.hour, let minute = components.minute else {
        return ScheduledLockIntervalState(
            isWithinInterval: false,
            logicalStartDate: nil,
            logicalStartWeekday: nil
        )
    }
    let currentMinutes = hour * 60 + minute
    let startMinutes = start.minutesFromMidnight
    let endMinutes = end.minutesFromMidnight

    let within: Bool
    let logicalStartDate: Date?
    if endMinutes > startMinutes {
        within = currentMinutes >= startMinutes && currentMinutes < endMinutes
        logicalStartDate = within ? calendar.startOfDay(for: now) : nil
    } else {
        within = currentMinutes >= startMinutes || currentMinutes < endMinutes
        if within && currentMinutes < endMinutes {
            logicalStartDate = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        } else {
            logicalStartDate = within ? calendar.startOfDay(for: now) : nil
        }
    }

    return ScheduledLockIntervalState(
        isWithinInterval: within,
        logicalStartDate: logicalStartDate,
        logicalStartWeekday: logicalStartDate.map { scheduledLockWeekday(for: $0, calendar: calendar) }
    )
}

func shouldShield(frame: ScheduledLockFrame, now: Date, calendar: Calendar) -> Bool {
    if let dateRange = frame.dateRange {
        return dateRange.hasValidDuration && dateRange.contains(now)
    }
    let state = intervalState(for: frame, now: now, calendar: calendar)
    guard state.isWithinInterval, let weekday = state.logicalStartWeekday else { return false }
    return frame.activeWeekdays.contains(weekday)
}

func scheduledLockWeekday(for date: Date, calendar: Calendar) -> Weekday {
    switch calendar.component(.weekday, from: date) {
    case 1: return .sun
    case 2: return .mon
    case 3: return .tue
    case 4: return .wed
    case 5: return .thu
    case 6: return .fri
    default: return .sat
    }
}

func scheduledLockDateKey(for date: Date, calendar: Calendar) -> String {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    return String(
        format: "%04d-%02d-%02d",
        components.year ?? 0,
        components.month ?? 0,
        components.day ?? 0
    )
}

protocol ScheduledLockSettingsStoring {
    func load() -> ScheduledLockSettings
    func save(_ settings: ScheduledLockSettings) throws
}

enum ScheduledLockSettingsStoreError: Error {
    case unavailable
    case encodingFailed
}

final class AppGroupScheduledLockSettingsStore: ScheduledLockSettingsStoring {
    static let suiteName = "group.com.hoshikenta.timemanager"
    static let userDefaultsKey = "scheduledLockSettings"

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = UserDefaults(suiteName: suiteName)) {
        self.defaults = defaults
    }

    func load() -> ScheduledLockSettings {
        guard let data = defaults?.data(forKey: Self.userDefaultsKey),
              let settings = try? JSONDecoder().decode(ScheduledLockSettings.self, from: data)
        else { return .default }
        return settings
    }

    func save(_ settings: ScheduledLockSettings) throws {
        guard let defaults else { throw ScheduledLockSettingsStoreError.unavailable }
        guard let data = try? JSONEncoder().encode(settings) else {
            throw ScheduledLockSettingsStoreError.encodingFailed
        }
        defaults.set(data, forKey: Self.userDefaultsKey)
    }
}
