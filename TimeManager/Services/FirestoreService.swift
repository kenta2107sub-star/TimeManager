import Foundation
import Combine
import FirebaseFirestore

/// FR-04 Step4・ERR-11（2026-07-30追加。コードレビューでdetailed_design.md 2-3節が定義していた
/// この型がコードに存在しないことが発覚したため実装した）
enum FirestoreServiceError: Error {
    /// 更新・削除対象のドキュメントが存在しない（同時編集等で既に削除されている）
    case documentNotFound
    case unauthenticated
    /// 単発へ変えた日付が、変更の効き始める日より前。保存しても、どの日にも表示されない
    case dateBeforeChangeTakesEffect(String)
    /// 今日の約束を、今日のうちに変える・削除する操作（FR-32）
    case promiseTodayIsFixed
    /// 終わる日が決まっている予定の「今後すべて」。受け付けると、明日からの予定と二重になるか、消した予定が戻る
    case alreadyEnds
}

/// schedules/categories/records/scheduleExceptionsのCRUD共通処理。
/// FR-01（本実装）でstartListening/stopListening/seedDefaultCategoriesをFirestore接続化。
/// それ以外のCRUDメソッドは対応FR（FR-03/04/09/10/11/14/15）実装時にFirestore接続化する（インメモリのまま）。
final class FirestoreService: ObservableObject {
    /// アプリ実行時に使う共有インスタンス。サインイン前・サインアウト後は空のまま
    static let shared = FirestoreService(schedules: [], categories: [], records: [])

    @Published private(set) var privateEvents: [PrivateEvent]
    @Published private(set) var schedules: [Schedule]
    @Published private(set) var categories: [Category]
    @Published private(set) var records: [Record]
    @Published private(set) var scheduleExceptions: [ScheduleException] = []
    @Published private(set) var savedSchedules: [SavedSchedule] = []
    @Published private(set) var appliedScheduleRows: [AppliedScheduleRow] = []
    /// FR-19共通ルール#3・NF-04：4コレクションいずれかが`isFromCache`（オフラインキャッシュ由来）の間はtrue
    @Published private(set) var isOffline: Bool = false
    /// FR-05 Step5・FR-10 Step7・ERR-07（2026-07-30追加。コードレビューで発見：リスナーの
    /// エラーはログに残るのみでView層に伝播する経路がなかった）。4コレクションいずれかの
    /// リスナーが（オフラインキャッシュではなく）真のエラーを返した場合にtrueになる
    @Published private(set) var loadError: Bool = false

    private lazy var db = Firestore.firestore()
    // Explicit injection keeps tests and the DEBUG demo away from Firebase.
    enum PrivateEventMutation { case add(PrivateEvent), update(PrivateEvent), delete(String) }
    enum MemoryMutation { case addSchedule(Schedule), updateSchedule(Schedule), deleteSchedule(String), exception(ScheduleException), addCategory(Category), updateCategory(Category), deleteCategory(String) }
    private let memoryWrite: ((MemoryMutation) async throws -> Void)?
    var isMemoryOnly: Bool { privateEventWrite != nil || memoryWrite != nil || savedScheduleUserID != nil }
    private let privateEventWrite: ((PrivateEventMutation) async throws -> Void)?
    private let savedScheduleUserID: String?
    private var memoryScheduleRevision: Int64 = 0
    private var memorySavedScheduleOperations: [String: SavedScheduleOperation] = [:]
    private var currentUserId: String?
    private var hasResolvedNotificationSession = false
    var privateEventOwnerID: String? { currentUserId }

    @MainActor
    var activeRecordOwnerID: String? {
        guard !isMemoryOnly, let currentUserId,
              currentUserId == FirebaseAuthService.shared.currentUserId else { return nil }
        return currentUserId
    }

    @MainActor
    var notificationOwnerID: String? {
        // コールドスタートでは通知タップがRootViewのセッション確認より先に届く。
        if !hasResolvedNotificationSession { return FirebaseAuthService.shared.currentUserId }
        return activeRecordOwnerID
    }

    @MainActor
    private func requireRecordOwner(_ ownerID: String) throws -> String {
        guard ownerID == activeRecordOwnerID else { throw FirestoreServiceError.unauthenticated }
        return ownerID
    }

    func requirePrivateEventOwner(_ openedOwner: String?) throws -> String {
        guard let openedOwner, openedOwner == currentUserId else { throw FirestoreServiceError.unauthenticated }
        return openedOwner
    }
    private var scheduleListener: ListenerRegistration?
    private var categoryListener: ListenerRegistration?
    private var recordListener: ListenerRegistration?
    private var privateEventListener: ListenerRegistration?
    private var privateEventIsFromCache = false
    private var privateEventLoadFailed = false
    private var exceptionListener: ListenerRegistration?
    private var appliedScheduleListener: ListenerRegistration?
    private var savedScheduleListener: ListenerRegistration?
    private var listenerGeneration = UUID()
    @MainActor private var isDeletingCategory = false
    @MainActor private var categoryDeletionWaiters: [CheckedContinuation<Void, Never>] = []
    private var notificationSnapshots: Set<String> = []
    private var localSnapshots: Set<String> = []
    private var hasServerCategories = false
    private var hasCheckedMissingCategories = false
    /// 予定・適用行・例外・記録の読込み状況（詳細設計13-4）
    @Published private(set) var dataReadiness: DataReadiness = .waiting
    var scheduleNotificationsReady: Bool {
        notificationSnapshots.count == 4 && !scheduleLoadFailed && !recordLoadFailed &&
            !exceptionLoadFailed && !appliedScheduleLoadFailed
    }

    private var appliedScheduleIsFromCache = false
    private var savedScheduleIsFromCache = false
    private var appliedScheduleLoadFailed = false
    enum SavedScheduleLoadState {
        case loading, failed, loaded

        static func result(decoded: Int, total: Int, fromCache: Bool) -> Self {
            guard decoded == total else { return .failed }
            // An initial empty local cache does not establish that the server has no rows.
            return fromCache && total == 0 ? .loading : .loaded
        }
    }
    @Published private(set) var savedScheduleLoadState: SavedScheduleLoadState = .loading
    private var savedScheduleRequest = UUID()
    private var categoryPendingWrites: Set<String> = []
    private var scheduleIsFromCache = false
    private var categoryIsFromCache = false
    private var recordIsFromCache = false
    private var exceptionIsFromCache = false

    // ERR-07（2026-07-30追加）：isOffline（xIsFromCacheの集約）と同じパターンで、
    // 4コレクションそれぞれのリスナーの真のエラー有無を個別に保持し集約する
    private var scheduleLoadFailed = false
    private var categoryLoadFailed = false
    private var recordLoadFailed = false
    private var exceptionLoadFailed = false

    /// Preview／状態確認用に空データ等の別インスタンスを生成できるようにする
    init(
        schedules: [Schedule] = MockData.schedules,
        categories: [Category] = MockData.categories,
        records: [Record] = MockData.records,
        privateEvents: [PrivateEvent] = [],
        privateEventUserID: String? = nil,
        privateEventWrite: ((PrivateEventMutation) async throws -> Void)? = nil,
        memoryWrite: ((MemoryMutation) async throws -> Void)? = nil,
        savedScheduleUserID: String? = nil,
        savedSchedules: [SavedSchedule] = [],
        appliedScheduleRows: [AppliedScheduleRow] = [],
        scheduleExceptions: [ScheduleException] = []
    ) {
        self.schedules = schedules
        self.categories = categories
        self.records = records
        self.privateEvents = privateEvents
        self.privateEventWrite = privateEventWrite
        self.memoryWrite = memoryWrite
        self.savedScheduleUserID = savedScheduleUserID
        self.savedSchedules = savedSchedules
        self.appliedScheduleRows = appliedScheduleRows
        self.scheduleExceptions = scheduleExceptions
        if isMemoryOnly {
            currentUserId = savedScheduleUserID ?? privateEventUserID
            savedScheduleLoadState = .loaded
        }
    }

    // MARK: - サインイン連携（FR-01）

