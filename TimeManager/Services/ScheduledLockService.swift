import Foundation
import Combine
import DeviceActivity
import FamilyControls
import ManagedSettings

protocol DeviceActivityCenterControlling {
    var activities: [DeviceActivityName] { get }
    func nextInterval(for schedule: DeviceActivitySchedule) -> DateInterval?
    func startMonitoring(
        _ activity: DeviceActivityName,
        during schedule: DeviceActivitySchedule,
        events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    ) throws
    func stopMonitoring(_ activities: [DeviceActivityName])
}

extension DeviceActivityCenter: DeviceActivityCenterControlling {
    func nextInterval(for schedule: DeviceActivitySchedule) -> DateInterval? {
        schedule.nextInterval
    }
}

protocol ScheduledLockShieldControlling {
    func apply(frame: ScheduledLockFrame)
    func clear(frameID: UUID)
}

struct ManagedSettingsScheduledLockShieldController: ScheduledLockShieldControlling {
    func apply(frame: ScheduledLockFrame) {
        let store = ManagedSettingsStore(named: frame.storeName)
        let selection = frame.restrictedSelection
        store.shield.applications = selection.applicationTokens.isEmpty
            ? nil
            : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty
            ? nil
            : .specific(selection.categoryTokens)
    }

    func clear(frameID: UUID) {
        let name = ManagedSettingsStore.Name(ScheduledLockFrame.activityPrefix + frameID.uuidString)
        ManagedSettingsStore(named: name).clearAllSettings()
    }
}

enum ScheduledLockRegistrationError: Equatable, Identifiable {
    case maximumActivities
    case invalidInterval
    case authorizationRequired
    case registrationFailed

    var id: String { code }

    var code: String {
        switch self {
        case .maximumActivities: return "ERR-24"
        case .invalidInterval: return "ERR-25"
        case .authorizationRequired: return "ERR-26"
        case .registrationFailed: return "ERR-27"
        }
    }

    init(monitoringError error: Error) {
        guard let monitoringError = error as? DeviceActivityCenter.MonitoringError else {
            self = .registrationFailed
            return
        }
        switch monitoringError {
        case .excessiveActivities: self = .maximumActivities
        case .intervalTooLong, .intervalTooShort, .invalidDateComponents: self = .invalidInterval
        case .unauthorized: self = .authorizationRequired
        @unknown default: self = .registrationFailed
        }
    }

    /// 利用上限（FR-22）で使う文言。ERR-27だけ対象の名前が違う
    var usageLimitMessage: String {
        self == .registrationFailed ? "利用上限の監視登録に失敗しました。アプリを開き直して再試行してください" : message
    }

    var message: String {
        switch self {
        case .maximumActivities:
            return "監視の登録数が上限です。利用上限枠と時間帯ロック枠の合計を20個以下にしてください"
        case .invalidInterval:
            return "指定した時間帯はScreen Timeの監視に登録できません。時刻を確認してください"
        case .authorizationRequired:
            return "Screen Timeのアクセス権がないため登録できません。設定アプリでアクセスを許可してください"
        case .registrationFailed:
            return "時間帯ロックの監視登録に失敗しました。アプリを開き直して再試行してください"
        }
    }
}

@MainActor
final class ScheduledLockService: ObservableObject {
    static let shared = ScheduledLockService()

    @Published private(set) var settings: ScheduledLockSettings
    @Published private(set) var registrationError: ScheduledLockRegistrationError?
    @Published private(set) var validationError: ScheduledLockValidationError?

    private let settingsStore: ScheduledLockSettingsStoring
    private let activityCenter: DeviceActivityCenterControlling
    private let shieldController: ScheduledLockShieldControlling
    private var calendar: Calendar
    private let now: () -> Date
    private let timeZone: () -> TimeZone
    private let frameValidationError: (ScheduledLockFrame) -> ScheduledLockValidationError?

    init(
        settingsStore: ScheduledLockSettingsStoring = AppGroupScheduledLockSettingsStore(),
        activityCenter: DeviceActivityCenterControlling = DeviceActivityCenter(),
        shieldController: ScheduledLockShieldControlling = ManagedSettingsScheduledLockShieldController(),
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        timeZone: @escaping () -> TimeZone = { .current },
        validationError: @escaping (ScheduledLockFrame) -> ScheduledLockValidationError? = { $0.validationError }
    ) {
        self.settingsStore = settingsStore
        self.activityCenter = activityCenter
        self.shieldController = shieldController
        self.calendar = calendar
        self.now = now
        self.timeZone = timeZone
        frameValidationError = validationError
        settings = settingsStore.load()
    }

