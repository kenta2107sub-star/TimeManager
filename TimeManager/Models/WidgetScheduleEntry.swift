import Foundation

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
struct WidgetPendingRecord: Codable {
    let scheduleId: String
    let dateKey: String
    var actualStartAt: Date
    var actualEndAt: Date?
}

/// App Group共有UserDefaultsでの`WidgetPendingRecord`のCRUD（2026-08-11新設）。
/// Widget Extension側の`StartWidgetRecordIntent`/`StopWidgetRecordIntent`（書き込み）・
/// `TodayScheduleProvider`（読み取り）、メインアプリ側の`WidgetRecordSyncService`（読み取り・消去）
/// の3箇所から使う
enum WidgetRecordStore {
    private static func load() -> [WidgetPendingRecord] {
        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = defaults.data(forKey: WidgetSharedStorage.pendingRecordsKey),
              let records = try? JSONDecoder().decode([WidgetPendingRecord].self, from: data)
        else { return [] }
        return records
    }

    private static func save(_ records: [WidgetPendingRecord]) {
        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: WidgetSharedStorage.pendingRecordsKey)
    }

    static func pendingRecord(scheduleId: String, dateKey: String) -> WidgetPendingRecord? {
        load().first { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
    }

    /// `StartWidgetRecordIntent`から呼ぶ
    static func upsertStart(scheduleId: String, dateKey: String, at date: Date) {
        var records = load()
        records.removeAll { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
        records.append(WidgetPendingRecord(scheduleId: scheduleId, dateKey: dateKey, actualStartAt: date))
        save(records)
    }

    /// `StopWidgetRecordIntent`から呼ぶ。対応する`upsertStart`済みの一時保存が無い場合は何もしない
    static func markStop(scheduleId: String, dateKey: String, at date: Date) {
        var records = load()
        guard let index = records.firstIndex(where: { $0.scheduleId == scheduleId && $0.dateKey == dateKey }) else { return }
        records[index].actualEndAt = date
        save(records)
    }

    /// メインアプリの同期処理（`WidgetRecordSyncService`）から呼ぶ
    static func allPendingRecords() -> [WidgetPendingRecord] { load() }

    /// 同期に成功した1件だけを消去する（失敗分は残し次回再試行する）
    static func remove(scheduleId: String, dateKey: String) {
        var records = load()
        records.removeAll { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
        save(records)
    }
}

/// App Group共有コンテナのキー定義。アプリ側（書き込み）・Widget Extension側（読み取り）の
/// 両方から参照するため、値のズレが起きないようここに集約する。
enum WidgetSharedStorage {
    static let appGroupID = "group.com.hoshikenta.timemanager"
    static let todaySchedulesKey = "todaySchedules"
    /// ウィジェット内での実施記録の未同期分（2026-08-11新設）
    static let pendingRecordsKey = "widgetPendingRecords"
    static let widgetKind = "TodayScheduleWidget"
    /// SCR-08と違い、この画面では表示件数の上限を1箇所に集約する（basic_design.md WG-01参照）
    static let maxVisibleEntries = 6
}
