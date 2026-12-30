import Foundation
import Combine

enum ReviewPeriodType: String, CaseIterable {
    case week = "週次"
    case month = "月次"
}

/// FR-10（2026-08-01改訂）：実施率の定義切り替えタブ。デフォルトは完了率
enum RateDefinition: String, CaseIterable {
    case completion
    case onTime

    var label: String {
        switch self {
        case .completion: return "できた割合"
        case .onTime: return "時間どおりの割合"
        }
    }
}

/// カテゴリ別実施率の1行分。`rate`が`nil`の場合は対象期間中に該当する予定が
/// 1件もなかったことを表し、画面上は「-」として表示する（FR-10 Step7）
struct RateEntry: Identifiable {
    let id: String
    let label: String
    let rate: Int?
}

/// FR-24②：カテゴリ別・予定別ワーストランキングの1行分（平均遅れ分数、多い順）
struct RankingEntry: Identifiable {
    let id: String
    let label: String
    let avgDelayMinutes: Int
}

/// 未実施があった予定。`next`は次の回（この先の回がなければ`nil`）
struct MissedEntry: Identifiable {
    let id: String
    let label: String
    let count: Int
    let next: ScheduleOccurrence?
}

/// SCR-10「振り返り」画面のViewModel。2026-08-01：3Dの庭（FR-21）を全面廃止し、
/// 「振り返り画面を見た時に『時間を守らなきゃ』と自分に言い聞かせる」という目的の再定義に伴い
/// FR-14（ストリーク）・FR-10（実施率）・FR-24（追加集計指標。新設）を中心とした
/// 統計ダッシュボードの算出主体に一本化した。2026-07-29より旧`ReviewViewModel`
/// （FR-16言い訳フィードバック・FR-17週次レポート）も統合済み（`periodType`を共通化）。
/// 型名`GardenViewModel`自体は変更しない（内部実装のリネームは本改訂のスコープ外。
/// design/TimeManager_basic_design.md SCR-10「実施率集計ロジック」参照）。
@MainActor
final class GardenViewModel: ObservableObject {
    @Published var periodType: ReviewPeriodType = .week {
        didSet { recalculate() }
    }
    /// 実施率タブの選択状態（2026-08-01新設、FR-10）
    @Published var rateDefinition: RateDefinition = .completion {
        didSet { recalculate() }
    }

    /// `isProtectedTime`の予定が1件でも存在するか（空状態判定用。periodTypeに依存しない）
    @Published private(set) var hasProtectedSchedule = false

    // MARK: - FR-14 ストリーク（2026-08-01改訂：達成基準を厳格化＋自己ベストを追加）

    /// 約束の時間の連続達成日数（達成基準＝遅れゼロ）。periodTypeには依存しない
    @Published private(set) var currentStreak = 0
    /// 自己ベスト（全履歴を通じての連続達成日数の最大値）
    @Published private(set) var bestStreak = 0

    // MARK: - FR-10 実施率

    /// 対象期間内に該当スケジュールが1件もない場合は`nil`（「-」表示。FR-10 Step7）
    @Published private(set) var overallRate: Int?
    @Published private(set) var categoryRates: [RateEntry] = []

    // MARK: - FR-24 追加集計指標（2026-08-01新設）

    /// ①未実施回数。対象期間内に該当する約束の時間が1件もない場合は`nil`（「-」表示）
    @Published private(set) var missedCount: Int?
    /// 未実施を数えた母数（終わった回と完了した回）
    @Published private(set) var countedOccurrences = 0
    /// 未実施が多い順に3件まで
    @Published private(set) var missedSchedules: [MissedEntry] = []
    /// 読む物を決めた約束で、読まずに始めた回が多い順に3件まで（FR-30）
    @Published private(set) var startsWithoutCode: [MissedEntry] = []
    /// 集計している期間の日付
    @Published private(set) var periodDates: [Date] = []