    /// サインイン成功後（AuthViewModel）に呼び出す。4コレクションにaddSnapshotListenerを設置し、
    /// @Publishedプロパティをリアルタイム同期する
    @MainActor
    func startListening(uid: String) {
        guard !isMemoryOnly else { return }
        if let previous = currentUserId { stopListening(reloadingSameOwner: previous == uid) }
        hasResolvedNotificationSession = true
        currentUserId = uid
        LiveActivityService.shared.dismissActivities(except: uid)
        WidgetRecordStore.shared.setActiveOwner(activeRecordOwnerID)
        let userRef = db.collection("users").document(uid)
        let generation = listenerGeneration

        scheduleListener = userRef.collection("schedules").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard self?.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "schedules listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.scheduleLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.schedules = snapshot.documents.compactMap {
                // 圏外で追加した予定の作成日時は、確定まで推定値で読む。空のままだと過去の日にも発生する。
                try? $0.data(as: Schedule.self, with: .estimate).validatedOccurrenceExclusions()
            }
            self?.scheduleLoadFailed = self?.schedules.count != snapshot.documents.count
            self?.scheduleIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            self?.updateWidgetData()
            self?.refreshScheduleNotifications("schedules", snapshot: snapshot)
        }
        categoryListener = userRef.collection("categories").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard self?.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "categories listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.categoryLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.categories = snapshot.documents.compactMap { try? $0.data(as: Category.self) }
            self?.categoryLoadFailed = self?.categories.count != snapshot.documents.count
            self?.categoryIsFromCache = snapshot.metadata.isFromCache
            if !snapshot.metadata.isFromCache { self?.hasServerCategories = true }
            self?.seedMissingDefaultCategories()
            self?.updateOfflineState()
            self?.updateLoadErrorState()
        }
        recordListener = userRef.collection("records").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard self?.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "records listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.recordLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.records = snapshot.documents.compactMap { try? $0.data(as: Record.self) }
            self?.recordLoadFailed = self?.records.count != snapshot.documents.count
            self?.recordIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            // 2026-08-11追加：ウィジェット内での実施記録に対応するため、recordsの変化（アプリ側での
            // スタート/ストップ含む）もウィジェットへ即座に反映する（従来はschedules/exceptionsの
            // 変化時にしか更新されず、記録直後にウィジェットを見ると古い状態のままだった）
            self?.updateWidgetData()
            self?.refreshScheduleNotifications("records", snapshot: snapshot)
        }
        exceptionListener = userRef.collection("scheduleExceptions").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard self?.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "scheduleExceptions listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.exceptionLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.scheduleExceptions = snapshot.documents.compactMap { try? $0.data(as: ScheduleException.self) }
            self?.exceptionLoadFailed = self?.scheduleExceptions.count != snapshot.documents.count
            self?.exceptionIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            self?.updateWidgetData()
            self?.refreshScheduleNotifications("scheduleExceptions", snapshot: snapshot)
        }
        appliedScheduleListener = userRef.collection("appliedScheduleRows").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard let self, self.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "appliedScheduleRows listener", uid: uid)
            guard let snapshot else {
                self.appliedScheduleLoadFailed = true
                self.updateLoadErrorState()
                return
            }
            self.appliedScheduleRows = snapshot.documents.compactMap { try? Self.decodeAppliedSchedule($0) }
            self.appliedScheduleLoadFailed = self.appliedScheduleRows.count != snapshot.documents.count
            self.appliedScheduleIsFromCache = snapshot.metadata.isFromCache
            self.updateOfflineState()
            self.updateLoadErrorState()
            self.updateWidgetData()
            self.refreshScheduleNotifications("appliedScheduleRows", snapshot: snapshot)
        }
        listenForSavedSchedules(uid: uid)
        privateEventListener = userRef.collection("privateEvents").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard let self, self.listenerGeneration == generation else { return }
            Self.logListenerError(error, operation: "privateEvents listener", uid: self.currentUserId)
            guard let snapshot else {
                self.privateEventLoadFailed = true
                self.updateLoadErrorState()
                return
            }
            var decoded: [PrivateEvent] = []
            var failed = false
            for document in snapshot.documents {
                do {
                    let event = try document.data(as: PrivateEvent.self)
                    guard event.id == document.documentID else { throw PrivateEventRecurrenceError.invalidData }
                    try event.validatePrivateEvent()
                    decoded.append(event)
                } catch { failed = true }
            }
            self.privateEventLoadFailed = failed
            self.privateEvents = decoded
            self.privateEventIsFromCache = snapshot.metadata.isFromCache
            self.updateOfflineState()
            self.updateLoadErrorState()
        }

    }

    @MainActor
    func retrySavedSchedules() {
        guard savedScheduleLoadState == .failed, let uid = activeRecordOwnerID else { return }
        listenForSavedSchedules(uid: uid)
    }

    @MainActor
    private func listenForSavedSchedules(uid: String) {
        let request = UUID()
        savedScheduleRequest = request
        savedScheduleListener?.remove()
        savedScheduleLoadState = .loading
        updateLoadErrorState()
        let collection = db.collection("users").document(uid).collection("savedSchedules")
        savedScheduleListener = collection.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard let self, self.savedScheduleRequest == request, self.currentUserId == uid else { return }
            Self.logListenerError(error, operation: "savedSchedules listener", uid: uid)
            guard let snapshot, error == nil else {
                self.savedScheduleLoadState = .failed
                self.updateLoadErrorState()
                return
            }
            let sources = snapshot.documents.compactMap { try? Self.decodeSavedSchedule($0) }
            let state = SavedScheduleLoadState.result(decoded: sources.count, total: snapshot.documents.count,
                                                     fromCache: snapshot.metadata.isFromCache)
            self.savedScheduleIsFromCache = snapshot.metadata.isFromCache
            self.trackPendingWrites("savedSchedules", snapshot)
            if state == .loaded {
                self.savedSchedules = sources.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            }
            self.savedScheduleLoadState = state
            self.updateOfflineState()
            self.updateLoadErrorState()
        }
    }

    private func trackPendingWrites(_ collection: String, _ snapshot: QuerySnapshot) {
        if snapshot.metadata.hasPendingWrites {
            categoryPendingWrites.insert(collection)
        } else {
            categoryPendingWrites.remove(collection)
        }
    }

    @MainActor
    private func refreshScheduleNotifications(_ collection: String, snapshot: QuerySnapshot) {
        trackPendingWrites(collection, snapshot)
        localSnapshots.insert(collection)
        if !snapshot.metadata.isFromCache { notificationSnapshots.insert(collection) }
        updateDataReadiness()
        if dataReadiness >= .local { NotificationService.shared.refreshSchedules() }
    }

    @MainActor
    private func updateDataReadiness() {
        // 読めない文書が1件あっても、読めた分で進める。止めると、ロックの上限も前日のままになる
        let value: DataReadiness = scheduleNotificationsReady ? .server : (localSnapshots.count == 4 ? .local : .waiting)
        if value != dataReadiness { dataReadiness = value }
        seedMissingDefaultCategories()
    }

    /// まだ記録一覧に届いていないウィジェット・Live Activityの操作を重ねた記録
    @MainActor
    var recordsIncludingUnsent: [Record] {
        guard let ownerID = activeRecordOwnerID else { return records }
        return WidgetRecordSyncService.overlay(records: records, pending: WidgetRecordStore.shared.pendingRecords(ownerID: ownerID))
    }

    /// ERR-07（2026-07-30追加）：CalendarView（FR-05 Step5）・GardenView（FR-10 Step7）の
    /// 「再読み込み」ボタンから呼ぶ。リスナーを一度解除し、同じuidで再設置する
    @MainActor
    func retryListening() {
        guard privateEventWrite == nil, let uid = currentUserId else { return }
        startListening(uid: uid)
    }

    /// FR-20：当日分のスケジュールをWidget Extensionへ渡す。schedules/scheduleExceptionsの
    /// いずれかが変化するたびに呼び出す（両方とも`schedules(on:)`の結果に影響するため）
    @MainActor
    func updateWidgetData() {
        guard let ownerID = activeRecordOwnerID else { return }
        // アプリを開かずに日付が変わっても正しい日の予定を出せるよう、通知と同じ7日分を渡す
        let calendar = Calendar.current
        var ids = Set<String>()
        let upcoming = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: Date()) }
            .flatMap { occurrences(overlapping: $0) }
        // 前の日から計測中の回も、ウィジェットから止められるように渡す
        let running = RunningRecordOccurrences.resolve(records: records) { schedules(on: $0) }
        let shown = (running + upcoming).filter { ids.insert($0.id).inserted }
            .sorted { ($0.interval.start, $0.id) < ($1.interval.start, $1.id) }
        WidgetDataBridge.updateOccurrences(shown, records: records, ownerID: ownerID)
    }

    /// FR-19共通ルール#5：リスナーのエラーはエラー種別・匿名化uidのみを記録する
    private static func logListenerError(_ error: Error?, operation: String, uid: String?) {
        guard let error else { return }
        AppLogger.firestore.error("\(operation, privacy: .public) failed: \((error as NSError).code, privacy: .public) uid=\(AppLogger.hashedUid(uid), privacy: .public)")
    }

    /// FR-19共通ルール#5：書込み失敗時にエラー種別・匿名化uidのみを記録してから再送出する
    private func logged<T>(_ operation: String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch {
            AppLogger.firestore.error("\(operation, privacy: .public) failed: \((error as NSError).code, privacy: .public) uid=\(AppLogger.hashedUid(self.currentUserId), privacy: .public)")
            throw error
        }
    }

    /// 端末に保存できる書込みを受け付ける。圏外では応答を待たず、通信できるときだけ短く待つ
    /// （詳細設計13-3）。戻った後に断られたら匿名ログへ残し、`lateFailure`を画面へ出す。
    /// `onLateAnswer`を渡した場合は、戻った後の応答の扱いを呼出し元に任せる。
    @MainActor
    @discardableResult
    private func accept(_ operation: String, lateFailure: String? = nil, onLateAnswer: (@MainActor (Error?) -> Void)? = nil,
                        start: (@escaping (Error?) -> Void) -> Void) async throws -> Bool {
        let uid = currentUserId
        return try await ServerWrite.submit(
            grace: isOffline ? 0 : ServerWrite.onlineGrace,
            onLateAnswer: { [weak self] error in
                if let onLateAnswer { return onLateAnswer(error) }
                self?.reportLateFailure(error, operation: operation, uid: uid, message: lateFailure)
            },
            start: start
        )
    }

    @MainActor
    private func reportLateFailure(_ error: Error?, operation: String, uid: String?, message: String?) {
        guard let error else { return }
        AppLogger.firestore.error("\(operation, privacy: .public) rejected later: \((error as NSError).code, privacy: .public) uid=\(AppLogger.hashedUid(uid), privacy: .public)")
        // 利用者が替わった後に、前の利用者の予定名を出さない
        guard uid == currentUserId, let message else { return }
        OperationBanner.failure(message)
    }

    private func updateOfflineState() {
        isOffline = scheduleIsFromCache || categoryIsFromCache || recordIsFromCache || exceptionIsFromCache ||
            privateEventIsFromCache || appliedScheduleIsFromCache || savedScheduleIsFromCache
    }

    /// ERR-07（2026-07-30追加）
    private func updateLoadErrorState() {
        loadError = scheduleLoadFailed || categoryLoadFailed || recordLoadFailed || exceptionLoadFailed ||
            privateEventLoadFailed || appliedScheduleLoadFailed || savedScheduleLoadState == .failed
    }

    /// サインアウト時にリスナーを解除する
    @MainActor
    func stopListening() { stopListening(reloadingSameOwner: false) }

    @MainActor
    private func stopListening(reloadingSameOwner: Bool) {
        hasResolvedNotificationSession = true
        currentUserId = nil
        listenerGeneration = UUID()
        notificationSnapshots.removeAll()
        localSnapshots.removeAll()
        hasServerCategories = false
        hasCheckedMissingCategories = false
        dataReadiness = .waiting
        if !isMemoryOnly {
            if reloadingSameOwner {
                NotificationService.shared.cancelRefresh()
            } else {
                NotificationService.shared.resetSchedules()
                LiveActivityService.shared.dismissActivities(except: nil)
                PromiseLockService.shared.signOut()
            }
        }
        appliedScheduleListener?.remove()
        savedScheduleListener?.remove()
        appliedScheduleListener = nil
        savedScheduleListener = nil
        appliedScheduleRows = []
        savedSchedules = []
        appliedScheduleIsFromCache = false
        savedScheduleIsFromCache = false
        appliedScheduleLoadFailed = false
        savedScheduleRequest = UUID()
        savedScheduleLoadState = .loading
        categoryPendingWrites.removeAll()
        if !isMemoryOnly { WidgetRecordStore.shared.setActiveOwner(nil) }
        privateEventListener?.remove()
        privateEventListener = nil
        privateEvents = []
        privateEventIsFromCache = false
        privateEventLoadFailed = false
        scheduleListener?.remove()
        categoryListener?.remove()
        recordListener?.remove()
        exceptionListener?.remove()
        scheduleListener = nil
        categoryListener = nil
        recordListener = nil
        exceptionListener = nil
        schedules = []
        categories = []
        records = []
        scheduleExceptions = []
        scheduleIsFromCache = false
        categoryIsFromCache = false
        recordIsFromCache = false
        exceptionIsFromCache = false
        isOffline = false
        scheduleLoadFailed = false
        categoryLoadFailed = false
        recordLoadFailed = false
        exceptionLoadFailed = false
        loadError = false
        if privateEventWrite == nil { WidgetDataBridge.clear() }
    }

    /// FR-11 Step1：初回ログイン時（FR-01 Step4）のデフォルト5件を、渡されたバッチへ加える
    static func addDefaultCategories(to batch: WriteBatch, user: DocumentReference) {
        let defaults: [(name: String, colorHex: String)] = [
            ("読書", "#FF6B6B"),
            ("運動", "#51CF66"),
            ("仕事", "#4DABF7"),
            ("睡眠", "#9775FA"),
            ("その他", "#CED4DA")
        ]
        // IDを固定し、時間切れ後の再試行などで2回作っても増えないようにする
        for (index, entry) in defaults.enumerated() {
            let ref = user.collection("categories").document("default_\(index + 1)")
            batch.setData([
                "id": ref.documentID,
                "name": entry.name,
                "colorHex": entry.colorHex,
                "isDefault": true
            ], forDocument: ref)
        }
    }

    /// 以前の初回ログインの不具合で初期カテゴリが作られなかった利用者を補う。
    /// サーバーでカテゴリと予定がどちらも0件と確かめられた場合に限る（詳細設計13-7）
    @MainActor
    private func seedMissingDefaultCategories() {
        guard !hasCheckedMissingCategories, let uid = activeRecordOwnerID, dataReadiness == .server,
              hasServerCategories, !categoryIsFromCache else { return }
        hasCheckedMissingCategories = true
        guard categories.isEmpty, schedules.isEmpty, appliedScheduleRows.isEmpty, !categoryLoadFailed else { return }
        let user = db.collection("users").document(uid)
        let batch = db.batch()
        Self.addDefaultCategories(to: batch, user: user)
        Task { _ = try? await accept("seedMissingDefaultCategories") { batch.commit(completion: $0) } }
    }

    // MARK: - Private events (date only)

    func privateEvents(on date: Date) -> [PrivateEvent] {
        privateEvents.filter { $0.contains(date.dateKey) }.sorted(by: PrivateEvent.ordered)
    }

    func privateOccurrences(on date: Date) -> [PrivateEventOccurrence] { privateOccurrences(from: date, through: date) }

    func privateOccurrences(from first: Date, through last: Date) -> [PrivateEventOccurrence] {
        privateOccurrenceDisplay(from: first, through: last).occurrences
    }

    func privateOccurrenceDisplay(from first: Date, through last: Date) -> PrivateEventDisplay {
        var display = PrivateEventDisplay()
        guard let lower = try? PrivateEventDay(localDate: first), let upper = try? PrivateEventDay(localDate: last) else { return display }
        let owner = PrivateEventOwnerContext(id: currentUserId)
        for event in privateEvents {
            do {
                let result = try event.occurrenceDisplay(from: lower, through: upper)
                display.hasUnresolvedHoliday = display.hasUnresolvedHoliday || result.hasUnresolvedHoliday
                display.occurrences += result.occurrences.map { value in
                    var occurrence = value
                    occurrence.owner = owner
                    return occurrence
                }
            } catch PrivateEventRecurrenceError.displayLimitExceeded {
                if let context = try? event.privateSeriesEditingContext(owner: owner) { display.limited.append(context) }
            } catch {
                // Malformed documents are already reported when loading the collection.
            }
        }
        display.occurrences = display.occurrences.map { ($0, $0.event) }
            .sorted { PrivateEvent.ordered($0.1, $1.1) }.map { $0.0 }
        display.limited.sort { PrivateEvent.ordered($0.source, $1.source) }
        return display
    }

    func privateSeriesForEditing() -> [PrivateEventOccurrence] {
        let owner = PrivateEventOwnerContext(id: currentUserId)
        return privateEvents.sorted(by: PrivateEvent.ordered).compactMap { try? $0.privateSeriesEditingContext(owner: owner) }
    }

    // Codec-only hooks: fixture can exercise Firebase 11.9 without initializing DB/auth/listeners.
    static func encodePrivateEvent(_ event: PrivateEvent, updating: Bool) throws -> [String: Any] {
        try event.validatePrivateEvent()
        var data = try Firestore.Encoder().encode(event)
        if updating {
            data.removeValue(forKey: "createdAt")
            data["memo"] = event.memo as Any? ?? NSNull()
            data["endDate"] = event.endDate as Any? ?? NSNull()
            data["privateRecurrence"] = data["privateRecurrence"] ?? NSNull()
            data["colorHex"] = event.effectiveColorHex
        }
        return data
    }

    static func decodePrivateEvent(_ data: [String: Any]) throws -> PrivateEvent {
        let event = try Firestore.Decoder().decode(PrivateEvent.self, from: data)
        try event.validatePrivateEvent()
        return event
    }

    func upcomingPrivateEvents(after date: Date) -> [PrivateEvent] {
        privateEvents.filter { $0.date > date.dateKey }.sorted(by: PrivateEvent.ordered)
    }

    func addPrivateEvent(_ event: PrivateEvent, ownerID: String? = nil) async throws {
        let uid = try requirePrivateEventOwner(ownerID ?? currentUserId)
        try event.validatePrivateEvent()
        if isMemoryOnly {
            try await privateEventWrite?(.add(event))
            guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
            var saved = event
            saved.createdAt = Date()
            saved.updatedAt = saved.createdAt
            privateEvents.removeAll { $0.id == saved.id }
            privateEvents.append(saved)
            return
        }
        var data = try Self.encodePrivateEvent(event, updating: false)
        data["createdAt"] = FieldValue.serverTimestamp()
        data["updatedAt"] = FieldValue.serverTimestamp()
        let ref = db.collection("users").document(uid).collection("privateEvents").document(event.id)
        try await accept("addPrivateEvent", lateFailure: LateFailureMessage.added(event.title)) { ref.setData(data, completion: $0) }
        _ = try requirePrivateEventOwner(uid)
    }

    func updatePrivateEvent(_ event: PrivateEvent, ownerID: String? = nil) async throws {
        let uid = try requirePrivateEventOwner(ownerID ?? currentUserId)
        try event.validatePrivateEvent()
        if isMemoryOnly {
            guard privateEvents.contains(where: { $0.id == event.id }) else { throw FirestoreServiceError.documentNotFound }
            try await privateEventWrite?(.update(event))
            guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
            guard let index = privateEvents.firstIndex(where: { $0.id == event.id }) else { throw FirestoreServiceError.documentNotFound }
            var saved = event
            saved.createdAt = privateEvents[index].createdAt
            saved.updatedAt = Date()
            privateEvents[index] = saved
            return
        }
        let ref = db.collection("users").document(uid).collection("privateEvents").document(event.id)
        guard try await ref.getDocument(source: isOffline ? .cache : .default).exists else { throw FirestoreServiceError.documentNotFound }
        guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
        var data = try Self.encodePrivateEvent(event, updating: true)
        data["updatedAt"] = FieldValue.serverTimestamp()
        do {
            let update = data
            try await accept("updatePrivateEvent", lateFailure: LateFailureMessage.edited(event.title, restoredTime: nil)) { ref.updateData(update, completion: $0) }
            _ = try requirePrivateEventOwner(uid)
        } catch let error as NSError where error.domain == FirestoreErrorDomain && error.code == FirestoreErrorCode.notFound.rawValue {
            throw FirestoreServiceError.documentNotFound
        }
    }

    func deletePrivateEvent(id: String, ownerID: String? = nil) async throws {
        let uid = try requirePrivateEventOwner(ownerID ?? currentUserId)
        if isMemoryOnly {
            guard privateEvents.contains(where: { $0.id == id }) else { throw FirestoreServiceError.documentNotFound }
            try await privateEventWrite?(.delete(id))
            guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
            privateEvents.removeAll { $0.id == id }
            return
        }
        let ref = db.collection("users").document(uid).collection("privateEvents").document(id)
        guard try await ref.getDocument(source: isOffline ? .cache : .default).exists else { throw FirestoreServiceError.documentNotFound }
        guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
        let title = privateEvents.first { $0.id == id }?.title ?? "プライベートの予定"
        try await accept("deletePrivateEvent", lateFailure: LateFailureMessage.deleted(title)) { ref.delete(completion: $0) }
        _ = try requirePrivateEventOwner(uid)
    }

    // MARK: - Schedules（FR-03/FR-04）

    /// 1-2の方針でクライアント側事前生成済みの`schedule.id`をドキュメントIDとして使い、
    /// createdAt/updatedAtにサーバータイムスタンプを設定する（FR-03 Step3）。
    /// Widget Extensionと共有する`Schedule`構造体にFirebase依存を持ち込まないため、
    /// createdAt/updatedAtはCodableの`Schedule`本体ではなくmerge書き込みで別途付与する。
    func addSchedule(_ schedule: Schedule) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.addSchedule(schedule))
            var saved = schedule
            saved.createdAt = saved.createdAt ?? Date()
            schedules.removeAll { $0.id == saved.id }
            schedules.append(saved)
            memoryScheduleRevision += 1
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("addSchedule") {
            let user = db.collection("users").document(uid)
            let batch = db.batch()
            var data = try Firestore.Encoder().encode(schedule)
            data["createdAt"] = FieldValue.serverTimestamp()
            data["updatedAt"] = FieldValue.serverTimestamp()
            batch.setData(data, forDocument: user.collection("schedules").document(schedule.id))
            try Self.requireCategory(schedule.categoryId, in: batch, user: user)
            Self.advanceScheduleRevision(in: batch, user: user)
            try await accept("addSchedule", lateFailure: LateFailureMessage.added(schedule.title)) { batch.commit(completion: $0) }
        }
    }

    /// 「今後すべて」の編集で、内容のほかに要る情報
    struct FutureEditContext {
        /// 編集画面を開いた回の開始日
        let openedDay: String
        /// 今回変えた項目（`overrideFields`のキー）。開いた日の個別変更から外す
        let changedKeys: Set<String>
        /// 保存スケジュールの上書きで外れた曜日のうち、選び直したもの
        var restoring: Set<Weekday> = []
    }

    /// 編集の土台になる、保存済みの現在の内容。個別変更は含まない
    func storedSchedule(id: String) -> Schedule? {
        if let schedule = schedules.first(where: { $0.id == id }) { return schedule }
        guard let row = appliedScheduleRows.first(where: { $0.id == id }), let version = row.versions.last else { return nil }
        return row.schedule(for: version)
    }

    private func createdDay(of schedule: Schedule, calendar: Calendar) -> String? {
        schedule.createdAt.map { ScheduleTiming.dateKey($0, calendar: calendar) }
    }

    private func futureBoundary(of schedule: Schedule, now: Date, calendar: Calendar) -> String {
        occurrenceInputs(ofScheduleID: schedule.id).changeBoundary(for: schedule, now: now, calendar: calendar)
    }

    private func occurrenceInputs(ofScheduleID id: String) -> ScheduleOccurrenceInputs {
        ScheduleOccurrenceInputs(manual: schedules.filter { $0.id == id }, applied: appliedScheduleRows.filter { $0.id == id },
                                 exceptions: scheduleExceptions.filter { $0.originalScheduleId == id },
                                 records: records.filter { $0.scheduleId == id })
    }

    /// 今日は弱められない約束の、今日の回の内容。約束でない・今日の回がない・今日作った予定では`nil`（詳細設計15-2）
    func fixedPromiseToday(id: String, now: Date = Date(), calendar: Calendar = .current) -> Schedule? {
        occurrenceInputs(ofScheduleID: id).fixedPromise(id: id, now: now, calendar: calendar)
    }

    /// 「この回だけ」の変更と削除で、今日の約束と、前の日から続いている約束を弱めさせない
    private func checkPromise(_ exception: ScheduleException, now: Date, calendar: Calendar) throws {
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        guard exception.date <= today, let date = Date.mockDateFormatter.date(from: exception.date) else { return }
        let current: Schedule?
        if exception.date == today {
            current = fixedPromiseToday(id: exception.originalScheduleId, now: now, calendar: calendar)
        } else {
            current = schedules(on: date, calendar: calendar).first { schedule in
                schedule.id == exception.originalScheduleId && schedule.isProtectedTime
                    && ScheduleTiming.interval(startDate: date, startTime: schedule.startTime, endTime: schedule.endTime,
                                               calendar: calendar).map { $0.end > now } == true
            }
        }
        guard let current else { return }
        guard let edited = Self.resolving(exception, for: current), !PromiseChange(from: current, to: edited).weakens else {
            throw FirestoreServiceError.promiseTodayIsFixed
        }
    }

    /// 「今後すべて」で削除した予定は、過去の回と今日の回だけを残している。この先の変更は受け付けない
    private func checkNotEnded(_ schedule: Schedule, now: Date, calendar: Calendar) throws {
        guard let endedFrom = schedule.endedFrom else { return }
        throw Self.endedError(endedFrom, today: ScheduleTiming.dateKey(now, calendar: calendar))
    }

    private static func endedError(_ end: String, today: String) -> FirestoreServiceError { end > today ? .alreadyEnds : .documentNotFound }

    /// 開いた日の個別変更から、今回「今後すべて」で変えた項目を外す。外さないと、その日だけ古い値が残る。
    private func exceptionsAfterFutureEdit(scheduleID: String, repeatType: RepeatType, date: String?,
                                           context: FutureEditContext?, boundary: String)
        -> (updated: [ScheduleException], deleted: [String]) {
        guard let context else { return ([], []) }
        let editable = scheduleExceptions.filter {
            $0.originalScheduleId == scheduleID && $0.date >= boundary && $0.overrideFields["isDeleted"] != "true"
        }
        if repeatType == .once {
            let days = Set([context.openedDay, date ?? context.openedDay])
            return ([], editable.filter { days.contains($0.date) }.map(\.id))
        }
        guard var exception = editable.first(where: { $0.date == context.openedDay }),
              !context.changedKeys.isDisjoint(with: exception.overrideFields.keys) else { return ([], []) }
        exception.overrideFields = exception.overrideFields.filter { !context.changedKeys.contains($0.key) }
        return ([exception], [])
    }

    private func applyToMemory(_ change: (updated: [ScheduleException], deleted: [String])) {
        let ids = Set(change.updated.map(\.id) + change.deleted)
        scheduleExceptions = scheduleExceptions.filter { !ids.contains($0.id) } + change.updated
    }

    /// FR-04「今後すべて」編集。境界より前の回は、変更前の内容を`pastVersions`に残す（詳細設計13-1）。
    /// `updateData`は対象ドキュメントがなければ失敗するため、別の端末で削除済みなら`.documentNotFound`を投げる
    /// （FR-04 Step4・ERR-11）
    func updateSchedule(_ schedule: Schedule, context: FutureEditContext? = nil, now: Date = Date(),
                        calendar: Calendar = .current) async throws {
        if isAppliedSchedule(id: schedule.id) {
            try await changeAppliedSchedule(id: schedule.id, replacement: schedule, context: context)
            return
        }
        // 「今後すべて」で削除した予定は、過去の回だけを残している。この先の変更は受け付けない
        guard let stored = schedules.first(where: { $0.id == schedule.id }) else { throw FirestoreServiceError.documentNotFound }
        try checkNotEnded(stored, now: now, calendar: calendar)
        let boundary = futureBoundary(of: stored, now: now, calendar: calendar)
        let restoring = context?.restoring ?? []
        let saved: Schedule
        do {
            saved = try occurrenceInputs(ofScheduleID: stored.id).changing(stored, to: schedule, now: now, calendar: calendar, restoring: restoring)
        } catch is PromiseTodayIsFixed {
            throw FirestoreServiceError.promiseTodayIsFixed
        }
        if saved.repeatType == .once, let date = saved.date, let start = saved.pastVersions?.last?.until, date < start {
            throw FirestoreServiceError.dateBeforeChangeTakesEffect(start)
        }
        let exceptionChange = exceptionsAfterFutureEdit(scheduleID: saved.id, repeatType: saved.repeatType, date: saved.date,
                                                        context: context, boundary: max(boundary, saved.pastVersions?.last?.until ?? boundary))
        if isMemoryOnly {
            try await memoryWrite?(.updateSchedule(saved))
            guard let index = schedules.firstIndex(where: { $0.id == saved.id }) else { throw FirestoreServiceError.documentNotFound }
            schedules[index] = saved
            applyToMemory(exceptionChange)
            memoryScheduleRevision += 1
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("updateSchedule") {
            let user = db.collection("users").document(uid)
            let batch = db.batch()
            var data: [AnyHashable: Any] = try Firestore.Encoder().encode(saved)
            data.removeValue(forKey: "createdAt")
            // 除外を触るのは曜日を選び直したときだけ。別の端末の上書き適用を取り消さないため
            if restoring.isEmpty { data.removeValue(forKey: "occurrenceExclusions") }
            for optionalKey in ["date", "weekdayCondition", "motivationText", "pledge", "recurrenceStartDay", "support", "pastVersions"] where data[optionalKey] == nil {
                data[optionalKey] = FieldValue.delete()
            }
            data["updatedAt"] = FieldValue.serverTimestamp()
            batch.updateData(data, forDocument: user.collection("schedules").document(saved.id))
            try Self.requireCategory(saved.categoryId, in: batch, user: user)
            for exception in exceptionChange.updated {
                batch.setData(try Firestore.Encoder().encode(exception), forDocument: user.collection("scheduleExceptions").document(exception.id))
                if let categoryID = Self.exceptionCategoryID(exception) { try Self.requireCategory(categoryID, in: batch, user: user) }
            }
            for id in exceptionChange.deleted { batch.deleteDocument(user.collection("scheduleExceptions").document(id)) }
            Self.advanceScheduleRevision(in: batch, user: user)
            do {
                try await accept("updateSchedule", lateFailure: LateFailureMessage.edited(
                    saved.title, restoredTime: stored.startTime == saved.startTime ? nil : stored.startTime
                )) { batch.commit(completion: $0) }
            } catch let error as NSError where error.domain == FirestoreErrorDomain && error.code == FirestoreErrorCode.notFound.rawValue {
                throw FirestoreServiceError.documentNotFound
            }
        }
    }

    /// 登録した物を消す前に、その物を読む約束からバーコードを外す（FR-30）。弱める変更なので、今日の約束には明日から効く（FR-32）。
    /// 途中で失敗したら投げる。外し終えた約束は数えなくなるので、もう一度呼べば残りだけを進める
    /// - Returns: 最後まで外せたか。途中で利用者が替わったら`false`
    @MainActor
    func stopReading(_ code: PromiseCode, ownerID: String, now: Date = Date(), calendar: Calendar = .current) async throws -> Bool {
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        for id in schedules.map(\.id) {
            guard privateEventOwnerID == ownerID else { return false }
            // 待っている間にほかの端末で変わった内容を消さないように、毎回いまの内容から作る
            guard var edited = schedules.first(where: { $0.id == id }), BarcodeStore.isUsed(code, by: [edited], today: today) else { continue }
            edited.support?.code = nil
            try await updateSchedule(edited, now: now, calendar: calendar)
        }
        return privateEventOwnerID == ownerID
    }

    /// FR-04「今後すべて」削除。過去の回があれば`endedFrom`を付けて残し、なければドキュメントを削除する
    /// （詳細設計13-1）。scheduleExceptions・recordsは削除しない（Step3）
    func deleteSchedule(id: String, now: Date = Date(), calendar: Calendar = .current) async throws {
        if isAppliedSchedule(id: id) {
            try await changeAppliedSchedule(id: id, replacement: nil)
            return
        }
        if let stored = schedules.first(where: { $0.id == id }) { try checkNotEnded(stored, now: now, calendar: calendar) }
        let inputs = occurrenceInputs(ofScheduleID: id)
        let isFixed = inputs.fixedPromise(id: id, now: now, calendar: calendar) != nil
        let ended = schedules.first { $0.id == id }.flatMap { stored in
            var boundary = futureBoundary(of: stored, now: now, calendar: calendar)
            if isFixed, let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
                boundary = max(boundary, ScheduleTiming.dateKey(tomorrow, calendar: calendar))
            }
            return stored.endingFuture(from: boundary, createdDay: createdDay(of: stored, calendar: calendar))
        }
        // 今日か、前の日から続いている1回だけの約束は、残す回がないため消せない（ERR-42）
        if ended == nil, isFixed || inputs.runningPromise(id: id, now: now, calendar: calendar) != nil { throw FirestoreServiceError.promiseTodayIsFixed }
        if isMemoryOnly {
            try await memoryWrite?(ended.map { .updateSchedule($0) } ?? .deleteSchedule(id))
            schedules = schedules.compactMap { $0.id == id ? ended : $0 }
            memoryScheduleRevision += 1
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("deleteSchedule") {
            let user = db.collection("users").document(uid)
            let ref = user.collection("schedules").document(id)
            let batch = db.batch()
            if let endedFrom = ended?.endedFrom {
                batch.updateData(["endedFrom": endedFrom, "updatedAt": FieldValue.serverTimestamp()], forDocument: ref)
            } else {
                batch.deleteDocument(ref)
            }
            Self.advanceScheduleRevision(in: batch, user: user)
            let title = schedules.first { $0.id == id }?.title ?? "予定"
            try await accept("deleteSchedule", lateFailure: LateFailureMessage.deleted(title)) { batch.commit(completion: $0) }
        }
    }

    /// FR-04「この回のみ」編集・削除：scheduleExceptionsへ追加する
    func addScheduleException(_ exception: ScheduleException, now: Date = Date(), calendar: Calendar = .current) async throws {
        try checkPromise(exception, now: now, calendar: calendar)
        if isMemoryOnly {
            try await memoryWrite?(.exception(exception))
            scheduleExceptions.removeAll { $0.id == exception.id }
            scheduleExceptions.append(exception)
            memoryScheduleRevision += 1
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("addScheduleException") {
            let user = db.collection("users").document(uid)
            let batch = db.batch()
            batch.setData(try Firestore.Encoder().encode(exception), forDocument: user.collection("scheduleExceptions").document(exception.id))
            if let categoryID = Self.exceptionCategoryID(exception) {
                try Self.requireCategory(categoryID, in: batch, user: user)
            }
            Self.advanceScheduleRevision(in: batch, user: user)
            let stored = storedSchedule(id: exception.originalScheduleId)
            let title = exception.overrideFields["title"] ?? stored?.title ?? "予定"
            let message = exception.overrideFields["isDeleted"] == "true" ? LateFailureMessage.deleted(title)
                : LateFailureMessage.edited(title, restoredTime: exception.overrideFields["startTime"] == stored?.startTime ? nil : stored?.startTime)
            try await accept("addScheduleException", lateFailure: message) { batch.commit(completion: $0) }
        }
    }

    // MARK: - Categories（FR-11）

    /// FR-11 Step2：users/{uid}/categories/{category.id} に追加する
    @MainActor
    func addCategory(_ category: Category) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.addCategory(category))
            categories.append(category)
            return
        }
        guard let uid = activeRecordOwnerID else { throw FirestoreServiceError.unauthenticated }
        let generation = listenerGeneration
        try await logged("addCategory") {
            let ref = db.collection("users").document(uid).collection("categories").document(category.id)
            let data = try Firestore.Encoder().encode(category)
            try await accept("addCategory", lateFailure: LateFailureMessage.added(category.name)) { ref.setData(data, completion: $0) }
        }
        try requireSameSavedScheduleSession(uid, generation: generation)
    }

    /// FR-11 Step4：デフォルトカテゴリも含め名称・色を更新できる
    @MainActor
    func updateCategory(_ category: Category) async throws {
        if isMemoryOnly {
            guard categories.contains(where: { $0.id == category.id }) else { throw FirestoreServiceError.documentNotFound }
            try await memoryWrite?(.updateCategory(category))
            guard let index = categories.firstIndex(where: { $0.id == category.id }) else { throw FirestoreServiceError.documentNotFound }
            categories[index] = category
            return
        }
        guard let uid = activeRecordOwnerID else { throw FirestoreServiceError.unauthenticated }
        let generation = listenerGeneration
        try await logged("updateCategory") {
            let ref = db.collection("users").document(uid).collection("categories").document(category.id)
            let data = try Firestore.Encoder().encode(category)
            try await accept("updateCategory", lateFailure: LateFailureMessage.edited(category.name, restoredTime: nil)) { ref.updateData(data, completion: $0) }
        }
        try requireSameSavedScheduleSession(uid, generation: generation)
    }

    enum CategoryReference: Int, CaseIterable {
        case schedule, saved, history
    }

    /// nil は表示用の参照の確認が未完了。確定にはサーバーから再読込する。
    @MainActor
    func categoryReferences() -> [String: Set<CategoryReference>]? {
        guard isMemoryOnly || (activeRecordOwnerID != nil && scheduleNotificationsReady &&
            savedScheduleLoadState == .loaded && !categoryLoadFailed && categoryPendingWrites.isEmpty &&
            !scheduleIsFromCache && !appliedScheduleIsFromCache && !exceptionIsFromCache &&
            !recordIsFromCache && !savedScheduleIsFromCache && !categoryIsFromCache) else { return nil }
        return Self.categoryReferences(schedules: schedules, exceptions: scheduleExceptions,
                                       sources: savedSchedules, appliedRows: appliedScheduleRows, records: records)
    }

    private static func categoryReferences(schedules: [Schedule], exceptions: [ScheduleException],
                                           sources: [SavedSchedule], appliedRows: [AppliedScheduleRow],
                                           records: [Record]) -> [String: Set<CategoryReference>] {
        var result: [String: Set<CategoryReference>] = [:]
        let recorded = Set(records.filter(\.hasRecordedActivity).map(\.scheduleId))
        var excluded = Set<String>()
        for schedule in schedules {
            for past in schedule.pastVersions ?? [] { result[past.categoryId, default: []].insert(.history) }
            if schedule.endedFrom != nil {
                // 削除後も過去の成績の集計に使う
                result[schedule.categoryId, default: []].insert(.history)
                continue
            }
            let hasHistory = recorded.contains(schedule.id)
            if hasHistory { result[schedule.categoryId, default: []].insert(.history) }
            if !hasHistory, let excludedID = excludedSingleOccurrenceID(schedule) {
                excluded.insert(excludedID)
                continue
            }
            result[schedule.categoryId, default: []].insert(.schedule)
        }
        for exception in exceptions where !excluded.contains(exception.id) {
            guard let id = exceptionCategoryID(exception) else { continue }
            result[id, default: []].insert(.schedule)
            if recorded.contains(exception.originalScheduleId) { result[id, default: []].insert(.history) }
        }
        for row in appliedRows {
            for version in row.versions {
                let id = version.content.categoryId
                result[id, default: []].insert(version.validUntil == nil ? .schedule : .history)
                if recorded.contains(row.id) { result[id, default: []].insert(.history) }
            }
        }
        for source in sources {
            for row in source.rows { result[row.categoryId, default: []].insert(.saved) }
        }
        return result
    }

    private static func excludedSingleOccurrenceID(_ schedule: Schedule) -> String? {
        // Only a proven exclusion of the sole occurrence can release its reference.
        guard schedule.repeatType == .once, let date = schedule.date,
              let day = try? PrivateEventDay(date), schedule.occurrenceExclusions?.isEmpty == false,
              ScheduleOccurrenceInputs(manual: [schedule], applied: [], exceptions: [], records: [])
                .occurrences(on: day, calendar: .current).isEmpty else { return nil }
        return "\(schedule.id)_\(date)"
    }

    private static func exceptionCategoryID(_ exception: ScheduleException) -> String? {
        guard exception.overrideFields["isDeleted"] != "true" else { return nil }
        return exception.overrideFields["categoryId"]
    }

    /// ERR-10。使用中または参照を確認できない場合は書き込まない。
    @discardableResult
    @MainActor
    func deleteCategory(id: String) async throws -> Bool {
        let ownerID = activeRecordOwnerID
        let generation = listenerGeneration
        // 同じ確定用クエリを並行して登録するとSDKが結果を共有するため、削除を1件ずつ処理する。
        if isDeletingCategory {
            await withCheckedContinuation { categoryDeletionWaiters.append($0) }
        } else {
            isDeletingCategory = true
        }
        defer {
            if categoryDeletionWaiters.isEmpty {
                isDeletingCategory = false
            } else {
                categoryDeletionWaiters.removeFirst().resume()
            }
        }
        try Task.checkCancellation()

        if isMemoryOnly {
            guard categoryReferences()?[id] == nil else { return false }
            guard categories.contains(where: { $0.id == id }) else { throw FirestoreServiceError.documentNotFound }
            try await memoryWrite?(.deleteCategory(id))
            guard categories.contains(where: { $0.id == id }) else { throw FirestoreServiceError.documentNotFound }
            guard categoryReferences()?[id] == nil else { return false }
            categories.removeAll { $0.id == id }
            return true
        }
        guard let uid = ownerID else { throw FirestoreServiceError.unauthenticated }
        return try await logged("deleteCategory") {
            try requireSameSavedScheduleSession(uid, generation: generation)
            let user = db.collection("users").document(uid)
            let revision = try await Self.serverRevision(user)
            try requireSameSavedScheduleSession(uid, generation: generation)
            let references = try await Self.serverCategoryReferences(user)
            try requireSameSavedScheduleSession(uid, generation: generation)
            guard references[id] == nil else { return false }
            let ref = Self.categoryRef(id, user: user)
            let deleted = try await savedScheduleTransaction { transaction in
                let current = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
                guard current == revision else { throw SavedScheduleError.stalePlan }
                guard try transaction.getDocument(ref).exists else { throw FirestoreServiceError.documentNotFound }
                transaction.deleteDocument(ref)
                transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
                return true
            }
            try requireSameSavedScheduleSession(uid, generation: generation)
            return deleted
        }
    }

    // MARK: - Records（FR-09。2026-07-29全面改訂：開始・終了2段階記録。旧setRecordを4メソッドに分割）

    /// FR-09 Step1「スタート」：actualStartAtに押した時刻・statusにinProgressを設定する
    /// （2026-12-26：圏外では再接続した時刻になるため、サーバータイムスタンプから変更）。
    /// 2026-07-30追加：完了済み（done）の実績をやり直す際にもこのメソッドをそのまま再利用する
    /// （RecordDetailPanelの「実績を記録し直す」確認後）。そのため`actualEndAt`も明示的に削除し、
    /// 前回の完了時刻が新しい計測に持ち越されないようにする（Step7「実績のやり直し」参照）
    @MainActor
    func startRecord(scheduleId: String, date: String, ownerID: String, at timestamp: Date, method: StartMethod? = nil) async throws {
        // 圏外では、サーバーの確認が済むまで古い予約が残る。始めた後に催促が届かないよう、先に止める（FR-29）
        if activeRecordOwnerID == ownerID {
            await WidgetRecordActions.markFollowUpNotificationsRunning(scheduleId: scheduleId, dateKey: date)
        }
        try await logged("startRecord") {
            try await writeRecordedActivity(scheduleId: scheduleId, date: date, ownerID: ownerID) { _ in [
                "status": RecordStatus.inProgress.rawValue,
                "actualStartAt": timestamp,
                "actualEndAt": FieldValue.delete(),
                "startMethod": method?.rawValue ?? FieldValue.delete()
            ] }
        }
    }

    /// FR-09 Step4「ストップ」：actualEndAtに押した時刻・statusにdoneを設定する。
    /// FR-08 Step3・FR-09 Step4の未発火フォローアップ通知キャンセルをここから呼び出す
    @MainActor
    func stopRecord(scheduleId: String, date: String, ownerID: String, at timestamp: Date) async throws {
        // 通知の取消は端末だけで済む。サーバーの応答を待つ間に届かないよう先に行う。
        // 書込みに失敗した場合は、次の通知の更新で予約し直される。
        if activeRecordOwnerID == ownerID {
            await NotificationService.shared.cancelFollowUpNotifications(scheduleId: scheduleId, date: date)
        }
        try await logged("stopRecord") {
            try await writeRecordedActivity(scheduleId: scheduleId, date: date, ownerID: ownerID) { _ in [
                "status": RecordStatus.done.rawValue,
                "actualEndAt": timestamp
            ] }
        }
    }

    /// FR-09 Step3「キャンセル」（進行中→未着手）：actualStartAtを削除しstatusをnotStartedに戻す
    @MainActor
    func cancelRecord(scheduleId: String, date: String, ownerID: String) async throws {
        try await logged("cancelRecord") {
            let uid = try requireRecordOwner(ownerID)
            let user = db.collection("users").document(uid)
            let ref = user.collection("records").document("\(scheduleId)_\(date)")
            let batch = db.batch()
            batch.setData([
                "scheduleId": scheduleId,
                "date": date,
                "status": RecordStatus.notStarted.rawValue,
                "actualStartAt": FieldValue.delete(),
                "startMethod": FieldValue.delete()
            ], forDocument: ref, merge: true)
            Self.advanceScheduleRevision(in: batch, user: user)
            try await accept("cancelRecord", lateFailure: LateFailureMessage.recorded(storedSchedule(id: scheduleId)?.title)) { batch.commit(completion: $0) }
        }
    }

    /// FR-20拡張（2026-08-11新設）：ウィジェットで記録した開始・終了時刻を、実際にタップされた
    /// 時刻のままFirestoreへ反映する。サーバーの確定を受け取る前に戻る場合は`.unconfirmed`を投げ、
    /// 呼出し元が保留を残せるようにする（確定が後から届いたら、完了済みの保留をここで消す）
    @MainActor
    func reconcileWidgetRecord(_ pending: WidgetPendingRecord) async throws {
        if pending.actualEndAt != nil, activeRecordOwnerID == pending.ownerID {
            await NotificationService.shared.cancelFollowUpNotifications(scheduleId: pending.scheduleId, date: pending.dateKey)
        }
        let scheduleId = pending.scheduleId
        let date = pending.dateKey
        let ownerID = pending.ownerID
        // 開始が記録済みなら書き直さない。購読が追いつく前に、別の端末の完了を「計測中」へ戻さないため
        if pending.actualEndAt == nil, let current = record(scheduleId: scheduleId, date: date), current.status == .inProgress,
           let start = current.actualStartAt, abs(start.timeIntervalSince(pending.actualStartAt)) < 1 { return }
        let generation = listenerGeneration
        try await logged("reconcileWidgetRecord") {
            do {
                try await writeRecordedActivity(scheduleId: scheduleId, date: date, ownerID: ownerID,
                                                widgetRecord: pending) { _ in
                    var data: [String: Any] = ["actualStartAt": pending.actualStartAt]
                    if let method = pending.startMethod { data["startMethod"] = method.rawValue }
                    if let actualEndAt = pending.actualEndAt {
                        data["status"] = RecordStatus.done.rawValue
                        data["actualEndAt"] = actualEndAt
                    } else {
                        data["status"] = RecordStatus.inProgress.rawValue
                    }
                    return data
                }
            } catch let error as NSError where error.domain == FirestoreErrorDomain &&
                error.code == FirestoreErrorCode.permissionDenied.rawValue {
                try requireSameSavedScheduleSession(ownerID, generation: generation)
                // Either commit path can be denied by rules. Check current references
                // in a read-only transaction without resubmitting the rejected write.
                let user = db.collection("users").document(ownerID)
                let ref = user.collection("records").document("\(scheduleId)_\(date)")
                let categoriesExist = try await savedScheduleTransaction { transaction in
                    try Self.recordHistoryCategoriesExist(
                        record: transaction.getDocument(ref), scheduleId: scheduleId,
                        transaction: transaction, user: user
                    )
                }
                try requireSameSavedScheduleSession(ownerID, generation: generation)
                guard categoriesExist else { throw WidgetRecordSyncError.missingHistoryCategory }
                throw error
            }
        }
    }

    /// FR-15 Step4：reason/reasonNoteをmergeする。2026-07-30（コードレビューで発見・修正）：
    /// 以前はローカルの`records`配列を直接書き換えるだけでFirestoreへ書き込んでおらず、次回の
    /// スナップショット反映でこのローカル変更が消える実装ドリフトがあった（detailed_design.md
    /// 2-3節で既に指摘済み）。他のRecord系メソッド（startRecord等）と同じ`setData(merge:)`
    /// パターンに揃えた
    ///
    /// ⚠️ 2026-08-12バグ修正：一度も`startRecord`が呼ばれていない（スケジュールに全く着手して
    /// いない）対象にこのメソッドを呼ぶと、対象のFirestoreドキュメントがまだ存在しないため
    /// `setData(merge:)`が`status`フィールドを持たない新規ドキュメントを作成していた。`Record`
    /// （Models/Record.swift）の`status`は非Optionalのため、`recordListener`のスナップショット
    /// デコード（`try? $0.data(as: Record.self)`）がこのドキュメントに対して失敗し、`records`
    /// 配列から静かに除外される。結果、`unrecordedFollowUpTargets`が`existing`をnilのまま扱い、
    /// 一度言い訳を記録してもアプリ再起動のたびに同じ対象が再び言い訳登録画面に表示される
    /// 不具合になっていた（ユーザー報告により発覚）。2026-12-26：圏外でも保存できるよう端末の情報だけで
    /// 書く。既存の有無をサーバーで確かめられないため`status`は書かず、`Record`の読取り側で
    /// `.notStarted`とみなす
    @MainActor
    func setExcuse(scheduleId: String, date: String, reason: ExcuseReason, reasonNote: String?) async throws {
        let id = "\(scheduleId)_\(date)"
        if isMemoryOnly {
            guard currentUserId != nil else { throw FirestoreServiceError.unauthenticated }
            var updated = record(scheduleId: scheduleId, date: date)
                ?? Record(scheduleId: scheduleId, date: date, status: .notStarted)
            updated.reason = reason
            updated.reasonNote = reasonNote
            if let index = records.firstIndex(where: { $0.id == id }) {
                records[index] = updated
            } else {
                records.append(updated)
            }
            memoryScheduleRevision += 1
            return
        }
        guard let uid = activeRecordOwnerID else { throw FirestoreServiceError.unauthenticated }
        try await logged("setExcuse") {
            try await writeRecordedActivity(scheduleId: scheduleId, date: date, ownerID: uid) { exists in
                var data: [String: Any] = ["reason": reason.rawValue]
                if exists == false { data["status"] = RecordStatus.notStarted.rawValue }
                // 「その他」から選び直したとき、前の文を残さない
                data["reasonNote"] = reasonNote ?? FieldValue.delete()
                return data
            }
        }
    }

    /// - Parameter fields: 既存の記録の有無を受け取る。端末の情報だけで書くときは`nil`
    @MainActor
    private func writeRecordedActivity(scheduleId: String, date: String, ownerID: String,
                                       widgetRecord: WidgetPendingRecord? = nil,
                                       fields: @escaping (Bool?) -> [String: Any]) async throws {
        let uid = try requireRecordOwner(ownerID)
        let generation = listenerGeneration
        let user = db.collection("users").document(uid)
        let ref = user.collection("records").document("\(scheduleId)_\(date)")
        func recordData(exists: Bool?) -> [String: Any] {
            var data = fields(exists)
            data["scheduleId"] = scheduleId
            data["date"] = date
            return data
        }
        // An offline batch can verify the category IDs present in the local schedule snapshots.
        if let categoryIDs = recordCategoryIDs(scheduleId: scheduleId, date: date) {
            let batch = db.batch()
            for id in categoryIDs.sorted() { try Self.requireCategory(id, in: batch, user: user) }
            batch.setData(recordData(exists: nil), forDocument: ref, merge: true)
            Self.advanceScheduleRevision(in: batch, user: user)
            do {
                let confirmed = try await accept("writeRecordedActivity", onLateAnswer: { [weak self] error in
                    if let widgetRecord {
                        // 失敗した保留は残っているため、次の復帰時に送り直される。
                        if error == nil, widgetRecord.actualEndAt != nil { WidgetRecordStore.shared.remove(widgetRecord) }
                        return
                    }
                    guard let error = error as NSError? else { return }
                    guard error.domain == FirestoreErrorDomain, error.code == FirestoreErrorCode.notFound.rawValue else {
                        self?.reportLateFailure(error, operation: "writeRecordedActivity", uid: ownerID,
                                                message: LateFailureMessage.recorded(self?.storedSchedule(id: scheduleId)?.title))
                        return
                    }
                    Task { @MainActor in
                        do {
                            try await self?.writeRecordInTransaction(
                                ref: ref, user: user, scheduleId: scheduleId, ownerID: ownerID,
                                generation: generation, isWidgetSync: false, data: recordData
                            )
                        } catch {
                            self?.reportLateFailure(error, operation: "writeRecordedActivity.retry", uid: ownerID,
                                                    message: LateFailureMessage.recorded(self?.storedSchedule(id: scheduleId)?.title))
                        }
                    }
                }) { batch.commit(completion: $0) }
                try requireSameSavedScheduleSession(ownerID, generation: generation)
                if widgetRecord != nil, !confirmed { throw WidgetRecordSyncError.unconfirmed }
                return
            } catch let error as NSError where error.domain == FirestoreErrorDomain &&
                error.code == FirestoreErrorCode.notFound.rawValue {
                // The original or its category may have been removed. Recheck the actual references.
                try requireSameSavedScheduleSession(ownerID, generation: generation)
            }
        }
        try await writeRecordInTransaction(ref: ref, user: user, scheduleId: scheduleId, ownerID: ownerID,
                                           generation: generation, isWidgetSync: widgetRecord != nil, data: recordData)
    }

    @MainActor
    private func writeRecordInTransaction(ref: DocumentReference, user: DocumentReference, scheduleId: String,
                                          ownerID: String, generation: UUID, isWidgetSync: Bool,
                                          data: @escaping (Bool?) -> [String: Any]) async throws {
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        let written = try await savedScheduleTransaction { transaction in
            let snapshot = try transaction.getDocument(ref)
            let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
            guard try Self.recordHistoryCategoriesExist(
                record: snapshot, scheduleId: scheduleId, transaction: transaction, user: user
            ) else {
                if isWidgetSync { return false }
                throw FirestoreServiceError.documentNotFound
            }
            transaction.setData(data(snapshot.exists), forDocument: ref, merge: true)
            transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            return true
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        guard written else { throw WidgetRecordSyncError.missingHistoryCategory }
    }

    @MainActor
    private func recordCategoryIDs(scheduleId: String, date: String) -> Set<String>? {
        var ids = Set<String>()
        let recordID = "\(scheduleId)_\(date)"
        if let schedule = schedules.first(where: { $0.id == scheduleId }) {
            ids.insert((schedule.effective(on: date) ?? schedule).categoryId)
            if let excludedID = Self.excludedSingleOccurrenceID(schedule) {
                if let exception = scheduleExceptions.first(where: { $0.id == excludedID }) {
                    if let id = Self.exceptionCategoryID(exception) { ids.insert(id) }
                } else if !notificationSnapshots.contains("scheduleExceptions") || exceptionLoadFailed {
                    // The missing exception may still protect a second category when history is restored.
                    return nil
                }
            }
        } else if let row = appliedScheduleRows.first(where: { $0.id == scheduleId }) {
            if let version = row.versions.last(where: { $0.includes(date) }) {
                ids.insert(version.content.categoryId)
            }
        } else {
            return nil
        }
        if let exception = scheduleExceptions.first(where: { $0.id == recordID }),
           let id = Self.exceptionCategoryID(exception) {
            ids.insert(id)
        }
        return ids
    }

    private static func recordHistoryCategoriesExist(record: DocumentSnapshot, scheduleId: String,
                                                      transaction: Transaction, user: DocumentReference) throws -> Bool {
        if try record.exists && decodeRecord(record).hasRecordedActivity { return true }
        let snapshot = try transaction.getDocument(user.collection("schedules").document(scheduleId))
        // An absent original can still receive a record. Applied rows and other existing schedules
        // already protect their categories. History can restore a released reference on an excluded one-off.
        guard snapshot.exists else { return true }
        let schedule = try decodeSchedule(snapshot)
        guard let excludedID = excludedSingleOccurrenceID(schedule) else { return true }
        let exception = try transaction.getDocument(user.collection("scheduleExceptions").document(excludedID))
        var ids: Set<String> = [schedule.categoryId]
        if exception.exists, let id = try exceptionCategoryID(decodeScheduleException(exception)) { ids.insert(id) }
        do {
            try requireCategories(ids, in: transaction, user: user)
            return true
        } catch FirestoreServiceError.documentNotFound {
            return false
        }
    }

    /// FR-15 Step1（2026-07-30追加。既存の欠落を発見し実装）：前日以前で`followUpMinutesList`が
    /// 空でないスケジュールのうち、対象日のrecordがstatus!=done・reason未記録の(scheduleId, date)組を抽出する
    /// （2026-08-04：followUpEnabled廃止に伴い条件変更）。
    /// 遡る範囲はFR-06〜08の通知スケジューリング窓（7日）に合わせる（2026-07-22決定・progress.md
    /// 参照。アプリを7日以上起動しなかった場合はその間フォローアップ通知自体届いていないため、
    /// 遡及もそれ以上は不要と判断）
    @MainActor
    func unrecordedFollowUpTargets(asOf date: Date) -> [(scheduleId: String, date: String)] {
        let calendar = Calendar.current
        let records = recordsIncludingUnsent
        var targets: [(scheduleId: String, date: String)] = []
        for daysAgo in 1...7 {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: date) else { continue }
            let dateKey = day.dateKey
            for schedule in schedules(on: day) where !schedule.followUpMinutesList.isEmpty {
                guard let interval = ScheduleTiming.interval(startDate: day, startTime: schedule.startTime, endTime: schedule.endTime),
                      let firstFollowUp = schedule.followUpMinutesList.min(),
                      date >= interval.end.addingTimeInterval(Double(firstFollowUp) * 60) else { continue }
                let existing = records.first { $0.scheduleId == schedule.id && $0.date == dateKey }
                guard existing?.status != .done, existing?.reason == nil else { continue }
                targets.append((scheduleId: schedule.id, date: dateKey))
            }
        }
        return targets
    }

    func record(scheduleId: String, date: String) -> Record? {
        records.first { $0.scheduleId == scheduleId && $0.date == date }
    }

    /// 指定日に該当するスケジュールを`startTime`昇順で返す（繰り返し設定＋scheduleExceptionsの
    /// 「この回のみ」編集・削除を反映。FR-04 Step2）
    func schedules(on date: Date, calendar: Calendar = .current) -> [Schedule] {
        scheduleResolution(on: date, calendar: calendar).included
    }

    /// 連続日数を集計する間は同じ予定・例外・実績を参照し、日ごとに全実績を索引化しない。
    func scheduleLookup(calendar: Calendar) -> (Date) -> [Schedule] {
        let inputs = ScheduleOccurrenceInputs(manual: schedules, applied: appliedScheduleRows,
                                              exceptions: scheduleExceptions, records: records)
        let formatter = Date.mockDateFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return { date in
            guard let day = try? PrivateEventDay(formatter.string(from: date)) else { return [] }
            return inputs.occurrences(on: day, calendar: calendar).compactMap { $0.unresolved ? nil : $0.schedule }
        }
    }

    func scheduleHolidayStatusUnresolved(on date: Date, calendar: Calendar = .current) -> Bool {
        if !scheduleResolution(on: date, calendar: calendar).unresolved.isEmpty { return true }
        guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { return false }
        return scheduleResolution(on: previous, calendar: calendar).unresolved.contains { schedule in
            guard let start = ScheduleTiming.minutes(schedule.startTime), let end = ScheduleTiming.minutes(schedule.endTime) else {
                return false
            }
            return end > 0 && end < start
        }
    }

    /// 「いつもの日」の計画どおりに適用したときの、その日の予定。書き込まずに、適用後の表示と同じ計算で求める
    func schedules(on date: Date, applying plan: SavedScheduleApplyPlan, calendar: Calendar = .current) -> [Schedule] {
        scheduleResolution(on: date, calendar: calendar, plan: plan).included
    }

    private func scheduleResolution(on date: Date, calendar: Calendar, plan: SavedScheduleApplyPlan? = nil) -> (included: [Schedule], unresolved: [Schedule]) {
        guard let day = try? PrivateEventDay(ScheduleTiming.dateKey(date, calendar: calendar)) else { return ([], []) }
        var manual = schedules, applied = appliedScheduleRows
        if let plan {
            let manualIDs = Set(plan.manualChanges.map(\.id)), appliedIDs = Set(plan.changes.map(\.id))
            manual = manual.filter { !manualIDs.contains($0.id) } + plan.manualChanges
            applied = applied.filter { !appliedIDs.contains($0.id) } + plan.changes
        }
        let occurrences = ScheduleOccurrenceInputs(manual: manual, applied: applied,
                                                    exceptions: scheduleExceptions, records: records)
            .occurrences(on: day, calendar: calendar)
        return (occurrences.filter { !$0.unresolved }.map(\.schedule).sorted { $0.startTime < $1.startTime },
                occurrences.filter(\.unresolved).map(\.schedule))
    }

    static func resolving(_ exception: ScheduleException?, for schedule: Schedule) -> Schedule? {
        guard let exception else { return schedule }
        guard exception.overrideFields["isDeleted"] != "true" else { return nil }
        return applyingOverride(exception.overrideFields, to: schedule)
    }

    func occurrences(overlapping day: Date, calendar: Calendar = .current) -> [ScheduleOccurrence] {
        guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return [] }
        return [previous, day].flatMap { origin in
            schedules(on: origin, calendar: calendar).compactMap { ScheduleOccurrence(schedule: $0, startDate: origin, calendar: calendar) }
        }.filter { ScheduleDaySegment(occurrence: $0, on: day, calendar: calendar) != nil }
        .sorted { $0.interval.start == $1.interval.start ? $0.id < $1.id : $0.interval.start < $1.interval.start }
    }

    func segments(on day: Date) -> [ScheduleDaySegment] {
        occurrences(overlapping: day).compactMap { ScheduleDaySegment(occurrence: $0, on: day) }
    }

    /// FR-04「この回のみ」編集：周期・曜日を除く変更後の項目を文字列化してscheduleExceptionsに保存する
    static func overrideFields(from schedule: Schedule) -> [String: String] {
        [
            "title": schedule.title,
            "startTime": schedule.startTime,
            "endTime": schedule.endTime,
            "categoryId": schedule.categoryId,
            "isProtectedTime": schedule.isProtectedTime ? "true" : "false",
            "preNotifyMinutesList": schedule.preNotifyMinutesList.map(String.init).joined(separator: ","),
            "followUpMinutesList": schedule.followUpMinutesList.map(String.init).joined(separator: ","),
            "motivationText": schedule.motivationText ?? ""
        ]
    }

    /// `overrideFields`（1-2/1-3の方針で全値を文字列化したもの）を元のスケジュールへ反映する
    private static func applyingOverride(_ overrideFields: [String: String], to schedule: Schedule) -> Schedule {
        var result = schedule
        if let title = overrideFields["title"] { result.title = title }
        if let startTime = overrideFields["startTime"] { result.startTime = startTime }
        if let endTime = overrideFields["endTime"] { result.endTime = endTime }
        // 周期と曜日は1回だけの変更に含めない（FR-04）。以前の文書が持つ`repeatType`・`repeatDays`は、
        // 後から全体の曜日を変えた予定を元の曜日へ戻してしまうため読まない（2026-12-26）
        if let categoryId = overrideFields["categoryId"] { result.categoryId = categoryId }
        if let raw = overrideFields["isProtectedTime"] { result.isProtectedTime = (raw == "true") }
        if let raw = overrideFields["preNotifyMinutesList"] {
            result.preNotifyMinutesList = raw.split(separator: ",").compactMap { Int($0) }
        }
        if let raw = overrideFields["followUpMinutesList"] {
            result.followUpMinutesList = raw.split(separator: ",").compactMap { Int($0) }
        }
        if let raw = overrideFields["motivationText"] { result.motivationText = raw.isEmpty ? nil : raw }
        return result
    }
}

