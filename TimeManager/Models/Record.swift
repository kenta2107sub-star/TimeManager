import Foundation

enum ExcuseReason: String, Codable, CaseIterable {
    case busy
    case forgot
    case notMotivated
    case other

    var label: String {
        switch self {
        case .busy: return "忙しかった"
        case .forgot: return "忘れていた"
        case .notMotivated: return "やる気が出なかった"
        case .other: return "その他"
        }
    }
}

/// FR-23（2026-08-01追加。同日中に改訂）：遅れ時間の算出方法。設定画面（SCR-11）でユーザーが
/// 選択し、`UserDefaults.standard`にローカル保存する（Firestore同期はしない。個人利用のみの
/// Phase 1のため）。
///
/// FR-22の`ScreenTimeSettings`（`active`/`draft`/`activeDateKey`）と同じ「今日ぶんは変更不可・
/// 編集は翌日から反映」パターンを踏襲する（確認モーダル経由で`draft`を更新し、日付が変わった
/// 最初のフォアグラウンド復帰時に`draft`を`current`〔active〕へ昇格する）。
enum DelayCalculationMode: String, Codable, CaseIterable {
    /// 終了時刻のみを対象にする（デフォルト）
    case endTimeOnly
    /// 開始・終了の合計を対象にする（2026-07-28〜2026-08-01改訂までの唯一の方式）
    case startAndEnd

    static let activeKey = "delayCalculationMode_active"
    static let draftKey = "delayCalculationMode_draft"
    static let activeDateKeyKey = "delayCalculationMode_activeDateKey"

    /// 今日実際に使われている値（読み取り専用。`Record.delayMinutes`はこちらを参照する）。
    /// 未設定時は`.endTimeOnly`がデフォルト
    static var current: DelayCalculationMode {
        guard let raw = UserDefaults.standard.string(forKey: activeKey),
              let mode = DelayCalculationMode(rawValue: raw) else { return .endTimeOnly }
        return mode
    }

    /// 設定画面で選択中の値（次の0:00に`current`へ昇格する）。未設定時は`current`と同じ値
    static var draft: DelayCalculationMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: draftKey),
                  let mode = DelayCalculationMode(rawValue: raw) else { return current }
            return mode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: draftKey) }
    }

    /// フォアグラウンド復帰のたびに呼ぶ（`RootView.onForegroundActive()`）。日付が変わっていれば
    /// `draft`を`current`（active）へ昇格する。同じ日のうちは何度呼んでも昇格しない
    /// （`ScreenTimeSettings.activeDateKey`の昇格判定と同じ仕組み）
    static func promoteIfNeeded(today: Date = Date()) {
        let todayKey = today.dateKey
        guard UserDefaults.standard.string(forKey: activeDateKeyKey) != todayKey else { return }
        UserDefaults.standard.set(draft.rawValue, forKey: activeKey)
        UserDefaults.standard.set(todayKey, forKey: activeDateKeyKey)
    }

    var label: String {
        switch self {
        case .endTimeOnly: return "終了時刻のみ"
        case .startAndEnd: return "開始・終了の合計"
        }
    }
}

/// 読む物を決めた約束の始め方（FR-30）
enum StartMethod: String, Codable {
    /// 登録した物を読んだ
    case code
    /// 60秒待って、読まずに始めた
    case withoutCode
}

struct Record: Identifiable, Codable, Hashable {
    var scheduleId: String
    var date: String
    var status: RecordStatus
    var reason: ExcuseReason?
    var reasonNote: String?
    /// スタートボタンをタップした実際の時刻（2026-07-29追加。旧completedAtを置き換える）
    var actualStartAt: Date?
    /// ストップボタンをタップした実際の時刻（2026-07-29追加）
    var actualEndAt: Date?
    /// 読む物を決めていない開始では`nil`
    var startMethod: StartMethod? = nil

    var hasRecordedActivity: Bool {
        status != .notStarted || actualStartAt != nil || actualEndAt != nil || reason != nil || reasonNote?.isEmpty == false
    }

    var id: String { "\(scheduleId)_\(date)" }

    /// FR-09 Step5の遅れ算出式。FR-23の`mode`により以下のいずれかで算出する：
    /// - `.endTimeOnly`（デフォルト）：max(0, actualEndAt−予定終了)
    /// - `.startAndEnd`：max(0, (actualStartAt−予定開始)+(actualEndAt−予定終了))
    /// statusがdoneでない場合、またはactualStartAt/actualEndAtのいずれかが欠けている場合
    /// （未実施、または2026-07-29以前の旧方式＝completedAtのみを持つ過去データ）はnilを返す。
    /// 呼び出し側はnilを「未実施と同様に扱う」（過去分の遅れ復元は行わない方針）
    func delayMinutes(
        scheduleStartTime: String,
        scheduleEndTime: String,
        calendar: Calendar = .current,
        on date: Date? = nil,
        mode: DelayCalculationMode = .current
    ) -> Int? {
        guard status == .done,
              let actualStartAt, let actualEndAt,
              let origin = date ?? Date.mockDateFormatter.date(from: self.date),
              let interval = ScheduleTiming.interval(startDate: origin, startTime: scheduleStartTime, endTime: scheduleEndTime, calendar: calendar)
        else { return nil }
        let totalSeconds: TimeInterval
        switch mode {
        case .endTimeOnly:
            totalSeconds = actualEndAt.timeIntervalSince(interval.end)
        case .startAndEnd:
            totalSeconds = actualStartAt.timeIntervalSince(interval.start) + actualEndAt.timeIntervalSince(interval.end)
        }
        return max(0, Int((totalSeconds / 60).rounded()))
    }

}

extension Record {
    /// 圏外で理由だけを書いた文書は`status`を持たない。既存の完了を未着手で上書きしないよう、
    /// 書込み側では省き、読取り側で未着手とみなす（詳細設計13-3）。
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            scheduleId: values.decode(String.self, forKey: .scheduleId),
            date: values.decode(String.self, forKey: .date),
            status: values.decodeIfPresent(RecordStatus.self, forKey: .status) ?? .notStarted,
            reason: values.decodeIfPresent(ExcuseReason.self, forKey: .reason),
            reasonNote: values.decodeIfPresent(String.self, forKey: .reasonNote),
            actualStartAt: values.decodeIfPresent(Date.self, forKey: .actualStartAt),
            actualEndAt: values.decodeIfPresent(Date.self, forKey: .actualEndAt),
            // 先の版の知らない値で、記録ごと読めなくならないようにする
            startMethod: values.decodeIfPresent(String.self, forKey: .startMethod).flatMap(StartMethod.init(rawValue:))
        )
    }
}