    func add(_ frame: ScheduledLockFrame) async -> Bool {
        guard settings.active.count < ScheduledLockFrame.maximumCount,
              settings.draft.count < ScheduledLockFrame.maximumCount
        else {
            validationError = .maximumFrames
            registrationError = nil
            return false
        }
        if let error = frameValidationError(frame) {
            validationError = error
            registrationError = nil
            return false
        }
        if let range = frame.dateRange, range.start <= now() {
            validationError = .startNotFuture
            registrationError = nil
            return false
        }
        validationError = nil

        let previous = settings
        guard !previous.active.contains(where: { $0.id == frame.id }),
              !previous.draft.contains(where: { $0.id == frame.id })
        else { return false }
        do {
            try register(frame)

            var candidate = previous
            candidate.active.append(frame)
            candidate.draft.append(frame)
            if frame.dateRange == nil {
                // 日付とタイムゾーンは、翌日の昇格と登録し直しの判断に使う。追加で書き換えると、
                // 日付が変わった直後の追加で、前日の編集・削除がもう1日遅れる
                candidate.activeDateKey = candidate.activeDateKey ?? dateKey(for: now())
                candidate.registeredTimeZoneIdentifier = candidate.registeredTimeZoneIdentifier ?? timeZone().identifier
            }
            candidate.monitoringGeneration += 1
            try settingsStore.save(candidate)

            settings = candidate
            reconcileShield(for: frame, at: now())
            validationError = nil
            registrationError = nil
            return true
        } catch {
            activityCenter.stopMonitoring([frame.activityName])
            shieldController.clear(frameID: frame.id)
            settings = previous
            if (error as? ScheduledLockValidationError) == .startNotFuture {
                validationError = .startNotFuture
                registrationError = nil
            } else {
                registrationError = mapRegistrationError(error)
            }
            return false
        }
    }

    func updateDraft(_ frame: ScheduledLockFrame) throws {
        guard frame.dateRange == nil,
              !settings.active.contains(where: { $0.id == frame.id && $0.dateRange != nil })
        else { return }
        if let error = frameValidationError(frame) {
            validationError = error
            throw error
        }

        var candidate = settings
        if let index = candidate.draft.firstIndex(where: { $0.id == frame.id }) {
            candidate.draft[index] = frame
        } else {
            guard candidate.draft.count < ScheduledLockFrame.maximumCount else {
                throw ScheduledLockValidationError.maximumFrames
            }
            candidate.draft.append(frame)
        }

        do {
            try settingsStore.save(candidate)
            settings = candidate
            validationError = nil
            registrationError = nil
        } catch {
            registrationError = .registrationFailed
            throw error
        }
    }

    func deleteDraft(id: UUID) throws {
        var candidate = settings
        candidate.draft.removeAll { $0.id == id && $0.dateRange == nil }
        do {
            try settingsStore.save(candidate)
            settings = candidate
            validationError = nil
            registrationError = nil
        } catch {
            registrationError = .registrationFailed
            throw error
        }
    }

    func cancelReservation(id: UUID) {
        guard let frame = settings.active.first(where: { $0.id == id && $0.dateRange != nil })
        else { return }
        var candidate = settings
        candidate.active.removeAll { $0.id == id }
        candidate.draft.removeAll { $0.id == id }
        candidate.monitoringGeneration += 1

        do {
            try settingsStore.save(candidate)
            activityCenter.stopMonitoring([frame.activityName])
            shieldController.clear(frameID: id)
            settings = candidate
            clearErrors()
        } catch {
            registrationError = .registrationFailed
        }
    }

