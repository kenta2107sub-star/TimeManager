import Foundation

/// OSから借りたバックグラウンドの猶予1回分。処理の完了と時間切れのどちらが先でも、1回だけ返す。
@MainActor
final class BackgroundTaskLease {
    private var identifier: Int?
    private let endTask: @MainActor (Int) -> Void

    init(begin: (@escaping @MainActor @Sendable () -> Void) -> Int, end: @escaping @MainActor (Int) -> Void, invalid: Int) {
        endTask = end
        let value = begin { [weak self] in self?.end() }
        identifier = value == invalid ? nil : value
    }

    func end() {
        guard let identifier else { return }
        self.identifier = nil
        endTask(identifier)
    }
}
