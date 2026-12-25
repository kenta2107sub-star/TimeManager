import Foundation

/// 画面を閉じた後にサーバーから断られた保存の知らせ（詳細設計13-3）。
/// 何の変更かと、いまどうなっているかを示す。元の内容へ戻るのはFirestoreの端末側の動きによる。
enum LateFailureMessage {
    /// - Parameter restoredTime: 開始時刻を変えていた場合の、戻った時刻
    static func edited(_ title: String, restoredTime: String?) -> String {
        "「\(title)」の変更を保存できず、\(restoredTime ?? "元の内容")に戻りました。もう一度変更してください"
    }

    static func added(_ title: String) -> String {
        "「\(title)」を登録できず、取り消されました。もう一度登録してください"
    }

    static func deleted(_ title: String) -> String {
        "「\(title)」を削除できず、元に戻りました。もう一度削除してください"
    }

    static func recorded(_ title: String?) -> String {
        "\(title.map { "「\($0)」の" } ?? "")記録を保存できませんでした。もう一度記録してください"
    }
}
