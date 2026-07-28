import Foundation

/// FR-18用。`motivationText`から誓いの言葉（pledge）を生成する。
/// モック段階では`GeminiClient`を呼び出さず、MockData.swiftの固定レスポンスを返す。
/// 失敗時は`motivationText`をそのまま返すフォールバック仕様（architecture.md記載）をモックでも再現する。
final class PledgeService {
    static let shared = PledgeService()

    private init() {}

    func generatePledge(motivationText: String?) async -> String? {
        guard let motivationText, !motivationText.isEmpty else { return nil }
        try? await Task.sleep(nanoseconds: 500_000_000)
        return MockData.pledgeGenerationResult
    }
}