extension FirestoreService {
    private struct SavedScheduleData: Codable {
        let name: String
        let rows: [SavedScheduleRow]
    }

    private struct ScheduleWriteState: Decodable {
        let revision: Int64
    }

    private struct ApplicationInputs {
        let revision: Int64
        let applied: [AppliedScheduleRow]
        let manual: [Schedule]
        var occurrences: ScheduleOccurrenceInputs? = nil
    }

    private static func revisionRef(_ user: DocumentReference) -> DocumentReference {
        user.collection("scheduleWriteState").document("current")
    }

    private static func readRevision(_ snapshot: DocumentSnapshot) throws -> Int64 {
        guard snapshot.exists else { return 0 }
        let revision = try snapshot.data(as: ScheduleWriteState.self).revision
        guard revision > 0, revision < Int64.max else { throw SavedScheduleError.conflict }
        return revision
    }

    private static func advanceScheduleRevision(in batch: WriteBatch, user: DocumentReference) {
        batch.setData(["revision": FieldValue.increment(Int64(1))], forDocument: revisionRef(user), merge: true)
    }

    private static func categoryRef(_ id: String, user: DocumentReference) -> DocumentReference {
        user.collection("categories").document(id)
    }

    private static func requireCategory(_ id: String, in batch: WriteBatch, user: DocumentReference) throws {
        guard !id.isEmpty, !id.contains("/") else { throw SavedScheduleError.invalidInput }
        // updateData requires the category to exist at commit and leaves its name and color intact.
        batch.updateData(["id": id], forDocument: categoryRef(id, user: user))
    }

