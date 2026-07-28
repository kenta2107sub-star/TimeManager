import Foundation

enum AIFeedbackError: Error {
    case failed
}

/// FR-16（言い訳コメント）・FR-17（週次弱点分析）を担当する。
/// モック段階では`GeminiClient`を呼び出さず、1.2秒のダミーローディング後にMockData.swiftの固定レスポンスを返す。
final class AIFeedbackService {
    static let shared = AIFeedbackService()

    private init() {}

    func generateExcuseComment() async -> String {
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        return MockData.aiExcuseComment
    }

    func generateWeeklyReport() async throws -> MockData.WeeklyReport {
        try await Task.sleep(nanoseconds: 1_200_000_000)
        return MockData.weeklyReport
    }
}
