import Foundation
import CryptoKit
import UserNotifications

/// FR-06（リマインド）・FR-07（事前通知）・FR-08（フォローアップ）・FR-19共通ルール#7を担当する。
/// 通知タップ時にホーム画面（SCR-03）へ遷移させるため`UNUserNotificationCenterDelegate`を実装する
/// （2026-08-12改訂：以前はスケジュール編集画面まで遷移していたが、ユーザー要望によりホーム画面表示のみに変更）。
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    /// 通知タップが届いたことを`MainTabView`に伝える（2026-08-12：ホーム画面への切替のみに
    /// 使うため、識別子の値自体はもう解決しない。非nilになったことだけが合図）
    @MainActor @Published private(set) var pendingTapIdentifier: String?
    @MainActor private var pendingTapOwnerID: String?

    private override init() {
        super.init()
        center.delegate = self
    }

    private let center = UNUserNotificationCenter.current()

    /// iOSはアプリ全体で保留中のローカル通知を最大64件までしか登録できないため、
    /// requirements.md記載の60日ではなく7日先までとした（2026-07-22ユーザー承認。FR-19共通ルール#7参照）
    private static let horizonDays = 7
    private static let ownerTagKey = "scheduleNotificationOwner"

    var authorizationStatus: UNAuthorizationStatus {
        get async {
            await center.notificationSettings().authorizationStatus
        }
    }

    /// FR-06 Step8：初回スケジュール登録時に許可を求める。
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else {
            return Self.isAuthorized(settings.authorizationStatus)
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        NotificationCenter.default.post(name: .timeManagerNotificationPermissionAsked, object: nil)
        return granted
    }

    // FR-27/28: 同じ発生回を表示・通知に使う。途中で更新が届けば、最後の状態を優先する。
    @MainActor private var refreshTask: Task<Void, Never>?

    @MainActor
    func refreshSchedules() {
        let store = FirestoreService.shared
        // 端末の控えだけがそろった段階では追加だけを行う。控えが古くても既存の予約を消さないため
        let removesStale = store.scheduleNotificationsReady
        guard let owner = store.activeRecordOwnerID, removesStale || store.dataReadiness >= .local else { return }
        let previous = refreshTask
        previous?.cancel()
        refreshTask = Task {
            await previous?.value
            guard !Task.isCancelled, store.activeRecordOwnerID == owner else { return }
            let pending = await center.pendingNotificationRequests()
            let desired = Self.requests(now: Date(), records: store.recordsIncludingUnsent, ownerID: owner) { store.schedules(on: $0) }
            if !desired.isEmpty { await requestAuthorizationIfNeeded() }
            let authorized = Self.isAuthorized(await authorizationStatus)
            guard !Task.isCancelled, store.activeRecordOwnerID == owner else { return }
            let ids = Set(desired.map(\.identifier))
            if removesStale {
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { !ids.contains($0) })
            }
            guard authorized else { return }
            for request in desired {
                guard !Task.isCancelled, store.activeRecordOwnerID == owner else { return }
                if let old = pending.first(where: { $0.identifier == request.identifier }),
                   Self.belongs(old, to: owner),
                   let trigger = old.trigger as? UNCalendarNotificationTrigger,
                   trigger.dateComponents == (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents,
                   old.content.body == request.content.body { continue }
                try? await center.add(request)
            }
        }
    }

    @MainActor
    func cancelRefresh() { refreshTask?.cancel() }

    @MainActor
    func resetSchedules() {
        clearPendingTap()
        let previous = refreshTask
        previous?.cancel()
        refreshTask = Task {
            await previous?.value
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
        }
    }

    static func requests(
        now: Date, records: [Record], ownerID: String? = nil, schedules: (Date) -> [Schedule]
    ) -> [UNNotificationRequest] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let ownerTag = ownerID.map(Self.ownerTag)
        var requests: [UNNotificationRequest] = []
        for offset in -1..<horizonDays {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let dateKey = date.dateKey
            for schedule in schedules(date) {
                let isCompletedForDate = records.contains {
                    $0.scheduleId == schedule.id && $0.date == dateKey && $0.status == .done
                }
                guard let interval = ScheduleTiming.interval(startDate: date, startTime: schedule.startTime, endTime: schedule.endTime, calendar: calendar) else { continue }
                let startDate = interval.start

                if let request = Self.makeRequest(now: now,
                    id: "\(schedule.id)_\(dateKey)_reminder",
                    fireDate: startDate,
                    body: "\(schedule.title)の時間です",
                    interruptionLevel: .timeSensitive,
                    ownerTag: ownerTag
                ) {
                    requests.append(request)
                }

                if schedule.isProtectedTime, !schedule.preNotifyMinutesList.isEmpty {
                    for (index, minutesBefore) in schedule.preNotifyMinutesList.enumerated() {
                        let n = index + 1
                        let preNotifyDate = startDate.addingTimeInterval(-Double(minutesBefore) * 60)
                        if let request = Self.makeRequest(now: now,
                            id: "\(schedule.id)_\(dateKey)_preNotify\(n)",
                            fireDate: preNotifyDate,
                            body: "まもなく\(schedule.title)の時間です（\(minutesBefore)分前）",
                            interruptionLevel: .active,
                            ownerTag: ownerTag
                        ) {
                            requests.append(request)
                        }
                    }
                }

                if schedule.isProtectedTime, !schedule.followUpMinutesList.isEmpty, !isCompletedForDate {
                    for (index, minutesAfter) in schedule.followUpMinutesList.enumerated() {
                        let n = index + 1
                        let followUpDate = interval.end.addingTimeInterval(Double(minutesAfter) * 60)
                        if let request = Self.makeRequest(now: now,
                            id: "\(schedule.id)_\(dateKey)_followUp\(n)",
                            fireDate: followUpDate,
                            body: "\(schedule.title)はまだ完了していません（\(n)回目のお知らせ）",
                            interruptionLevel: .timeSensitive,
                            ownerTag: ownerTag
                        ) {
                            requests.append(request)
                        }
                    }
                }
            }
        }
        func fireTime(_ request: UNNotificationRequest) -> Date {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return .distantFuture }
            return calendar.date(from: trigger.dateComponents) ?? .distantFuture
        }
        return Array(requests.sorted {
            (fireTime($0), $0.identifier) < (fireTime($1), $1.identifier)
        }.prefix(64))
    }

    /// FR-08 Step3・FR-09 Step5：statusがdoneになった際、当日分の未発火followUp通知をキャンセルする
    func cancelFollowUpNotifications(scheduleId: String, date: String) async {
        await WidgetRecordActions.cancelFollowUpNotifications(scheduleId: scheduleId, dateKey: date)
    }

    private static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    private static func ownerTag(_ ownerID: String) -> String {
        Data(SHA256.hash(data: Data(ownerID.utf8))).base64EncodedString()
    }

    static func belongs(_ request: UNNotificationRequest, to ownerID: String?) -> Bool {
        guard let ownerID, let tag = request.content.userInfo[ownerTagKey] as? String else { return false }
        return tag == ownerTag(ownerID)
    }

    /// 現在時刻より過去になる場合は登録しない（当日の開始時刻を既に過ぎている場合等）
    private static func makeRequest(
        now: Date,
        id: String,
        fireDate: Date,
        body: String,
        interruptionLevel: UNNotificationInterruptionLevel,
        ownerTag: String?
    ) -> UNNotificationRequest? {
        guard fireDate > now else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "TimeManager"
        content.body = body
        content.sound = .default
        content.interruptionLevel = interruptionLevel
        if let ownerTag { content.userInfo[ownerTagKey] = ownerTag }

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }


    @MainActor
    private func clearPendingTap() {
        pendingTapOwnerID = nil
        pendingTapIdentifier = nil
    }

    @MainActor
    func consumePendingTap() -> Bool {
        guard let ownerID = pendingTapOwnerID else { return false }
        clearPendingTap()
        return ownerID == FirestoreService.shared.activeRecordOwnerID
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// アプリがフォアグラウンドにいても通知バナー・サウンドを表示する
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in
            let ownerID = FirestoreService.shared.notificationOwnerID
            completionHandler(Self.belongs(notification.request, to: ownerID) ? [.banner, .sound, .badge] : [])
        }
    }

    /// 本人の通知タップを保持し、`MainTabView`でホームへ遷移させる。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            defer { completionHandler() }
            let request = response.notification.request
            guard let ownerID = FirestoreService.shared.notificationOwnerID, Self.belongs(request, to: ownerID) else { return }
            pendingTapOwnerID = ownerID
            pendingTapIdentifier = request.identifier
        }
    }
}
