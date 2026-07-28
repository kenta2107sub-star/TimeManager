import Foundation

enum ScheduleParseError: Error {
    case failed
}

/// FR-12用。自然言語テキスト→スケジュール構造化データの解析を行う。
/// モック段階では`GeminiClient`を呼び出さず、1.2秒のダミーローディング後にMockData.swiftの固定レスポンスを返す。
/// 入力テキストに「失敗」という文字列が含まれる場合は、ERR-06の失敗パターンを再現する。
final class ScheduleParserService {
    static let shared = ScheduleParserService()

    private init() {}

    func parse(inputText: String) async throws -> MockData.ParsedSchedule {
        try await Task.sleep(nanoseconds: 1_200_000_000)
        if inputText.contains("失敗") {
            throw ScheduleParseError.failed
        }
        return MockData.naturalLanguageParseResult
    }
}
