import Foundation

/// `ActivityKit`のLive Activityライフサイクル（開始・更新・終了）を管理する（FR-13）。
/// モック段階では`Activity.request()`等の実際の起動コードは呼び出さないスタブとする。
final class LiveActivityService {
    static let shared = LiveActivityService()

    private init() {}

    func start(for schedule: Schedule) {
        // モックでは何も行わない（Widget ExtensionのUIはLA-01として個別に確認する）
    }

    func end(for schedule: Schedule) {
        // モックでは何も行わない
    }
}
