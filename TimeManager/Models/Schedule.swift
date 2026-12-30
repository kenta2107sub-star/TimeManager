import Foundation

enum RepeatType: String, Codable, CaseIterable {
    case daily
    case weekly
    /// 繰り返さない単発予定（2026-07-24追加）。この場合`Schedule.date`が対象日を持つ
    case once
}

// `Weekday`は2026-08-08にFR-22（アプリロック対象曜日設定）との拡張ターゲット間共有のため
// `Models/Weekday.swift`へ切り出した（見た目・挙動は変更なし）

enum RecordStatus: String, Codable {
    /// Firestore上の既存ドキュメントとの後方互換のため、rawValueは"notDone"のまま変更しない
    /// （2026-07-29：開始・終了2段階記録への改訂に伴いcase名のみ"notStarted"に改称）
    case notStarted = "notDone"
    case inProgress
    case done
}

struct Schedule: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var startTime: String
    var endTime: String
    var repeatType: RepeatType
    var repeatDays: [Weekday]
    /// 単発予定（`repeatType == .once`）の対象日（`YYYY-MM-DD`）。それ以外はnil（2026-07-24追加）
    var date: String?
    var categoryId: String
    var isProtectedTime: Bool
    /// 事前通知の時刻リスト（開始時刻の何分前か。例：`[30, 15]`）。2026-08-04改訂：旧
    /// `preNotifyEnabled`／`preNotifyCount`／`preNotifyIntervalMinutes`（トグル＋回数＋等間隔）
    /// を統合。空配列＝事前通知なし（専用のON/OFFフラグは廃止し配列の有無で表す。FR-03/FR-07参照）
    var preNotifyMinutesList: [Int]
    /// フォローアップ通知の時刻リスト（終了時刻の何分後か）。2026-08-04改訂：旧`followUpEnabled`／
    /// `followUpCount`／`followUpIntervalMinutes`を統合。空配列＝フォローアップ通知なし（FR-08参照）
    var followUpMinutesList: [Int]
    var motivationText: String?
    var pledge: String?
    /// 作成日時（`FieldValue.serverTimestamp()`で付与。2026-07-24追加）。繰り返し予定が
    /// 作成日より前の日には適用されないようにする判定に使う（`FirestoreService.schedules(on:)`参照）
    var createdAt: Date?
    var weekdayCondition: WeeklyDayCondition? = nil
    var recurrenceStartDay: String? = nil
    var occurrenceExclusions: [ScheduleOccurrenceExclusion]? = nil
    /// 「今後すべて」で変える前の内容。`until`の昇順（詳細設計13-1）
    var pastVersions: [SchedulePastVersion]? = nil
    /// 「今後すべて」で削除した境界。この日以降の回はない
    var endedFrom: String? = nil
    /// 約束の時間の補助。決めていなければ`nil`（詳細設計15-1）
    var support: PromiseSupport? = nil
}

/// An excluded range of occurrence start days. The upper bound is exclusive.
struct ScheduleOccurrenceExclusion: Codable, Hashable {
    enum HolidayScope: String, Codable {
        case any, ordinary, holiday
    }

    let from: String
    var until: String?
    let weekday: Weekday
    let holidayScope: HolidayScope

    func contains(_ day: String, weekday: Weekday, isHoliday: Bool) -> Bool {
        self.weekday == weekday && from <= day && until.map { day < $0 } != false &&
            (holidayScope == .any || holidayScope == (isHoliday ? .holiday : .ordinary))
    }
}
