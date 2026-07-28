import Foundation
import Combine

enum ReviewPeriodType: String, CaseIterable {
    case week = "週次"
    case month = "月次"
}

/// カテゴリ別実施率の1行分。`rate`が`nil`の場合は対象期間中に該当する予定が
/// 1件もなかったことを表し、画面上は「-」として表示する（FR-10 Step6）
struct RateEntry: Identifiable {
    let id: String
    let label: String
    let rate: Int?
}

/// FR-10実施率集計・FR-16言い訳フィードバック・FR-17週次レポート生成ロジック。
@MainActor
final class ReviewViewModel: ObservableObject {
    @Published var periodType: ReviewPeriodType = .week {
        didSet { recalculateRates() }
    }

    @Published var aiComment: String?
    @Published var isLoadingComment = false
    @Published var hasExcuseRecords: Bool
    @Published var hasEnoughData = true

    @Published var weeklyReport: MockData.WeeklyReport?
    @Published var isLoadingReport = false
    @Published var reportErrorMessage: String?

    /// 対象期間内に該当スケジュールが1件もない場合は`nil`（「-」表示。FR-10 Step6）
    @Published private(set) var overallRate: Int?
    @Published private(set) var categoryRates: [RateEntry] = []

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        hasExcuseRecords = firestoreService.records.contains { $0.reason != nil }

        firestoreService.$schedules
            .combineLatest(firestoreService.$records, firestoreService.$categories)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.recalculateRates()
            }
            .store(in: &cancellables)
    }

    /// 対象期間（週次＝今日を含む月曜〜日曜、月次＝今日を含む月の1日〜末日）について、
    /// `firestoreService.schedules(on:)`（繰り返しパターン・この回のみ削除を反映済み）のうち
    /// **「誓いの時間」（`isProtectedTime`）のみ**を対象に、該当数（分母）と完了数（分子）を
    /// 全体・カテゴリ別に集計する。カテゴリは現存する全件を対象にし、対象期間中に1件も該当
    /// （誓いの時間として）しなかったものは`RateEntry.rate == nil`（「-」表示）として一覧に含める
    /// （basic_design.md SCR-06参照）。スケジュール別内訳はカテゴリ別と情報が重複しわかりにくいとの
    /// 指摘のため2026-07-22に廃止した。
    ///
    /// 2026-07-24：分母を誓いの時間のみに変更した。完了操作（済マーク）が誓いの時間にしか
    /// 付けられない仕様のため、誓いの時間ではない予定を分母に含めると実施率が不当に下がる
    /// 不具合があった（FR-14の仕様再確認時に発覚。requirements.md FR-10参照）
    private func recalculateRates() {
        let calendar = Self.reviewCalendar
        let days = Self.periodDays(for: periodType, referenceDate: Date(), calendar: calendar)

        var overallDone = 0
        var overallTotal = 0
        var categoryDone: [String: Int] = [:]
        var categoryTotal: [String: Int] = [:]

        for day in days {
            let dateKey = day.dateKey
            for schedule in firestoreService.schedules(on: day) where schedule.isProtectedTime {
                overallTotal += 1
                categoryTotal[schedule.categoryId, default: 0] += 1

                let isDone = firestoreService.records.first {
                    $0.scheduleId == schedule.id && $0.date == dateKey
                }?.status == .done

                if isDone {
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

    /// FR-19共通ルール#2：端末のタイムゾーン・ローカルカレンダーを基準とする（固定タイムゾーンにしない）
    private static var reviewCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // 週の集計は月曜始まり（requirements.md FR-10）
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

    private static func rate(done: Int, total: Int) -> Int? {
        guard total > 0 else { return nil }
        return Int((Double(done) / Double(total) * 100).rounded())
    }

    /// nilを最下位として扱うための並び替え用キー
    private static func sortKey(_ rate: Int?) -> Int {
        rate ?? -1
    }

    func loadAIComment() async {
        guard hasExcuseRecords else { return }
        isLoadingComment = true
        aiComment = await AIFeedbackService.shared.generateExcuseComment()
        isLoadingComment = false
    }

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
}
