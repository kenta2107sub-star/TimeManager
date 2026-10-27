import Foundation
import Combine

/// FR-04一覧取得・FR-09実施記録・FR-14ストリーク計算。
@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var todaySchedules: [Schedule] = []
    @Published private(set) var todayStatuses: [String: RecordStatus] = [:]
    @Published private(set) var isOffline: Bool = false
    /// ERR-13：通知許可が`.denied`の場合にtrue（FR-19共通ルール#6）
    @Published private(set) var notificationPermissionDenied: Bool = false
    /// 今日の「約束の時間」がすべて完了になった瞬間（今回初めてになった時）に増える値。
    /// Viewはこれが変わるたびに、挿絵の中の3D花に一瞬だけの変化（全達成の演出）を再生する
    /// （2026-07-24の3D拡張・5回目。単調増加のカウンタにすることで、`Bool`と違い
    /// 「Viewが表示し終えたらfalseに戻す」ようなリセット処理が要らない）
    @Published private(set) var achievementFlourishToken = 0

    let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()
    private var wasAllProtectedDone = false

    init(firestoreService: FirestoreService = .shared, checkNotificationPermission: Bool = true) {
        self.firestoreService = firestoreService
        firestoreService.$schedules
            .combineLatest(firestoreService.$records)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] schedules, records in
                self?.reload(schedules: schedules, records: records)
            }
            .store(in: &cancellables)

        firestoreService.$loadError
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        firestoreService.$isOffline
            .receive(on: DispatchQueue.main)
            .assign(to: &$isOffline)

        if checkNotificationPermission {
        Task { [weak self] in
            let status = await NotificationService.shared.authorizationStatus
            self?.notificationPermissionDenied = (status == .denied)
        }
        }
        firestoreService.$privateEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var todayPrivateEvents: [PrivateEvent] { firestoreService.privateEvents(on: Date()) }
    var nextPrivateEvents: [PrivateEvent] { Array(firestoreService.upcomingPrivateEvents(after: Date()).prefix(1)) }
    var loadError: Bool { firestoreService.loadError }
    func retryLoading() { firestoreService.retryListening() }

    func category(for schedule: Schedule) -> Category? {
        firestoreService.categories.first { $0.id == schedule.categoryId }
    }

    func status(for schedule: Schedule) -> RecordStatus {
        todayStatuses[schedule.id] ?? .notStarted
    }

    /// 今日の「約束の時間」の達成率（%）。約束の時間が1件もない日は`nil`（見出しの円相リングで使用。
    /// 済マークは約束の時間にしか付けられないため、分母は約束の時間の件数のみとする。2026-07-22追加）
    var protectedTodayRate: Int? {
        guard protectedTotalCount > 0 else { return nil }
        return Int((Double(protectedDoneCount) / Double(protectedTotalCount) * 100).rounded())
    }

    /// 見出しの分数表示（例：2/3）・挿絵の花の数に使う、今日の「約束の時間」の達成件数（2026-07-22追加）
    var protectedDoneCount: Int {
        todaySchedules.filter { $0.isProtectedTime && status(for: $0) == .done }.count
    }

    /// 今日の「約束の時間」の総数（2026-07-22追加）
    var protectedTotalCount: Int {
        todaySchedules.filter { $0.isProtectedTime }.count
    }

    /// 済マークを押した直後にアプリをバックグラウンドに回すと、Firestoreへの書き込みと
    /// フォローアップ通知の取り消しがOSに中断され、完了済みなのにフォローアップ通知が届く
    /// 不具合があった（2026-07-24発見）。`BackgroundTaskRunner`でOSに完了までの猶予をもらい、
    /// この非同期処理を確実に完了させる（2026-07-29：開始・終了2段階記録の4操作に対応）
    /// 2026-08-12改訂：Firestore書き込み後、対応するLive Activity（FR-13。「約束の時間」のみ）が
    /// あれば即座に同期する。以前はここから`LiveActivityService`を一切呼んでおらず、次回の
    /// フォアグラウンド復帰（`RootView.onForegroundActive()`のreconcile）まで反映されなかった。
    /// 特に完了済みの実績を「記録し直す」操作（`onStart`をそのまま再利用）で、この同期が無いと
    /// Live Activityが完了表示のまま取り残される不具合があった（ユーザー報告により発覚）。
    ///
    /// ⚠️ 2026-08-12・2回目のバグ修正：アプリ側（本メソッド）でスタートした記録をLive Activity
    /// 自身のストップボタンで止めても、Firestoreに反映されない不具合が発覚した。原因は
    /// `StopLiveActivityRecordIntent`が`WidgetRecordStore.markStop(...)`経由でFirestoreへの
    /// 反映をキューイングする設計だが、`markStop`は「対応する`upsertStart`済みの一時保存がある
    /// 場合のみ」動作する仕様のため（`WidgetRecordStore`参照）、アプリ側から直接Firestoreへ書き
    /// 込むだけの本メソッドでは一時保存が作られず、Live Activity側のストップが常に空振りしていた。
    /// `startRecord`で`WidgetRecordStore.upsertStart`も呼び、`stopRecord`/`cancelRecord`では
    /// アプリ側で完結したことを示すため同じキーを消去するよう修正した
    func startRecord(for schedule: Schedule) {
        BackgroundTaskRunner.run(name: "startRecord") { [firestoreService] in
            let now = Date()
            WidgetRecordStore.upsertStart(scheduleId: schedule.id, dateKey: now.dateKey, at: now)
            try? await firestoreService.startRecord(scheduleId: schedule.id, date: now.dateKey)
            await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
        }
    }

    func stopRecord(for schedule: Schedule) {
        BackgroundTaskRunner.run(name: "stopRecord") { [firestoreService] in
            let dateKey = Date().dateKey
            try? await firestoreService.stopRecord(scheduleId: schedule.id, date: dateKey)
            WidgetRecordStore.remove(scheduleId: schedule.id, dateKey: dateKey)
            await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
        }
    }

    func cancelRecord(for schedule: Schedule) {
        BackgroundTaskRunner.run(name: "cancelRecord") { [firestoreService] in
            let dateKey = Date().dateKey
            try? await firestoreService.cancelRecord(scheduleId: schedule.id, date: dateKey)
            WidgetRecordStore.remove(scheduleId: schedule.id, dateKey: dateKey)
            await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
        }
    }

    /// RecordDetailPanel（HomeView）がストップウォッチ表示に使う、今日のactualStartAt
    func actualStartAt(for schedule: Schedule) -> Date? {
        firestoreService.record(scheduleId: schedule.id, date: Date().dateKey)?.actualStartAt
    }

    /// RecordDetailPanelが実際の終了時刻表示に使う
    func actualEndAt(for schedule: Schedule) -> Date? {
        firestoreService.record(scheduleId: schedule.id, date: Date().dateKey)?.actualEndAt
    }

    /// 予定の終了時刻（Date）。ストップウォッチの色替え判定にViewが使う
    func scheduledEndDate(for schedule: Schedule) -> Date? {
        Self.combine(date: Date(), timeString: schedule.endTime, calendar: .current)
    }

    /// 完了済みの行に表示する遅れ時間の文言。「遅れなし」または「N分の遅れ」（2026-07-29：
    /// 旧DelayBadge「早め！」表記を廃止しFR-09 Step5の文言に統一）。未完了・過去データ
    /// （actualStartAt/actualEndAtを持たない旧completedAt方式の記録）の場合はnil
    func delayText(for schedule: Schedule) -> String? {
        guard let record = firestoreService.record(scheduleId: schedule.id, date: Date().dateKey),
              let minutes = record.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime)
        else { return nil }
        return minutes > 0 ? "\(minutes)分の遅れ" : "遅れなし"
    }

    private static func combine(date: Date, timeString: String, calendar: Calendar) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }

    private func reload(schedules: [Schedule], records: [Record]) {
        let today = Date()
        let todayKey = today.dateKey
        todaySchedules = firestoreService.schedules(on: today)
        var statuses: [String: RecordStatus] = [:]
        for schedule in todaySchedules {
            statuses[schedule.id] = records.first { $0.scheduleId == schedule.id && $0.date == todayKey }?.status ?? .notStarted
        }
        todayStatuses = statuses

        // 「約束の時間」がすべて完了になった瞬間（今回初めてtrueになった時）だけ演出する
        let protectedSchedules = todaySchedules.filter { $0.isProtectedTime }
        let isAllProtectedDone = !protectedSchedules.isEmpty
            && protectedSchedules.allSatisfy { statuses[$0.id] == .done }
        if isAllProtectedDone && !wasAllProtectedDone {
            achievementFlourishToken += 1
        }
        wasAllProtectedDone = isAllProtectedDone
    }
}
