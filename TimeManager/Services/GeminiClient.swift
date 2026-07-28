import Foundation

/// `FirebaseAI`（Firebase AI Logic）の`GenerativeModel`をシングルトンで初期化する想定のクライアント。
/// モック段階ではGemini APIへの実接続は行わない。他のGemini関連Service（ScheduleParserService等）は
/// 本実装フェーズでこのクライアント経由の呼び出しに置き換える。
final class GeminiClient {
    static let shared = GeminiClient()

    private init() {}
}
