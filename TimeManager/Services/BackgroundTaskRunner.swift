import UIKit

/// アプリをバックグラウンドに回した直後でも、Firestoreへの書き込みや通知の再スケジューリング／
/// 取り消しといった非同期処理をOSに中断されず完了させるための共通ヘルパー。
///
/// 2026-07-24発見：済マークを押した直後にアプリをバックグラウンドに回すと、保護のない
/// `Task { ... }`がOSに中断され、フォローアップ通知の取り消しが完了しないまま元の予定時刻に
/// 通知が届いてしまう不具合があった（`HomeViewModel.toggleStatus`）。同種のFirestore書き込み・
/// 通知操作を行う箇所すべてに`beginBackgroundTask`による保護を適用する。
///
/// 2026-12-26修正：以前は`expirationHandler`を渡さず、時間切れでも`endBackgroundTask`を
/// 呼んでいなかった。Appleの資料では、時間切れまでに終了を返さないアプリはOSに終了させられる。
/// 圏外の書込みのように処理が終わらない場合に該当するため、時間切れの時点で必ず返す。
@MainActor
enum BackgroundTaskRunner {
    /// fire-and-forget（呼び出し側がawaitしない）非同期処理をバックグラウンドタスクで保護して実行する
    static func run(name: String, enabled: Bool = true, _ work: @escaping () async -> Void) {
        let lease = enabled ? BackgroundTaskLease.begin(name: name) : nil
        Task {
            await work()
            lease?.end()
        }
    }

    /// 呼び出し側がすでに`await`している非同期処理を、バックグラウンドタスクで保護しながら実行する
    static func withProtection<T>(name: String, enabled: Bool = true, _ work: () async -> T) async -> T {
        let lease = enabled ? BackgroundTaskLease.begin(name: name) : nil
        let result = await work()
        lease?.end()
        return result
    }
}

private extension BackgroundTaskLease {
    static func begin(name: String) -> BackgroundTaskLease {
        BackgroundTaskLease(
            begin: { UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: $0).rawValue },
            end: { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: $0)) },
            invalid: UIBackgroundTaskIdentifier.invalid.rawValue
        )
    }
}
