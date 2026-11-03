import Foundation
import WidgetKit

/// FR-20：当日分のスケジュールをApp Group共有コンテナへ書き出し、WidgetKitに再読み込みを要求する。
/// Widget ExtensionはFirebase非依存のため、データの受け渡しはこのブリッジ経由のみで行う
/// （detailed_design.md 6章参照）。
enum WidgetDataBridge {
    /// 2026-08-11：ウィジェット内での実施記録に対応するため`records`引数を追加し、
    /// スケジュールごとの現在の記録状態（`RecordStatus`・実際の開始/終了時刻）も渡すようにした
    static func updateTodaySchedules(_ schedules: [Schedule], records: [Record]) {
        updateTodayOccurrences(schedules.compactMap { ScheduleOccurrence(schedule: $0, startDate: Date()) }, records: records)
    }

    static func entries(for occurrences: [ScheduleOccurrence], records: [Record]) -> [WidgetScheduleEntry] {
        occurrences.sorted { $0.interval.start < $1.interval.start }
            .map { occurrence -> WidgetScheduleEntry in
                let schedule = occurrence.schedule
                let record = records.first { $0.scheduleId == schedule.id && $0.date == occurrence.startDateKey }
                return WidgetScheduleEntry(
                    scheduleId: schedule.id,
                    dateKey: occurrence.startDateKey,
                    startTime: schedule.startTime,
                    endTime: schedule.endTime,
                    title: schedule.title,
                    isProtectedTime: schedule.isProtectedTime,
                    recordStatus: record?.status ?? .notStarted,
                    actualStartAt: record?.actualStartAt,
                    actualEndAt: record?.actualEndAt
                )
            }
    }

    static func updateTodayOccurrences(_ occurrences: [ScheduleOccurrence], records: [Record]) {
        let entries = entries(for: occurrences, records: records)

        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: WidgetSharedStorage.todaySchedulesKey)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
    }

    /// サインアウト時：共有コンテナのデータを消し、ウィジェットを空状態に戻す
    static func clear() {
        UserDefaults(suiteName: WidgetSharedStorage.appGroupID)?.removeObject(forKey: WidgetSharedStorage.todaySchedulesKey)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
    }
}
