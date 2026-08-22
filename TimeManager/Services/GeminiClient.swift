import Foundation

/// `FirebaseAI`（Firebase AI Logic）の`GenerativeModel`をシングルトンで初期化する想定のクライアント。
/// モック段階ではGemini APIへの実接続は行わない。他のGemini関連Service（AIFeedbackService・
/// PledgeService等）は本実装フェーズでこのクライアント経由の呼び出しに置き換える。
/// 2026-08-12：FR-12（自然言語解析）用の`ScheduleParserService`はGemini未接続のモックスタブのまま
/// 放置されていたため撤去した（利用元はFR-16/17/18の3件になった）。
final class GeminiClient {
    static let shared = GeminiClient()

    private init() {}
}