    func reconcileOnForeground() async {
        let currentDate = now()
        var persisted = settingsStore.load()
        settings = persisted
        do {
            try removeExpiredReservations(from: &persisted, at: currentDate)
        } catch {
            registrationError = .registrationFailed
            return
        }

        let todayKey = dateKey(for: currentDate)
        let currentTimeZone = timeZone().identifier
        let shouldPromoteDraft = persisted.activeDateKey != todayKey
        let candidateActive = shouldPromoteDraft ? persisted.draft : persisted.active

        guard candidateActive.count <= ScheduledLockFrame.maximumCount,
              candidateActive.allSatisfy({ frameValidationError($0) == nil })
        else {
            validationError = candidateActive.count > ScheduledLockFrame.maximumCount
                ? .maximumFrames
                : candidateActive.compactMap(frameValidationError).first
            registrationError = nil
            reconcileShields(for: persisted.active, at: currentDate)
            return
        }
        validationError = nil

        let registeredNames = Set(
            activityCenter.activities.filter {
                $0.rawValue.hasPrefix(ScheduledLockFrame.activityPrefix)
            }
        )
        let expectedNames = Set(candidateActive.map(\.activityName))
        let removedNames = registeredNames.subtracting(expectedNames)
        let candidateIDs = Set(candidateActive.map(\.id))
        let removedFrameIDs = Set(persisted.active.map(\.id)).subtracting(candidateIDs)
        let oldFrames = Dictionary(uniqueKeysWithValues: persisted.active.map { ($0.id, $0) })
        let timeZoneChanged = persisted.registeredTimeZoneIdentifier != currentTimeZone
        let framesToRegister = candidateActive.filter { frame in
            if let range = frame.dateRange {
                return range.start > currentDate && !registeredNames.contains(frame.activityName)
            }
            guard registeredNames.contains(frame.activityName),
                  let old = oldFrames[frame.id]
            else { return true }
            return timeZoneChanged || old.startTime != frame.startTime || old.endTime != frame.endTime
        }

        var candidate = persisted
        candidate.active = candidateActive
        candidate.activeDateKey = todayKey
        candidate.registeredTimeZoneIdentifier = currentTimeZone
        let configurationChanged = candidate.active != persisted.active
            || timeZoneChanged
            || !removedNames.isEmpty
            || !framesToRegister.isEmpty
        if configurationChanged { candidate.monitoringGeneration += 1 }

        do {
            if !removedNames.isEmpty {
                activityCenter.stopMonitoring(Array(removedNames))
                for name in removedNames {
                    if let id = ScheduledLockFrame.id(from: name) {
                        shieldController.clear(frameID: id)
                    }
                }
            }
            for frameID in removedFrameIDs {
                shieldController.clear(frameID: frameID)
            }
            for frame in framesToRegister { try register(frame) }
            try settingsStore.save(candidate)

            settings = candidate
            reconcileShields(for: candidate.active, at: currentDate)
            validationError = nil
            registrationError = nil
        } catch {
            let originalError = mapRegistrationError(error)
            let rollbackSucceeded = rollback(
                from: candidateActive,
                to: persisted.active,
                registeredNames: registeredNames,
                at: currentDate
            )
            settings = persisted
            // 権限がない間は巻き戻しも必ず失敗するため、元の理由を案内する
            registrationError = rollbackSucceeded || originalError == .authorizationRequired ? originalError : .registrationFailed
        }
    }

    func reconcileWhenReservationEnds(at end: Date) async {
        while !Task.isCancelled {
            let currentDate = now()
            let remaining = end.timeIntervalSince(currentDate)
            if remaining <= 0 {
                var persisted = settingsStore.load()
                do {
                    try removeExpiredReservations(from: &persisted, at: currentDate)
                } catch {
                    registrationError = .registrationFailed
                }
                return
            }
            do {
                try await Task.sleep(for: .seconds(remaining))
            } catch {
                return
            }
        }
    }

    func clearErrors() {
        registrationError = nil
        validationError = nil
    }

    private func removeExpiredReservations(from persisted: inout ScheduledLockSettings, at date: Date) throws {
        let expired = (persisted.active + persisted.draft).filter { frame in
            frame.dateRange.map { $0.end <= date } ?? false
        }
        guard !expired.isEmpty else { return }
        let expiredIDs = Set(expired.map(\.id))
        let names = Set(expired.map(\.activityName)).intersection(activityCenter.activities)
        if !names.isEmpty { activityCenter.stopMonitoring(Array(names)) }
        for id in expiredIDs { shieldController.clear(frameID: id) }

        var candidate = persisted
        candidate.active.removeAll { expiredIDs.contains($0.id) }
        candidate.draft.removeAll { expiredIDs.contains($0.id) }
        candidate.monitoringGeneration += 1
        try settingsStore.save(candidate)
        persisted = candidate
        settings = candidate
    }

