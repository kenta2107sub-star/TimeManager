import Foundation
import Combine

/// FR-04一覧取得・FR-09実施記録・FR-14ストリーク計算。
@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var todaySchedules: [Schedule] = []
    @Published private(set) var todayStatuses: [String: RecordStatus] = [:]
    @Published private(set) var isOffline: Bool = false
    /// ERR-13：通知許可が`.denied`の場合にtrue（FR-19共通ルール#6）
    @Published private(set) var notificationPermissionDenied: Bool = false
    /// 今日の「誓いの時間」がすべて完了になった瞬間（今回初めてになった時）に増える値。
    /// Viewはこれが変わるたびに、挿絵の中の3D花に一瞬だけの変化（全達成の演出）を再生する
    /// （2026-07-24の3D拡張・5回目。単調増加のカウンタにすることで、`Bool`と違い
    /// 「Viewが表示し終えたらfalseに戻す」ようなリセット処理が要らない）
    @Published private(set) var achievementFlourishToken = 0

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()
    private var wasAllProtectedDone = false

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        firestoreService.$schedules
            .combineLatest(firestoreService.$records)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] schedules, records in
                self?.reload(schedules: schedules, records: records)
            }
            .store(in: &cancellables)

        firestoreService.$isOffline
            .receive(on: DispatchQueue.main)
            .assign(to: &$isOffline)

        Task { [weak self] in
            let status = await NotificationService.shared.authorizationStatus
            self?.notificationPermissionDenied = (status == .denied)
        }
    }

    func category(for schedule: Schedule) -> Category? {
        firestoreService.categories.first { $0.id == schedule.categoryId }
    }

    func status(for schedule: Schedule) -> RecordStatus {
        todayStatuses[schedule.id] ?? .notDone
    }

    /// 今日の「誓いの時間」の達成率（%）。誓いの時間が1件もない日は`nil`（見出しの円相リングで使用。
    /// 済マークは誓いの時間にしか付けられないため、分母は誓いの時間の件数のみとする。2026-07-22追加）
    var protectedTodayRate: Int? {
        guard protectedTotalCount > 0 else { return nil }
        return Int((Double(protectedDoneCount) / Double(protectedTotalCount) * 100).rounded())
    }

    /// 見出しの分数表示（例：2/3）・挿絵の花の数に使う、今日の「誓いの時間」の達成件数（2026-07-22追加）
    var protectedDoneCount: Int {
        todaySchedules.filter { $0.isProtectedTime && status(for: $0) == .done }.count
    }

    /// 今日の「誓いの時間」の総数（2026-07-22追加）
    var protectedTotalCount: Int {
        todaySchedules.filter { $0.isProtectedTime }.count
    }

    /// 済マークを押した直後にアプリをバックグラウンドに回すと、Firestoreへの書き込みと
    /// フォローアップ通知の取り消し（`setRecord`内から呼ばれる）がOSに中断され、
    /// 完了済みなのにフォローアップ通知が届く不具合があった（2026-07-24発見）。
    /// `BackgroundTaskRunner`でOSに完了までの猶予をもらい、この非同期処理を確実に完了させる
    func toggleStatus(for schedule: Schedule) {
        let next: RecordStatus = status(for: schedule) == .done ? .notDone : .done
        BackgroundTaskRunner.run(name: "toggleStatus") { [firestoreService] in
            try? await firestoreService.setRecord(scheduleId: schedule.id, date: Date().dateKey, status: next)
        }
    }

    /// 済マークの左に表示する遅れ時間の状態（2026-07-24追加。SCR-03参照）
    enum DelayBadge: Equatable {
        case late(minutes: Int)
        case early

        var text: String {
            switch self {
            case .late(let minutes): return "\(minutes)分遅れ"
            case .early: return "早め！"
            }
        }
    }

    /// 未実施、または`completedAt`が未取得の場合は`nil`（何も表示しない）
    func delayBadge(for schedule: Schedule) -> DelayBadge? {
        guard status(for: schedule) == .done,
              let completedAt = firestoreService.record(scheduleId: schedule.id, date: Date().dateKey)?.completedAt,
              let startDate = Self.combine(date: Date(), timeString: schedule.startTime, calendar: Calendar.current)
        else { return nil }

        let minutes = completedAt.timeIntervalSince(startDate) / 60
        guard minutes > 0 else { return .early }
        return .late(minutes: Int(minutes.rounded()))
    }

    private static func combine(date: Date, timeString: String, calendar: Calendar) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }

    private func reload(schedules: [Schedule], records: [Record]) {
        let today = Date()
        let todayKey = today.dateKey
        todaySchedules = firestoreService.schedules(on: today)
        var statuses: [String: RecordStatus] = [:]
        for schedule in todaySchedules {
            statuses[schedule.id] = records.first { $0.scheduleId == schedule.id && $0.date == todayKey }?.status ?? .notDone
        }
        todayStatuses = statuses

        // 「誓いの時間」がすべて完了になった瞬間（今回初めてtrueになった時）だけ演出する
        let protectedSchedules = todaySchedules.filter { $0.isProtectedTime }
        let isAllProtectedDone = !protectedSchedules.isEmpty
            && protectedSchedules.allSatisfy { statuses[$0.id] == .done }
        if isAllProtectedDone && !wasAllProtectedDone {
            achievementFlourishToken += 1
        }
        wasAllProtectedDone = isAllProtectedDone
    }
}
