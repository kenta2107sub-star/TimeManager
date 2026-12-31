import Foundation

/// 「設定」の「初期値」。新しく作る予定だけに使い、今ある予定は変えない（詳細設計15-1）。端末の中だけに置く
struct PromiseDefaults: Codable, Equatable {
    var lengthMinutes = 30
    var nag = PromiseNag.standard

    static let lengths = [15, 30, 60]
    private static let key = "promiseDefaults"

    /// 保存していないか、選べない値が入っていれば、最初の値を使う
    static func load(from defaults: UserDefaults = .standard) -> PromiseDefaults {
        guard let saved = defaults.data(forKey: key).flatMap({ try? JSONDecoder().decode(PromiseDefaults.self, from: $0) }),
              lengths.contains(saved.lengthMinutes), PromiseNag.intervals.contains(saved.nag.everyMinutes), PromiseNag.counts.contains(saved.nag.times)
        else { return PromiseDefaults() }
        return saved
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
