import Foundation

enum WidgetRecordSyncError: Error {
    case missingHistoryCategory
    /// 端末には保存したが、サーバーの確定をまだ受け取っていない。保留は確定まで残す
    case unconfirmed
}

/// FR-20拡張（2026-08-11新設）：`RootView.onForegroundActive()`から呼ぶ。
/// `WidgetRecordStore`に溜まった未同期の記録（ウィジェット内でスタート/ストップした分）を
/// Firestoreへ反映する。同期に成功した完了済み記録と、参照先の欠落で確定を拒否された記録を
/// 消去する。一時的な失敗や同期に成功した進行中の記録は保持する。
///
/// ⚠️ 2026-08-11バグ修正：以前は同期に成功しさえすれば（進行中でも）ローカルの一時保存を
/// 消去していたため、①ウィジェット/Live Activityで「スタート」→②ストップを押す前に一度でも
/// アプリがフォアグラウンド復帰（同期が走り、進行中のままローカルの一時保存が消去される）→
/// ③その後「ストップ」を押しても、`WidgetRecordStore.markStop(_:_:at:)`が探す一時保存が
/// 既に無いため何もしない、という順序で「ストップを押してもアプリ側に記録されない」不具合に
/// なっていた（ユーザー報告により発覚）。進行中（`actualEndAt == nil`）の記録はFirestoreへの
/// 同期自体は行うが、ローカルの一時保存は`markStop`が後で見つけられるよう消去せず残すよう修正した
@MainActor
enum WidgetRecordSyncService {
    private static var syncingOwners: Set<String> = []

    static func reconcilePendingRecords() async {
        let firestore = FirestoreService.shared
        guard let ownerID = firestore.activeRecordOwnerID, syncingOwners.insert(ownerID).inserted else { return }
        defer { syncingOwners.remove(ownerID) }
        await reconcilePendingRecords(
            store: .shared,
            currentOwner: { firestore.activeRecordOwnerID },
            isSuperseded: { pending in
                guard let record = firestore.record(scheduleId: pending.scheduleId, date: pending.dateKey),
                      record.status == .done, let end = record.actualEndAt else { return false }
                return end >= pending.actualStartAt
            },
            write: { try await firestore.reconcileWidgetRecord($0) }
        )
    }

    /// まだ記録一覧に届いていないウィジェット・Live Activityの操作を、記録に重ねる。
    /// 完了済みの予定に理由を聞いたり、未実施としてロックの上限を減らしたりしないために使う。
    static func overlay(records: [Record], pending: [WidgetPendingRecord]) -> [Record] {
        guard !pending.isEmpty else { return records }
        var result = records
        for item in pending {
            let index = result.firstIndex { $0.scheduleId == item.scheduleId && $0.date == item.dateKey }
            var record = index.map { result[$0] }
                ?? Record(scheduleId: item.scheduleId, date: item.dateKey, status: .notStarted)
            record.status = item.actualEndAt == nil ? .inProgress : .done
            record.actualStartAt = item.actualStartAt
            record.actualEndAt = item.actualEndAt
            record.startMethod = item.startMethod
            if let index { result[index] = record } else { result.append(record) }
        }
        return result
    }

    static func reconcilePendingRecords(
        store: WidgetRecordStore,
        currentOwner: @MainActor () -> String?,
        isSuperseded: @MainActor (WidgetPendingRecord) -> Bool = { _ in false },
        write: @MainActor (WidgetPendingRecord) async throws -> Void
    ) async {
        guard let ownerID = currentOwner() else { return }
        for pending in store.pendingRecords(ownerID: ownerID) {
            guard currentOwner() == ownerID else { return }
            guard store.pendingRecord(ownerID: ownerID, scheduleId: pending.scheduleId, dateKey: pending.dateKey) == pending else { continue }
            // 別の端末などで完了した回を、この端末に残った「計測中」で上書きしない。
            if pending.actualEndAt == nil, isSuperseded(pending) {
                store.remove(pending)
                continue
            }
            do {
                try await write(pending)
                guard currentOwner() == ownerID else { return }
                if pending.actualEndAt != nil {
                    store.remove(pending)
                }
            } catch WidgetRecordSyncError.missingHistoryCategory {
                guard currentOwner() == ownerID else { return }
                // The store checks the owner and the complete entry under the queue lock.
                store.remove(pending)
            } catch {
                continue
            }
        }
    }
}
