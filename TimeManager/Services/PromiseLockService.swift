import Combine
import FamilyControls
import Foundation

/// 約束のアプリ休みが効いていない理由
enum PromiseLockProblem: Error, Equatable {
    /// この端末でアプリを選んでいない（入れ直した後、別のiPhone）
    case missingApps
    /// 監視の上限（20件）に入らない
    case overLimit
    case unauthorized
    case failed

    var message: String {
        switch self {
        case .missingApps: return "まだロックされません。このiPhoneで、アプリを選び直してください"
        case .overLimit: return "まだロックされません。監視の数が上限の20件です"
        case .unauthorized: return "まだロックされません。スクリーンタイムの許可が必要です"
        case .failed: return "まだロックされません。監視を登録できていません"
        }
    }
}

/// iOSの監視とロック。テストでは代役に替える
protocol PromiseLockSystem {
    /// 登録済みの監視の名前。約束のほかの監視も含む
    var monitored: [String] { get }
    /// 使える時間と時間帯ロックの枠の数。今日は監視していない曜日の枠も、明日には場所が要る
    var reservedPlaces: Int { get }
    /// 失敗したら`PromiseLockProblem`を投げる
    func start(_ group: PromiseLockGroup) throws
    func stop(_ names: [String])
    func shield(_ selection: FamilyActivitySelection, named name: String)
    func unshield(_ name: String)
}

/// 約束の回から、アプリ休みの監視を登録する（FR-31・詳細設計15-5）
@MainActor
final class PromiseLockService: ObservableObject {
    /// 画面に出す1件
    struct Entry: Identifiable, Equatable {
        let group: PromiseLockGroup
        let problem: PromiseLockProblem?
        var id: String { group.id }
    }

    static let shared = PromiseLockService(system: DevicePromiseLockSystem())

    @Published private(set) var entries: [Entry] = []

    private var settings: PromiseLockSettings
    private let store: PromiseLockSettingsStore
    private let system: PromiseLockSystem
    private let now: () -> Date
    private let timeZone: () -> TimeZone

    init(system: PromiseLockSystem, store: PromiseLockSettingsStore = PromiseLockSettingsStore(), now: @escaping () -> Date = Date.init,
         timeZone: @escaping () -> TimeZone = { .current }) {
        self.system = system
        self.store = store
        self.now = now
        self.timeZone = timeZone
        settings = store.load()
    }

    /// 起動・復帰と、予定や選んだアプリが変わったときに呼ぶ。予定が読めるまでは何も変えない
    func refresh(from service: FirestoreService) {
        guard !service.isMemoryOnly, let ownerID = service.activeRecordOwnerID,
              Self.canUpdate(readiness: service.dataReadiness, hasSchedules: !service.schedules.isEmpty) else { return }
        update(ownerID: ownerID, schedules: service.schedules, on: service.scheduleLookup(calendar: .current))
    }

    /// 端末の控えが空のときは、本当に予定がないのか分からない。サーバーの結果を待つ
    static func canUpdate(readiness: DataReadiness, hasSchedules: Bool) -> Bool {
        readiness == .server || (readiness == .local && hasSchedules)
    }

    /// - Parameter lookup: 1回だけの変更と祝日を反映した、その日の予定
    func update(ownerID: String, schedules: [Schedule], on lookup: (Date) -> [Schedule]) {
        let date = now(), zone = timeZone()
        var occurrences: [PromiseLockPlan.Occurrence] = []
        if schedules.contains(where: \.mayLockApps) {
            for offset in 0...PromiseLockPlan.horizonDays {
                guard let day = Calendar.current.date(byAdding: .day, value: offset, to: date) else { continue }
                occurrences += lookup(day).compactMap { schedule in
                    schedule.lockTimes.map { .init(scheduleID: schedule.id, day: day.dateKey, startTime: $0.start, endTime: $0.end) }
                }
            }
        }
        // 前の日に始まった休みは、登録したときのまま終わるまで残す。いまの予定から計算し直すと、0時を過ぎてからの
        // 変更・削除で外れ、夜中に足した休みが前の日の分としてその場で掛かる。前の利用者の休みも残す
        let continuing = running(at: date).filter { $0.ownerID != ownerID || $0.days[0] < date.dateKey }
        apply(PromiseLockPlan.groups(occurrences, continuing: continuing, ownerID: ownerID, now: date, timeZone: zone), at: date, zone: zone)
    }

    /// サインアウトしたとき。始まっている休みは終わるまで残し、これからの分は消す
    func signOut() {
        if !settings.groups.isEmpty { apply(running(at: now()), at: now(), zone: timeZone()) }
        entries = []
    }

    private func running(at date: Date) -> [PromiseLockGroup] {
        settings.groups.compactMap { group in
            guard let day = group.runningDay(at: date, timeZone: timeZone()) else { return nil }
            var group = group
            group.days = [day]
            return group
        }
    }

