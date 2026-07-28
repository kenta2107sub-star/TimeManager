import Foundation

/// モック実装用の初期ダミーデータおよび固定AIレスポンス。
/// 実データはFirestoreServiceのインメモリ配列で保持し、本ファイルは「初期値」の一元定義として使う。
enum MockData {

    // MARK: - Categories（basic_design.md SCR-07 デフォルト5件＋自作例1件）

    static let categories: [Category] = [
        Category(id: "cat_reading", name: "読書", colorHex: "#FF6B6B", isDefault: true),
        Category(id: "cat_exercise", name: "運動", colorHex: "#51CF66", isDefault: true),
        Category(id: "cat_work", name: "仕事", colorHex: "#4DABF7", isDefault: true),
        Category(id: "cat_sleep", name: "睡眠", colorHex: "#9775FA", isDefault: true),
        Category(id: "cat_other", name: "その他", colorHex: "#CED4DA", isDefault: true),
        Category(id: "cat_study", name: "勉強", colorHex: "#F4A261", isDefault: false)
    ]

    // MARK: - Schedules（basic_design.md SCR-03 ダミースケジュール3件）

    static let schedules: [Schedule] = [
        Schedule(
            id: "sch_001",
            title: "読書",
            startTime: "07:00",
            endTime: "07:30",
            repeatType: .daily,
            repeatDays: [],
            date: nil,
            categoryId: "cat_reading",
            isProtectedTime: false,
            preNotifyEnabled: false,
            preNotifyCount: nil,
            preNotifyIntervalMinutes: nil,
            followUpEnabled: false,
            followUpCount: nil,
            followUpIntervalMinutes: nil,
            motivationText: nil,
            pledge: nil,
            createdAt: nil
        ),
        Schedule(
            id: "sch_002",
            title: "筋トレ",
            startTime: "19:00",
            endTime: "19:30",
            repeatType: .weekly,
            repeatDays: [.mon, .wed, .fri],
            date: nil,
            categoryId: "cat_exercise",
            isProtectedTime: false,
            preNotifyEnabled: false,
            preNotifyCount: nil,
            preNotifyIntervalMinutes: nil,
            followUpEnabled: false,
            followUpCount: nil,
            followUpIntervalMinutes: nil,
            motivationText: nil,
            pledge: nil,
            createdAt: nil
        ),
        Schedule(
            id: "sch_003",
            title: "就寝",
            startTime: "23:00",
            endTime: "23:10",
            repeatType: .daily,
            repeatDays: [],
            date: nil,
            categoryId: "cat_sleep",
            isProtectedTime: true,
            preNotifyEnabled: true,
            preNotifyCount: 2,
            preNotifyIntervalMinutes: 15,
            followUpEnabled: true,
            followUpCount: 2,
            followUpIntervalMinutes: 15,
            motivationText: "三日坊主を今度こそ克服したいから",
            pledge: "三日坊主、卒業しよう",
            createdAt: nil
        )
    ]

    // MARK: - Records（basic_design.md SCR-08 過去3日分。sch_001の実施記録）

    static let records: [Record] = [
        Record(scheduleId: "sch_001", date: "2026-07-15", status: .done, reason: nil, reasonNote: nil, completedAt: nil),
        Record(scheduleId: "sch_001", date: "2026-07-14", status: .notDone, reason: nil, reasonNote: nil, completedAt: nil),
        Record(scheduleId: "sch_001", date: "2026-07-13", status: .done, reason: nil, reasonNote: nil, completedAt: nil),
        // SCR-06のAIコメント（先週も「忙しかった」を3回記録）の裏付けとなる過去の言い訳履歴
        Record(scheduleId: "sch_002", date: "2026-07-06", status: .notDone, reason: .busy, reasonNote: nil, completedAt: nil),
        Record(scheduleId: "sch_003", date: "2026-07-08", status: .notDone, reason: .busy, reasonNote: nil, completedAt: nil),
        Record(scheduleId: "sch_001", date: "2026-07-09", status: .notDone, reason: .busy, reasonNote: nil, completedAt: nil),
        // SCR-06「誓いの草木」用：sch_003（就寝・isProtectedTime）の実施時刻付き記録（2026-07-23追加）
        Record(
            scheduleId: "sch_003", date: "2026-07-20", status: .done, reason: nil, reasonNote: nil,
            completedAt: Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 20, hour: 23, minute: 2))
        ),
        Record(
            scheduleId: "sch_003", date: "2026-07-19", status: .done, reason: nil, reasonNote: nil,
            completedAt: Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 19, hour: 23, minute: 25))
        )
    ]

    // MARK: - 言い訳未記録対象（basic_design.md SCR-09。2件を順番に表示する）

    static let unrecordedExcuseTargets: [(scheduleId: String, date: String)] = [
        ("sch_002", "2026-07-14"),
        ("sch_003", "2026-07-13")
    ]

    // MARK: - FR-12 自然言語解析のダミーレスポンス

    struct ParsedSchedule {
        var title: String
        var startTime: String
        var endTime: String?
        var repeatType: RepeatType
        var repeatDays: [Weekday]
        var categoryName: String
    }

    static let naturalLanguageParseResult = ParsedSchedule(
        title: "就寝",
        startTime: "23:00",
        endTime: nil,
        repeatType: .daily,
        repeatDays: [],
        categoryName: "睡眠"
    )

    // MARK: - FR-18 誓いカード生成のダミーレスポンス

    static let pledgeGenerationResult = "三日坊主、卒業しよう"

    // MARK: - FR-16 AIフィードバック（SCR-06）

    static let aiExcuseComment = "先週も「忙しかった」を3回記録していますね。火曜の夜は特に要注意かもしれません。"

    // MARK: - FR-17 週次弱点分析レポート（SCR-06）

    struct WeeklyReport {
        var weakestDay: String
        var weakestCategory: String
        var summary: String
        var suggestion: String
    }

    static let weeklyReport = WeeklyReport(
        weakestDay: "月曜日",
        weakestCategory: "運動",
        summary: "月曜の朝は前日の疲れが影響しているようです。",
        suggestion: "日曜の夜に軽く準備をしておくと改善しやすいかもしれません。"
    )

    // MARK: - LA-01 Live Activityダミー

    static let liveActivityTitle = "就寝"
    static let liveActivityRemainingMinutes = 12
}
