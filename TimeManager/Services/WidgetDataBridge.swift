import Foundation
import WidgetKit

/// FR-20：当日分のスケジュールをApp Group共有コンテナへ書き出し、WidgetKitに再読み込みを要求する。
/// Widget ExtensionはFirebase非依存のため、データの受け渡しはこのブリッジ経由のみで行う
/// （detailed_design.md 6章参照）。
enum WidgetDataBridge {
    static func updateTodaySchedules(_ schedules: [Schedule]) {
        let entries = schedules
            .sorted { $0.startTime < $1.startTime }
            .map { schedule in
                WidgetScheduleEntry(
                    startTime: schedule.startTime,
                    endTime: schedule.endTime,
                    title: schedule.title,
                    isProtectedTime: schedule.isProtectedTime
                )
            }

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
