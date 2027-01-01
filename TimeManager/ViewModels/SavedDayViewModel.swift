import Combine
import Foundation

/// 「いつもの日」1つの名前と中身を直す（基本設計14-4）。1つ直すたびに保存する。
/// 新しく作る日は、予定を1件足したときに初めて保存する（予定が1件もない形は保存できないため）
@MainActor
final class SavedDayViewModel: ObservableObject {
    enum Deletion { case here, elsewhere }

    let service: FirestoreService
    let ownerID: String
    /// 画面に出す内容。作り始めたばかりなら、予定は0件
    @Published private(set) var day: SavedSchedule
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?
    /// ほかの端末で内容が変わっていて、保存を断った。入力の画面を閉じ、新しい内容を見せる
    @Published private(set) var needsReview = false
    @Published private(set) var deletion: Deletion?
    /// 最後に受け取った、保存してある内容。まだ保存していなければ`nil`
    private var saved: SavedSchedule?
    /// 一覧で一度でも見たか。作った直後の、まだ載っていない一覧を「消された」と取り違えないため
    private var hasBeenListed = false
    private var cancellable: AnyCancellable?

    init(service: FirestoreService, ownerID: String, day: SavedSchedule) {
        self.service = service
        self.ownerID = ownerID
        self.day = day
        cancellable = service.$savedSchedules.sink { [weak self] days in self?.receive(days) }
    }

    /// 名前を決めて、新しく作り始める
    static func new(name: String, service: FirestoreService, ownerID: String) -> SavedDayViewModel {
        SavedDayViewModel(service: service, ownerID: ownerID, day: SavedSchedule(id: UUID().uuidString, name: trimmed(name), rows: []))
    }

    var isSaved: Bool { saved != nil }
    /// 最後の1件は外せない
    var canRemoveRow: Bool { day.rows.count > 1 }

    private func receive(_ days: [SavedSchedule]) {
        if let latest = days.first(where: { $0.id == day.id }) {
            hasBeenListed = true
            saved = latest
            // 保存の途中は動かさない。終わったときに`run`がそろえる
            if !isBusy { day = latest }
        } else {
            noticeDeletion(in: days)
        }
    }

    private func noticeDeletion(in days: [SavedSchedule]) {
        guard hasBeenListed, deletion == nil, !isBusy, service.privateEventOwnerID == ownerID, service.savedScheduleLoadState == .loaded,
              !days.contains(where: { $0.id == day.id }) else { return }
        saved = nil
        deletion = .elsewhere
    }

    func clearError() {
        errorMessage = nil
        needsReview = false
    }

    /// - Returns: 保存できたか。作り始めの名前は、まだ保存せずに覚えるだけ
    func rename(_ name: String) async -> Bool {
        let name = Self.trimmed(name)
        guard !name.isEmpty else { return false }
        return await save(name: name, rows: day.rows)
    }

    /// 予定を足すか、`original`を直した内容に替える
    /// - Parameter original: 入力の画面を開いたときの内容。その後にほかの端末で変わっていたら、上書きせずに断る
    func put(_ row: SavedScheduleRow, replacing original: SavedScheduleRow? = nil) async -> Bool {
        // 入ったのに返事だけが届かず、もう一度押したとき。同じ内容が入っていれば、済んでいる
        if isSaved, let clean = try? row.validated(), day.rows.contains(clean) {
            clearError()
            return true
        }
        guard let original else { return await save(name: day.name, rows: day.rows + [row]) }
        guard let index = day.rows.firstIndex(of: original) else { return refuse() }
        var rows = day.rows
        rows[index] = row
        return await save(name: day.name, rows: rows)
    }

    func remove(_ row: SavedScheduleRow) async -> Bool {
        // もう外れていれば、済んでいる
        if isSaved, !day.rows.contains(where: { $0.id == row.id }) {
            clearError()
            return true
        }
        guard canRemoveRow else { return false }
        guard day.rows.contains(row) else { return refuse() }
        return await save(name: day.name, rows: day.rows.filter { $0 != row })
    }

    func delete() async -> Bool {
        guard let saved else { return true }
        return await run {
            try await self.service.deleteSavedSchedule(saved, ownerID: self.ownerID)
            self.deletion = .here
        }
    }

