import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// `DeviceActivityMonitor`のサブクラス。OSからしきい値到達時に呼び出される
/// `eventDidReachThreshold`で、App Group経由の`FamilyActivitySelection`を読み取り
/// `ManagedSettingsStore`でシールドを適用する。Firebase非依存（`TimeManagerWidget`と同じ制約）で
/// メインアプリのFirestoreデータには直接アクセスしない（FR-22。2026-07-29新規）。
///
/// 2026-08-05：複数枠対応に伴い、枠ごとに専用の`DeviceActivityName`・名前付き
/// `ManagedSettingsStore`を使うよう全面改訂。発火した`activity`から対象の枠idを復元し、
/// その枠のストアのみを操作する（他の枠には一切影響しない）
final class DeviceActivityMonitorExtension: DeviceActivityMonitor {

    /// FR-22 Step5：しきい値到達時、発火した`activity`から対象の枠idを特定し、その枠専用の
    /// 名前付きManagedSettingsStoreでシールドを適用する
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard let offset = AppLockMonitoring.eventOffset(name: event.rawValue),
              let frameId = activity.frameId,
              let settings = ScreenTimeSettings.loadFromAppGroup(),
              let frame = settings.active.first(where: { $0.id == frameId })
        else { return }
        let now = Date()
        // アプリ本体が、当日の使い切った分を差し引いて登録し直せるように残す。対象外の曜日でも残す。
        // 今日から対象に加える変更は、アプリを開いたときに初めて反映されるため
        let store = AppLockMonitoringStore()
        store.setReached(AppLockMonitoring.reached(registration: store.registration(frameId), offset: offset, today: dayKey(now)), for: frameId)
        // 監視は毎日くり返す。アプリを開かないまま対象外の曜日になった日は、使い切ってもロックしない
        guard isActive(frame, at: now) else { return }
        applyShield(for: frame.restrictedSelection, storeName: .forFrame(frameId))
    }

    private func dayKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return scheduledLockDateKey(for: date, calendar: calendar)
    }

    private func isActive(_ frame: AppLockFrame, at date: Date) -> Bool {
        frame.activeWeekdays.contains(scheduledLockWeekday(for: date, calendar: .current))
    }

    /// FR-22 Step6：新しい日（0時）が始まったタイミングで、発火した`activity`に対応する枠の
    /// シールドを解除する。全枠が同じ「当日0時〜24時」のスケジュールで個別に監視登録されているため、
    /// 本メソッドは日をまたぐたびに枠の数だけ個別に呼ばれ、結果として全枠分のシールドが解除される。
    ///
    /// 2026-12-26修正：区間の途中で監視を登録すると、このメソッドは直ちに呼ばれる。今日すでに上限へ
    /// 達した枠と、許容時間が0分の枠はロックを保つ（以前は、アプリを開くだけでロックが外れていた）
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        if activity.rawValue.hasPrefix(PromiseLockGroup.namePrefix) {
            handlePromiseLockStart(name: activity.rawValue)
            return
        }
        if let scheduledFrameID = ScheduledLockFrame.id(from: activity) {
            handleScheduledLockStart(frameID: scheduledFrameID)
            return
        }
        guard let frameId = activity.frameId else { return }
        let store = AppLockMonitoringStore()
        // 0時よりわずかに早く呼ばれても、始まる日の日付と曜日で決める
        let day = Date().addingTimeInterval(PromiseLockPlan.startTolerance)
        if let frame = ScreenTimeSettings.loadFromAppGroup()?.active.first(where: { $0.id == frameId }),
           AppLockMonitoring.shouldLockAtStart(registration: store.registration(frameId), reached: store.reached(frameId), today: dayKey(day),
                                               isActiveDay: isActive(frame, at: day)) {
            applyShield(for: frame.restrictedSelection, storeName: .forFrame(frameId))
            return
        }
        removeShield(storeName: .forFrame(frameId))
    }

    /// FR-25：時間帯の終了時は、曜日にかかわらず発火元の名前付きStoreだけを解除する。
    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        if activity.rawValue.hasPrefix(PromiseLockGroup.namePrefix) {
            removeShield(storeName: ManagedSettingsStore.Name(activity.rawValue))
            return
        }
        guard let frameID = ScheduledLockFrame.id(from: activity) else { return }
        removeShield(
            storeName: ManagedSettingsStore.Name(
                ScheduledLockFrame.activityPrefix + frameID.uuidString
            )
        )
    }

    /// FR-31：監視は毎日くり返すので、始まった日が約束の日の一覧にあるときだけロックする
    private func handlePromiseLockStart(name: String) {
        let storeName = ManagedSettingsStore.Name(name)
        // 開始時刻よりわずかに早く呼ばれても、その日の回とみなす
        guard let selection = PromiseLockSettingsStore().load().shieldedSelection(named: name, at: Date().addingTimeInterval(PromiseLockPlan.startTolerance)) else {
            removeShield(storeName: storeName)
            return
        }
        applyShield(for: selection, storeName: storeName)
    }

    private func handleScheduledLockStart(frameID: UUID) {
        let storeName = ManagedSettingsStore.Name(
            ScheduledLockFrame.activityPrefix + frameID.uuidString
        )
        let settingsStore = AppGroupScheduledLockSettingsStore()
        guard let frame = settingsStore.load().active.first(where: { $0.id == frameID }),
              shouldShield(frame: frame, now: Date(), calendar: .current)
        else {
            removeShield(storeName: storeName)
            return
        }
        if frame.dateRange != nil {
            let activityCenter = DeviceActivityCenter()
            guard activityCenter.activities.contains(frame.activityName) else {
                removeShield(storeName: storeName)
                return
            }
            applyShield(for: frame.restrictedSelection, storeName: storeName)
            // A cancellation or the end callback can run during start handling.
            if !shouldShield(frame: frame, now: Date(), calendar: .current)
                || !activityCenter.activities.contains(frame.activityName)
                || !settingsStore.load().active.contains(where: { $0.id == frameID }) {
                removeShield(storeName: storeName)
            }
            return
        }
        applyShield(for: frame.restrictedSelection, storeName: storeName)
    }

    private func applyShield(for selection: FamilyActivitySelection, storeName: ManagedSettingsStore.Name) {
        ManagedSettingsStore(named: storeName).shield(selection)
    }

    private func removeShield(storeName: ManagedSettingsStore.Name) {
        ManagedSettingsStore(named: storeName).clearAllSettings()
    }
}