    private static func requireCategories(_ ids: Set<String>, in transaction: Transaction, user: DocumentReference) throws {
        for id in ids.sorted() {
            guard !id.isEmpty, !id.contains("/") else { throw SavedScheduleError.invalidInput }
            guard try transaction.getDocument(categoryRef(id, user: user)).exists else {
                throw FirestoreServiceError.documentNotFound
            }
        }
    }

    private static func serverRevision(_ user: DocumentReference) async throws -> Int64 {
        let snapshot = try await revisionRef(user).getDocument(source: .server)
        guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else { throw SavedScheduleError.conflict }
        return try readRevision(snapshot)
    }

    /// 常時購読と別のクエリで全件を確認する。取得中に更新があれば、削除時の更新番号照合で止める。
    private static func categoryCheckDocuments(_ collection: CollectionReference) async throws -> [QueryDocumentSnapshot] {
        let pageSize = 500
        let firstPage = collection.limit(to: pageSize)
        var query = firstPage
        var documents: [QueryDocumentSnapshot] = []
        while true {
            try Task.checkCancellation()
            let snapshot = try await query.getDocuments(source: .server)
            let page = try serverDocuments(snapshot)
            documents.append(contentsOf: page)
            guard page.count == pageSize, let last = page.last else { return documents }
            query = firstPage.start(afterDocument: last)
        }
    }

