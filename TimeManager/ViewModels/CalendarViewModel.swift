import Foundation
import Combine

/// カレンダー画面の予定フィルター（2026-08-07新設。FR-05）。画面のローカル状態のみで、
/// Firestoreへの保存・クエリ変更は行わない（既存の`schedules(on:)`の結果に対して
/// クライアント側で`.filter`をかけるだけの軽量な実装）
enum ScheduleFilter: CaseIterable, Hashable {
    case all
    case protectedOnly
    case nonProtectedOnly
    case privateOnly

    var label: String {
        switch self {
        case .all: return "すべて"
        case .protectedOnly: return "約束の時間のみ"
        case .nonProtectedOnly: return "約束以外の時間のみ"
        case .privateOnly: return "プライベート"
        }
    }

    func matches(_ schedule: Schedule) -> Bool {
        switch self {
        case .all: return true
        case .protectedOnly: return schedule.isProtectedTime
        case .nonProtectedOnly: return !schedule.isProtectedTime
        case .privateOnly: return false
        }
    }
}

/// FR-05月間カレンダー表示・選択日のスケジュール一覧取得ロジック。
@MainActor
final class CalendarViewModel: ObservableObject {
    @Published var targetDate = Date()
    /// 予定の絞り込み条件（2026-08-07新設）。画面のローカル状態のみで、既定は`all`
    @Published var scheduleFilter: ScheduleFilter = .all

    let firestoreService: FirestoreService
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
            .combineLatest(firestoreService.$loadError, firestoreService.$privateEvents)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    /// FR-05 Step5・ERR-07（2026-07-30追加）
    var loadError: Bool { firestoreService.loadError }

    /// 「再読み込み」ボタン用（2026-07-30追加）
    func reload() {
        firestoreService.retryListening()
    }

    func hasSchedule(on date: Date) -> Bool {
        !entries(on: date).isEmpty
    }

    /// 2026-08-07：`scheduleFilter`による絞り込みを適用する。Firestore側のクエリは変更せず、
    /// 取得済みの結果にクライアント側で`.filter`をかけるだけ（月表示のマーカー・日表示の一覧の
    /// 両方がこのメソッドを経由するため、絞り込みは自動的に両方へ反映される）
    func schedules(on date: Date) -> [Schedule] {
        firestoreService.schedules(on: date).filter { scheduleFilter.matches($0) }
    }

    func entries(on date: Date) -> [CalendarEntry] {
        let privateEntries = (scheduleFilter == .all || scheduleFilter == .privateOnly)
            ? firestoreService.privateEvents(on: date).map(CalendarEntry.privateEvent) : []
        return privateEntries + schedules(on: date).map(CalendarEntry.schedule)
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

    // 2026-08-01：達成日の「済」印（`isFullyCompleted`）・月間達成率のミニ円相
    // （`monthlyProtectedRate`）はユーザー要望により廃止した。他画面から参照されておらず
    // 完全に不要になったため削除した（呼び出し元はCalendarView.swiftのみだったことをgrepで確認済み）
}


enum CalendarEntry: Identifiable, Hashable {
    case schedule(Schedule)
    case privateEvent(PrivateEvent)
    var id: String {
        switch self {
        case .schedule(let value): return "schedule_" + value.id
        case .privateEvent(let value): return "private_" + value.id
        }
    }
    var title: String {
        switch self {
        case .schedule(let value): return value.title
        case .privateEvent(let value): return value.title
        }
    }
}
