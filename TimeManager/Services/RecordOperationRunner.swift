import Foundation

/// アプリ内の開始・終了・取消を、端末の保留（`WidgetRecordStore`）とサーバーへ同じ順序で反映する
/// （詳細設計13-3）。
///
/// 保留を書込みの後に更新すると、圏外では「計測中」の保留が残り、復帰時の同期が完了・取消を
/// 計測中へ書き戻す（2026-12-26）。そのため、保留は必ず書込みより先に更新する。
@MainActor
enum RecordOperationRunner {
    struct Target {
        let ownerID: String
        let scheduleId: String
        let dateKey: String
    }

    /// - Parameters:
    ///   - timestamp: ボタンを押した時刻
    ///   - method: 読む物を決めた約束の始め方
    ///   - localStateChanged: 保留の更新直後と、書込みの受付後に呼ぶ（Live Activityの同期用）
    /// - Returns: 書込みを受け付け、利用者が替わっていなければ`true`
    @discardableResult
    static func run(
        _ operation: RecordStatus,
        target: Target,
        at timestamp: Date,
        method: StartMethod? = nil,
        store: WidgetRecordStore,
        currentOwner: @MainActor () -> String?,
        localStateChanged: @MainActor () async -> Void,
        write: @MainActor () async throws -> Void
    ) async -> Bool {
        guard currentOwner() == target.ownerID else { return false }
        func pending() -> WidgetPendingRecord? {
            store.pendingRecord(ownerID: target.ownerID, scheduleId: target.scheduleId, dateKey: target.dateKey)
        }
        let previous = pending()
        switch operation {
        case .inProgress:
            store.upsertStart(ownerID: target.ownerID, scheduleId: target.scheduleId, dateKey: target.dateKey, at: timestamp, method: method)
        case .done:
            store.markStop(ownerID: target.ownerID, scheduleId: target.scheduleId, dateKey: target.dateKey, at: timestamp)
        case .notStarted:
            if let previous { store.remove(previous) }
        }
        let updated = pending()
        // 取消後の表示は端末の記録から作るため、書込みが端末へ入るまで更新しない。
        if operation != .notStarted { await localStateChanged() }

        do {
            try await write()
        } catch {
            // 終了の保留は終了時刻を持ったまま残り、次の復帰時に再送される。取消だけは元に戻す。
            if operation == .notStarted, let previous, currentOwner() == target.ownerID { store.restore(previous) }
            return false
        }
        guard currentOwner() == target.ownerID else { return false }
        // 開始の保留は、ウィジェット・Live Activityからの終了に必要なため残す。
        if operation == .done, let updated { store.remove(updated) }
        await localStateChanged()
        return true
    }
}