    private static func serverCategoryReferences(_ user: DocumentReference) async throws -> [String: Set<CategoryReference>] {
        async let schedules = categoryCheckDocuments(user.collection("schedules"))
        async let exceptions = categoryCheckDocuments(user.collection("scheduleExceptions"))
        async let sources = categoryCheckDocuments(user.collection("savedSchedules"))
        async let applied = categoryCheckDocuments(user.collection("appliedScheduleRows"))
        async let records = categoryCheckDocuments(user.collection("records"))
        return try await categoryReferences(
            schedules: schedules.map(decodeSchedule),
            exceptions: exceptions.map(decodeScheduleException),
            sources: sources.map(decodeSavedSchedule),
            appliedRows: applied.map(decodeAppliedSchedule),
            records: records.map(decodeRecord)
        )
    }

    private static func decodeRecord(_ snapshot: DocumentSnapshot) throws -> Record {
        let record = try snapshot.data(as: Record.self)
        guard record.id == snapshot.documentID else { throw SavedScheduleError.conflict }
        return record
    }

    private static func decodeScheduleException(_ snapshot: DocumentSnapshot) throws -> ScheduleException {
        let exception = try snapshot.data(as: ScheduleException.self)
        guard exception.id == snapshot.documentID else { throw SavedScheduleError.conflict }
        return exception
    }

