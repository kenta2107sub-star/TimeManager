import Foundation
import Darwin

/// FR-20（ホーム画面ウィジェット）：App Group共有コンテナ経由でWidget Extensionに渡す
/// 当日のスケジュール1件分。Widget ExtensionはFirebase非依存のため、この型もFirebase非依存に保つ。
///
/// 2026-08-11：ウィジェット内での実施記録（iOS17以降）に対応するため、記録操作の対象特定に
/// 必要な`scheduleId`/`dateKey`と、現在の記録状態（メインアプリで記録済みの分も含む）を追加した。
/// `recordStatus`/`actualStartAt`/`actualEndAt`を`var`にしているのは、`TodayScheduleProvider`が
/// `WidgetRecordStore`の未同期分でこれらを上書きするため（detailed_design.md 6-5-1参照）
struct WidgetScheduleEntry: Codable {
    let scheduleId: String
    /// `Record.date`と同じ形式（YYYY-MM-DD）。繰り返し予定のこの回を特定する
    let dateKey: String
    let startTime: String
    /// 表示件数が上限を超えた際、終了済みの予定を読み飛ばす判定に使う（2026-07-24追加）
    let endTime: String
    let title: String
    let isProtectedTime: Bool
    var recordStatus: RecordStatus
    var actualStartAt: Date?
    var actualEndAt: Date?
    var ownerID: String?

    var interval: DateInterval? {
        guard let origin = Date.mockDateFormatter.date(from: dateKey) else { return nil }
        return ScheduleTiming.interval(startDate: origin, startTime: startTime, endTime: endTime)
    }
}

/// ウィジェット内でスタート/ストップをタップした際、実際にタップされた時刻のまま端末内に
/// 一時保存するレコード（2026-08-11新設）。Widget ExtensionはFirebase非依存のため直接Firestoreへ
/// 書き込まず、メインアプリが次回フォアグラウンド復帰時にこのキューを読み取ってFirestoreへ
/// 反映してから該当分を消去する（`WidgetRecordSyncService`参照）。同期に失敗した分は残し、
/// 次回のフォアグラウンド復帰で再試行する
struct WidgetPendingRecord: Codable, Equatable {
    let id: UUID
    let ownerID: String
    let scheduleId: String
    let dateKey: String
    let actualStartAt: Date
    var actualEndAt: Date?
}

struct WidgetRecordStore {
    static let shared = WidgetRecordStore(directory: FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: WidgetSharedStorage.appGroupID
    ))

    private struct State: Codable, Equatable {
        var activeOwnerID: String?
        var records: [WidgetPendingRecord] = []
    }

    let directory: URL?

    // 別プロセスの操作も直列化する。atomic writeで差し替える本体とは別のファイルをロックする。
    private func access<T>(_ update: (inout State) -> T) -> T? {
        guard let directory else { return nil }
        let lockURL = directory.appendingPathComponent("widget-record-queue.lock")
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { return nil }

        let file = directory.appendingPathComponent("widget-record-queue.json")
        do {
            let previous: State
            do {
                previous = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // 旧UserDefaultsのキューは所有者を確認できないため、元のキーに保持する。
                previous = State()
            }
            var next = previous
            let result = update(&next)
            if next != previous {
                try JSONEncoder().encode(next).write(to: file, options: .atomic)
            }
            return result
        } catch {
            return nil
        }
    }

    var activeOwnerID: String? { access { $0.activeOwnerID } ?? nil }

    func setActiveOwner(_ ownerID: String?) {
        _ = access { $0.activeOwnerID = ownerID }
    }

    func pendingRecord(ownerID: String?, scheduleId: String, dateKey: String) -> WidgetPendingRecord? {
        guard let ownerID else { return nil }
        return pendingRecords(ownerID: ownerID).first { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
    }

    @discardableResult
    func upsertStart(ownerID: String?, scheduleId: String, dateKey: String, at date: Date) -> Bool {
        guard let ownerID, !ownerID.isEmpty else { return false }
        return access { state in
            guard state.activeOwnerID == ownerID else { return false }
            state.records.removeAll { $0.ownerID == ownerID && $0.scheduleId == scheduleId && $0.dateKey == dateKey }
            state.records.append(WidgetPendingRecord(
                id: UUID(), ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, actualStartAt: date
            ))
            return true
        } ?? false
    }

    @discardableResult
    func markStop(ownerID: String?, scheduleId: String, dateKey: String, at date: Date) -> Bool {
        guard let ownerID, !ownerID.isEmpty else { return false }
        return access { state in
            guard state.activeOwnerID == ownerID,
                  let index = state.records.firstIndex(where: {
                      $0.ownerID == ownerID && $0.scheduleId == scheduleId && $0.dateKey == dateKey
                  })
            else { return false }
            state.records[index].actualEndAt = date
            return true
        } ?? false
    }

    func pendingRecords(ownerID: String) -> [WidgetPendingRecord] {
        guard !ownerID.isEmpty else { return [] }
        return access { state in
            guard state.activeOwnerID == ownerID else { return [] }
            return state.records.filter { $0.ownerID == ownerID }
        } ?? []
    }

    /// 取消の書込みに失敗したとき、先に外した保留を戻す。その間に新しい記録があれば戻さない。
    func restore(_ record: WidgetPendingRecord) {
        _ = access { state in
            guard state.activeOwnerID == record.ownerID, !state.records.contains(where: {
                $0.ownerID == record.ownerID && $0.scheduleId == record.scheduleId && $0.dateKey == record.dateKey
            }) else { return }
            state.records.append(record)
        }
    }

    func remove(_ record: WidgetPendingRecord) {
        _ = access { state in
            guard state.activeOwnerID == record.ownerID else { return }
            state.records.removeAll { $0 == record }
        }
    }
}

/// App Group共有コンテナのキー定義。アプリ側（書き込み）・Widget Extension側（読み取り）の
/// 両方から参照するため、値のズレが起きないようここに集約する。
enum WidgetSharedStorage {
    static let appGroupID = "group.com.hoshikenta.timemanager"
    static let todaySchedulesKey = "todaySchedules"
    /// 所有者を確認できない旧形式の未同期記録の保管キー
    static let pendingRecordsKey = "widgetPendingRecords"
    static let widgetKind = "TodayScheduleWidget"
    /// SCR-08と違い、この画面では表示件数の上限を1箇所に集約する（basic_design.md WG-01参照）
    static let maxVisibleEntries = 6
}
