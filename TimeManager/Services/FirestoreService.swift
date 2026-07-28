import Foundation
import Combine
import FirebaseFirestore

/// schedules/categories/records/scheduleExceptionsのCRUD共通処理。
/// FR-01（本実装）でstartListening/stopListening/seedDefaultCategoriesをFirestore接続化。
/// それ以外のCRUDメソッドは対応FR（FR-03/04/09/10/11/14/15）実装時にFirestore接続化する（インメモリのまま）。
final class FirestoreService: ObservableObject {
    /// アプリ実行時に使う共有インスタンス。サインイン前・サインアウト後は空のまま
    static let shared = FirestoreService(schedules: [], categories: [], records: [])

    @Published private(set) var schedules: [Schedule]
    @Published private(set) var categories: [Category]
    @Published private(set) var records: [Record]
    @Published private(set) var scheduleExceptions: [ScheduleException] = []
    /// FR-19共通ルール#3・NF-04：4コレクションいずれかが`isFromCache`（オフラインキャッシュ由来）の間はtrue
    @Published private(set) var isOffline: Bool = false

    private let db = Firestore.firestore()
    private var currentUserId: String?
    private var scheduleListener: ListenerRegistration?
    private var categoryListener: ListenerRegistration?
    private var recordListener: ListenerRegistration?
    private var exceptionListener: ListenerRegistration?

    private var scheduleIsFromCache = false
    private var categoryIsFromCache = false
    private var recordIsFromCache = false
    private var exceptionIsFromCache = false

    /// Preview／状態確認用に空データ等の別インスタンスを生成できるようにする
    init(
        schedules: [Schedule] = MockData.schedules,
        categories: [Category] = MockData.categories,
        records: [Record] = MockData.records
    ) {
        self.schedules = schedules
        self.categories = categories
        self.records = records
    }

    // MARK: - サインイン連携（FR-01）

