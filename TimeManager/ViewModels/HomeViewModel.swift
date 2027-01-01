import Foundation
import Combine

/// FR-04一覧取得・FR-09実施記録・FR-14ストリーク計算。
@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var homeDate: Date
    @Published private(set) var daySegments: [ScheduleDaySegment] = []
    @Published private(set) var runningOccurrences: [ScheduleOccurrence] = []
    @Published private(set) var selectedRunningID: String?
    private var runningSelection = RunningRecordSelection()
    private var pendingStartSelection: String?
    private let now: () -> Date
    private var todayFollower: TodayFollower
    @Published private(set) var todaySchedules: [Schedule] = []
    @Published private(set) var todayStatuses: [String: RecordStatus] = [:]
    @Published private(set) var isOffline: Bool = false
    /// ERR-13：通知許可が`.denied`の場合にtrue（FR-19共通ルール#6）
    @Published private(set) var notificationPermissionDenied: Bool = false
    /// 今日の「約束の時間」がすべて完了になった瞬間（今回初めてになった時）に増える値。
    /// Viewはこれが変わるたびに、挿絵の中の3D花に一瞬だけの変化（全達成の演出）を再生する
    /// （2026-07-24の3D拡張・5回目。単調増加のカウンタにすることで、`Bool`と違い
    /// 「Viewが表示し終えたらfalseに戻す」ようなリセット処理が要らない）
    @Published private(set) var achievementFlourishToken = 0

    let firestoreService: FirestoreService
    /// 読み取りの画面を出し、読めたか60秒待った後に、始め方と時刻を返す（FR-30）。画面は`MainTabView`が渡す
    var presentScan: (ScheduleOccurrence, PromiseCode, @escaping (StartMethod, Date) -> Void) -> Void = { _, _, _ in }
    private let recordOwnerID: String?
    private var cancellables = Set<AnyCancellable>()
    private var wasAllProtectedDone = false
    /// 日付ごとの、その前に約束を全部やった日の合計。予定か記録が変わったら捨てる
    private var keptDays: [String: Int] = [:]

    init(firestoreService: FirestoreService = .shared, checkNotificationPermission: Bool = true, now: @escaping () -> Date = Date.init) {
        self.firestoreService = firestoreService
        recordOwnerID = firestoreService.activeRecordOwnerID
        self.now = now
        let today = now()
        homeDate = today
        todayFollower = TodayFollower(today: today)
        firestoreService.$schedules
            .combineLatest(firestoreService.$records, firestoreService.$scheduleExceptions, firestoreService.$appliedScheduleRows)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] schedules, records, _, _ in
                self?.keptDays = [:]
                self?.reload(schedules: schedules, records: records)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .timeManagerDayMayHaveChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followToday() }
            .store(in: &cancellables)

        firestoreService.$loadError
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        firestoreService.$isOffline
            .receive(on: DispatchQueue.main)
            .assign(to: &$isOffline)

        if checkNotificationPermission && !firestoreService.isMemoryOnly {
            refreshNotificationPermission()
            // 設定アプリでの変更と、初めての許可の確認に追従する
            NotificationCenter.default.publisher(for: .timeManagerDayMayHaveChanged)
                .merge(with: NotificationCenter.default.publisher(for: .timeManagerNotificationPermissionAsked))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refreshNotificationPermission() }
                .store(in: &cancellables)
        }
        firestoreService.$privateEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        firestoreService.$categories.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    private func refreshNotificationPermission() {
        Task { [weak self] in
            let status = await NotificationService.shared.authorizationStatus
            self?.notificationPermissionDenied = (status == .denied)
        }
    }

    var todayPrivateEventDisplay: PrivateEventDisplay { firestoreService.privateOccurrenceDisplay(from: homeDate, through: homeDate) }
    var todayPrivateEvents: [PrivateEventOccurrence] { todayPrivateEventDisplay.occurrences }
    var currentDate: Date { now() }
    var isDisplayingToday: Bool { Calendar.current.isDate(homeDate, inSameDayAs: currentDate) }
    func moveDay(by offset: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: offset, to: homeDate) else { return }
        showDay(date)
    }
    func showToday() { showDay(currentDate) }
    /// 起動・復帰・日付変更時：今日を表示したままなら、新しい今日へ移る
    func followToday() {
        if let today = todayFollower.destination(displayed: homeDate, now: currentDate) { showDay(today) }
    }
    func showDay(_ date: Date) {
        homeDate = date
        reload(schedules: firestoreService.schedules, records: firestoreService.records)
    }
    var loadError: Bool { firestoreService.loadError }
    func retryLoading() { firestoreService.retryListening() }

    func category(for schedule: Schedule) -> Category? {
        firestoreService.categories.first { $0.id == schedule.categoryId }
    }

    func status(for schedule: Schedule) -> RecordStatus {
        todayStatuses[schedule.id] ?? .notStarted
    }

    // MARK: - ホームの絵（FR-33）

    /// 表示している日の約束の様子
    var picturePromises: [PicturePromise] {
        let key = homeDate.dateKey
        return HomePictureState.promises(todaySchedules, on: homeDate, record: { firestoreService.record(scheduleId: $0.id, date: key) },
                                         icon: { category(for: $0)?.shownIcon })
    }
    /// 表示している日の約束のうち、計測中のものを最後に始めた時刻
    var pictureStartedAt: Date? {
        let key = homeDate.dateKey
        return todaySchedules.filter(\.isProtectedTime).compactMap { firestoreService.record(scheduleId: $0.id, date: key) }
            .filter { $0.status == .inProgress }.compactMap(\.actualStartAt).max()
    }
    /// 塔の階と、気球の旅の日数。表示している日の分の1を足す
    var pictureDays: Int {
        let key = homeDate.dateKey
        if let days = keptDays[key] { return days + 1 }
        let done = Set(firestoreService.records.filter { $0.status == .done }.map { $0.date + "_" + $0.scheduleId })
        let schedules = firestoreService.scheduleLookup(calendar: .current)
        let days = HomePictureState.keptDays(before: homeDate, doneDays: Set(done.map { String($0.prefix(10)) })) { date in
            let promises = schedules(date).filter(\.isProtectedTime), key = date.dateKey
            return !promises.isEmpty && promises.allSatisfy { done.contains(key + "_" + $0.id) }
        }
        keptDays[key] = days
        return days + 1
    }

    /// 約束の棒の1区切り
    enum PromiseMark { case done, doing, missed, yet }

    /// 表示している日の約束を、始まりの順に並べた様子。前の日に始めないまま終わったものは、できなかったとみなす
    var promiseMarks: [PromiseMark] {
        func isOver(_ schedule: Schedule) -> Bool {
            homeDate.dateKey < currentDate.dateKey
                // 0時をまたぐ約束は、終わりの時刻まで待つ
                && ScheduleTiming.interval(startDate: homeDate, startTime: schedule.startTime, endTime: schedule.endTime).map { $0.end <= currentDate } != false
        }
        return todaySchedules.filter(\.isProtectedTime).sorted { ($0.startTime, $0.id) < ($1.startTime, $1.id) }.map {
            switch status(for: $0) {
            case .done: return .done
            case .inProgress: return .doing
            case .notStarted: return isOver($0) ? .missed : .yet
            }
        }
    }

    /// 表示している日の、終えた約束の件数（2026-07-22追加）
    var protectedDoneCount: Int {
        todaySchedules.filter { $0.isProtectedTime && status(for: $0) == .done }.count
    }

    /// 今日の「約束の時間」の総数（2026-07-22追加）
    var protectedTotalCount: Int {
        todaySchedules.filter { $0.isProtectedTime }.count
    }

    /// 済マークを押した直後にアプリをバックグラウンドに回すと、Firestoreへの書き込みと
    /// フォローアップ通知の取り消しがOSに中断され、完了済みなのにフォローアップ通知が届く
    /// 不具合があった（2026-07-24発見）。`BackgroundTaskRunner`でOSに完了までの猶予をもらい、
    /// この非同期処理を確実に完了させる（2026-07-29：開始・終了2段階記録の4操作に対応）
    /// 2026-08-12改訂：Firestore書き込み後、対応するLive Activity（FR-13。「約束の時間」のみ）が
    /// あれば即座に同期する。以前はここから`LiveActivityService`を一切呼んでおらず、次回の
    /// フォアグラウンド復帰（`RootView.onForegroundActive()`のreconcile）まで反映されなかった。
    /// 特に完了済みの実績を「記録し直す」操作（`onStart`をそのまま再利用）で、この同期が無いと
    /// Live Activityが完了表示のまま取り残される不具合があった（ユーザー報告により発覚）。
    ///
    /// ⚠️ 2026-08-12・2回目のバグ修正：アプリ側（本メソッド）でスタートした記録をLive Activity
    /// 自身のストップボタンで止めても、Firestoreに反映されない不具合が発覚した。原因は
    /// `StopLiveActivityRecordIntent`が`WidgetRecordStore.markStop(...)`経由でFirestoreへの
    /// 反映をキューイングする設計だが、`markStop`は「対応する`upsertStart`済みの一時保存がある
    /// 場合のみ」動作する仕様のため（`WidgetRecordStore`参照）、アプリ側から直接Firestoreへ書き
    /// 込むだけの本メソッドでは一時保存が作られず、Live Activity側のストップが常に空振りしていた。
    /// `startRecord`で`WidgetRecordStore.upsertStart`も呼び、`stopRecord`/`cancelRecord`では
    /// アプリ側で完結したことを示すため同じキーを消去するよう修正した
    ///
    /// 2026-12-26：圏外では書込みの完了通知が届かず、後始末が動かなかった。保留・書込み・
    /// Live Activityの順序は`RecordOperationRunner`に移した（詳細設計13-3）
    func status(for occurrence: ScheduleOccurrence) -> RecordStatus {
        firestoreService.record(scheduleId: occurrence.schedule.id, date: occurrence.startDateKey)?.status ?? .notStarted
    }
    func record(for occurrence: ScheduleOccurrence) -> Record? {
        firestoreService.record(scheduleId: occurrence.schedule.id, date: occurrence.startDateKey)
    }
    func delayText(for occurrence: ScheduleOccurrence) -> String? {
        guard let minutes = record(for: occurrence)?.delayMinutes(scheduleStartTime: occurrence.schedule.startTime, scheduleEndTime: occurrence.schedule.endTime) else { return nil }
        return minutes > 0 ? "\(minutes)分の遅れ" : "遅れなし"
    }
    /// 読む物を決めた約束では、先に読み取りの画面を出す。記録するのは読めた後
    func startRecord(for occurrence: ScheduleOccurrence) {
        guard let code = occurrence.schedule.promiseSupport.code else { return writeRecord(occurrence, operation: .inProgress) }
        func canStart(at date: Date) -> Bool {
            WidgetScheduleEntry.canStart(dateKey: occurrence.startDateKey, interval: occurrence.interval, now: date)
        }
        let wasOpen = canStart(at: now())
        presentScan(occurrence, code) { [weak self] method, time in
            // 開いたまま日が変わった画面から、終わった回を始めない（ERR-45）
            guard !wasOpen || canStart(at: time) else {
                return OperationBanner.failure("「\(occurrence.schedule.title)」は終わったので、開始を記録しませんでした")
            }
            self?.writeRecord(occurrence, operation: .inProgress, method: method, at: time)
        }
    }
    /// アプリの外で押された「開始」の回。もう始めたか、なくなったか、終わった日の回では`nil`
    func occurrence(for request: StartRequest) -> ScheduleOccurrence? {
        guard let date = Date.mockDateFormatter.date(from: request.dateKey),
              let schedule = firestoreService.schedules(on: date).first(where: { $0.id == request.scheduleId }), schedule.isProtectedTime,
              let occurrence = ScheduleOccurrence(schedule: schedule, startDate: date), status(for: occurrence) == .notStarted,
              WidgetScheduleEntry.canStart(dateKey: request.dateKey, interval: occurrence.interval, now: now()) else { return nil }
        return occurrence
    }
    func stopRecord(for occurrence: ScheduleOccurrence) { writeRecord(occurrence, operation: .done) }
    func cancelRecord(for occurrence: ScheduleOccurrence) { writeRecord(occurrence, operation: .notStarted) }
    func selectRunningRecord(_ id: String) {
        runningSelection.select(id)
        selectedRunningID = runningSelection.id
    }
    private func selectStartedRecord(_ id: String) {
        pendingStartSelection = id
        updateRunningRecords(records: firestoreService.records)
    }
    private func writeRecord(_ occurrence: ScheduleOccurrence, operation: RecordStatus, method: StartMethod? = nil, at time: Date? = nil) {
        guard let ownerID = recordOwnerID, ownerID == firestoreService.activeRecordOwnerID,
              RecordOperationPolicy.allows(operation, occurrence: occurrence, record: record(for: occurrence),
                                          isDisplayingToday: isDisplayingToday, isMemoryOnly: firestoreService.isMemoryOnly) else { return }
        let timestamp = time ?? now()
        let previous = record(for: occurrence)
        BackgroundTaskRunner.run(name: "Home.record") { [weak self, firestoreService] in
            let schedule = occurrence.schedule
            let key = occurrence.startDateKey
            let accepted = await RecordOperationRunner.run(
                operation,
                target: .init(ownerID: ownerID, scheduleId: schedule.id, dateKey: key),
                at: timestamp,
                method: method,
                store: .shared,
                currentOwner: { firestoreService.activeRecordOwnerID },
                localStateChanged: {
                    await LiveActivityService.shared.syncAfterRecordChange(for: schedule, ownerID: ownerID, startDate: occurrence.date)
                },
                write: {
                    switch operation {
                    case .inProgress:
                        try await firestoreService.startRecord(scheduleId: schedule.id, date: key, ownerID: ownerID, at: timestamp, method: method)
                    case .done:
                        try await firestoreService.stopRecord(scheduleId: schedule.id, date: key, ownerID: ownerID, at: timestamp)
                    case .notStarted:
                        try await firestoreService.cancelRecord(scheduleId: schedule.id, date: key, ownerID: ownerID)
                    }
                }
            )
            guard accepted else { return }
            if operation == .inProgress { self?.selectStartedRecord(occurrence.id) }
            else if let message = Self.resultMessage(operation, occurrence: occurrence, previous: previous, at: timestamp) { OperationBanner.success(message) }
        }
    }
    /// ストップの後の知らせ。遅れはバッジと同じ計算にする。開始と取消は画面を見れば分かるので出さない（詳細設計16-4）
    static func resultMessage(_ operation: RecordStatus, occurrence: ScheduleOccurrence, previous: Record?, at timestamp: Date) -> String? {
        guard operation == .done else { return nil }
        var record = Record(scheduleId: occurrence.schedule.id, date: occurrence.startDateKey, status: .done)
        record.actualStartAt = previous?.actualStartAt
        record.actualEndAt = timestamp
        guard let delay = record.delayMinutes(scheduleStartTime: occurrence.schedule.startTime, scheduleEndTime: occurrence.schedule.endTime) else { return nil }
        return "「\(occurrence.schedule.title)」：" + (delay > 0 ? "\(delay)分の遅れで終わりました" : "遅れなしで終わりました")
    }
    private func occurrence(for schedule: Schedule) -> ScheduleOccurrence? {
        ScheduleOccurrence(schedule: schedule, startDate: homeDate)
    }
    func startRecord(for schedule: Schedule) { if let value = occurrence(for: schedule) { startRecord(for: value) } }
    func stopRecord(for schedule: Schedule) { if let value = occurrence(for: schedule) { stopRecord(for: value) } }
    func cancelRecord(for schedule: Schedule) { if let value = occurrence(for: schedule) { cancelRecord(for: value) } }
    func actualStartAt(for schedule: Schedule) -> Date? { occurrence(for: schedule).flatMap { record(for: $0)?.actualStartAt } }
    func actualEndAt(for schedule: Schedule) -> Date? { occurrence(for: schedule).flatMap { record(for: $0)?.actualEndAt } }
    func scheduledEndDate(for schedule: Schedule) -> Date? { occurrence(for: schedule)?.interval.end }
    func delayText(for schedule: Schedule) -> String? { occurrence(for: schedule).flatMap { delayText(for: $0) } }

    private func reload(schedules: [Schedule], records: [Record]) {
        updateRunningRecords(records: records)
        let today = homeDate
        daySegments = firestoreService.segments(on: today)
        let todayKey = today.dateKey
        todaySchedules = firestoreService.schedules(on: today)
        var statuses: [String: RecordStatus] = [:]
        for schedule in todaySchedules {
            statuses[schedule.id] = records.first { $0.scheduleId == schedule.id && $0.date == todayKey }?.status ?? .notStarted
        }
        todayStatuses = statuses

        // 「約束の時間」がすべて完了になった瞬間（今回初めてtrueになった時）だけ演出する
        let protectedSchedules = todaySchedules.filter { $0.isProtectedTime }
        let isAllProtectedDone = !protectedSchedules.isEmpty
            && protectedSchedules.allSatisfy { statuses[$0.id] == .done }
        if isDisplayingToday && isAllProtectedDone && !wasAllProtectedDone {
            achievementFlourishToken += 1
        }
        wasAllProtectedDone = isAllProtectedDone
    }

    private func updateRunningRecords(records: [Record]) {
        runningOccurrences = RunningRecordOccurrences.resolve(records: records) { firestoreService.schedules(on: $0) }
        runningSelection.update(runningOccurrences.map(\.id))
        if let pendingStartSelection, runningOccurrences.contains(where: { $0.id == pendingStartSelection }) {
            runningSelection.select(pendingStartSelection)
            self.pendingStartSelection = nil
        }
        selectedRunningID = runningSelection.id
    }
}
