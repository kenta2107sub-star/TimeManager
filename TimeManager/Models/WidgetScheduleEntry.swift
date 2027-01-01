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
    /// 始めるときに物を読む約束か。前の版が書いた一覧では`nil`
    var needsCode: Bool? = nil

    var interval: DateInterval? {
        guard let origin = Date.mockDateFormatter.date(from: dateKey) else { return nil }
        return ScheduleTiming.interval(startDate: origin, startTime: startTime, endTime: endTime)
    }

    /// 指定した時刻の「今日の予定」に出すか。計測中の回は、日付が変わっても終えられるように残す
    func isShown(at date: Date, calendar: Calendar = .current) -> Bool {
        if recordStatus == .inProgress { return true }
        guard let interval, let day = calendar.dateInterval(of: .day, for: date) else { return false }
        return interval.start < day.end && interval.end > day.start
    }

    /// 古い表示から、終わった日の回を新しく記録させない（日をまたいで続く回は終わるまで許す）
    /// 0時をまたいで届く事前の通知からも始められるよう、開始の1時間前からは翌日の回も許す
    static func canStart(dateKey: String, interval: DateInterval?, now: Date) -> Bool {
        dateKey == now.dateKey || interval.map { $0.start.addingTimeInterval(-3600) <= now && now < $0.end } == true
    }

    /// 「ほかN件」の数。まだ終わっていないのに、`visible`で出していないもの
    static func hiddenCount(_ entries: [WidgetScheduleEntry], shown: [WidgetScheduleEntry], now: Date) -> Int {
        func open(_ list: [WidgetScheduleEntry]) -> Int { list.filter { $0.recordStatus != .done && $0.interval.map { now < $0.end } != false }.count }
        return max(0, open(entries) - open(shown))
    }

    /// 表示できる件数に絞る。終了した予定を読み飛ばし、まだ終わっていない最初の予定から出す。
    /// 計測中の回は、終了時刻を過ぎても必ず残す。消えると、ウィジェットから止められない（詳細設計14-1）
    static func visible(_ entries: [WidgetScheduleEntry], now: Date, limit: Int) -> [WidgetScheduleEntry] {
        guard entries.count > limit else { return entries }
        let start = entries.firstIndex { $0.interval.map { now < $0.end } ?? true } ?? max(0, entries.count - limit)
        let window = entries[start...].prefix(limit)
        let running = entries.indices.filter { entries[$0].recordStatus == .inProgress }
        guard running.contains(where: { !window.indices.contains($0) }) else { return Array(window) }
        let others = window.indices.filter { !running.contains($0) }
        return (running + others).prefix(limit).map { entries[$0] }
    }

    /// 通知・ウィジェット・Live Activityの「開始」を受け付けるか。読む物を決めた約束は、アプリの中でだけ始める（FR-30）。
    /// 残っていた古い表示から、完了した回を始め直して実績を消さない
    static func canStart(_ entry: WidgetScheduleEntry?, dateKey: String, now: Date) -> Bool {
        (entry?.recordStatus ?? .notStarted) == .notStarted && entry?.needsCode != true && canStart(dateKey: dateKey, interval: entry?.interval, now: now)
    }

    /// ウィジェットの表示を切り替える時刻：いま、7日分の0時、今日の予定が終わる時刻
    static func timelineDates(for entries: [WidgetScheduleEntry], now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let midnights = (1..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let ends = entries.filter { $0.isShown(at: now, calendar: calendar) }.compactMap { $0.interval?.end }
            .filter { $0 > now && $0 < (midnights.first ?? now) }
        return [now] + Set(midnights + ends).sorted()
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
    var startMethod: StartMethod? = nil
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

    /// - Parameter replacingExisting: アプリ内の「記録し直し」だけが、同じ回の保留を置き換えてよい。
    ///   ウィジェットとLive Activityの古い表示から押された開始で、済んだ記録を消さない
    @discardableResult
    func upsertStart(ownerID: String?, scheduleId: String, dateKey: String, at date: Date, replacingExisting: Bool = true,
                     method: StartMethod? = nil) -> Bool {
        guard let ownerID, !ownerID.isEmpty else { return false }
        return access { state in
            guard state.activeOwnerID == ownerID, replacingExisting || !state.records.contains(where: {
                $0.ownerID == ownerID && $0.scheduleId == scheduleId && $0.dateKey == dateKey
            }) else { return false }
            state.records.removeAll { $0.ownerID == ownerID && $0.scheduleId == scheduleId && $0.dateKey == dateKey }
            state.records.append(WidgetPendingRecord(
                id: UUID(), ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, actualStartAt: date, startMethod: method
            ))
            return true
        } ?? false
    }

    @discardableResult
    func markStop(ownerID: String?, scheduleId: String, dateKey: String, at date: Date) -> Bool {
        guard let ownerID, !ownerID.isEmpty else { return false }
        return access { state in
            guard state.activeOwnerID == ownerID,
                  // 終了済みの記録は、別の表示からもう一度押されても時刻を変えない
                  let index = state.records.firstIndex(where: {
                      $0.ownerID == ownerID && $0.scheduleId == scheduleId && $0.dateKey == dateKey && $0.actualEndAt == nil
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