    /// サインイン成功後（AuthViewModel）に呼び出す。4コレクションにaddSnapshotListenerを設置し、
    /// @Publishedプロパティをリアルタイム同期する
    func startListening(uid: String) {
        currentUserId = uid
        let userRef = db.collection("users").document(uid)

        scheduleListener = userRef.collection("schedules").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "schedules listener", uid: self?.currentUserId)
            guard let snapshot else { return }
            self?.schedules = snapshot.documents.compactMap { try? $0.data(as: Schedule.self) }
            self?.scheduleIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateWidgetData()
        }
        categoryListener = userRef.collection("categories").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "categories listener", uid: self?.currentUserId)
            guard let snapshot else { return }
            self?.categories = snapshot.documents.compactMap { try? $0.data(as: Category.self) }
            self?.categoryIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
        }
        recordListener = userRef.collection("records").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "records listener", uid: self?.currentUserId)
            guard let snapshot else { return }
            self?.records = snapshot.documents.compactMap { try? $0.data(as: Record.self) }
            self?.recordIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
        }
        exceptionListener = userRef.collection("scheduleExceptions").addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Self.logListenerError(error, operation: "scheduleExceptions listener", uid: self?.currentUserId)
            guard let snapshot else { return }
            self?.scheduleExceptions = snapshot.documents.compactMap { try? $0.data(as: ScheduleException.self) }
            self?.exceptionIsFromCache = snapshot.metadata.isFromCache
            self?.updateOfflineState()
            self?.updateWidgetData()
        }
    }

    /// FR-20：当日分のスケジュールをWidget Extensionへ渡す。schedules/scheduleExceptionsの
    /// いずれかが変化するたびに呼び出す（両方とも`schedules(on:)`の結果に影響するため）
    private func updateWidgetData() {
        WidgetDataBridge.updateTodaySchedules(schedules(on: Date()))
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
        isOffline = scheduleIsFromCache || categoryIsFromCache || recordIsFromCache || exceptionIsFromCache
    }

    /// サインアウト時にリスナーを解除する
    func stopListening() {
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
        WidgetDataBridge.clear()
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

    // MARK: - Schedules（FR-03/FR-04）

    /// 1-2の方針でクライアント側事前生成済みの`schedule.id`をドキュメントIDとして使い、
    /// createdAt/updatedAtにサーバータイムスタンプを設定する（FR-03 Step3）。
    /// Widget Extensionと共有する`Schedule`構造体にFirebase依存を持ち込まないため、
    /// createdAt/updatedAtはCodableの`Schedule`本体ではなくmerge書き込みで別途付与する。
    func addSchedule(_ schedule: Schedule) async throws {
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
    /// mergeで書き込むことでcreatedAtを消さないようにする（FR-03参照）
    func updateSchedule(_ schedule: Schedule) async throws {
        guard let uid = currentUserId else { return }
        try await logged("updateSchedule") {
            let ref = db.collection("users").document(uid).collection("schedules").document(schedule.id)
            try ref.setData(from: schedule, merge: true)
            try await ref.setData(["updatedAt": FieldValue.serverTimestamp()], merge: true)
        }
    }

    /// FR-04「今後すべて」削除：ドキュメントを削除する。scheduleExceptions・recordsは削除しない（Step3）
    func deleteSchedule(id: String) async throws {
        guard let uid = currentUserId else { return }
        try await logged("deleteSchedule") {
            try await db.collection("users").document(uid).collection("schedules").document(id).delete()
        }
    }

    /// FR-04「この回のみ」編集・削除：scheduleExceptionsへ追加する
    func addScheduleException(_ exception: ScheduleException) async throws {
        guard let uid = currentUserId else { return }
        try await logged("addScheduleException") {
            let ref = db.collection("users").document(uid).collection("scheduleExceptions").document(exception.id)
            try ref.setData(from: exception)
        }
    }

    // MARK: - Categories（FR-11）

    /// FR-11 Step2：users/{uid}/categories/{category.id} に setData(from:)
    func addCategory(_ category: Category) async throws {
        guard let uid = currentUserId else { return }
        try await logged("addCategory") {
            let ref = db.collection("users").document(uid).collection("categories").document(category.id)
            try ref.setData(from: category)
        }
    }

    /// FR-11 Step4：デフォルトカテゴリも含め名称・色を更新できる
    func updateCategory(_ category: Category) async throws {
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
        guard let uid = currentUserId else { return false }
        let isInUse = schedules.contains { $0.categoryId == id }
        guard !isInUse else { return false }
        try await logged("deleteCategory") {
            try await db.collection("users").document(uid).collection("categories").document(id).delete()
        }
        return true
    }

    // MARK: - Records（FR-09/FR-15）

    /// FR-09 Step2：users/{uid}/records/{scheduleId}_{date} にsetData(merge: true)。
    /// `completedAt`は`Date`型でFirebase非依存のまま`Record`構造体に持たせているため
    /// （FirestoreのCodableブリッジが自動でTimestamp⇄Dateを変換する）、読み取りは`Record.self`の
    /// デコードで行われる。書き込みはサーバータイムスタンプを直接指定する必要があるためマージで付与する。
    /// statusがdoneに変わった場合はFR-08 Step3・FR-09 Step5の未発火フォローアップ通知キャンセルを呼び出す
    func setRecord(scheduleId: String, date: String, status: RecordStatus) async throws {
        guard let uid = currentUserId else { return }
        try await logged("setRecord") {
            let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
            var data: [String: Any] = [
                "scheduleId": scheduleId,
                "date": date,
                "status": status.rawValue
            ]
            data["completedAt"] = status == .done ? FieldValue.serverTimestamp() : FieldValue.delete()
            try await ref.setData(data, merge: true)
        }
        if status == .done {
            await NotificationService.shared.cancelFollowUpNotifications(scheduleId: scheduleId, date: date)
        }
    }

    func setExcuse(scheduleId: String, date: String, reason: ExcuseReason, reasonNote: String?) {
        upsertRecord(scheduleId: scheduleId, date: date) { record in
            record.reason = reason
            record.reasonNote = reasonNote
        }
    }

    private func upsertRecord(scheduleId: String, date: String, mutate: (inout Record) -> Void) {
        if let index = records.firstIndex(where: { $0.scheduleId == scheduleId && $0.date == date }) {
            mutate(&records[index])
        } else {
            var newRecord = Record(scheduleId: scheduleId, date: date, status: .notDone, reason: nil, reasonNote: nil, completedAt: nil)
            mutate(&newRecord)
            records.append(newRecord)
        }
    }

    func record(scheduleId: String, date: String) -> Record? {
        records.first { $0.scheduleId == scheduleId && $0.date == date }
    }

    /// 指定日に該当するスケジュールを`startTime`昇順で返す（繰り返し設定＋scheduleExceptionsの
    /// 「この回のみ」編集・削除を反映。FR-04 Step2）
    func schedules(on date: Date) -> [Schedule] {
        let weekday = date.weekday
        let dateKey = date.dateKey
        let calendar = Calendar.current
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
            "preNotifyEnabled": schedule.preNotifyEnabled ? "true" : "false",
            "preNotifyCount": schedule.preNotifyCount.map(String.init) ?? "",
            "preNotifyIntervalMinutes": schedule.preNotifyIntervalMinutes.map(String.init) ?? "",
            "followUpEnabled": schedule.followUpEnabled ? "true" : "false",
            "followUpCount": schedule.followUpCount.map(String.init) ?? "",
            "followUpIntervalMinutes": schedule.followUpIntervalMinutes.map(String.init) ?? "",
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
        if let raw = overrideFields["preNotifyEnabled"] { result.preNotifyEnabled = (raw == "true") }
        if let raw = overrideFields["preNotifyCount"] { result.preNotifyCount = Int(raw) }
        if let raw = overrideFields["preNotifyIntervalMinutes"] { result.preNotifyIntervalMinutes = Int(raw) }
        if let raw = overrideFields["followUpEnabled"] { result.followUpEnabled = (raw == "true") }
        if let raw = overrideFields["followUpCount"] { result.followUpCount = Int(raw) }
        if let raw = overrideFields["followUpIntervalMinutes"] { result.followUpIntervalMinutes = Int(raw) }
        if let raw = overrideFields["motivationText"] { result.motivationText = raw.isEmpty ? nil : raw }
        return result
    }
}
