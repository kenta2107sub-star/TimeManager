import Foundation
import UserNotifications
import WidgetKit

/// ウィジェットとLive Activityのボタンに共通の処理。どちらから押しても、もう一方の表示を古いまま残さない
/// （詳細設計13-7）。
enum WidgetRecordActions {
    /// - Returns: 記録を始めたら`true`。終わった日の回や、記録済みの回では何もしない
    static func start(ownerID: String?, scheduleId: String, dateKey: String, at now: Date) -> Bool {
        let interval = storedEntries().first { $0.scheduleId == scheduleId && $0.dateKey == dateKey }?.interval
        defer { reloadWidget() }
        guard WidgetScheduleEntry.canStart(dateKey: dateKey, interval: interval, now: now) else { return false }
        return WidgetRecordStore.shared.upsertStart(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now, replacingExisting: false)
    }

    static func stop(ownerID: String?, scheduleId: String, dateKey: String, at now: Date) async -> Bool {
        defer { reloadWidget() }
        guard WidgetRecordStore.shared.markStop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) else { return false }
        await cancelFollowUpNotifications(scheduleId: scheduleId, dateKey: dateKey)
        return true
    }

    /// 完了した回の「まだ完了していません」を取り消す（FR-08 Step3）
    static func cancelFollowUpNotifications(scheduleId: String, dateKey: String) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "\(scheduleId)_\(dateKey)_followUp"
        let identifiers = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    static func storedEntries() -> [WidgetScheduleEntry] {
        guard let data = UserDefaults(suiteName: WidgetSharedStorage.appGroupID)?.data(forKey: WidgetSharedStorage.todaySchedulesKey) else { return [] }
        return (try? JSONDecoder().decode([WidgetScheduleEntry].self, from: data)) ?? []
    }

    private static func reloadWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
    }
}