    private static func decodeSavedSchedule(_ snapshot: DocumentSnapshot) throws -> SavedSchedule {
        let data = try snapshot.data(as: SavedScheduleData.self)
        return try SavedSchedule(id: snapshot.documentID, name: data.name, rows: data.rows).validated()
    }

    private static func decodeAppliedSchedule(_ snapshot: DocumentSnapshot) throws -> AppliedScheduleRow {
        try snapshot.data(as: AppliedScheduleRow.self).validated(documentID: snapshot.documentID)
    }

    @MainActor
    private func requireSavedScheduleOwner(_ ownerID: String) throws {
        let active = isMemoryOnly ? savedScheduleUserID : activeRecordOwnerID
        guard let active, active == ownerID, currentUserId == ownerID else {
            throw FirestoreServiceError.unauthenticated
        }
    }

    @MainActor
    private func requireSameSavedScheduleSession(_ ownerID: String, generation: UUID) throws {
        try requireSavedScheduleOwner(ownerID)
        guard listenerGeneration == generation else { throw FirestoreServiceError.unauthenticated }
    }

    func savedScheduleRows(on date: Date, calendar: Calendar = .current) -> [SavedScheduleRow] {
        schedules(on: date, calendar: calendar).map { SavedScheduleRow($0, rowID: UUID().uuidString) }
    }

    func isAppliedSchedule(id: String) -> Bool {
        appliedScheduleRows.contains { $0.id == id }
    }

