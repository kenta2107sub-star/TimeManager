import UIKit

/// アプリをバックグラウンドに回した直後でも、Firestoreへの書き込みや通知の再スケジューリング／
/// 取り消しといった非同期処理をOSに中断されず完了させるための共通ヘルパー。
///
/// 2026-07-24発見：済マークを押した直後にアプリをバックグラウンドに回すと、保護のない
/// `Task { ... }`がOSに中断され、フォローアップ通知の取り消しが完了しないまま元の予定時刻に
/// 通知が届いてしまう不具合があった（`HomeViewModel.toggleStatus`）。同種のFirestore書き込み・
/// 通知操作を行う箇所すべてに`beginBackgroundTask`による保護を適用する。
///
/// `UIApplication`（`shared`・`beginBackgroundTask`・`endBackgroundTask`）はSDK側で
/// `@MainActor`指定されているため、この型自体も`@MainActor`にする。また`expirationHandler`
/// （時間切れ直前に呼ばれるコールバック）はOSが任意のタイミングで呼ぶ同期クロージャで、
/// `taskId`（可変var）を安全に受け渡せずSwift Concurrencyのデータ競合チェックに引っかかるため
/// あえて指定しない。指定しなくても時間切れ時にOSが自動的にバックグラウンド猶予を終了するだけで、
/// 本来の目的（完了までの猶予を得る）には影響しない。
@MainActor
enum BackgroundTaskRunner {
    /// fire-and-forget（呼び出し側がawaitしない）非同期処理をバックグラウンドタスクで保護して実行する
    static func run(name: String, enabled: Bool = true, _ work: @escaping () async -> Void) {
        let taskId = enabled ? UIApplication.shared.beginBackgroundTask(withName: name) : .invalid
        Task {
            await work()
            if taskId != .invalid {
                UIApplication.shared.endBackgroundTask(taskId)
            }
        }
    }

    /// 呼び出し側がすでに`await`している非同期処理を、バックグラウンドタスクで保護しながら実行する
    static func withProtection<T>(name: String, enabled: Bool = true, _ work: () async -> T) async -> T {
        guard enabled else { return await work() }
        let taskId = UIApplication.shared.beginBackgroundTask(withName: name)
        let result = await work()
        if taskId != .invalid {
            UIApplication.shared.endBackgroundTask(taskId)
        }
        return result
    }
}
