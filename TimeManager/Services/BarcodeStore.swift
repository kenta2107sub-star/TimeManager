import Foundation

/// 約束で読む物の一覧（FR-30・詳細設計15-1）。端末の中だけに、利用者ごとに置く。
/// 入れ直した後は、予定が持つ物から作り直す
final class BarcodeStore: ObservableObject {
    static let shared = BarcodeStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ ownerID: String) -> String { "promiseCodes_" + ownerID }

    private func saved(_ ownerID: String) -> [PromiseCode] {
        defaults.data(forKey: Self.key(ownerID)).flatMap { try? JSONDecoder().decode([PromiseCode].self, from: $0) } ?? []
    }

    private func save(_ items: [PromiseCode], ownerID: String) {
        objectWillChange.send()
        defaults.set(try? JSONEncoder().encode(items), forKey: Self.key(ownerID))
    }

    /// 登録した物と、予定で使っている物。同じ物は1つにまとめる
    func items(ownerID: String, schedules: [Schedule], today: String = Date().dateKey) -> [PromiseCode] {
        schedules.filter { Self.isCurrent($0, today: today) }.compactMap(\.promiseSupport.code).reduce(into: saved(ownerID)) { items, code in
            if !items.contains(where: code.isSameItem) { items.append(code) }
        }
    }

    /// 一覧で付け直した名前を入れた物。一覧になければそのまま返す
    func named(_ code: PromiseCode, ownerID: String) -> PromiseCode {
        saved(ownerID).first(where: code.isSameItem) ?? code
    }

    /// 同じ物があれば、名前だけを置き換える
    func add(_ code: PromiseCode, ownerID: String) {
        var items = saved(ownerID)
        if let index = items.firstIndex(where: code.isSameItem) { items[index] = code } else { items.append(code) }
        save(items, ownerID: ownerID)
    }

    func remove(_ code: PromiseCode, ownerID: String) {
        save(saved(ownerID).filter { !$0.isSameItem(as: code) }, ownerID: ownerID)
    }

    static func isUsed(_ code: PromiseCode, by schedules: [Schedule], today: String = Date().dateKey) -> Bool {
        schedules.contains { isCurrent($0, today: today) && $0.promiseSupport.code?.isSameItem(as: code) == true }
    }

    /// 今日以降に回がありうるか。消した約束と終わった約束は、過去の記録のために予定だけが残っている
    private static func isCurrent(_ schedule: Schedule, today: String) -> Bool {
        if let endedFrom = schedule.endedFrom, endedFrom <= today { return false }
        return schedule.repeatType != .once || schedule.date.map { today <= $0 } != false
    }
}
