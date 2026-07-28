import Foundation
import OSLog
import CryptoKit

/// FR-19共通ルール#5：エラー種別・発生時刻（`Logger`が自動付与）・匿名化されたuidのハッシュ値のみを
/// 記録する。スケジュールタイトル・カテゴリ名等のユーザー入力データは一切記録しない。
enum AppLogger {
    static let firestore = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.hoshikenta.timemanager", category: "firestore")

    /// uidをSHA256でハッシュ化し先頭12文字に短縮した匿名化文字列を返す
    static func hashedUid(_ uid: String?) -> String {
        guard let uid, let data = uid.data(using: .utf8) else { return "unknown" }
        let digest = SHA256.hash(data: data)
        return digest.compactMap { String(format: "%02x", $0) }.joined().prefix(12).description
    }
}
