import Foundation

/// FR-20拡張（2026-08-11新設）：`RootView.onForegroundActive()`から呼ぶ。
/// `WidgetRecordStore`に溜まった未同期の記録（ウィジェット内でスタート/ストップした分）を
/// Firestoreへ反映し、**完了済み（ストップ済み）の記録だけ**消去する（失敗分・進行中の分は残し、
/// 次回のフォアグラウンド復帰で再試行する）。
///
/// ⚠️ 2026-08-11バグ修正：以前は同期に成功しさえすれば（進行中でも）ローカルの一時保存を
/// 消去していたため、①ウィジェット/Live Activityで「スタート」→②ストップを押す前に一度でも
/// アプリがフォアグラウンド復帰（同期が走り、進行中のままローカルの一時保存が消去される）→
/// ③その後「ストップ」を押しても、`WidgetRecordStore.markStop(_:_:at:)`が探す一時保存が
/// 既に無いため何もしない、という順序で「ストップを押してもアプリ側に記録されない」不具合に
/// なっていた（ユーザー報告により発覚）。進行中（`actualEndAt == nil`）の記録はFirestoreへの
/// 同期自体は行うが、ローカルの一時保存は`markStop`が後で見つけられるよう消去せず残すよう修正した
enum WidgetRecordSyncService {
    static func reconcilePendingRecords() async {
        for pending in WidgetRecordStore.allPendingRecords() {
            do {
                try await FirestoreService.shared.reconcileWidgetRecord(
                    scheduleId: pending.scheduleId,
                    date: pending.dateKey,
                    actualStartAt: pending.actualStartAt,
                    actualEndAt: pending.actualEndAt
                )
                if pending.actualEndAt != nil {
                    WidgetRecordStore.remove(scheduleId: pending.scheduleId, dateKey: pending.dateKey)
                }
            } catch {
                continue
            }
        }
    }
}
