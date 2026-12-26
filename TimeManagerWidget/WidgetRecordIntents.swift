import AppIntents
import WidgetKit

/// FR-20拡張（2026-08-11新設）：ウィジェット内のスタート/ストップボタン用`AppIntent`。
/// インタラクティブウィジェットの`Button(intent:)`はiOS17以降のAPIのため、この機能全体をiOS17限定
/// にする（アプリ全体の対応OSは16.2のまま変更しない。requirements.md FR-20参照）。
///
/// Firestoreへは直接書き込まない（Apple Developer Forums #740284等で、ウィジェットの
/// `AppIntent.perform()`からのネットワークリクエストは本番環境で届かないことがあると複数
/// 報告されているため）。実際にタップされた時刻をApp Group共有領域（`WidgetRecordStore`）へ
/// 即座に保存し、ウィジェットの表示だけを即時更新する。Firestoreへの実際の反映は、メインアプリを
/// 次に開いた時に`WidgetRecordSyncService`が行う。
@available(iOS 17.0, *)
struct StartWidgetRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を開始"

    @Parameter(title: "scheduleId")
    var scheduleId: String
    @Parameter(title: "dateKey")
    var dateKey: String
    @Parameter(title: "ownerID")
    var ownerID: String?

    init() {}

    init(scheduleId: String, dateKey: String, ownerID: String?) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
        self.ownerID = ownerID
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        if let ownerID, WidgetRecordActions.start(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) {
            await WidgetRecordActions.markFollowUpNotificationsRunning(scheduleId: scheduleId, dateKey: dateKey)
            await LiveActivityRecordUpdater.applyStart(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        }
        return .result()
    }
}

@available(iOS 17.0, *)
struct StopWidgetRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を終了"

    @Parameter(title: "scheduleId")
    var scheduleId: String
    @Parameter(title: "dateKey")
    var dateKey: String
    @Parameter(title: "ownerID")
    var ownerID: String?

    init() {}

    init(scheduleId: String, dateKey: String, ownerID: String?) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
        self.ownerID = ownerID
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        if let ownerID, await WidgetRecordActions.stop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now) {
            await LiveActivityRecordUpdater.applyStop(ownerID: ownerID, scheduleId: scheduleId, dateKey: dateKey, at: now)
        }
        return .result()
    }
}
