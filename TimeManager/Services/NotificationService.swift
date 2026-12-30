import Foundation
import CryptoKit
import UIKit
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
    /// アプリの外で押された、読む物を決めた約束の「開始」。予定が読めるまで持っておく（FR-30）
    @MainActor @Published private(set) var pendingStart: StartRequest?
    @MainActor private var pendingStartAt = Date.distantPast
    /// 古い頼みで、後から急にカメラを出さない
    private static let startRequestLifetime: TimeInterval = 120

    private override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories(Self.categories)
    }

    /// 約束の時間の通知のボタン。アプリは開かず、押した時刻を端末に保存する（詳細設計14-2）
    static let categories: Set<UNNotificationCategory> = [
        UNNotificationCategory(identifier: WidgetRecordActions.Notice.startCategory,
                               actions: [UNNotificationAction(identifier: WidgetRecordActions.Notice.startAction, title: "開始")],
                               intentIdentifiers: []),
        UNNotificationCategory(identifier: WidgetRecordActions.Notice.scanCategory,
                               actions: [UNNotificationAction(identifier: WidgetRecordActions.Notice.scanAction, title: "開始（カメラを開く）",
                                                              options: [.foreground])],
                               intentIdentifiers: []),
        UNNotificationCategory(identifier: WidgetRecordActions.Notice.stopCategory,
                               actions: [UNNotificationAction(identifier: WidgetRecordActions.Notice.stopAction, title: "ストップ")],
                               intentIdentifiers: [])
    ]

    private let center = UNUserNotificationCenter.current()

    /// iOSはアプリ全体で保留中のローカル通知を最大64件までしか登録できないため、
    /// requirements.md記載の60日ではなく7日先までとした（2026-07-22ユーザー承認。FR-19共通ルール#7参照）
    private static let horizonDays = 7
    /// 催促は件数が多いため、今日と明日の分だけを予約する（FR-29・詳細設計15-3）
    private static let nagDays = 1
    private static let pendingLimit = 64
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
                   old.content.title == request.content.title,
                   old.content.body == request.content.body,
                   old.content.categoryIdentifier == request.content.categoryIdentifier { continue }
                try? await center.add(request)
            }
        }
    }

    @MainActor
    func cancelRefresh() { refreshTask?.cancel() }

    @MainActor
    func resetSchedules() {
        clearPendingTap()
        clearStartRequest()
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
        // 予約の枠は、今日と明日の通知、今日と明日の催促、3日目以降の通知の順に使う（詳細設計15-3）
        var near: [UNNotificationRequest] = []
        var nags: [UNNotificationRequest] = []
        var later: [UNNotificationRequest] = []
        for offset in -1..<horizonDays {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let dateKey = date.dateKey
            var requests: [UNNotificationRequest] = []
            defer { if offset <= nagDays { near += requests } else { later += requests } }
            for schedule in schedules(date) {
                let status = records.first { $0.scheduleId == schedule.id && $0.date == dateKey }?.status ?? .notStarted
                let isCompletedForDate = status == .done
                let userInfo = [WidgetRecordActions.Notice.scheduleIDKey: schedule.id, WidgetRecordActions.Notice.dateKeyKey: dateKey]
                // 開始のボタンは、約束の時間で、まだ開始していない回にだけ付ける
                let needsCode = schedule.promiseSupport.code != nil
                let startCategory = schedule.isProtectedTime && status == .notStarted
                    ? (needsCode ? WidgetRecordActions.Notice.scanCategory : WidgetRecordActions.Notice.startCategory) : ""
                guard let interval = ScheduleTiming.interval(startDate: date, startTime: schedule.startTime, endTime: schedule.endTime, calendar: calendar) else { continue }
                let startDate = interval.start

                if let request = Self.makeRequest(now: now,
                    id: "\(schedule.id)_\(dateKey)_reminder",
                    fireDate: startDate,
                    title: schedule.title,
                    body: "開始の時間です",
                    category: startCategory,
                    userInfo: userInfo,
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
                            title: schedule.title,
                            body: "\(minutesBefore)分後に始まります",
                            category: startCategory,
                            userInfo: userInfo,
                            interruptionLevel: .active,
                            ownerTag: ownerTag
                        ) {
                            requests.append(request)
                        }
                    }
                }

                if offset <= nagDays, status == .notStarted, let nag = schedule.promiseSupport.nag {
                    for (index, nagDate) in nag.dates(in: interval).enumerated() {
                        let n = index + 1
                        if let request = Self.makeRequest(now: now,
                            id: "\(schedule.id)_\(dateKey)_nag\(n)",
                            fireDate: nagDate,
                            title: schedule.title,
                            body: "まだ始めていません（\(n)回目）",
                            category: startCategory,
                            userInfo: userInfo,
                            interruptionLevel: .timeSensitive,
                            ownerTag: ownerTag
                        ) {
                            nags.append(request)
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
                            title: schedule.title,
                            body: WidgetRecordActions.Notice.followUpBody(number: n, isRunning: status == .inProgress),
                            category: status == .inProgress ? WidgetRecordActions.Notice.stopCategory : "",
                            userInfo: userInfo,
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
        func sorted(_ requests: [UNNotificationRequest]) -> [UNNotificationRequest] {
            requests.sorted { (fireTime($0), $0.identifier) < (fireTime($1), $1.identifier) }
        }
        return sorted(Array((sorted(near) + sorted(nags) + sorted(later)).prefix(pendingLimit)))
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
        title: String,
        body: String,
        category: String,
        userInfo: [String: String],
        interruptionLevel: UNNotificationInterruptionLevel,
        ownerTag: String?
    ) -> UNNotificationRequest? {
        guard fireDate > now else { return nil }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.userInfo = userInfo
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
    func receiveStart(_ request: StartRequest) {
        pendingStartAt = Date()
        pendingStart = request
    }

    /// 期限の切れていない頼み。切れていれば捨てる
    @MainActor
    func currentStartRequest(now: Date = Date()) -> StartRequest? {
        guard let pendingStart else { return nil }
        guard now.timeIntervalSince(pendingStartAt) < Self.startRequestLifetime else { clearStartRequest(); return nil }
        return pendingStart
    }

    @MainActor
    func clearStartRequest() { pendingStart = nil }

    @MainActor
    func consumePendingTap() -> Bool {
        guard let ownerID = pendingTapOwnerID else { return false }
        clearPendingTap()
        return ownerID == FirestoreService.shared.activeRecordOwnerID
    }

    /// 通知のボタンを記録する。アプリが終了していてサインインの確認が済んでいない間も使えるよう、
    /// 所有者は端末に保存した控えと照らす。サーバーへは次の起動・復帰で送る（ウィジェットのボタンと同じ）
    @MainActor
    private static func record(action: String, request: UNNotificationRequest, at now: Date) async {
        let ownerID = WidgetRecordStore.shared.activeOwnerID
        guard let ownerID, belongs(request, to: ownerID),
              let scheduleId = request.content.userInfo[WidgetRecordActions.Notice.scheduleIDKey] as? String,
              let dateKey = request.content.userInfo[WidgetRecordActions.Notice.dateKeyKey] as? String else { return }
        switch action {
        case WidgetRecordActions.Notice.startAction:
            guard WidgetRecordActions.start(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) else { return }
            await WidgetRecordActions.markFollowUpNotificationsRunning(scheduleId: scheduleId, dateKey: dateKey)
            await LiveActivityRecordUpdater.applyStart(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        case WidgetRecordActions.Notice.stopAction:
            guard await WidgetRecordActions.stop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) else { return }
            await LiveActivityRecordUpdater.applyStop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        default:
            return
        }
        // アプリを開いたまま押したときは、次の復帰を待たずに画面へ反映する
        if UIApplication.shared.applicationState == .active { ForegroundRefresh.shared.request() }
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
            if response.actionIdentifier == WidgetRecordActions.Notice.scanAction {
                // サインインの確認が済んでいない起動直後にも届くので、所有者は端末の控えと照らす
                guard Self.belongs(request, to: WidgetRecordStore.shared.activeOwnerID),
                      let scheduleId = request.content.userInfo[WidgetRecordActions.Notice.scheduleIDKey] as? String,
                      let dateKey = request.content.userInfo[WidgetRecordActions.Notice.dateKeyKey] as? String else { return }
                receiveStart(StartRequest(scheduleId: scheduleId, dateKey: dateKey))
                return
            }
            if response.actionIdentifier != UNNotificationDefaultActionIdentifier {
                await Self.record(action: response.actionIdentifier, request: request, at: Date())
                return
            }
            guard let ownerID = FirestoreService.shared.notificationOwnerID, Self.belongs(request, to: ownerID) else { return }
            pendingTapOwnerID = ownerID
            pendingTapIdentifier = request.identifier
        }
    }
}