    private func register(_ frame: ScheduledLockFrame) throws {
        if let range = frame.dateRange {
            guard range.hasValidDuration else { throw ScheduledLockValidationError.invalidDateRange }
            guard range.start > now() else { throw ScheduledLockValidationError.startNotFuture }

            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let components: Set<Calendar.Component> = [
                .calendar, .timeZone, .year, .month, .day, .hour, .minute, .second
            ]
            let schedule = DeviceActivitySchedule(
                intervalStart: utc.dateComponents(components, from: range.start),
                intervalEnd: utc.dateComponents(components, from: range.end),
                repeats: false
            )
            let expected = activityCenter.nextInterval(for: schedule)
            guard range.start > now() else { throw ScheduledLockValidationError.startNotFuture }
            guard expected?.start == range.start,
                  expected?.end == range.end
            else { throw ScheduledLockValidationError.invalidInterval }
            try activityCenter.startMonitoring(frame.activityName, during: schedule, events: [:])
            return
        }
        guard let start = ScheduledLockTime(hhmm: frame.startTime),
              let end = ScheduledLockTime(hhmm: frame.endTime),
              start != end,
              durationMinutes(start: start, end: end) >= ScheduledLockFrame.minimumDurationMinutes
        else { throw ScheduledLockValidationError.invalidInterval }

        let schedule = DeviceActivitySchedule(
            intervalStart: start.dateComponents,
            intervalEnd: end.dateComponents,
            repeats: true
        )
        try activityCenter.startMonitoring(frame.activityName, during: schedule, events: [:])
    }

    private func reconcileShields(for frames: [ScheduledLockFrame], at date: Date) {
        for frame in frames { reconcileShield(for: frame, at: date) }
    }

    private func reconcileShield(for frame: ScheduledLockFrame, at date: Date) {
        if let range = frame.dateRange {
            func canApplyShield() -> Bool {
                range.hasValidDuration && activityCenter.activities.contains(frame.activityName)
                    && range.contains(now())
            }

            if !canApplyShield() {
                shieldController.clear(frameID: frame.id)
                // The start callback may have applied the shield before this clear completed.
                guard canApplyShield() else { return }
            }

            shieldController.apply(frame: frame)
            if !canApplyShield() {
                shieldController.clear(frameID: frame.id)
            }
            return
        }
        if shouldShield(frame: frame, now: date, calendar: effectiveCalendar()) {
            shieldController.apply(frame: frame)
        } else {
            shieldController.clear(frameID: frame.id)
        }
    }

    private func rollback(
        from attemptedFrames: [ScheduledLockFrame],
        to previousFrames: [ScheduledLockFrame],
        registeredNames: Set<DeviceActivityName>,
        at date: Date
    ) -> Bool {
        let previousIDs = Set(previousFrames.map(\.id))
        let newlyMonitored = Set(activityCenter.activities).subtracting(registeredNames)
        let addedFrames = attemptedFrames.filter { frame in
            !previousIDs.contains(frame.id)
                || (frame.dateRange != nil && newlyMonitored.contains(frame.activityName))
        }
        if !addedFrames.isEmpty {
            activityCenter.stopMonitoring(addedFrames.map(\.activityName))
            for frame in addedFrames { shieldController.clear(frameID: frame.id) }
        }

        do {
            for frame in previousFrames where frame.dateRange == nil { try register(frame) }
            reconcileShields(for: previousFrames, at: date)
            return true
        } catch {
            reconcileShields(for: previousFrames.filter { $0.dateRange != nil }, at: date)
            return false
        }
    }

    private func effectiveCalendar() -> Calendar {
        var result = calendar
        result.timeZone = timeZone()
        return result
    }

    private func dateKey(for date: Date) -> String {
        scheduledLockDateKey(for: date, calendar: effectiveCalendar())
    }

    private func mapRegistrationError(_ error: Error) -> ScheduledLockRegistrationError {
        if error is ScheduledLockValidationError { return .invalidInterval }
        return ScheduledLockRegistrationError(monitoringError: error)
    }
}
