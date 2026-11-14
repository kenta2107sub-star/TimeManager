import Foundation
import Combine
import FirebaseFirestore

/// FR-04 Step4・ERR-11（2026-07-30追加。コードレビューでdetailed_design.md 2-3節が定義していた
/// この型がコードに存在しないことが発覚したため実装した）
enum FirestoreServiceError: Error {
    /// 更新・削除対象のドキュメントが存在しない（同時編集等で既に削除されている）
    case documentNotFound
    case unauthenticated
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
    var isMemoryOnly: Bool { privateEventWrite != nil || memoryWrite != nil }
    private let privateEventWrite: ((PrivateEventMutation) async throws -> Void)?
    private var currentUserId: String?
    var privateEventOwnerID: String? { currentUserId }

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
        memoryWrite: ((MemoryMutation) async throws -> Void)? = nil
    ) {
        self.schedules = schedules
        self.categories = categories
        self.records = records
        self.privateEvents = privateEvents
        self.privateEventWrite = privateEventWrite
        self.memoryWrite = memoryWrite
        if isMemoryOnly { currentUserId = privateEventUserID }
    }

    // MARK: - サインイン連携（FR-01）

    /// サインイン成功後（AuthViewModel）に呼び出す。4コレクションにaddSnapshotListenerを設置し、
    /// @Publishedプロパティをリアルタイム同期する
    func startListening(uid: String) {
        guard !isMemoryOnly else { return }
        if currentUserId != nil { stopListening() }
        currentUserId = uid
        let userRef = db.collection("users").document(uid)

        scheduleListener = userRef.collection("schedules").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "schedules listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.scheduleLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.scheduleLoadFailed = false
            self?.schedules = snapshot.documents.compactMap { try? $0.data(as: Schedule.self) }
            self?.scheduleIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            self?.updateWidgetData()
        }
        categoryListener = userRef.collection("categories").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "categories listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.categoryLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.categoryLoadFailed = false
            self?.categories = snapshot.documents.compactMap { try? $0.data(as: Category.self) }
            self?.categoryIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
        }
        recordListener = userRef.collection("records").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "records listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.recordLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.recordLoadFailed = false
            self?.records = snapshot.documents.compactMap { try? $0.data(as: Record.self) }
            self?.recordIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            // 2026-08-11追加：ウィジェット内での実施記録に対応するため、recordsの変化（アプリ側での
            // スタート/ストップ含む）もウィジェットへ即座に反映する（従来はschedules/exceptionsの
            // 変化時にしか更新されず、記録直後にウィジェットを見ると古い状態のままだった）
            self?.updateWidgetData()
        }
        exceptionListener = userRef.collection("scheduleExceptions").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "scheduleExceptions listener", uid: self?.currentUserId)
            guard let snapshot else {
                self?.exceptionLoadFailed = true
                self?.updateLoadErrorState()
                return
            }
            self?.exceptionLoadFailed = false
            self?.scheduleExceptions = snapshot.documents.compactMap { try? $0.data(as: ScheduleException.self) }
            self?.exceptionIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateLoadErrorState()
            self?.updateWidgetData()
        }
        privateEventListener = userRef.collection("privateEvents").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard let self, self.currentUserId == uid else { return }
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

    /// ERR-07（2026-07-30追加）：CalendarView（FR-05 Step5）・GardenView（FR-10 Step7）の
    /// 「再読み込み」ボタンから呼ぶ。リスナーを一度解除し、同じuidで再設置する
    func retryListening() {
        guard privateEventWrite == nil, let uid = currentUserId else { return }
        stopListening()
        startListening(uid: uid)
    }

    /// FR-20：当日分のスケジュールをWidget Extensionへ渡す。schedules/scheduleExceptionsの
    /// いずれかが変化するたびに呼び出す（両方とも`schedules(on:)`の結果に影響するため）
    private func updateWidgetData() {
        guard !isMemoryOnly else { return }
        WidgetDataBridge.updateTodayOccurrences(occurrences(overlapping: Date()), records: records)
    }

    /// FR-19共通ルール#5：リスナーのエラーはエラー種別・匿名化uidのみを記録する
    private static func logListenerError(_ error: Error?, operation: String, uid: String?) {
        guard let error else { return }
        AppLogger.firestore.error("\(operation, privacy: .public) failed: \(String(describing: error), privacy: .public) uid=\(AppLogger.hashedUid(uid), privacy: .public)")
    }

    /// FR-19共通ルール#5：書込み失敗時にエラー種別・匿名化uidのみを記録してから再送出する
    private func logged<T>(_ operation: String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch {
            AppLogger.firestore.error("\(operation, privacy: .public) failed: \(String(describing: error), privacy: .public) uid=\(AppLogger.hashedUid(self.currentUserId), privacy: .public)")
            throw error
        }
    }

    private func updateOfflineState() {
        isOffline = scheduleIsFromCache || categoryIsFromCache || recordIsFromCache || exceptionIsFromCache || privateEventIsFromCache
    }

    /// ERR-07（2026-07-30追加）
    private func updateLoadErrorState() {
        loadError = scheduleLoadFailed || categoryLoadFailed || recordLoadFailed || exceptionLoadFailed || privateEventLoadFailed
    }

    /// サインアウト時にリスナーを解除する
    func stopListening() {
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
        currentUserId = nil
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

    /// FR-11 Step1：初回ログイン時（FR-01 Step4）にデフォルト5件をWriteBatchで一括作成する
    func seedDefaultCategories(uid: String) async throws {
        try await logged("seedDefaultCategories") {
            let defaults: [(name: String, colorHex: String)] = [
                ("読書", "#FF6B6B"),
                ("運動", "#51CF66"),
                ("仕事", "#4DABF7"),
                ("睡眠", "#9775FA"),
                ("その他", "#CED4DA")
            ]
            let categoriesRef = db.collection("users").document(uid).collection("categories")
            let batch = db.batch()
            for entry in defaults {
                let ref = categoriesRef.document()
                batch.setData([
                    "id": ref.documentID,
                    "name": entry.name,
                    "colorHex": entry.colorHex,
                    "isDefault": true
                ], forDocument: ref)
            }
            try await batch.commit()
        }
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
                display.occurrences += try event.occurrences(from: lower, through: upper).map { value in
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
        try await db.collection("users").document(uid).collection("privateEvents").document(event.id).setData(data)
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
        guard try await ref.getDocument().exists else { throw FirestoreServiceError.documentNotFound }
        guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
        var data = try Self.encodePrivateEvent(event, updating: true)
        data["updatedAt"] = FieldValue.serverTimestamp()
        do {
            try await ref.updateData(data)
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
        guard try await ref.getDocument().exists else { throw FirestoreServiceError.documentNotFound }
        guard currentUserId == uid else { throw FirestoreServiceError.unauthenticated }
        try await ref.delete()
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
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("addSchedule") {
            let ref = db.collection("users").document(uid).collection("schedules").document(schedule.id)
            try ref.setData(from: schedule)
            try await ref.setData([
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ], merge: true)
        }
    }

    /// FR-04「今後すべて」編集：ドキュメント全体を上書きし、updatedAtを更新する。
    /// mergeで書き込むことでcreatedAtを消さないようにする（FR-03参照）。
    /// FR-04 Step4・ERR-11（2026-07-30追加）：`setData(merge:)`は対象ドキュメントが存在しなくても
    /// 新規作成扱いで成功してしまうため、書き込み前に`getDocument()`で存在を確認し、同時編集等で
    /// 既に削除されている場合は`.documentNotFound`を投げる
    func updateSchedule(_ schedule: Schedule) async throws {
        if isMemoryOnly {
            guard let index = schedules.firstIndex(where: { $0.id == schedule.id }) else { throw FirestoreServiceError.documentNotFound }
            try await memoryWrite?(.updateSchedule(schedule))
            var saved = schedule
            saved.createdAt = schedules[index].createdAt
            schedules[index] = saved
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("updateSchedule") {
            let ref = db.collection("users").document(uid).collection("schedules").document(schedule.id)
            let snapshot = try await ref.getDocument()
            guard snapshot.exists else { throw FirestoreServiceError.documentNotFound }
            try ref.setData(from: schedule, merge: true)
            try await ref.setData(["updatedAt": FieldValue.serverTimestamp()], merge: true)
        }
    }

    /// FR-04「今後すべて」削除：ドキュメントを削除する。scheduleExceptions・recordsは削除しない（Step3）
    func deleteSchedule(id: String) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.deleteSchedule(id))
            schedules.removeAll { $0.id == id }
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("deleteSchedule") {
            try await db.collection("users").document(uid).collection("schedules").document(id).delete()
        }
    }

    /// FR-04「この回のみ」編集・削除：scheduleExceptionsへ追加する
    func addScheduleException(_ exception: ScheduleException) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.exception(exception))
            scheduleExceptions.removeAll { $0.id == exception.id }
            scheduleExceptions.append(exception)
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("addScheduleException") {
            let ref = db.collection("users").document(uid).collection("scheduleExceptions").document(exception.id)
            try ref.setData(from: exception)
        }
    }

    // MARK: - Categories（FR-11）

    /// FR-11 Step2：users/{uid}/categories/{category.id} に setData(from:)
    func addCategory(_ category: Category) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.addCategory(category))
            categories.append(category)
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("addCategory") {
            let ref = db.collection("users").document(uid).collection("categories").document(category.id)
            try ref.setData(from: category)
        }
    }

    /// FR-11 Step4：デフォルトカテゴリも含め名称・色を更新できる
    func updateCategory(_ category: Category) async throws {
        if isMemoryOnly {
            try await memoryWrite?(.updateCategory(category))
            if let index = categories.firstIndex(where: { $0.id == category.id }) { categories[index] = category }
            return
        }
        guard let uid = currentUserId else { return }
        try await logged("updateCategory") {
            let ref = db.collection("users").document(uid).collection("categories").document(category.id)
            try ref.setData(from: category, merge: true)
        }
    }

    /// 使用中カテゴリ（ローカルの`schedules`にcategoryIdが存在）はFirestoreへの削除リクエストを
    /// 送らずfalseを返す（ERR-10）。削除できた場合はtrueを返す。
    @discardableResult
    func deleteCategory(id: String) async throws -> Bool {
        if isMemoryOnly {
            guard !schedules.contains(where: { $0.categoryId == id }) else { return false }
            try await memoryWrite?(.deleteCategory(id))
            categories.removeAll { $0.id == id }
            return true
        }
        guard let uid = currentUserId else { return false }
        let isInUse = schedules.contains { $0.categoryId == id }
        guard !isInUse else { return false }
        try await logged("deleteCategory") {
            try await db.collection("users").document(uid).collection("categories").document(id).delete()
        }
        return true
    }

    // MARK: - Records（FR-09。2026-07-29全面改訂：開始・終了2段階記録。旧setRecordを4メソッドに分割）

    /// FR-09 Step1「スタート」：actualStartAtにサーバータイムスタンプ・statusにinProgressを設定する。
    /// 2026-07-30追加：完了済み（done）の実績をやり直す際にもこのメソッドをそのまま再利用する
    /// （RecordDetailPanelの「実績を記録し直す」確認後）。そのため`actualEndAt`も明示的に削除し、
    /// 前回の完了時刻が新しい計測に持ち越されないようにする（Step7「実績のやり直し」参照）
    func startRecord(scheduleId: String, date: String) async throws {
        guard !isMemoryOnly else { return }
        guard let uid = currentUserId else { return }
        try await logged("startRecord") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            try await ref.setData([
                "scheduleId": scheduleId,
                "date": date,
                "status": RecordStatus.inProgress.rawValue,
                "actualStartAt": FieldValue.serverTimestamp(),
                "actualEndAt": FieldValue.delete()
            ], merge: true)
        }
    }

    /// FR-09 Step4「ストップ」：actualEndAtにサーバータイムスタンプ・statusにdoneを設定する。
    /// FR-08 Step3・FR-09 Step4の未発火フォローアップ通知キャンセルをここから呼び出す
    func stopRecord(scheduleId: String, date: String) async throws {
        guard !isMemoryOnly else { return }
        guard let uid = currentUserId else { return }
        try await logged("stopRecord") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            try await ref.setData([
                "scheduleId": scheduleId,
                "date": date,
                "status": RecordStatus.done.rawValue,
                "actualEndAt": FieldValue.serverTimestamp()
            ], merge: true)
        }
        await NotificationService.shared.cancelFollowUpNotifications(scheduleId: scheduleId, date: date)
    }

    /// FR-09 Step3「キャンセル」（進行中→未着手）：actualStartAtを削除しstatusをnotStartedに戻す
    func cancelRecord(scheduleId: String, date: String) async throws {
        guard !isMemoryOnly else { return }
        guard let uid = currentUserId else { return }
        try await logged("cancelRecord") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            try await ref.setData([
                "scheduleId": scheduleId,
                "date": date,
                "status": RecordStatus.notStarted.rawValue,
                "actualStartAt": FieldValue.delete()
            ], merge: true)
        }
    }

    /// FR-20拡張（2026-08-11新設）：ウィジェットで記録した開始・終了時刻を、実際にタップされた
    /// 時刻のままFirestoreへ反映する。`startRecord`/`stopRecord`は`FieldValue.serverTimestamp()`で
    /// 「呼び出し時点」を記録するため、ウィジェットでタップしてからアプリを開くまで時間が空く
    /// ケースにそのまま使うと、実際にタップした時刻ではなく同期処理を実行した時刻が記録されてしまう
    /// （`Record.delayMinutes`の計算が狂う）。そのため`FieldValue.serverTimestamp()`を使わず、
    /// `WidgetPendingRecord`が保持する実際のタップ時刻をそのまま書き込む
    func reconcileWidgetRecord(scheduleId: String, date: String, actualStartAt: Date, actualEndAt: Date?) async throws {
        guard let uid = currentUserId else { return }
        try await logged("reconcileWidgetRecord") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            var data: [String: Any] = [
                "scheduleId": scheduleId,
                "date": date,
                "actualStartAt": actualStartAt
            ]
            if let actualEndAt {
                data["status"] = RecordStatus.done.rawValue
                data["actualEndAt"] = actualEndAt
            } else {
                data["status"] = RecordStatus.inProgress.rawValue
            }
            try await ref.setData(data, merge: true)
        }
        if actualEndAt != nil {
            await NotificationService.shared.cancelFollowUpNotifications(scheduleId: scheduleId, date: date)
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
    /// 不具合になっていた（ユーザー報告により発覚）。既存レコードがあればその`status`を維持し、
    /// 存在しない場合のみ`.notStarted`を明示的に書き込むことで解消する
    func setExcuse(scheduleId: String, date: String, reason: ExcuseReason, reasonNote: String?) async throws {
        guard let uid = currentUserId else { return }
        try await logged("setExcuse") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            var data: [String: Any] = [
                "scheduleId": scheduleId,
                "date": date,
                "reason": reason.rawValue,
                "status": (record(scheduleId: scheduleId, date: date)?.status ?? .notStarted).rawValue
            ]
            if let reasonNote {
                data["reasonNote"] = reasonNote
            }
            try await ref.setData(data, merge: true)
        }
    }

    /// FR-15 Step1（2026-07-30追加。既存の欠落を発見し実装）：前日以前で`followUpMinutesList`が
    /// 空でないスケジュールのうち、対象日のrecordがstatus!=done・reason未記録の(scheduleId, date)組を抽出する
    /// （2026-08-04：followUpEnabled廃止に伴い条件変更）。
    /// 遡る範囲はFR-06〜08の通知スケジューリング窓（7日）に合わせる（2026-07-22決定・progress.md
    /// 参照。アプリを7日以上起動しなかった場合はその間フォローアップ通知自体届いていないため、
    /// 遡及もそれ以上は不要と判断）
    func unrecordedFollowUpTargets(asOf date: Date) -> [(scheduleId: String, date: String)] {
        let calendar = Calendar.current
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
        let weekday: Weekday = [.sun, .mon, .tue, .wed, .thu, .fri, .sat][calendar.component(.weekday, from: date) - 1]
        let dateKey = ScheduleTiming.dateKey(date, calendar: calendar)
        return schedules.compactMap { schedule -> Schedule? in
            let matchesRecurrence: Bool
            switch schedule.repeatType {
            case .daily:
                matchesRecurrence = true
            case .weekly:
                matchesRecurrence = schedule.repeatDays.contains(weekday)
            case .once:
                matchesRecurrence = schedule.date == dateKey
            }
            guard matchesRecurrence else { return nil }

            // 繰り返し予定は作成日より前の日には適用しない（2026-07-24追加。単発予定は`date`が
            // 対象日そのものであり、過去日を意図的に選べる仕様のため対象外）
            if schedule.repeatType != .once, let createdAt = schedule.createdAt {
                let createdDay = calendar.startOfDay(for: createdAt)
                let targetDay = calendar.startOfDay(for: date)
                guard targetDay >= createdDay else { return nil }
            }

            guard let exception = scheduleExceptions.first(where: {
                $0.originalScheduleId == schedule.id && $0.date == dateKey
            }) else {
                return schedule
            }
            if exception.overrideFields["isDeleted"] == "true" {
                return nil
            }
            return Self.applyingOverride(exception.overrideFields, to: schedule)
        }.sorted { $0.startTime < $1.startTime }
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

    /// FR-04「この回のみ」編集：変更後の全フィールドを文字列化してscheduleExceptionsに保存する
    static func overrideFields(from schedule: Schedule) -> [String: String] {
        [
            "title": schedule.title,
            "startTime": schedule.startTime,
            "endTime": schedule.endTime,
            "repeatType": schedule.repeatType.rawValue,
            "repeatDays": schedule.repeatDays.map(\.rawValue).joined(separator: ","),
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
        if let raw = overrideFields["repeatType"], let repeatType = RepeatType(rawValue: raw) {
            result.repeatType = repeatType
        }
        if let raw = overrideFields["repeatDays"] {
            result.repeatDays = raw.split(separator: ",").compactMap { Weekday(rawValue: String($0)) }
        }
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