    var periodText: String {
        guard let first = periodDates.first, let last = periodDates.last else { return "" }
        let style = Date.FormatStyle.dateTime.month().day().weekday(.abbreviated).locale(Locale(identifier: "ja_JP"))
        return "\(first.formatted(style))〜\(last.formatted(style))"
    }
    /// ②カテゴリ別ワースト上位3件（平均遅れ時間が多い順）
    @Published private(set) var worstCategories: [RankingEntry] = []
    /// ②予定別ワースト上位3件（平均遅れ時間が多い順）
    @Published private(set) var worstSchedules: [RankingEntry] = []
    /// ③対象期間の平均遅れ時間（分）。doneの回が1件もない場合は`nil`（「-」表示）
    @Published private(set) var averageDelayMinutes: Double?
    /// ③直前の同じ長さの期間（週次なら前週、月次なら前月）の平均遅れ時間。
    /// 該当するdoneの回が1件もない場合は`nil`（この場合、差分は表示せず今期間の平均のみ表示する）
    @Published private(set) var previousAverageDelayMinutes: Double?
    /// ④対象期間で最も件数の多い言い訳理由。1件も記録がない場合は`nil`
    @Published private(set) var topExcuseReason: ExcuseReason?
    /// ④上記の件数（`topExcuseReason`が`nil`の場合は0）
    @Published private(set) var topExcuseReasonCount = 0

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-16。Gemini関連の技術的制約により保留中）
    @Published var aiComment: String?
    @Published var isLoadingComment = false
    @Published var hasExcuseRecords: Bool

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-17。同じく保留中）
    @Published var hasEnoughData = true
    @Published var weeklyReport: MockData.WeeklyReport?
    @Published var isLoadingReport = false
    @Published var reportErrorMessage: String?

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        hasExcuseRecords = firestoreService.records.contains { $0.reason != nil }

