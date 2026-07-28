import Foundation
import Combine

/// FR-11カテゴリCRUD。
@MainActor
final class CategoryViewModel: ObservableObject {
    @Published private(set) var categories: [Category] = []
    @Published var deleteErrorMessage: String?

    private let firestoreService: FirestoreService
    private var cancellables = Set<AnyCancellable>()

    init(firestoreService: FirestoreService = .shared) {
        self.firestoreService = firestoreService
        firestoreService.$categories
            .receive(on: DispatchQueue.main)
            .assign(to: &$categories)
    }

    func validateName(_ name: String) -> String? {
        name.trimmingCharacters(in: .whitespaces).isEmpty ? "カテゴリ名を入力してください" : nil
    }

    /// バックグラウンドに回っても中断されずFirestoreへの書き込みを完了できるよう
    /// `BackgroundTaskRunner`で保護する（2026-07-24。HomeViewModel.toggleStatusと同種の不具合対策）
    func addCategory(name: String, colorHex: String) {
        let category = Category(id: "cat_\(UUID().uuidString.prefix(8))", name: name, colorHex: colorHex, isDefault: false)
        BackgroundTaskRunner.run(name: "addCategory") { [firestoreService] in
            try? await firestoreService.addCategory(category)
        }
    }

    func updateCategory(_ category: Category, name: String, colorHex: String) {
        var updated = category
        updated.name = name
        updated.colorHex = colorHex
        BackgroundTaskRunner.run(name: "updateCategory") { [firestoreService] in
            try? await firestoreService.updateCategory(updated)
        }
    }

    func deleteCategory(_ category: Category) {
        BackgroundTaskRunner.run(name: "deleteCategory") { [firestoreService, weak self] in
            let didDelete = (try? await firestoreService.deleteCategory(id: category.id)) ?? false
            await MainActor.run {
                self?.deleteErrorMessage = didDelete ? nil : "このカテゴリは使用中のため削除できません"
            }
        }
    }
}
