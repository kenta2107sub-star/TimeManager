import Foundation
import UserNotifications
import WidgetKit

/// ウィジェットとLive Activityのボタンに共通の処理。どちらから押しても、もう一方の表示を古いまま残さない
/// （詳細設計13-7）。
enum WidgetRecordActions {
    /// 通知のボタン（詳細設計14-2）。ウィジェットの拡張からも使うため、ここに置く
    enum Notice {
        static let startCategory = "schedule.start"
        static let stopCategory = "schedule.stop"
        /// 読む物を決めた約束。ボタンでアプリを開き、カメラを出す（FR-30）
        static let scanCategory = "schedule.scan"
        static let startAction = "schedule.start.action"
        static let stopAction = "schedule.stop.action"
        static let scanAction = "schedule.scan.action"
        static let scheduleIDKey = "scheduleId"
        static let dateKeyKey = "dateKey"

        static func followUpBody(number: Int, isRunning: Bool) -> String {
            isRunning ? "まだストップしていません（\(number)回目）" : "まだ記録がありません（\(number)回目）"
        }
    }

    /// 開始した回の催促を止め、終了後の通知を「ストップ」のボタン付きに置き換える。アプリを開かずに開始した場合のため
    static func markFollowUpNotificationsRunning(scheduleId: String, dateKey: String) async {
        await removeDeliveredNotifications(scheduleId: scheduleId, dateKey: dateKey)
        await cancelNotifications(prefix: "\(scheduleId)_\(dateKey)_nag")
        let center = UNUserNotificationCenter.current()
        let prefix = "\(scheduleId)_\(dateKey)_followUp"
        for request in await center.pendingNotificationRequests() where request.identifier.hasPrefix(prefix) {
            guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
                  let number = Int(request.identifier.dropFirst(prefix.count)) else { continue }
            content.categoryIdentifier = Notice.stopCategory
            content.body = Notice.followUpBody(number: number, isRunning: true)
            try? await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: request.trigger))
        }
    }

    /// - Returns: 記録を始めたら`true`。終わった日の回や、記録済みの回では何もしない
    static func start(ownerID: String?, scheduleId: String, dateKey: String, at now: Date) -> Bool {
        let entry = storedEntries().first { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
        defer { reloadWidget() }
        guard WidgetScheduleEntry.canStart(entry, dateKey: dateKey, now: now) else { return false }
        return WidgetRecordStore.shared.upsertStart(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now, replacingExisting: false)
    }

    static func stop(ownerID: String?, scheduleId: String, dateKey: String, at now: Date) async -> Bool {
        defer { reloadWidget() }
        guard WidgetRecordStore.shared.markStop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) else { return false }
        await cancelFollowUpNotifications(scheduleId: scheduleId, dateKey: dateKey)
        await removeDeliveredNotifications(scheduleId: scheduleId, dateKey: dateKey)
        return true
    }

    /// 開始・終了した回の、届いたまま残っている通知を消す。古いボタンを押させない
    static func removeDeliveredNotifications(scheduleId: String, dateKey: String) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "\(scheduleId)_\(dateKey)_"
        let identifiers = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    /// 完了した回の「まだ完了していません」を取り消す（FR-08 Step3）
    static func cancelFollowUpNotifications(scheduleId: String, dateKey: String) async {
        await cancelNotifications(prefix: "\(scheduleId)_\(dateKey)_followUp")
    }

    private static func cancelNotifications(prefix: String) async {
        let center = UNUserNotificationCenter.current()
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