        firestoreService.$schedules
            .combineLatest(firestoreService.$records, firestoreService.$categories)
            .combineLatest(firestoreService.$appliedScheduleRows, firestoreService.$scheduleExceptions)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.recalculate()
            }
            .store(in: &cancellables)

        // 日付の変化と、遅れ時間の計算方法の昇格はFirestoreの値を変えないため、別に受け取る
        NotificationCenter.default.publisher(for: .timeManagerDataRefreshed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.recalculate() }
            .store(in: &cancellables)

        // FR-10 Step8・ERR-07（2026-07-30追加）：loadError自体はrecalculate()の対象外だが、
        // 変化時にViewが再描画されるようobjectWillChangeを転送する
        firestoreService.$loadError
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    /// FR-10 Step8・ERR-07（2026-07-30追加）
    var loadError: Bool { firestoreService.loadError }

    /// 「再読み込み」ボタン用（2026-07-30追加）
    func reload() {
        firestoreService.retryListening()
    }

    /// 対象期間（periodType）の再集計。FR-14（ストリーク）はperiodTypeに依存しないため
    /// 毎回同じ値を再計算するのみ（無駄だが、計算コスト自体は個人利用規模で無視できる）
    private func recalculate() {
        let calendar = Self.gardenCalendar
        let days = Self.periodDays(for: periodType, referenceDate: Date(), calendar: calendar)

        periodDates = days

        // 適用終了後も過去の振り返りに使うため、毎週適用の全バージョンを確認する。
        hasProtectedSchedule = firestoreService.schedules.contains {
            $0.isProtectedTime || $0.pastVersions?.contains(where: \.isProtectedTime) == true
        }
            || firestoreService.appliedScheduleRows.contains { row in
                row.versions.contains { $0.content.isProtectedTime }
            }

        let streaks = calculateStreaks(calendar: calendar)
        currentStreak = streaks.current
        bestStreak = streaks.best

        let now = Date()
        recalculateReviewRates(days: days, now: now)
        recalculateAdditionalMetrics(days: days, calendar: calendar, now: now)

        // 2026-07-30（コードレビューで発見）：initでのみ計算され`records`の変化に追従しなかった
        // stale state不具合を修正。FR-15接続後、言い訳記録が追加され次第AIコメントセクションが
        // 切り替わるようにする
        hasExcuseRecords = firestoreService.records.contains { $0.reason != nil }
    }

    // MARK: - FR-10 実施率集計

    /// `firestoreService.categories`の全件を対象に、`isProtectedTime`の該当数（分母）と
    /// `rateDefinition`に応じた達成数（分子）を全体・カテゴリ別に集計する。対象期間中に1件も
    /// 該当しなかったカテゴリは`RateEntry.rate == nil`（「-」表示）として一覧に含める。
    /// まだ終わっていない回は数えない（要件定義書「2026-12-26 バグ修正に伴う仕様変更」4）
    /// （basic_design.md SCR-10「実施率集計ロジック」参照）
    private func recalculateReviewRates(days: [Date], now: Date) {
        var overallDone = 0
        var overallTotal = 0
        var categoryDone: [String: Int] = [:]
        var categoryTotal: [String: Int] = [:]

        for day in days {
            let dateKey = day.dateKey
            for schedule in firestoreService.schedules(on: day) where schedule.isProtectedTime {
                let record = firestoreService.record(scheduleId: schedule.id, date: dateKey)
                guard Self.isCounted(schedule, on: day, record: record, now: now) else { continue }
                overallTotal += 1
                categoryTotal[schedule.categoryId, default: 0] += 1

                guard let record else { continue }

                let isAchieved: Bool
                switch rateDefinition {
                case .completion:
                    isAchieved = record.status == .done
                case .onTime:
                    isAchieved = record.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, calendar: Self.gardenCalendar, on: day) == 0
                }

                if isAchieved {
                    overallDone += 1
                    categoryDone[schedule.categoryId, default: 0] += 1
                }
            }
        }

        overallRate = Self.rate(done: overallDone, total: overallTotal)

        categoryRates = firestoreService.categories
            .map { category in
                RateEntry(
                    id: category.id,
                    label: category.name,
                    rate: Self.rate(done: categoryDone[category.id] ?? 0, total: categoryTotal[category.id] ?? 0)
                )
            }
            .sorted { Self.sortKey($0.rate) > Self.sortKey($1.rate) }
    }

    /// 完了済みか、終了時刻を過ぎた回だけを数える。前倒しで完了した回は、終了前でも数える
    static func isCounted(_ schedule: Schedule, on day: Date, record: Record?, now: Date) -> Bool {
        if record?.status == .done { return true }
        guard let interval = ScheduleTiming.interval(startDate: day, startTime: schedule.startTime, endTime: schedule.endTime) else { return false }
        return interval.end <= now
    }

    private static func rate(done: Int, total: Int) -> Int? {
        guard total > 0 else { return nil }
        return Int((Double(done) / Double(total) * 100).rounded())
    }

    /// nilを最下位として扱うための並び替え用キー
    private static func sortKey(_ rate: Int?) -> Int {
        rate ?? -1
    }

    // MARK: - FR-24 追加集計指標

    /// この先60日の中で、まだ始まっていない最初の回
    private func nextOccurrences(of ids: Set<String>, now: Date, calendar: Calendar) -> [String: ScheduleOccurrence] {
        var result: [String: ScheduleOccurrence] = [:]
        for offset in 0..<60 where result.count < ids.count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { break }
            for schedule in firestoreService.schedules(on: day) where ids.contains(schedule.id) && result[schedule.id] == nil {
                if let occurrence = ScheduleOccurrence(schedule: schedule, startDate: day, calendar: calendar), occurrence.interval.start > now {
                    result[schedule.id] = occurrence
                }
            }
        }
        return result
    }

    /// ①未実施回数・②ワーストランキング・③平均遅れ時間とその推移・④言い訳の傾向を
    /// まとめて算出する（basic_design.md SCR-10参照）
    private func recalculateAdditionalMetrics(days: [Date], calendar: Calendar, now: Date) {
        var totalProtected = 0
        var missed = 0
        var missedBySchedule: [String: (label: String, count: Int)] = [:]
        var categoryDelayTotals: [String: (label: String, total: Int, count: Int)] = [:]
        var scheduleDelayTotals: [String: (label: String, total: Int, count: Int)] = [:]
        var doneDelays: [Int] = []
        var withoutCode: [String: (label: String, count: Int)] = [:]

        for day in days {
            let dateKey = day.dateKey
            for schedule in firestoreService.schedules(on: day) where schedule.isProtectedTime {
                let record = firestoreService.record(scheduleId: schedule.id, date: dateKey)
                if record?.startMethod == .withoutCode {
                    withoutCode[schedule.id] = (label: schedule.title, count: (withoutCode[schedule.id]?.count ?? 0) + 1)
                }
                guard Self.isCounted(schedule, on: day, record: record, now: now) else { continue }
                totalProtected += 1
                if record?.status != .done {
                    missed += 1
                    missedBySchedule[schedule.id] = (label: schedule.title, count: (missedBySchedule[schedule.id]?.count ?? 0) + 1)
                }
                guard let delay = record?.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, calendar: calendar, on: day) else { continue }

                doneDelays.append(delay)

                let categoryLabel = firestoreService.categories.first { $0.id == schedule.categoryId }?.name ?? schedule.categoryId
                var categoryEntry = categoryDelayTotals[schedule.categoryId] ?? (label: categoryLabel, total: 0, count: 0)
                categoryEntry.total += delay
                categoryEntry.count += 1
                categoryDelayTotals[schedule.categoryId] = categoryEntry

                var scheduleEntry = scheduleDelayTotals[schedule.id] ?? (label: schedule.title, total: 0, count: 0)
                scheduleEntry.total += delay
                scheduleEntry.count += 1
                scheduleDelayTotals[schedule.id] = scheduleEntry
            }
        }

        missedCount = totalProtected > 0 ? missed : nil
        countedOccurrences = totalProtected
        startsWithoutCode = withoutCode.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(3)
            .map { MissedEntry(id: $0.key, label: $0.value.label, count: $0.value.count, next: nil) }
        let worstMissed = missedBySchedule.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(3)
        let upcoming = nextOccurrences(of: Set(worstMissed.map(\.key)), now: now, calendar: calendar)
        missedSchedules = worstMissed.map { MissedEntry(id: $0.key, label: $0.value.label, count: $0.value.count, next: upcoming[$0.key]) }
        worstCategories = Self.topRanking(from: categoryDelayTotals)
        worstSchedules = Self.topRanking(from: scheduleDelayTotals)
        averageDelayMinutes = doneDelays.isEmpty ? nil : Double(doneDelays.reduce(0, +)) / Double(doneDelays.count)

        let previousDays = Self.previousPeriodDays(for: periodType, referenceDate: Date(), calendar: calendar)
        var previousDoneDelays: [Int] = []
        for day in previousDays {
            let dateKey = day.dateKey
            for schedule in firestoreService.schedules(on: day) where schedule.isProtectedTime {
                guard let delay = firestoreService.record(scheduleId: schedule.id, date: dateKey)?
                    .delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, calendar: calendar, on: day)
                else { continue }
                previousDoneDelays.append(delay)
            }
        }
        previousAverageDelayMinutes = previousDoneDelays.isEmpty ? nil : Double(previousDoneDelays.reduce(0, +)) / Double(previousDoneDelays.count)

        recalculateExcuseTendency(days: days)
    }

    /// 平均遅れ時間が多い順に上位3件を返す（FR-24 Step4）
    private static func topRanking(from totals: [String: (label: String, total: Int, count: Int)]) -> [RankingEntry] {
        totals
            .map { id, entry in
                RankingEntry(id: id, label: entry.label, avgDelayMinutes: Int((Double(entry.total) / Double(entry.count)).rounded()))
            }
            .sorted { $0.avgDelayMinutes > $1.avgDelayMinutes }
            .prefix(3)
            .map { $0 }
    }

    /// ④言い訳の傾向：対象期間内の`reason`を種別ごとに集計し、最多のものをハイライトする
    /// （同数の場合は`ExcuseReason.allCases`の列挙順で先頭のものを採用。FR-24 Step10-11）
    private func recalculateExcuseTendency(days: [Date]) {
        let periodDateKeys = Set(days.map { $0.dateKey })
        var reasonCounts: [ExcuseReason: Int] = [:]
        for record in firestoreService.records where periodDateKeys.contains(record.date) {
            guard let reason = record.reason else { continue }
            reasonCounts[reason, default: 0] += 1
        }

        var bestReason: ExcuseReason?
        var bestCount = 0
        for reason in ExcuseReason.allCases {
            let count = reasonCounts[reason] ?? 0
            if count > bestCount {
                bestCount = count
                bestReason = reason
            }
        }
        topExcuseReason = bestReason
        topExcuseReasonCount = bestCount
    }

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-16）
    func loadAIComment() async {
        guard hasExcuseRecords else { return }
        isLoadingComment = true
        aiComment = await AIFeedbackService.shared.generateExcuseComment()
        isLoadingComment = false
    }

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-17）
    func loadWeeklyReport() async {
        guard hasEnoughData else { return }
        isLoadingReport = true
        reportErrorMessage = nil
        do {
            weeklyReport = try await AIFeedbackService.shared.generateWeeklyReport()
        } catch {
            reportErrorMessage = "レポートの生成に失敗しました"
        }
        isLoadingReport = false
    }

    // MARK: - FR-14 ストリーク算出

    /// 前日から過去に遡り、「達成日」（該当する約束の時間すべてが`status: done`かつ`delayMinutes == 0`。
    /// FR-14 Step2）の連続日数を求める。`currentStreak`（直近から連続している日数）と
    /// `bestStreak`（全履歴を通じての最大値。Step5）を1回の走査で同時に算出する。
    /// 該当する約束の時間が0件の日は判定から除外し、連続記録を継続扱いとする（リセットしない。Step3）
    private func calculateStreaks(calendar: Calendar) -> (current: Int, best: Int) {
        let records = Dictionary(firestoreService.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let schedulesOnDay = firestoreService.scheduleLookup(calendar: calendar)
        return StreakCalculator.calculate(
            today: Date(), calendar: calendar,
            earliestRecordedDay: firestoreService.records.filter { $0.status == .done }.map(\.date).min()
        ) { day in
            let protectedSchedules = schedulesOnDay(day).filter { $0.isProtectedTime }
            guard !protectedSchedules.isEmpty else { return nil }
            let dateKey = ScheduleTiming.dateKey(day, calendar: calendar)
            return protectedSchedules.allSatisfy { schedule in
                records["\(schedule.id)_\(dateKey)"]?
                    .delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, calendar: calendar, on: day) == 0
            }
        }
    }

    /// FR-19共通ルール#2：端末のタイムゾーン・ローカルカレンダーを基準とする（固定タイムゾーンにしない）
    private static var gardenCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // 週の集計は月曜始まり（requirements.md FR-10と同じ規則）
        return calendar
    }

    private static func periodDays(for periodType: ReviewPeriodType, referenceDate: Date, calendar: Calendar) -> [Date] {
        let component: Calendar.Component = periodType == .week ? .weekOfMonth : .month
        guard let interval = calendar.dateInterval(of: component, for: referenceDate) else { return [] }
        var days: [Date] = []
        var current = interval.start
        while current < interval.end {
            days.append(current)
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        return days
    }

    /// 直前の同じ長さの期間（週次なら前週、月次なら前月）の日付一覧（FR-24 Step8）。
    /// 現在の期間の開始日の前日を基準日にして`periodDays`を再利用することで、
    /// 月の日数差（28〜31日）を気にせず前月をそのまま算出できる
    private static func previousPeriodDays(for periodType: ReviewPeriodType, referenceDate: Date, calendar: Calendar) -> [Date] {
        let component: Calendar.Component = periodType == .week ? .weekOfMonth : .month
        guard let currentInterval = calendar.dateInterval(of: component, for: referenceDate),
              let previousReferenceDate = calendar.date(byAdding: .day, value: -1, to: currentInterval.start)
        else { return [] }
        return periodDays(for: periodType, referenceDate: previousReferenceDate, calendar: calendar)
    }
}
