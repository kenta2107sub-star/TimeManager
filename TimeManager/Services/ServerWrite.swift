import Foundation

/// 端末に保存済みの書込みについて、サーバーの応答を必要な分だけ待つ（詳細設計13-3）。
///
/// Firestoreのバッチと単一文書の書込みは、圏外でも端末に保存されて画面へ反映される。一方、完了の
/// 通知はサーバーで確定するまで届かない。通知を待ち続けると、圏外で保存画面を閉じられない、
/// 記録の後始末が動かない、という不具合になる（2026-12-26）。
@MainActor
enum ServerWrite {
    /// 通信できるときに、サーバーの拒否（削除済み等）を画面で伝えるために待つ上限
    static let onlineGrace: TimeInterval = 3

    /// `start`で書込みを始め、応答が届くか`grace`が過ぎたら戻る。
    /// - Parameter onLateAnswer: 戻った後に応答が届いたときに1回呼ぶ。成功は`nil`、失敗はその理由
    /// - Returns: サーバーで確定してから戻ったら`true`。端末に保存しただけなら`false`
    @discardableResult
    static func submit(
        grace: TimeInterval,
        onLateAnswer: @escaping @MainActor (Error?) -> Void,
        start: (@escaping (Error?) -> Void) -> Void
    ) async throws -> Bool {
        let pending = Pending()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            pending.continuation = continuation
            start { error in
                Task { @MainActor in
                    let result: Result<Bool, Error> = error.map { .failure($0) } ?? .success(true)
                    if !pending.finish(result) { onLateAnswer(error) }
                }
            }
            guard grace > 0 else {
                pending.finish(.success(false))
                return
            }
            pending.timer = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000)) } catch { return }
                pending.finish(.success(false))
            }
        }
    }

    @MainActor
    private final class Pending {
        var continuation: CheckedContinuation<Bool, Error>?
        var timer: Task<Void, Never>?

        /// 呼出し元へまだ戻っていなければ結果を渡し、`true`を返す。
        @discardableResult
        func finish(_ result: Result<Bool, Error>) -> Bool {
            guard let continuation else { return false }
            self.continuation = nil
            timer?.cancel()
            timer = nil
            continuation.resume(with: result)
            return true
        }
    }
}
