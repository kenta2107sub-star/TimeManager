import Foundation
import UserNotifications

/// FR-06（リマインド）・FR-07（事前通知）・FR-08（フォローアップ）・FR-19共通ルール#7を担当する。
/// 通知タップ時にホーム画面（SCR-03）へ遷移させるため`UNUserNotificationCenterDelegate`を実装する
/// （2026-08-12改訂：以前はスケジュール編集画面まで遷移していたが、ユーザー要望によりホーム画面表示のみに変更）。
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    /// 通知タップが届いたことを`MainTabView`に伝える（2026-08-12：ホーム画面への切替のみに
    /// 使うため、識別子の値自体はもう解決しない。非nilになったことだけが合図）
    @Published var pendingTapIdentifier: String?

    private override init() {
        super.init()
        center.delegate = self
    }

    private let center = UNUserNotificationCenter.current()

    /// iOSはアプリ全体で保留中のローカル通知を最大64件までしか登録できないため、
    /// requirements.md記載の60日ではなく7日先までとした（2026-07-22ユーザー承認。FR-19共通ルール#7参照）
    private let horizonDays = 7

    var authorizationStatus: UNAuthorizationStatus {
        get async {
            await center.notificationSettings().authorizationStatus
        }
    }

    /// FR-06 Step8：初回スケジュール登録時に許可を求める。`rescheduleNotifications`の先頭からも呼ばれる
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else {
            return Self.isAuthorized(settings.authorizationStatus)
        }
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// FR-19共通ルール#7。呼び出し契機：①FR-03新規登録直後、②FR-04編集・削除直後、③アプリのフォアグラウンド復帰時。
    /// 対象スケジュールの既存通知をすべて削除してから、7日先までを`scheduleExceptions`を反映して再登録する。
    /// - Parameter scope: FR-04の「この回のみ」「今後すべて」。現状は毎回7日分を全再計算するため区別せず受け取るのみ
    func rescheduleNotifications(for schedule: Schedule, scope: EditScope? = nil) async {
        await requestAuthorizationIfNeeded()

        let existing = await center.pendingNotificationRequests()
        let prefix = "\(schedule.id)_"
        center.removePendingNotificationRequests(withIdentifiers: existing.map(\.identifier).filter { $0.hasPrefix(prefix) })

        guard Self.isAuthorized(await authorizationStatus) else { return }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let exceptions = FirestoreService.shared.scheduleExceptions.filter { $0.originalScheduleId == schedule.id }

        var requests: [UNNotificationRequest] = []

        for offset in 0..<horizonDays {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let dateKey = date.dateKey

            let matchesRecurrence: Bool
            switch schedule.repeatType {
            case .daily:
                matchesRecurrence = true
            case .weekly:
                matchesRecurrence = schedule.repeatDays.contains(date.weekday)
            case .once:
                matchesRecurrence = schedule.date == dateKey
            }
            guard matchesRecurrence else { continue }

            let exception = exceptions.first { $0.date == dateKey }
            if exception?.overrideFields["isDeleted"] == "true" {
                continue
            }

            let startTimeString = exception?.overrideFields["startTime"] ?? schedule.startTime
            let endTimeString = exception?.overrideFields["endTime"] ?? schedule.endTime
            let title = exception?.overrideFields["title"] ?? schedule.title
            let isProtectedTime = exception?.overrideFields["isProtectedTime"].map { $0 == "true" } ?? schedule.isProtectedTime
            let preNotifyMinutesList = exception?.overrideFields["preNotifyMinutesList"].map { raw in
                raw.split(separator: ",").compactMap { Int($0) }
            } ?? schedule.preNotifyMinutesList
            let followUpMinutesList = exception?.overrideFields["followUpMinutesList"].map { raw in
                raw.split(separator: ",").compactMap { Int($0) }
            } ?? schedule.followUpMinutesList

            // FR-08異常系「既に完了済みの場合、以降の予定済み通知は自動的にキャンセルされ送信されない」
            // （2026-07-30バグ修正）：この関数はフォアグラウンド復帰のたびに全日程を無条件で再構築するため、
            // stopRecordが一度キャンセルした当日分のfollowUp通知が次回フォアグラウンド復帰時に復活していた。
            // 対象日のrecordが既にdoneならfollowUpを再登録しない
            let isCompletedForDate = FirestoreService.shared.records.contains {
                $0.scheduleId == schedule.id && $0.date == dateKey && $0.status == .done
            }

            guard let startDate = Self.combine(date: date, timeString: startTimeString, calendar: calendar) else { continue }

            if let request = Self.makeRequest(
                id: "\(schedule.id)_\(dateKey)_reminder",
                fireDate: startDate,
                body: "\(title)の時間です",
                interruptionLevel: .timeSensitive
            ) {
                requests.append(request)
            }

            if isProtectedTime, !preNotifyMinutesList.isEmpty {
                for (index, minutesBefore) in preNotifyMinutesList.enumerated() {
                    let n = index + 1
                    let preNotifyDate = startDate.addingTimeInterval(-Double(minutesBefore) * 60)
                    if let request = Self.makeRequest(
                        id: "\(schedule.id)_\(dateKey)_preNotify\(n)",
                        fireDate: preNotifyDate,
                        body: "まもなく\(title)の時間です（\(minutesBefore)分前）",
                        interruptionLevel: .active
                    ) {
                        requests.append(request)
                    }
                }
            }

            if isProtectedTime, !followUpMinutesList.isEmpty, !isCompletedForDate,
               let endDate = Self.combine(date: date, timeString: endTimeString, calendar: calendar) {
                for (index, minutesAfter) in followUpMinutesList.enumerated() {
                    let n = index + 1
                    let followUpDate = endDate.addingTimeInterval(Double(minutesAfter) * 60)
                    if let request = Self.makeRequest(
                        id: "\(schedule.id)_\(dateKey)_followUp\(n)",
                        fireDate: followUpDate,
                        body: "\(title)はまだ完了していません（\(n)回目のお知らせ）",
                        interruptionLevel: .timeSensitive
                    ) {
                        requests.append(request)
                    }
                }
            }
        }

        for request in requests {
            try? await center.add(request)
        }
    }

    /// FR-04「今後すべて」削除時：再登録は行わずスケジュール全体の保留通知を取り消す
    func cancelAllNotifications(scheduleId: String) async {
        let pending = await center.pendingNotificationRequests()
        let prefix = "\(scheduleId)_"
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
    }

    /// FR-08 Step3・FR-09 Step5：statusがdoneになった際、当日分の未発火followUp通知をキャンセルする
    func cancelFollowUpNotifications(scheduleId: String, date: String) async {
        let pending = await center.pendingNotificationRequests()
        let prefix = "\(scheduleId)_\(date)_followUp"
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
    }

    private static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    private static func combine(date: Date, timeString: String, calendar: Calendar) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }

    /// 現在時刻より過去になる場合は登録しない（当日の開始時刻を既に過ぎている場合等）
    private static func makeRequest(
        id: String,
        fireDate: Date,
        body: String,
        interruptionLevel: UNNotificationInterruptionLevel
    ) -> UNNotificationRequest? {
        guard fireDate > Date() else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "TimeManager"
        content.body = body
        content.sound = .default
        content.interruptionLevel = interruptionLevel

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }


    // MARK: - UNUserNotificationCenterDelegate

    /// アプリがフォアグラウンドにいても通知バナー・サウンドを表示する
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    /// 通知タップ時：識別子を保持し、`MainTabView`が購読してSCR-08へ遷移させる
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        pendingTapIdentifier = response.notification.request.identifier
        completionHandler()
    }
}
