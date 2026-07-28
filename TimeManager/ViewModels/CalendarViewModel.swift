import Foundation
import Combine

/// FR-05月間カレンダー表示・選択日のスケジュール一覧取得ロジック。
@MainActor
final class CalendarViewModel: ObservableObject {
    @Published var targetDate = Date()

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService

        // `hasSchedule(on:)`等はfirestoreServiceを都度読みに行くだけで独自の@Publishedを
        // 持たないため、schedules/scheduleExceptions/records側の変更をこのVM自身の
        // objectWillChangeへ転送しないと、SCR-04で編集して戻ってきてもカレンダーの色点や
        // 一覧が再描画されない（`targetDate`が変わる＝別の日付をタップするまで反映されない）
        // 不具合があった（2026-07-24発見）。HomeViewModel等と同様の購読を追加する
        firestoreService.$schedules
            .combineLatest(firestoreService.$scheduleExceptions, firestoreService.$records)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func hasSchedule(on date: Date) -> Bool {
        !firestoreService.schedules(on: date).isEmpty
    }

    func schedules(on date: Date) -> [Schedule] {
        firestoreService.schedules(on: date)
    }

    func category(for schedule: Schedule) -> Category? {
        firestoreService.categories.first { $0.id == schedule.categoryId }
    }

    func selectDate(_ date: Date) {
        targetDate = date
    }

    /// 前月・翌月へ移動する（2026-07-22追加。月切替のページめくり演出のトリガー元）
    func moveMonth(by offset: Int) {
        guard let newDate = Calendar.current.date(byAdding: .month, value: offset, to: targetDate) else { return }
        targetDate = newDate
    }

    /// その日の「誓いの時間」がすべて完了しているか（1件もない日はfalse）。
    /// 月間カレンダーの達成日スタンプに使う（2026-07-22追加）
    func isFullyCompleted(on date: Date) -> Bool {
        let protectedSchedules = firestoreService.schedules(on: date).filter { $0.isProtectedTime }
        guard !protectedSchedules.isEmpty else { return false }
        let dateKey = date.dateKey
        return protectedSchedules.allSatisfy { schedule in
            firestoreService.records.first { $0.scheduleId == schedule.id && $0.date == dateKey }?.status == .done
        }
    }

    /// 表示中の月について「誓いの時間」の達成率（%）。該当する予定が1件もない月は`nil`
    /// （ヘッダーのミニ円相リングに使う。2026-07-22追加）
    var monthlyProtectedRate: Int? {
        let calendar = Calendar(identifier: .gregorian)
        guard let monthInterval = calendar.dateInterval(of: .month, for: targetDate) else { return nil }
        var done = 0
        var total = 0
        var current = monthInterval.start
        while current < monthInterval.end {
            let protectedSchedules = firestoreService.schedules(on: current).filter { $0.isProtectedTime }
            total += protectedSchedules.count
            let dateKey = current.dateKey
            done += protectedSchedules.filter { schedule in
                firestoreService.records.first { $0.scheduleId == schedule.id && $0.date == dateKey }?.status == .done
            }.count
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        guard total > 0 else { return nil }
        return Int((Double(done) / Double(total) * 100).rounded())
    }
}