    private func apply(_ groups: [PromiseLockGroup], at date: Date, zone: TimeZone) {
        var problems: [String: PromiseLockProblem] = [:]
        let registered = Set(system.monitored.filter { $0.hasPrefix(PromiseLockGroup.namePrefix) })
        var places = PromiseLockPlan.maximumActivities - otherPlaces
        let kept = groups.filter { group in
            guard let selection = settings.selections[group.scheduleID],
                  selection.current.hasTargets || selection.value(on: group.days[0]).hasTargets else {
                problems[group.id] = .missingApps
                return false
            }
            // 掛かっている休みは監視の場所をもう持っている。ほかの枠を増やしても、途中で外さない
            let isRunning = registered.contains(group.name) && group.runningDay(at: date, timeZone: zone) != nil
            guard places > 0 || isRunning else {
                problems[group.id] = .overLimit
                return false
            }
            places -= 1
            return true
        }

        let removed = registered.union(settings.groups.map(\.name)).subtracting(kept.map(\.name))
        // 拡張は、登録した直後にも、外している最中にも呼ばれる。拡張が読む内容を先に書く
        let isZoneChanged = settings.timeZoneIdentifier != zone.identifier
        var next = settings
        next.groups = kept
        next.timeZoneIdentifier = zone.identifier
        if next != settings {
            settings = next
            store.save(next)
        }
        if !removed.isEmpty {
            // 監視を止める直前に拡張が掛け直した分も外す
            removed.forEach(system.unshield)
            system.stop(removed.sorted())
            removed.forEach(system.unshield)
        }
        for group in kept where isZoneChanged || !registered.contains(group.name) {
            do {
                try system.start(group)
            } catch {
                problems[group.id] = error as? PromiseLockProblem ?? .failed
                // 前の時間帯の監視が残っていると、登録済みに見えて、次にやり直さない
                if registered.contains(group.name) { system.stop([group.name]) }
            }
        }
        for group in kept {
            // 登録できていないものをロックすると、終わりの時刻に外す人がいない
            if problems[group.id] == nil, let selection = settings.shieldedSelection(named: group.name, at: date, timeZone: zone) {
                system.shield(selection, named: group.name)
                // 処理の間に終わりの時刻が来て、拡張が先に外していたら、もう一度外す
                if settings.shieldedSelection(named: group.name, at: now(), timeZone: zone) == nil { system.unshield(group.name) }
            } else {
                system.unshield(group.name)
                // 処理の間に開始の時刻が来て、拡張が先に掛けていたら、掛け直す
                if problems[group.id] == nil,
                   let selection = settings.shieldedSelection(named: group.name, at: now().addingTimeInterval(PromiseLockPlan.startTolerance), timeZone: zone) {
                    system.shield(selection, named: group.name)
                }
            }
        }
        entries = groups.map { Entry(group: $0, problem: problems[$0.id]) }
    }

    /// 計測中のパネルに出す、その回のアプリ休み
    struct Notice {
        let text: String
        /// 登録できていないか、許可がオフで効かない
        let isStopped: Bool
        let selection: FamilyActivitySelection
    }

    /// - Parameters:
    ///   - day: 回が始まる日。休みがないか、終わっていれば`nil`
    ///   - isDenied: 許可がオフか。許可済みでも起動直後は「未決定」と返ることがあるので、それは止まっている扱いにしない
    func notice(for scheduleID: String, on day: String, at now: Date, isDenied: Bool) -> Notice? {
        for entry in entries where entry.group.scheduleID == scheduleID {
            guard let text = entry.group.panelText(on: day, at: now, timeZone: timeZone()) else { continue }
            let isStopped = entry.problem != nil || isDenied
            return Notice(text: isStopped ? "まだロックされません" : text, isStopped: isStopped,
                          selection: selection(for: scheduleID, on: day) ?? FamilyActivitySelection())
        }
        return nil
    }

    // MARK: - 選んだアプリ

    /// 明日からの内容。選んでいなければ`nil`
    func selection(for scheduleID: String) -> FamilyActivitySelection? { settings.selections[scheduleID]?.current }

    /// その日の回で止めるアプリ
    func selection(for scheduleID: String, on day: String) -> FamilyActivitySelection? { settings.selections[scheduleID]?.value(on: day) }

    /// - Parameter keepsToday: 今日の回が約束の休みなら`true`。今日の分からは減らさない
    func setSelection(_ selection: FamilyActivitySelection, for scheduleID: String, keepsToday: Bool) {
        let date = now()
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) else { return }
        if settings.selections[scheduleID] == nil {
            settings.selections[scheduleID] = DatedValue(selection)
        } else {
            settings.selections[scheduleID]?.change(to: selection, today: date.dateKey, tomorrow: tomorrow.dateKey,
                                                    union: keepsToday ? { $0.adding($1) } : nil)
        }
        store.save(settings)
    }

    /// この約束の休みを足しても、監視の上限に収まるか
    func hasRoom(for scheduleID: String) -> Bool {
        if entries.contains(where: { $0.group.scheduleID == scheduleID }) { return true }
        return otherPlaces + entries.count < PromiseLockPlan.maximumActivities
    }

    /// 使える時間と時間帯ロックが使う監視の数
    private var otherPlaces: Int {
        max(system.monitored.filter { !$0.hasPrefix(PromiseLockGroup.namePrefix) }.count, system.reservedPlaces)
    }
}