    @MainActor
    func saveSavedSchedule(_ input: SavedSchedule, ownerID: String) async throws {
        try requireSavedScheduleOwner(ownerID)
        let source = try input.validated()
        if isMemoryOnly {
            if let old = savedSchedules.first(where: { $0.id == source.id }) {
                guard old == source else { throw SavedScheduleError.conflict }
            } else {
                savedSchedules.append(source)
                savedSchedules.sort { ($0.name, $0.id) < ($1.name, $1.id) }
                memoryScheduleRevision += 1
            }
            return
        }

        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let ref = user.collection("savedSchedules").document(source.id)
        let data = try Firestore.Encoder().encode(SavedScheduleData(name: source.name, rows: source.rows))
        _ = try await savedScheduleTransaction { transaction in
            let existing = try transaction.getDocument(ref)
            if existing.exists {
                guard try Self.decodeSavedSchedule(existing) == source else { throw SavedScheduleError.conflict }
            } else {
                let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
                try Self.requireCategories(Set(source.rows.map(\.categoryId)), in: transaction, user: user)
                transaction.setData(data, forDocument: ref)
                transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            }
            return true
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
    }

    /// 「いつもの日」の名前か中身を直す。もう入れた予定は自分の写しを持つので、変わらない。
    /// ほかの端末で先に変わっていたら、上書きせずに断る。同じ内容のやり直しは、そのまま通す
    @MainActor
    func updateSavedSchedule(_ input: SavedSchedule, from old: SavedSchedule, ownerID: String) async throws {
        try requireSavedScheduleOwner(ownerID)
        let source = try input.validated()
        guard source.id == old.id else { throw SavedScheduleError.invalidInput }
        if isMemoryOnly {
            guard let index = savedSchedules.firstIndex(where: { $0.id == source.id }) else { throw FirestoreServiceError.documentNotFound }
            guard savedSchedules[index] != source else { return }
            guard savedSchedules[index] == old else { throw SavedScheduleError.conflict }
            savedSchedules[index] = source
            savedSchedules.sort { ($0.name, $0.id) < ($1.name, $1.id) }
            memoryScheduleRevision += 1
            return
        }

        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let ref = user.collection("savedSchedules").document(source.id)
        let data = try Firestore.Encoder().encode(SavedScheduleData(name: source.name, rows: source.rows))
        // 断る理由は、投げずに結果で返す。途中で投げると、SDKが通信の失敗とみなして何度もやり直し、知らせが数秒遅れる
        let outcome: SavedDayOutcome = try await savedScheduleTransaction { transaction in
            let existing = try transaction.getDocument(ref)
            guard existing.exists else { return .missing }
            let current = try Self.decodeSavedSchedule(existing)
            guard current != source else { return .done }
            guard current == old else { return .changed }
            let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
            for id in Set(source.rows.map(\.categoryId)).subtracting(old.rows.map(\.categoryId)).sorted() {
                guard !id.isEmpty, !id.contains("/"), try transaction.getDocument(Self.categoryRef(id, user: user)).exists else { return .missing }
            }
            transaction.setData(data, forDocument: ref)
            transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            return .done
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        try outcome.check()
    }

    private enum SavedDayOutcome {
        case done, changed, missing

        func check() throws {
            switch self {
            case .done: break
            case .changed: throw SavedScheduleError.conflict
            case .missing: throw FirestoreServiceError.documentNotFound
            }
        }
    }

    /// 「いつもの日」を消す。もう入れた予定は残る
    @MainActor
    func deleteSavedSchedule(_ source: SavedSchedule, ownerID: String) async throws {
        try requireSavedScheduleOwner(ownerID)
        if isMemoryOnly {
            guard let current = savedSchedules.first(where: { $0.id == source.id }) else { return }
            guard current == source else { throw SavedScheduleError.conflict }
            savedSchedules.removeAll { $0.id == source.id }
            memoryScheduleRevision += 1
            return
        }

        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let ref = user.collection("savedSchedules").document(source.id)
        let outcome: SavedDayOutcome = try await savedScheduleTransaction { transaction in
            let existing = try transaction.getDocument(ref)
            guard existing.exists else { return .done }
            guard try Self.decodeSavedSchedule(existing) == source else { return .changed }
            let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
            transaction.deleteDocument(ref)
            transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            return .done
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        try outcome.check()
    }

    /// 編集中だけは受信済みの予定を使う。確認画面と確定時は必ず改めて照合する。
    @MainActor
    func draftSavedScheduleApplication(_ input: SavedScheduleApplyCommand, ownerID: String) async throws -> SavedScheduleApplyPlan {
        try requireSavedScheduleOwner(ownerID)
        guard input.usesOccurrencePolicy, isMemoryOnly || (scheduleNotificationsReady && !isOffline) else {
            return try await previewSavedScheduleApplication(input, ownerID: ownerID)
        }
        let command = try input.validated()
        guard savedSchedules.contains(where: { $0.id == command.sourceID }) else {
            throw FirestoreServiceError.documentNotFound
        }
        let inputs = ScheduleOccurrenceInputs(manual: schedules, applied: appliedScheduleRows,
                                              exceptions: scheduleExceptions, records: records)
        // サーバーの更新番号を持たない下書きは承認済み計画として使用できない。
        return try SavedSchedulePlanner.occurrencePlan(command, revision: -1, inputs: inputs)
    }

    @MainActor
    func previewSavedScheduleApplication(_ input: SavedScheduleApplyCommand, ownerID: String) async throws -> SavedScheduleApplyPlan {
        try requireSavedScheduleOwner(ownerID)
        let command = try input.validated()
        if isMemoryOnly {
            return try memoryApplicationPlan(command)
        }

        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let inputs = try await readApplicationInputs(command, user: user)
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        let plan: SavedScheduleApplyPlan = try await savedScheduleTransaction { transaction in
            try Self.transactionApplicationPlan(transaction, user: user, command: command, inputs: inputs)
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        return plan
    }

    @MainActor
    func completedSavedScheduleApplication(_ input: SavedScheduleApplyCommand,
                                           ownerID: String) async throws -> SavedScheduleApplyResult? {
        try requireSavedScheduleOwner(ownerID)
        let command = try input.validated()
        return try await completedSavedScheduleApplication(command, digest: command.digest(), ownerID: ownerID)
    }

    @MainActor
    private func completedSavedScheduleApplication(_ command: SavedScheduleApplyCommand, digest: String,
                                                   ownerID: String) async throws -> SavedScheduleApplyResult? {
        if isMemoryOnly {
            return try memorySavedScheduleOperations[command.operationID].map {
                try Self.operationResult($0, for: command, digest: digest)
            }
        }
        let generation = listenerGeneration
        let snapshot = try await db.collection("users").document(ownerID)
            .collection("savedScheduleOperations").document(command.operationID).getDocument(source: .server)
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else { throw SavedScheduleError.conflict }
        guard snapshot.exists else { return nil }
        return try Self.operationResult(snapshot.data(as: SavedScheduleOperation.self), for: command, digest: digest)
    }

    @MainActor
    func applySavedSchedule(_ input: SavedScheduleApplyCommand, confirming confirmedPlan: SavedScheduleApplyPlan?,
                            ownerID: String) async throws -> SavedScheduleApplyResult {
        try requireSavedScheduleOwner(ownerID)
        let command = try input.validated()
        let digest = try command.digest()

        let generation = listenerGeneration
        if let completed = try await completedSavedScheduleApplication(command, digest: digest, ownerID: ownerID) {
            try requireSameSavedScheduleSession(ownerID, generation: generation)
            return completed
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        if isMemoryOnly {
            if let operation = memorySavedScheduleOperations[command.operationID] {
                return try Self.operationResult(operation, for: command, digest: digest)
            }
            let plan = try memoryApplicationPlan(command)
            try Self.checkConfirmation(confirmedPlan, against: plan, command: command)
            var rows = appliedScheduleRows
            for updated in plan.changes {
                rows.removeAll { $0.id == updated.id }
                rows.append(updated)
            }
            let updatedIDs = Set(plan.manualChanges.map(\.id))
            let updatedSchedules = schedules.filter { !updatedIDs.contains($0.id) } + plan.manualChanges
            memoryScheduleRevision += 1
            memorySavedScheduleOperations[command.operationID] = Self.operation(command, digest: digest, result: plan.result)
            schedules = updatedSchedules
            appliedScheduleRows = rows
            return plan.result
        }

        let user = db.collection("users").document(ownerID)
        let operationRef = user.collection("savedScheduleOperations").document(command.operationID)
        let inputs = try await readApplicationInputs(command, user: user)
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        let result: SavedScheduleApplyResult = try await savedScheduleTransaction { transaction in
            let savedOperation = try transaction.getDocument(operationRef)
            if savedOperation.exists {
                return try Self.operationResult(savedOperation.data(as: SavedScheduleOperation.self), for: command, digest: digest)
            }
            let plan = try Self.transactionApplicationPlan(transaction, user: user, command: command, inputs: inputs)
            try Self.checkConfirmation(confirmedPlan, against: plan, command: command)
            let existingManual = Set(inputs.manual.map(\.id))
            let newManual = plan.manualChanges.filter { !existingManual.contains($0.id) }
            let scheduleCollection = user.collection("schedules")
            for schedule in newManual {
                guard try !transaction.getDocument(scheduleCollection.document(schedule.id)).exists else {
                    throw SavedScheduleError.conflict
                }
            }
            let previousApplied = Dictionary(uniqueKeysWithValues: inputs.applied.map { ($0.id, $0.versions) })
            var categoryIDs = Set(newManual.map(\.categoryId))
            for row in plan.changes {
                // The planner can append one version, or only close and exclude existing occurrences.
                guard let version = row.versions.last else { continue }
                let previous = previousApplied[row.id] ?? []
                let alreadyPresent = previous.contains {
                    $0.validFrom == version.validFrom && $0.content == version.content &&
                        $0.weekdayCondition == version.weekdayCondition
                }
                if !alreadyPresent { categoryIDs.insert(version.content.categoryId) }
            }
            try Self.requireCategories(categoryIDs, in: transaction, user: user)
            for schedule in plan.manualChanges {
                let ref = scheduleCollection.document(schedule.id)
                if existingManual.contains(schedule.id) {
                    let exclusions = try Firestore.Encoder().encode(
                        ScheduleExclusionUpdate(occurrenceExclusions: schedule.occurrenceExclusions ?? [])
                    )
                    transaction.updateData(exclusions, forDocument: ref)
                } else {
                    transaction.setData(try Firestore.Encoder().encode(schedule), forDocument: ref)
                }
            }
            for row in plan.changes {
                let ref = user.collection("appliedScheduleRows").document(row.id)
                transaction.setData(try Firestore.Encoder().encode(row), forDocument: ref)
            }
            let operation = Self.operation(command, digest: digest, result: plan.result)
            transaction.setData(try Firestore.Encoder().encode(operation), forDocument: operationRef)
            transaction.setData(["revision": inputs.revision + 1], forDocument: Self.revisionRef(user))
            return plan.result
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
        return result
    }

    private static func operation(_ command: SavedScheduleApplyCommand, digest: String,
                                  result: SavedScheduleApplyResult) -> SavedScheduleOperation {
        SavedScheduleOperation(sourceID: command.sourceID, requestDigest: digest, effectiveDay: command.effectiveDay, result: result)
    }

    private static func operationResult(_ operation: SavedScheduleOperation, for command: SavedScheduleApplyCommand,
                                        digest: String) throws -> SavedScheduleApplyResult {
        guard operation.sourceID == command.sourceID, operation.effectiveDay == command.effectiveDay,
              operation.requestDigest == digest else { throw SavedScheduleError.conflict }
        return operation.result
    }

    private struct ScheduleExclusionUpdate: Encodable {
        let occurrenceExclusions: [ScheduleOccurrenceExclusion]
    }

    private static func checkConfirmation(_ confirmed: SavedScheduleApplyPlan?, against plan: SavedScheduleApplyPlan,
                                          command: SavedScheduleApplyCommand) throws {
        guard !plan.overwriteNeedsHolidayStatus else { throw SavedScheduleError.stalePlan }
        if let confirmed {
            guard confirmed.revision == plan.revision, confirmed.removals == plan.removals else {
                throw SavedScheduleError.stalePlan
            }
            if command.usesOccurrencePolicy {
                guard confirmed.elapsedRows == plan.elapsedRows, confirmed.hasCarryover == plan.hasCarryover,
                      confirmed.result == plan.result, confirmed.changes == plan.changes,
                      confirmed.manualChanges == plan.manualChanges else { throw SavedScheduleError.stalePlan }
            }
        } else if !plan.removals.isEmpty {
            throw SavedScheduleError.stalePlan
        }
        guard plan.result.added + plan.result.updated + plan.result.removed +
                plan.result.unchanged + plan.result.skippedDuplicates > 0 else { throw SavedScheduleError.noChanges }
    }

    private func memoryApplicationPlan(_ command: SavedScheduleApplyCommand) throws -> SavedScheduleApplyPlan {
        guard savedSchedules.contains(where: { $0.id == command.sourceID }) else {
            throw FirestoreServiceError.documentNotFound
        }
        if command.usesOccurrencePolicy {
            let inputs = ScheduleOccurrenceInputs(manual: schedules, applied: appliedScheduleRows,
                                                  exceptions: scheduleExceptions, records: records)
            try Self.checkNewDocumentIDs(command, manual: schedules, applied: appliedScheduleRows)
            return try SavedSchedulePlanner.occurrencePlan(command, revision: memoryScheduleRevision, inputs: inputs)
        }
        let applied = appliedScheduleRows.filter {
            $0.sourceID == command.sourceID && $0.operationID == nil && command.weekdays.contains($0.weekday)
        }
        var boundaries: [String: String] = [:]
        for row in applied {
            let day = command.effectiveDay
            boundaries[row.id] = Self.protectedBoundary(
                of: row, now: command.confirmedAt, calendar: command.calendar,
                exception: scheduleExceptions.first { $0.originalScheduleId == row.id && $0.date == day },
                hasRecord: records.contains { $0.scheduleId == row.id && $0.date == day && $0.hasRecordedActivity },
                fixesPromise: true
            )
        }
        return SavedSchedulePlanner.plan(command, revision: memoryScheduleRevision, applied: applied,
                                         manual: schedules, boundaries: boundaries)
    }

    private func readApplicationInputs(_ command: SavedScheduleApplyCommand, user: DocumentReference) async throws -> ApplicationInputs {
        let revision = try await Self.serverRevision(user)
        let appliedCollection = user.collection("appliedScheduleRows")
        let appliedQuery: Query = command.usesOccurrencePolicy ? appliedCollection
            : appliedCollection.whereField("sourceID", isEqualTo: command.sourceID)
        async let appliedSnapshot = appliedQuery.getDocuments(source: .server)
        async let scheduleSnapshot = user.collection("schedules").getDocuments(source: .server)
        let applied = try Self.serverDocuments(await appliedSnapshot).map(Self.decodeAppliedSchedule)
        let manual = try Self.serverDocuments(await scheduleSnapshot).map(Self.decodeSchedule)
        if command.usesOccurrencePolicy {
            let firstDay = try PrivateEventDay(command.targetDay ?? command.effectiveDay).adding(-1).raw
            async let exceptionSnapshot = user.collection("scheduleExceptions")
                .whereField("date", isGreaterThanOrEqualTo: firstDay).getDocuments(source: .server)
            async let recordSnapshot = user.collection("records")
                .whereField("date", isGreaterThanOrEqualTo: firstDay).getDocuments(source: .server)
            let exceptions = try Self.serverDocuments(await exceptionSnapshot).map { try $0.data(as: ScheduleException.self) }
            let records = try Self.serverDocuments(await recordSnapshot).map { try $0.data(as: Record.self) }
            let occurrences = ScheduleOccurrenceInputs(manual: manual, applied: applied, exceptions: exceptions, records: records)
            return ApplicationInputs(revision: revision, applied: applied, manual: manual, occurrences: occurrences)
        }
        let legacyApplied = applied.filter { $0.operationID == nil && command.weekdays.contains($0.weekday) }
        return ApplicationInputs(revision: revision, applied: legacyApplied, manual: manual)
    }

    private static func serverDocuments(_ snapshot: QuerySnapshot) throws -> [QueryDocumentSnapshot] {
        guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else { throw SavedScheduleError.conflict }
        return snapshot.documents
    }

    private static func decodeSchedule(_ snapshot: DocumentSnapshot) throws -> Schedule {
        let schedule = try snapshot.data(as: Schedule.self)
        guard schedule.id == snapshot.documentID else { throw SavedScheduleError.conflict }
        return try schedule.validatedOccurrenceExclusions()
    }

    private static func checkNewDocumentIDs(_ command: SavedScheduleApplyCommand, manual: [Schedule],
                                            applied: [AppliedScheduleRow]) throws {
        if command.targetDay != nil {
            let ids = Set(command.rows.map { command.oneTimeScheduleID(rowID: $0.id) })
            guard !manual.contains(where: { ids.contains($0.id) }) else { throw SavedScheduleError.conflict }
        } else {
            guard !applied.contains(where: { $0.operationID == command.operationID }) else { throw SavedScheduleError.conflict }
        }
    }

    /// 予定・例外・記録の書込みは、すべて同じ更新番号を進める。番号が読込み時から変わっていなければ、
    /// 読み込んだ内容も変わっていないため、書き換える文書と新しく作る文書だけを読み直す。
    /// 以前は全件を1件ずつ読み直していたため、使った日数に比例して遅くなっていた（2026-12-26）。
    private static func transactionApplicationPlan(_ transaction: Transaction, user: DocumentReference,
                                                   command: SavedScheduleApplyCommand, inputs: ApplicationInputs) throws -> SavedScheduleApplyPlan {
        guard let occurrences = inputs.occurrences else {
            let applied = try transactionApplicationRows(transaction, user: user, command: command, inputs: inputs)
            let boundaries = try transactionBoundaries(transaction, user: user, command: command, applied: applied)
            return SavedSchedulePlanner.plan(command, revision: inputs.revision, applied: applied,
                                             manual: inputs.manual, boundaries: boundaries)
        }
        try checkApplicationSource(transaction, user: user, command: command, inputs: inputs)
        try checkNewDocumentIDs(command, manual: inputs.manual, applied: inputs.applied)
        let plan = try SavedSchedulePlanner.occurrencePlan(command, revision: inputs.revision, inputs: occurrences)

        let manual = Dictionary(uniqueKeysWithValues: inputs.manual.map { ($0.id, $0) })
        for schedule in plan.manualChanges {
            // 新しい文書がないことは、確定時に呼出し元が確かめる
            guard let expected = manual[schedule.id] else { continue }
            let snapshot = try transaction.getDocument(user.collection("schedules").document(schedule.id))
            guard snapshot.exists, try decodeSchedule(snapshot) == expected else { throw SavedScheduleError.stalePlan }
        }
        let applied = Dictionary(uniqueKeysWithValues: inputs.applied.map { ($0.id, $0) })
        for row in plan.changes {
            let snapshot = try transaction.getDocument(user.collection("appliedScheduleRows").document(row.id))
            guard try (snapshot.exists ? decodeAppliedSchedule(snapshot) : nil) == applied[row.id] else { throw SavedScheduleError.stalePlan }
        }
        return plan
    }

    private static func checkApplicationSource(_ transaction: Transaction, user: DocumentReference,
                                               command: SavedScheduleApplyCommand, inputs: ApplicationInputs) throws {
        guard try readRevision(transaction.getDocument(revisionRef(user))) == inputs.revision else {
            throw SavedScheduleError.stalePlan
        }
        let source = try transaction.getDocument(user.collection("savedSchedules").document(command.sourceID))
        guard source.exists else { throw FirestoreServiceError.documentNotFound }
        _ = try decodeSavedSchedule(source)
    }

    private static func transactionApplicationRows(_ transaction: Transaction, user: DocumentReference,
                                                   command: SavedScheduleApplyCommand, inputs: ApplicationInputs) throws -> [AppliedScheduleRow] {
        try checkApplicationSource(transaction, user: user, command: command, inputs: inputs)
        let applied = user.collection("appliedScheduleRows")
        let expected = Dictionary(uniqueKeysWithValues: inputs.applied.map { ($0.id, $0) })
        var ids = Set(expected.keys)
        if command.targetDay == nil {
            for weekday in command.weekdays {
                for row in command.rows {
                    let base = AppliedScheduleRow.id(sourceID: command.sourceID, rowID: row.rowID, weekday: weekday)
                    ids.insert(command.usesOccurrencePolicy ? base + "_" + command.operationID : base)
                }
            }
        }
        return try ids.sorted().compactMap { id in
            let snapshot = try transaction.getDocument(applied.document(id))
            let row = try snapshot.exists ? decodeAppliedSchedule(snapshot) : nil
            guard row == expected[id] else { throw SavedScheduleError.stalePlan }
            return row
        }
    }

    private static func transactionBoundaries(_ transaction: Transaction, user: DocumentReference,
                                              command: SavedScheduleApplyCommand, applied: [AppliedScheduleRow]) throws -> [String: String] {
        var boundaries: [String: String] = [:]
        for row in applied where row.versions.contains(where: { $0.includes(command.effectiveDay) }) {
            boundaries[row.id] = try transactionBoundary(transaction, user: user, row: row, now: command.confirmedAt,
                                                           calendar: command.calendar, fixesPromise: true)
        }
        return boundaries
    }

    private static func transactionBoundary(_ transaction: Transaction, user: DocumentReference, row: AppliedScheduleRow,
                                            now: Date, calendar: Calendar, fixesPromise: Bool) throws -> String {
        let day = ScheduleTiming.dateKey(now, calendar: calendar)
        let id = "\(row.id)_\(day)"
        let record = try transaction.getDocument(user.collection("records").document(id))
        let exception = try transaction.getDocument(user.collection("scheduleExceptions").document(id))
        let decoded = try exception.exists ? exception.data(as: ScheduleException.self) : nil
        return protectedBoundary(of: row, now: now, calendar: calendar, exception: decoded, hasRecord: try record.exists && record.data(as: Record.self).hasRecordedActivity,
                                 fixesPromise: fixesPromise)
    }

    /// - Parameter fixesPromise: 今日の約束を弱める変更か。今日の回を残し、明日から効かせる
    private static func protectedBoundary(of row: AppliedScheduleRow, now: Date, calendar: Calendar,
                                          exception: ScheduleException?, hasRecord: Bool, fixesPromise: Bool) -> String {
        let day = ScheduleTiming.dateKey(now, calendar: calendar)
        guard let version = row.versions.last(where: { $0.includes(day) }),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return day }
        if hasRecord { return ScheduleTiming.dateKey(tomorrow, calendar: calendar) }
        let evaluation = evaluateWeekly(startDay: day, weekdays: [row.weekday], condition: version.weekdayCondition)
        switch evaluation {
        case .excluded: return day
        case .included, .unresolved: break
        }
        guard let schedule = resolving(exception, for: row.schedule(for: version)),
              let interval = ScheduleTiming.interval(startDate: now, startTime: schedule.startTime,
                                                     endTime: schedule.endTime, calendar: calendar),
              interval.start <= now || (fixesPromise && schedule.isProtectedTime && row.versions.first?.validFrom != day) else { return day }
        return ScheduleTiming.dateKey(tomorrow, calendar: calendar)
    }

    @MainActor
    func switchAppliedScheduleToManual(original: Schedule, replacement: Schedule, ownerID: String,
                                       confirmedAt: Date = .now, calendar: Calendar = .current,
                                       originalDay: Date? = nil) async throws {
        try requireSavedScheduleOwner(ownerID)
        guard UUID(uuidString: replacement.id) != nil,
              let expected = appliedScheduleRows.first(where: { $0.id == original.id }),
              replacement.repeatType != .weekly || Set(replacement.repeatDays) != [expected.weekday] || replacement.support != nil else {
            throw SavedScheduleError.invalidInput
        }
        let content = try SavedScheduleRow(replacement, rowID: replacement.id).validated()
        var manual = replacement
        manual.occurrenceExclusions = nil
        manual.title = content.title
        manual.preNotifyMinutesList = content.preNotifyMinutesList
        manual.followUpMinutesList = content.followUpMinutesList
        manual.createdAt = nil
        manual.recurrenceStartDay = nil
        manual.repeatDays = Weekday.allCases.filter(replacement.repeatDays.contains)
        switch manual.repeatType {
        case .once:
            guard let date = manual.date, (try? PrivateEventDay(date)) != nil else { throw SavedScheduleError.invalidInput }
            manual.repeatDays = []
            manual.weekdayCondition = nil
        case .daily:
            manual.date = nil
            manual.repeatDays = []
            manual.weekdayCondition = nil
        case .weekly:
            guard !manual.repeatDays.isEmpty, manual.weekdayCondition != .businessDaysOnly ||
                    manual.repeatDays.contains(where: \.isBusinessWeekday) else { throw SavedScheduleError.invalidInput }
            manual.date = nil
        }
        let today = ScheduleTiming.dateKey(confirmedAt, calendar: calendar)
        let originKey = ScheduleTiming.dateKey(originalDay ?? confirmedAt, calendar: calendar)
        let originID = "\(expected.id)_\(originKey)"
        let edited = manual
        // 前からある約束を「今日作った約束」にしない。今日のうちに弱められるようになるため（詳細設計15-2）
        let firstDay = expected.versions.first.flatMap { $0.validFrom < today ? try? PrivateEventDay($0.validFrom).localDate : nil }
        let fixesPromise = weakensPromiseToday(id: expected.id, to: edited, now: confirmedAt, calendar: calendar)
        // 今日の回を残すため、置き換える1回が今日だと2つ並んでしまう
        if fixesPromise, edited.repeatType == .once, let date = edited.date, date <= today { throw FirestoreServiceError.promiseTodayIsFixed }

        if isMemoryOnly {
            if let existing = schedules.first(where: { $0.id == edited.id }) {
                guard Self.sameManualSwitch(existing, edited: edited, now: confirmedAt, calendar: calendar) else {
                    throw SavedScheduleError.conflict
                }
                return
            }
            if let end = expected.closedFrom { throw Self.endedError(end, today: today) }
            let exception = scheduleExceptions.first { $0.id == originID }
            try Self.checkManualSwitchOrigin(expected, original: original, day: originKey, exception: exception)
            let boundary = memoryBoundary(of: expected, now: confirmedAt, calendar: calendar, fixesPromise: fixesPromise)
            var closed = expected
            closed.close(from: boundary)
            manual.recurrenceStartDay = manual.repeatType == .once ? nil : boundary
            manual.createdAt = firstDay ?? confirmedAt
            appliedScheduleRows = appliedScheduleRows.map { $0.id == closed.id ? closed : $0 }
            schedules.append(manual)
            memoryScheduleRevision += 1
            return
        }

        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let appliedRef = user.collection("appliedScheduleRows").document(expected.id)
        let manualRef = user.collection("schedules").document(edited.id)
        let didSwitch: Bool = try await savedScheduleTransaction { transaction in
            let existing = try transaction.getDocument(manualRef)
            if existing.exists {
                let persisted = try existing.data(as: Schedule.self)
                guard Self.sameManualSwitch(persisted, edited: edited, now: confirmedAt, calendar: calendar) else {
                    throw SavedScheduleError.conflict
                }
                return true
            }
            let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
            let row = try Self.decodeAppliedSchedule(transaction.getDocument(appliedRef))
            guard row == expected else { throw SavedScheduleError.stalePlan }
            // ここで投げると、Firestoreが通信の失敗とみなして何度もやり直す。結果で返して、外で断る
            if row.closedFrom != nil { return false }
            let originSnapshot = try transaction.getDocument(user.collection("scheduleExceptions").document(originID))
            let originException = try originSnapshot.exists ? originSnapshot.data(as: ScheduleException.self) : nil
            try Self.checkManualSwitchOrigin(row, original: original, day: originKey, exception: originException)
            let boundary = try Self.transactionBoundary(transaction, user: user, row: row, now: confirmedAt, calendar: calendar,
                                                        fixesPromise: fixesPromise)
            guard boundary >= today else { throw SavedScheduleError.conflict }
            try Self.requireCategories([edited.categoryId], in: transaction, user: user)
            var closed = row
            closed.close(from: boundary)
            var manual = edited
            manual.recurrenceStartDay = manual.repeatType == .once ? nil : boundary
            manual.createdAt = firstDay
            var data = try Firestore.Encoder().encode(manual)
            if firstDay == nil { data["createdAt"] = FieldValue.serverTimestamp() }
            data["updatedAt"] = FieldValue.serverTimestamp()
            let closedData = try Firestore.Encoder().encode(closed)
            transaction.setData(closedData, forDocument: appliedRef)
            transaction.setData(data, forDocument: manualRef)
            transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            return true
        }
        if !didSwitch { throw Self.endedError(expected.closedFrom ?? today, today: today) }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
    }

    /// 今日の約束を弱めるか。`edited`が`nil`なら削除
    func weakensPromiseToday(id: String, to edited: Schedule?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard fixedPromiseToday(id: id, now: now, calendar: calendar) != nil else { return false }
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        // その日だけの変更は含めずに比べる。含めると、名前を変えただけで時刻の変更とみなしてしまう
        let row = appliedScheduleRows.first { $0.id == id }
        let current = schedules.first { $0.id == id }?.effective(on: today)
            ?? row?.versions.last { $0.includes(today) }.flatMap { row?.schedule(for: $0) }
        guard let current, let edited else { return true }
        return PromiseChange(from: current, to: edited).weakens
    }

    private static func checkManualSwitchOrigin(_ row: AppliedScheduleRow, original: Schedule, day: String,
                                                exception: ScheduleException?) throws {
        guard let version = row.versions.last(where: { $0.includes(day) }),
              row.versions.last == version,
              resolving(exception, for: row.schedule(for: version)) == original else {
            throw SavedScheduleError.stalePlan
        }
    }

    private static func sameManualSwitch(_ saved: Schedule, edited: Schedule, now: Date, calendar: Calendar) -> Bool {
        var persisted = saved
        if edited.repeatType != .once {
            let day = ScheduleTiming.dateKey(now, calendar: calendar)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now).map { ScheduleTiming.dateKey($0, calendar: calendar) }
            guard let boundary = saved.recurrenceStartDay, boundary == day || boundary == tomorrow else { return false }
        }
        persisted.createdAt = nil
        persisted.recurrenceStartDay = nil
        return persisted == edited
    }

    private func memoryBoundary(of row: AppliedScheduleRow, now: Date, calendar: Calendar, fixesPromise: Bool) -> String {
        let day = ScheduleTiming.dateKey(now, calendar: calendar)
        return Self.protectedBoundary(of: row, now: now, calendar: calendar,
                                      exception: scheduleExceptions.first { $0.originalScheduleId == row.id && $0.date == day },
                                      hasRecord: records.contains { $0.scheduleId == row.id && $0.date == day && $0.hasRecordedActivity },
                                      fixesPromise: fixesPromise)
    }

    @MainActor
    private func changeAppliedSchedule(id: String, replacement: Schedule?, context: FutureEditContext? = nil) async throws {
        guard let ownerID = currentUserId, let expected = appliedScheduleRows.first(where: { $0.id == id }) else {
            throw FirestoreServiceError.documentNotFound
        }
        try requireSavedScheduleOwner(ownerID)
        let now = Date()
        let calendar = Calendar.current
        if let end = expected.closedFrom { throw Self.endedError(end, today: ScheduleTiming.dateKey(now, calendar: calendar)) }
        let content = try replacement.map { schedule in
            guard schedule.repeatType == .weekly, Set(schedule.repeatDays) == [expected.weekday],
                  schedule.weekdayCondition != .businessDaysOnly || expected.weekday.isBusinessWeekday else {
                throw SavedScheduleError.invalidInput
            }
            return try SavedScheduleRow(schedule, rowID: expected.rowID).validated()
        }
        let condition = replacement?.weekdayCondition ?? .includeHolidays
        let today = ScheduleTiming.dateKey(now, calendar: calendar)
        let fixesPromise = weakensPromiseToday(id: id, to: replacement, now: now, calendar: calendar)
        func updatedRow(_ row: AppliedScheduleRow, boundary: String) throws -> AppliedScheduleRow {
            var updated = row
            // 弱める変更と一緒に足した通知は、今日の回から効かせる
            if fixesPromise, let replacement, let version = row.versions.last(where: { $0.includes(today) }) {
                let current = row.schedule(for: version), kept = PromiseChange(from: current, to: replacement).today
                if kept != current {
                    updated.close(from: today)
                    updated.versions.append(AppliedScheduleVersion(
                        validFrom: today, weekdayCondition: version.weekdayCondition,
                        content: try SavedScheduleRow(kept, rowID: row.rowID).validated()
                    ))
                }
            }
            updated.close(from: boundary)
            if let content {
                updated.versions.append(AppliedScheduleVersion(validFrom: boundary, weekdayCondition: condition, content: content))
            }
            return updated
        }
        func exceptionChange(boundary: String) -> (updated: [ScheduleException], deleted: [String]) {
            exceptionsAfterFutureEdit(scheduleID: id, repeatType: .weekly, date: nil, context: context, boundary: boundary)
        }
        if isMemoryOnly {
            let boundary = memoryBoundary(of: expected, now: now, calendar: calendar, fixesPromise: fixesPromise)
            let updated = try updatedRow(expected, boundary: boundary)
            appliedScheduleRows = appliedScheduleRows.map { $0.id == id ? updated : $0 }
            applyToMemory(exceptionChange(boundary: boundary))
            memoryScheduleRevision += 1
            return
        }
        let generation = listenerGeneration
        let user = db.collection("users").document(ownerID)
        let ref = user.collection("appliedScheduleRows").document(id)
        _ = try await savedScheduleTransaction { transaction in
            let revision = try Self.readRevision(transaction.getDocument(Self.revisionRef(user)))
            let row = try Self.decodeAppliedSchedule(transaction.getDocument(ref))
            guard row == expected else { throw SavedScheduleError.stalePlan }
            let boundary = try Self.transactionBoundary(transaction, user: user, row: row, now: now, calendar: calendar,
                                                        fixesPromise: fixesPromise)
            let updated = try updatedRow(row, boundary: boundary)
            let exceptions = exceptionChange(boundary: boundary).updated
            if let content {
                try Self.requireCategories(Set([content.categoryId] + exceptions.compactMap(Self.exceptionCategoryID)),
                                           in: transaction, user: user)
            }
            transaction.setData(try Firestore.Encoder().encode(updated), forDocument: ref)
            for exception in exceptions {
                transaction.setData(try Firestore.Encoder().encode(exception),
                                    forDocument: user.collection("scheduleExceptions").document(exception.id))
            }
            transaction.setData(["revision": revision + 1], forDocument: Self.revisionRef(user))
            return true
        }
        try requireSameSavedScheduleSession(ownerID, generation: generation)
    }

    @MainActor
    private func savedScheduleTransaction<Result>(_ work: @escaping (Transaction) throws -> Result) async throws -> Result {
        let domain = "TimeManager.SavedScheduleTransaction"
        do {
            let value = try await db.runTransaction { transaction, errorPointer in
                do { return try work(transaction) }
                catch {
                    // Setting the SDK error pointer aborts every buffered write.
                    if let failure = error as? SavedScheduleError {
                        errorPointer?.pointee = NSError(domain: domain, code: failure.rawValue)
                    } else {
                        errorPointer?.pointee = error as NSError
                    }
                    return nil
                }
            }
            guard let result = value as? Result else { throw SavedScheduleError.conflict }
            return result
        } catch let error as NSError {
            if error.domain == domain, let failure = SavedScheduleError(rawValue: error.code) { throw failure }
            throw error
        }
    }

}
