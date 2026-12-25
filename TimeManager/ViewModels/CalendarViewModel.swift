import Foundation
import Combine

/// FR-05月間カレンダー表示・選択日のスケジュール一覧取得ロジック。
@MainActor
final class CalendarViewModel: ObservableObject {
    @Published var targetDate = Date() { didSet { dateSelectionRevision &+= 1 } }
    @Published private(set) var dateSelectionRevision = 0
    let firestoreService: FirestoreService
    private var todayFollower = TodayFollower(today: Date())
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        NotificationCenter.default.publisher(for: .timeManagerDayMayHaveChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followToday() }
            .store(in: &cancellables)

        // `hasSchedule(on:)`等はfirestoreServiceを都度読みに行くだけで独自の@Publishedを
        // 持たないため、schedules/scheduleExceptions/records側の変更をこのVM自身の
        // objectWillChangeへ転送しないと、SCR-04で編集して戻ってきてもカレンダーの色点や
        // 一覧が再描画されない（`targetDate`が変わる＝別の日付をタップするまで反映されない）
        // 不具合があった（2026-07-24発見）。HomeViewModel等と同様の購読を追加する
        firestoreService.$schedules
            .combineLatest(firestoreService.$scheduleExceptions, firestoreService.$records, firestoreService.$appliedScheduleRows)
            .combineLatest(firestoreService.$loadError, firestoreService.$privateEvents)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        firestoreService.$categories.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    /// FR-05 Step5・ERR-07（2026-07-30追加）
    var loadError: Bool { firestoreService.loadError }

    /// 「再読み込み」ボタン用（2026-07-30追加）
    func reload() {
        firestoreService.retryListening()
    }

    func hasSchedule(on date: Date) -> Bool { !firestoreService.privateOccurrences(on: date).isEmpty }
    func schedules(on date: Date) -> [Schedule] { firestoreService.schedules(on: date) }
    func entries(on date: Date) -> [CalendarEntry] { firestoreService.privateOccurrences(on: date).map(CalendarEntry.privateEvent) }
    var daySegments: [ScheduleDaySegment] { firestoreService.segments(on: targetDate) }

    func category(for schedule: Schedule) -> Category? {
        firestoreService.categories.first { $0.id == schedule.categoryId }
    }

    /// 起動・復帰・日付変更時：今日を選んだままなら、新しい今日へ移る
    func followToday(now: Date = Date()) {
        if let today = todayFollower.destination(displayed: targetDate, now: now) { targetDate = today }
    }

    func selectDate(_ date: Date) {
        targetDate = date
    }

    /// 前月・翌月へ移動する（2026-07-22追加。月切替のページめくり演出のトリガー元）
    func moveMonth(by offset: Int) {
        guard let newDate = SchedulePageNavigation.movingMonth(from: targetDate, by: offset) else { return }
        targetDate = newDate
    }

    // 2026-08-01：達成日の「済」印（`isFullyCompleted`）・月間達成率のミニ円相
    // （`monthlyProtectedRate`）はユーザー要望により廃止した。他画面から参照されておらず
    // 完全に不要になったため削除した（呼び出し元はCalendarView.swiftのみだったことをgrepで確認済み）
}


enum CalendarEntry: Identifiable, Hashable {
    case schedule(Schedule)
    case privateEvent(PrivateEventOccurrence)
    var id: String {
        switch self {
        case .schedule(let value): return "schedule_" + value.id
        case .privateEvent(let value): return "private_" + value.id
        }
    }
    var title: String {
        switch self {
        case .schedule(let value): return value.title
        case .privateEvent(let value): return value.content.title
        }
    }
}