    private func save(name: String, rows: [SavedScheduleRow]) async -> Bool {
        // 入力の途中でほかの端末から削除されたら、作り直さない
        guard deletion == nil else { return false }
        let new = SavedSchedule(id: day.id, name: name, rows: rows), old = saved
        if let old, new == old {
            day = old
            return true
        }
        // 予定がまだなければ、名前だけ覚える
        guard !rows.isEmpty else {
            day = new
            return true
        }
        return await run {
            if let old {
                try await self.service.updateSavedSchedule(new, from: old, ownerID: self.ownerID)
            } else {
                try await self.service.saveSavedSchedule(new, ownerID: self.ownerID)
            }
            // 保存の後に、さらに新しい内容がほかの端末から届いていれば、そちらを見せる
            if self.saved == old { self.saved = try new.validated() }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) async -> Bool {
        guard !isBusy, service.privateEventOwnerID == ownerID else { return false }
        isBusy = true
        clearError()
        defer {
            isBusy = false
            // 失敗したときも、保存してある内容にそろえる。古い表のまま直すと、次の保存でほかの端末の直しを消してしまう
            if let saved { day = saved }
            // 保存の途中で届いた削除は、上で読み飛ばしている
            noticeDeletion(in: service.savedSchedules)
        }
        do {
            try await work()
            return true
        } catch {
            guard service.privateEventOwnerID == ownerID else { return false }
            switch error {
            case SavedScheduleError.conflict: return refuse()
            case FirestoreServiceError.documentNotFound:
                errorMessage = "この「いつもの日」かカテゴリが、もうありません。開き直してください"
            default:
                errorMessage = "保存できませんでした。通信を確かめて、もう一度お試しください"
            }
            return false
        }
    }

    private func refuse() -> Bool {
        errorMessage = "ほかの端末で内容が変わっていました。新しい内容を確かめてから、もう一度直してください"
        needsReview = true
        return false
    }

    private static func trimmed(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 「いつもの日」の予定1件の入力
struct SavedRowDraft: Equatable {
    static let lengths = 15...720
    private(set) var row: SavedScheduleRow
    /// 直す前の内容。足すときは`nil`
    let original: SavedScheduleRow?
    /// 約束を切る前の知らせ。入れ直したら戻す
    private var silenced: (pre: [Int], follow: [Int])?

    init(_ row: SavedScheduleRow) {
        self.row = row
        original = row
    }

    /// 新しい予定。最後の予定の終わりから30分にする
    init(after rows: [SavedScheduleRow]) {
        let last = rows.max { $0.startTime < $1.startTime }?.endTime ?? "09:00"
        row = SavedScheduleRow(rowID: UUID().uuidString, title: "", startTime: last, endTime: ClockText.hhmm(ClockText.minutes(last) + 30), categoryId: "",
                               isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
        original = nil
    }

    static func == (first: SavedRowDraft, second: SavedRowDraft) -> Bool { first.row == second.row }

    var title: String { get { row.title } set { row.title = newValue } }
    /// 名前が空か、前のカテゴリの名前のままなら、カテゴリの名前を入れる
    mutating func choose(_ category: Category, from categories: [Category]) {
        if row.title.isEmpty || row.title == categories.first(where: { $0.id == row.categoryId })?.name { row.title = category.name }
        row.categoryId = category.id
    }
    /// 始まりを動かすと、長さはそのままで終わりも動く
    var start: String {
        get { row.startTime }
        set {
            let length = length
            row.startTime = newValue
            row.endTime = ClockText.hhmm(ClockText.minutes(newValue) + length)
        }
    }
    var length: Int {
        get { DayTableRow(row).length }
        set { row.endTime = ClockText.hhmm(ClockText.minutes(row.startTime) + newValue) }
    }
    /// 約束にすると、開始前と終わりの後の知らせも入れる。やめると外し、入れ直すと前の知らせに戻す
    var isPromise: Bool {
        get { row.isProtectedTime }
        set {
            guard newValue != row.isProtectedTime else { return }
            if !newValue { silenced = (row.preNotifyMinutesList, row.followUpMinutesList) }
            row.isProtectedTime = newValue
            row.preNotifyMinutesList = newValue ? silenced?.pre ?? ScheduleFormViewModel.defaultPreNotify : []
            row.followUpMinutesList = newValue ? silenced?.follow ?? ScheduleFormViewModel.defaultFollowUp : []
        }
    }

    var titleError: String? {
        let count = row.title.trimmingCharacters(in: .whitespacesAndNewlines).count
        return count == 0 ? "名前を入れてください。例：読書" : count > 50 ? "名前は50文字までです" : nil
    }
    var categoryError: String? { row.categoryId.isEmpty ? "カテゴリを選んでください" : nil }
}
