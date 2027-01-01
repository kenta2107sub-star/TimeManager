import Combine
import Foundation

/// `ForegroundRefresh`を実際のサービスへつなぐ。
extension ForegroundRefresh {
    static let shared: ForegroundRefresh = {
        let store = FirestoreService.shared
        let refresh = ForegroundRefresh(actions: Actions(
            ownerID: { store.activeRecordOwnerID },
            readiness: { store.dataReadiness },
            dayMayHaveChanged: { NotificationCenter.default.post(name: .timeManagerDayMayHaveChanged, object: nil) },
            // FR-20拡張：ウィジェット・Live Activityで記録した未同期分をFirestoreへ反映する
            reconcileWidgetRecords: { await WidgetRecordSyncService.reconcilePendingRecords() },
            dataRefreshed: {
                // FR-23：日付が変わっていれば、遅れ時間の計算方法の下書きを今日の値へ昇格する
                DelayCalculationMode.promoteIfNeeded()
                NotificationCenter.default.post(name: .timeManagerDataRefreshed, object: nil)
            },
            // FR-13：サーバー基盤がないため、見逃した開始・更新・終了をここで追いつかせる
            reconcileLiveActivities: {
                await LiveActivityService.shared.reconcile(occurrences: liveActivityOccurrences(store))
            },
            updateNotificationsAndWidget: {
                // FR-19共通ルール#7 トリガー③：7日先までの通知範囲を延長する
                NotificationService.shared.refreshSchedules()
                // FR-20：日付が変わっている可能性があるため、当日データを書き出し直す
                store.updateWidgetData()
                // FR-31：約束のアプリ休みを、60日先まで登録する
                PromiseLockService.shared.refresh(from: store)
            },
            updateScreenTime: updateScreenTime
        ))
        readinessCancellable = store.$dataReadiness
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in refresh.readinessChanged() }
        // 予定を消したり時刻を変えたりした後も、次の復帰を待たずにLive Activityを合わせる
        scheduleCancellable = store.$schedules
            .combineLatest(store.$scheduleExceptions, store.$appliedScheduleRows)
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { _ in
                guard store.activeRecordOwnerID != nil, store.dataReadiness >= .local else { return }
                Task { await LiveActivityService.shared.reconcile(occurrences: liveActivityOccurrences(store)) }
                Task { @MainActor in PromiseLockService.shared.refresh(from: store) }
            }
        return refresh
    }()

    /// ロック画面に出す回。開始の少し前から出すので、日付が変わってすぐ始まる翌日の回も入れる
    private static func liveActivityOccurrences(_ store: FirestoreService, now: Date = Date()) -> [ScheduleOccurrence] {
        let today = store.occurrences(overlapping: now), ids = Set(today.map(\.id))
        return today + store.occurrences(overlapping: now.addingTimeInterval(TimeManagerActivityAttributes.leadTime)).filter { !ids.contains($0.id) }
    }

    private static var readinessCancellable: AnyCancellable?
    private static var scheduleCancellable: AnyCancellable?

    /// FR-22 Step3：前日の遅れ合計から今日の許容時間を確定し、Screen Timeの監視を登録する
    private static func updateScreenTime() async {
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) {
            let store = FirestoreService.shared
            await ScreenTimeService.shared.recalculateAndReschedule(
                yesterdaysProtectedSchedules: store.schedules(on: yesterday).filter { $0.isProtectedTime },
                yesterday: yesterday,
                records: store.recordsIncludingUnsent
            )
        }
        // 権限が決定済みなのに「未決定」と返るApple側の不具合への自己修復。許可が確定したら、
        // ScreenTimeServiceが当日の監視をその場で登録する
        await ScreenTimeService.shared.refreshAuthorizationStatusIfNeeded()
    }
}
