import Foundation
import Combine
import DeviceActivity
import FamilyControls
import ManagedSettings

protocol DeviceActivityCenterControlling {
    var activities: [DeviceActivityName] { get }
    func startMonitoring(
        _ activity: DeviceActivityName,
        during schedule: DeviceActivitySchedule,
        events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    ) throws
    func stopMonitoring(_ activities: [DeviceActivityName])
}

extension DeviceActivityCenter: DeviceActivityCenterControlling {}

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
        validationError = nil

        let previous = settings
        do {
            try register(frame)

            var candidate = previous
            candidate.active.append(frame)
            candidate.draft.append(frame)
            candidate.activeDateKey = dateKey(for: now())
            candidate.registeredTimeZoneIdentifier = timeZone().identifier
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
            registrationError = mapRegistrationError(error)
            return false
        }
    }

    func updateDraft(_ frame: ScheduledLockFrame) throws {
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
        candidate.draft.removeAll { $0.id == id }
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

    func reconcileOnForeground() async {
        let persisted = settingsStore.load()
        settings = persisted

        let currentDate = now()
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
                at: currentDate
            )
            settings = persisted
            registrationError = rollbackSucceeded ? originalError : .registrationFailed
        }
    }

    func clearRegistrationError() {
        registrationError = nil
    }

    private func register(_ frame: ScheduledLockFrame) throws {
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
        if shouldShield(frame: frame, now: date, calendar: effectiveCalendar()) {
            shieldController.apply(frame: frame)
        } else {
            shieldController.clear(frameID: frame.id)
        }
    }

    private func rollback(
        from attemptedFrames: [ScheduledLockFrame],
        to previousFrames: [ScheduledLockFrame],
        at date: Date
    ) -> Bool {
        let previousIDs = Set(previousFrames.map(\.id))
        let addedFrames = attemptedFrames.filter { !previousIDs.contains($0.id) }
        activityCenter.stopMonitoring(addedFrames.map(\.activityName))
        for frame in addedFrames { shieldController.clear(frameID: frame.id) }

        do {
            for frame in previousFrames { try register(frame) }
            reconcileShields(for: previousFrames, at: date)
            return true
        } catch {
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
        guard let monitoringError = error as? DeviceActivityCenter.MonitoringError else {
            return .registrationFailed
        }
        switch monitoringError {
        case .excessiveActivities:
            return .maximumActivities
        case .intervalTooLong, .intervalTooShort, .invalidDateComponents:
            return .invalidInterval
        case .unauthorized:
            return .authorizationRequired
        @unknown default:
            return .registrationFailed
        }
    }
}
