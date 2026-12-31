import FamilyControls
import Foundation

/// 約束のアプリ休み（FR-31）について、アプリ本体がApp Groupに書き、監視の拡張が読む内容（詳細設計15-5）。
/// 選んだアプリは外へ送れない形のため、この端末の中だけに置く
struct PromiseLockSettings: Codable, Equatable {
    /// 監視に登録したまとまり
    var groups: [PromiseLockGroup] = []
    /// 予定のIDごとの、休みにするアプリ
    var selections: [String: DatedValue<FamilyActivitySelection>] = [:]
    /// 登録したときの時間帯。変わったら登録し直す
    var timeZoneIdentifier: String?

    /// いまロックするアプリ。休みの最中でなければ`nil`
    func shieldedSelection(named name: String, at now: Date, timeZone: TimeZone = .current) -> FamilyActivitySelection? {
        guard let group = groups.first(where: { $0.name == name }),
              let day = group.runningDay(at: now, timeZone: timeZone),
              let selection = selections[group.scheduleID]?.value(on: day), selection.hasTargets else { return nil }
        return selection
    }
}

struct PromiseLockSettingsStore {
    private static let key = "promiseLockSettings"

    var defaults = UserDefaults(suiteName: "group.com.hoshikenta.timemanager")

    func load() -> PromiseLockSettings {
        defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(PromiseLockSettings.self, from: $0) } ?? PromiseLockSettings()
    }

    func save(_ settings: PromiseLockSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults?.set(data, forKey: Self.key)
    }
}

extension FamilyActivitySelection {
    /// 両方のアプリ・カテゴリ・ウェブサイトを合わせた選択
    func adding(_ other: FamilyActivitySelection) -> FamilyActivitySelection {
        var result = self
        result.applicationTokens.formUnion(other.applicationTokens)
        result.categoryTokens.formUnion(other.categoryTokens)
        result.webDomainTokens.formUnion(other.webDomainTokens)
        return result
    }
}
