import Foundation

/// 利用上限の枠1件について、OSへ登録済みの監視の内容（詳細設計13-5）。アプリ本体だけが書く。
struct AppLockRegistration: Codable, Equatable {
    /// 0は「終日ロック」（しきい値の通知を待たずに直接ロックする）
    var thresholdMinutes: Int
    /// 登録した日に、登録より前に使い切っていた分
    var consumedMinutes: Int
    var dateKey: String
}

/// 上限に達した記録。監視の拡張が書き、アプリ本体は読むか消すだけにする。
struct AppLockReached: Codable, Equatable {
    var dateKey: String
    var usedMinutes: Int
}

/// 利用上限の監視を登録し直すかどうかの判断。
///
/// 登録し直すとOSの使用時間の数え直しが起き、区間の途中なら開始の通知も直ちに届く。以前は日付が変わって
/// 最初に開くたびに登録し直していたため、ロック済みのアプリが解除されていた（2026-12-26）。
enum AppLockMonitoring {
    enum Action: Equatable {
        /// 今の監視のまま。使用時間を数え直さない
        case keep
        /// 今日の分を使い切っている。監視もロックも変えない
        case keepLocked
        /// ロックを外し、残りの分数で登録する
        case register(thresholdMinutes: Int, consumedMinutes: Int)
        /// 今日の分を使い切った後で、対象が変わった。新しい対象をロックし、明日からの監視を登録する
        case lockForToday(thresholdMinutes: Int)
        /// 許容時間が0分。終日ロックする
        case lockAllDay
    }

    static func action(allowanceMinutes: Int, registration: AppLockRegistration?, isMonitored: Bool,
                       isSameSelection: Bool, reached: AppLockReached?, today: String) -> Action {
        let current = isMonitored && isSameSelection ? registration : nil
        guard allowanceMinutes > 0 else { return current?.thresholdMinutes == 0 ? .keep : .lockAllDay }
        // 対象を変えた枠でも、監視が消えた枠でも、同じ枠で今日使った分は差し引く。監視が消えていることを条件にすると、
        // 使い切った後に許可を外して戻すだけで、その日の上限が元に戻ってしまう（2026-12-26）
        // 登録に失敗して登録の内容がなくなっていても、達した記録があれば差し引く
        if let reached, reached.dateKey == today {
            // 終日ロックの記録は使用時間を表さないため、差し引かない
            let used = registration?.thresholdMinutes == 0 ? 0 : reached.usedMinutes
            let remaining = allowanceMinutes - used
            if remaining > 0 { return .register(thresholdMinutes: remaining, consumedMinutes: used) }
            return isMonitored && isSameSelection ? .keepLocked : .lockForToday(thresholdMinutes: allowanceMinutes)
        }
        // 前日に残りの分数で登録した監視は、今日の上限と一致しないため登録し直す
        if let current, current.thresholdMinutes == allowanceMinutes,
           current.consumedMinutes == 0 || current.dateKey == today { return .keep }
        return .register(thresholdMinutes: allowanceMinutes, consumedMinutes: 0)
    }

    /// 監視の区間が始まったとき（0時、または区間の途中での登録直後）にロックするか
    /// - Parameter isActiveDay: 今日が枠の対象の曜日か。監視は毎日くり返すので、アプリを開かないまま対象外の曜日になることがある
    static func shouldLockAtStart(registration: AppLockRegistration?, reached: AppLockReached?, today: String, isActiveDay: Bool) -> Bool {
        isActiveDay && (registration?.thresholdMinutes == 0 || reached?.dateKey == today)
    }

    /// - Parameter offset: 届いた知らせが、上限の何分後のものか（`eventOffsets`）
    static func reached(registration: AppLockRegistration?, offset: Int = 0, today: String) -> AppLockReached {
        guard let registration else { return AppLockReached(dateKey: today, usedMinutes: 0) }
        let consumed = registration.dateKey == today ? registration.consumedMinutes : 0
        return AppLockReached(dateKey: today, usedMinutes: consumed + registration.thresholdMinutes + offset)
    }

    /// 上限と、その後に登録する予備の知らせ（分）。
    ///
    /// OSが上限の知らせを届け損ねることがあり、1件だけの登録では、その日はロックされないまま終わる。
    /// 使い続けている間に次の知らせが届けば、そこでロックできる（2026-12-26）。
    static func eventOffsets(thresholdMinutes: Int) -> [Int] {
        guard thresholdMinutes > 0 else { return [] }
        return [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120].filter { thresholdMinutes + $0 < 24 * 60 }
    }

    private static let eventPrefix = "budgetExceeded"

    static func eventName(offset: Int) -> String {
        offset == 0 ? eventPrefix : "\(eventPrefix)_\(offset)"
    }

    static func eventOffset(name: String) -> Int? {
        if name == eventPrefix { return 0 }
        guard name.hasPrefix(eventPrefix + "_") else { return nil }
        return Int(name.dropFirst(eventPrefix.count + 1))
    }

    /// 枠ごとの使用秒数。1つのアプリが、アプリの枠とカテゴリの枠の両方に入ることがある
    static func usedMinutes(seconds: [(frameIDs: Set<UUID>, duration: TimeInterval)]) -> [UUID: Int] {
        var totals: [UUID: TimeInterval] = [:]
        for item in seconds {
            for id in item.frameIDs { totals[id, default: 0] += item.duration }
        }
        return totals.mapValues { Int($0 / 60) }
    }

    /// 画面に並べる順番。本体の行と、残り時間を描く拡張の行が1つでもずれると、別の枠の残り時間に見える。
    /// そのため、どちらも必ずこれを通す。順番に入っていない枠は、元の順で後ろに置く
    static func arranged<Item>(_ items: [Item], by order: [UUID], id: (Item) -> UUID) -> [Item] {
        let position = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated().sorted {
            (position[id($0.element)] ?? .max, $0.offset) < (position[id($1.element)] ?? .max, $1.offset)
        }.map(\.element)
    }
}
