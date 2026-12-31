import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// 約束のアプリ休みを、iOSの監視とロックへつなぐ
struct DevicePromiseLockSystem: PromiseLockSystem {
    private let center = DeviceActivityCenter()

    var monitored: [String] { center.activities.map(\.rawValue) }

    var reservedPlaces: Int {
        let limits = ScreenTimeSettings.loadFromAppGroup() ?? .default, locks = AppGroupScheduledLockSettingsStore().load()
        return max(limits.active.count, limits.draft.count) + max(locks.active.count, locks.draft.count)
    }

    func start(_ group: PromiseLockGroup) throws {
        guard let start = ScheduledLockTime(hhmm: group.startTime), let end = ScheduledLockTime(hhmm: group.endTime) else {
            throw PromiseLockProblem.failed
        }
        do {
            // 時間帯ロック（FR-25）と同じ毎日のくり返し。約束の日かどうかは、始まったときに拡張が一覧で確かめる
            try center.startMonitoring(DeviceActivityName(group.name),
                                       during: DeviceActivitySchedule(intervalStart: start.dateComponents, intervalEnd: end.dateComponents, repeats: true))
        } catch let error as DeviceActivityCenter.MonitoringError {
            switch error {
            case .excessiveActivities: throw PromiseLockProblem.overLimit
            case .unauthorized: throw PromiseLockProblem.unauthorized
            default: throw PromiseLockProblem.failed
            }
        }
    }

    func stop(_ names: [String]) { center.stopMonitoring(names.map { DeviceActivityName($0) }) }
    func shield(_ selection: FamilyActivitySelection, named name: String) { ManagedSettingsStore(named: .init(name)).shield(selection) }
    func unshield(_ name: String) { ManagedSettingsStore(named: .init(name)).clearAllSettings() }
}
