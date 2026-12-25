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
        guard event == .budgetExceeded,
              let frameId = activity.frameId,
              let settings = ScreenTimeSettings.loadFromAppGroup(),
              let frame = settings.active.first(where: { $0.id == frameId })
        else { return }
        applyShield(for: frame.restrictedSelection, storeName: .forFrame(frameId))
    }

    /// FR-22 Step6：新しい日（0時）が始まったタイミングで、発火した`activity`に対応する枠の
    /// シールドを解除する。全枠が同じ「当日0時〜24時」のスケジュールで個別に監視登録されているため、
    /// 本メソッドは日をまたぐたびに枠の数だけ個別に呼ばれ、結果として全枠分のシールドが解除される
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        if let scheduledFrameID = ScheduledLockFrame.id(from: activity) {
            handleScheduledLockStart(frameID: scheduledFrameID)
            return
        }
        guard let frameId = activity.frameId else { return }
        removeShield(storeName: .forFrame(frameId))
    }

    /// FR-25：時間帯の終了時は、曜日にかかわらず発火元の名前付きStoreだけを解除する。
    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        guard let frameID = ScheduledLockFrame.id(from: activity) else { return }
        removeShield(
            storeName: ManagedSettingsStore.Name(
                ScheduledLockFrame.activityPrefix + frameID.uuidString
            )
        )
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
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty
            ? nil : .specific(selection.categoryTokens)
    }

    private func removeShield(storeName: ManagedSettingsStore.Name) {
        ManagedSettingsStore(named: storeName).clearAllSettings()
    }
}
