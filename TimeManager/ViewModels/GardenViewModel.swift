import Foundation
import Combine

/// FR-21「誓いの庭」：対象期間の全「誓いの時間」の済マークの遅れを1つに集約し、
/// 一輪の花の状態に変換する。`ReviewViewModel`とは独立した`periodType`を持つ（別画面のため）。
@MainActor
final class GardenViewModel: ObservableObject {
    @Published var periodType: ReviewPeriodType = .week {
        didSet { recalculate() }
    }
    /// 全誓いの平均遅れ分数（判定対象が1件もない場合はnil）
    @Published private(set) var averageDelayMinutes: Double?
    /// `averageDelayMinutes`から決まる一輪の花の状態
    @Published private(set) var health: PlantHealth = .bud
    /// `isProtectedTime`の予定が1件でも存在するか（空状態判定用）
    @Published private(set) var hasProtectedSchedule = false
    /// 誓いの時間の連続達成日数（FR-14。2026-07-24追加。`periodType`には依存しない）
    @Published private(set) var currentStreak = 0

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    /// 未実施のまま開始時刻を過ぎた回に計上する固定の最大ペナルティ（分）。
    /// 「何もしないことが最も悪い結果になる」ようにするための値（basic_design.md SCR-10参照）
    private static let maxDelayPenaltyMinutes: Double = 180
    /// ストリーク遡及の安全上限日数（データ不整合等による無限ループを防ぐための保険。実用上は
    /// 到達しない）
    private static let streakLookbackLimitDays = 3650

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        firestoreService.$schedules
            .combineLatest(firestoreService.$records)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.recalculate()
            }
            .store(in: &cancellables)
    }

    /// 対象期間内で開始時刻を過ぎた「誓いの時間」の全該当回の遅れを集約し、平均と花の状態を求める。
    private func recalculate() {
        let calendar = Self.gardenCalendar
        let days = Self.periodDays(for: periodType, referenceDate: Date(), calendar: calendar)
        let now = Date()
        var delays: [Double] = []

        for day in days {
            let dateKey = day.dateKey
            for schedule in firestoreService.schedules(on: day) where schedule.isProtectedTime {
                guard let startDate = Self.combine(date: day, timeString: schedule.startTime, calendar: calendar),
                      startDate < now else { continue }
                let record = firestoreService.record(scheduleId: schedule.id, date: dateKey)
                if record?.status == .done, let completedAt = record?.completedAt {
                    delays.append(max(0, completedAt.timeIntervalSince(startDate)) / 60)
                } else {
                    delays.append(Self.maxDelayPenaltyMinutes)
                }
            }
        }

        hasProtectedSchedule = firestoreService.schedules.contains { $0.isProtectedTime }
        averageDelayMinutes = delays.isEmpty ? nil : delays.reduce(0, +) / Double(delays.count)
        health = Self.health(for: averageDelayMinutes)
        currentStreak = calculateStreak(calendar: calendar)
    }

    /// 前日から過去に遡り、誓いの時間がすべて`done`だった連続日数を数える（FR-14）。
    /// 該当する誓いの時間が0件の日は判定から除外し、連続記録を継続扱いとする（リセットしない）。
    /// 当日分は実施中のため判定に含めない
    private func calculateStreak(calendar: Calendar) -> Int {
        var streak = 0
        guard var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())) else {
            return 0
        }

        for _ in 0..<Self.streakLookbackLimitDays {
            let protectedSchedules = firestoreService.schedules(on: day).filter { $0.isProtectedTime }
            guard !protectedSchedules.isEmpty else {
                guard let previousDay = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = previousDay
                continue
            }

            let dateKey = day.dateKey
            let allDone = protectedSchedules.allSatisfy {
                firestoreService.record(scheduleId: $0.id, date: dateKey)?.status == .done
            }
            guard allDone else { break }

            streak += 1
            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previousDay
        }

        return streak
    }

    private static func health(for average: Double?) -> PlantHealth {
        guard let average else { return .bud }
        if average <= 5 { return .thriving }
        if average <= 30 { return .wilting }
        return .withered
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

    private static func combine(date: Date, timeString: String, calendar: Calendar) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }
}
