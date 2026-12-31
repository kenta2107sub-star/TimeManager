import Foundation
import Combine

/// FR-11カテゴリCRUD。
@MainActor
final class CategoryViewModel: ObservableObject {
    @Published private(set) var categories: [Category] = []
    @Published private(set) var deletionReasons: [String: String] = [:]
    @Published var deleteErrorMessage: String?
    /// 削除の結果を待っているカテゴリ。二重の削除で、成功後に失敗と出さない
    @Published private(set) var deletingIDs: Set<String> = []

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        refreshReferences()
        firestoreService.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshReferences() }
            .store(in: &cancellables)
    }

    private func refreshReferences() {
        categories = firestoreService.categories
        let references = firestoreService.categoryReferences()
        var reasons: [String: String] = [:]
        for category in categories {
            guard let references else {
                reasons[category.id] = "使用状況を確認できるまで削除できません"
                continue
            }
            guard let uses = references[category.id] else { continue }
            var labels: [String] = []
            if uses.contains(.schedule) { labels.append("残っている時間の予定") }
            if uses.contains(.saved) { labels.append("いつもの日") }
            if uses.contains(.history) { labels.append("記録・履歴") }
            reasons[category.id] = labels.joined(separator: "・") + "で使用中"
        }
        deletionReasons = reasons
    }

    /// - Parameter editing: 編集しているカテゴリ。名前を変えないなら、前から同じ名前があっても断らない
    func validateName(_ name: String, editing: Category? = nil) -> String? {
        let clean = name.trimmingCharacters(in: .whitespaces)
        if clean != editing?.name, categories.contains(where: { $0.id != editing?.id && $0.name == clean }) {
            return "同じ名前のカテゴリがあります"
        }
        if clean.isEmpty {
            return "カテゴリ名を入力してください"
        }
        // NF-03：カテゴリ名は1〜20文字（2026-07-30：上限チェック未実装だった箇所を追加）
        if name.count > 20 {
            return "カテゴリ名は20文字以内で入力してください"
        }
        return nil
    }

    /// バックグラウンドに回っても中断されずFirestoreへの書き込みを完了できるよう
    /// `BackgroundTaskRunner`で保護する（2026-07-24。HomeViewModel.toggleStatusと同種の不具合対策）
    func save(_ category: Category, isNew: Bool) async -> Bool {
        await BackgroundTaskRunner.withProtection(name: "saveCategory", enabled: !firestoreService.isMemoryOnly) {
            do {
                if isNew {
                    try await firestoreService.addCategory(category)
                } else {
                    try await firestoreService.updateCategory(category)
                }
                return true
            } catch { return false }
        }
    }

    func deleteCategory(_ category: Category) {
        guard deletingIDs.insert(category.id).inserted else { return }
        BackgroundTaskRunner.run(name: "deleteCategory", enabled: !firestoreService.isMemoryOnly) { [firestoreService, weak self] in
            defer { self?.deletingIDs.remove(category.id) }
            do {
                if try await firestoreService.deleteCategory(id: category.id) {
                    self?.deleteErrorMessage = nil
                } else {
                    self?.refreshReferences()
                    self?.deleteErrorMessage = self?.deletionReasons[category.id] ?? "このカテゴリは使用中のため削除できません"
                }
            } catch { self?.deleteErrorMessage = "カテゴリを削除できませんでした。もう一度お試しください" }
        }
    }
}
