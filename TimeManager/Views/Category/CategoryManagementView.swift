import SwiftUI

/// SCR-07 カテゴリ管理画面（FR-11）。
/// デザイン：「絵日記帳」。2026-08-01：カテゴリ色は「インクの壺」（`InkPotIcon`）から
/// フラットな色ドットに変更した（SCR-03・SCR-04と表現を統一。ユーザー要望）。
struct CategoryManagementView: View {
    @StateObject private var viewModel: CategoryViewModel
    @State private var showAddSheet = false
    @State private var editingCategory: Category?
    @State private var pendingDeletion: Category?

    @MainActor
    init(viewModel: CategoryViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? CategoryViewModel())
    }

    var body: some View {
        List {
            ForEach(viewModel.categories) { category in
                let reason = viewModel.deletionReasons[category.id]
                HStack(spacing: 10) {
                    Button {
                        editingCategory = category
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color(hex: category.colorHex))
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(category.name)
                                    .font(.appFont(.body, weight: .regular))
                                    .foregroundStyle(Color.appInk)
                                if !category.isDefault {
                                    Text("自作").font(.appFont(.caption2, weight: .regular))
                                        .foregroundStyle(Color.appInkMuted)
                                }
                                if let reason {
                                    Text(reason).font(.caption).foregroundStyle(Color.appInkMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button("削除", role: .destructive) { pendingDeletion = category }
                        .buttonStyle(.borderless)
                        .frame(minWidth: 44, minHeight: 44)
                        .fixedSize()
                        .disabled(reason != nil || viewModel.deletingIDs.contains(category.id))
                        .accessibilityLabel("\(category.name)を削除")
                }
                .listRowBackground(Color.appCard)
                .swipeActions {
                    if reason == nil && !viewModel.deletingIDs.contains(category.id) {
                        Button("削除", role: .destructive) { pendingDeletion = category }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("カテゴリ管理")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Label("追加", systemImage: "plus")
                }
                .tint(Color.appLeafText)
            }
        }
        .safeAreaInset(edge: .top) {
            if let message = viewModel.deleteErrorMessage {
                OperationResultBanner(message: message, isError: true, dismiss: { viewModel.deleteErrorMessage = nil })
                    .padding(.horizontal)
            }
        }
        .alert(item: $pendingDeletion) { category in
            Alert(title: Text("「\(category.name)」を削除しますか？"),
                  message: Text("カテゴリ一覧から削除します。"),
                  primaryButton: .destructive(Text("削除")) { viewModel.deleteCategory(category) },
                  secondaryButton: .cancel(Text("キャンセル")))
        }
        .sheet(isPresented: $showAddSheet) {
            CategoryFormSheet(mode: .add, validate: viewModel.validateName, onSave: viewModel.save)
        }
        .sheet(item: $editingCategory) { category in
            CategoryFormSheet(mode: .edit(category), validate: viewModel.validateName, onSave: viewModel.save)
        }
    }
}

private struct CategoryFormSheet: View {
    enum Mode {
        case add
        case edit(Category)
    }

    let mode: Mode
    let validate: @MainActor (String) -> String?
    let onSave: @MainActor (Category, Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colorHex: String
    @State private var errorMessage: String?
    @State private var saveFailed = false
    @State private var isSaving = false
    @State private var newID = "cat_\(UUID().uuidString.prefix(8))"
    @State private var isConfirmingDiscard = false
    private var hasChanges: Bool {
        switch mode {
        case .add: return !name.isEmpty || colorHex != Self.colorOptions[0]
        case .edit(let category): return name != category.name || colorHex != category.colorHex
        }
    }

    private static let colorOptions = ["#FF6B6B", "#51CF66", "#4DABF7", "#9775FA", "#CED4DA", "#F4A261", "#FFD43B", "#20C997"]

    init(mode: Mode, validate: @escaping @MainActor (String) -> String?, onSave: @escaping @MainActor (Category, Bool) async -> Bool) {
        self.mode = mode
        self.validate = validate
        self.onSave = onSave
        switch mode {
        case .add:
            _name = State(initialValue: "")
            _colorHex = State(initialValue: Self.colorOptions[0])
        case .edit(let category):
            _name = State(initialValue: category.name)
            _colorHex = State(initialValue: category.colorHex)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("カテゴリ名", text: $name)
                        .font(.appFont(.body, weight: .regular))
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(Color.appDuskText)
                    }
                }
                .listRowBackground(Color.appCard)

                Section("色") {
                    EventColorPicker(colorHex: $colorHex)
                }
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .tint(Color.appLeafText)
            .navigationTitle(isEditMode ? "カテゴリ編集" : "カテゴリ追加")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                if saveFailed {
                    OperationResultBanner(message: "カテゴリを保存できませんでした", isError: true, retry: { save() })
                        .padding(.horizontal)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { if hasChanges { isConfirmingDiscard = true } else { dismiss() } }
                        .foregroundStyle(Color.appInkMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") { save() }
                    .foregroundStyle(Color.appLeafText)
                }
            }
        }.disabled(isSaving)
            .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: hasChanges, isSaving: isSaving) { dismiss() })
    }

    @MainActor private func save() {
        guard !isSaving else { return }
        errorMessage = validate(name)
        guard errorMessage == nil else { return }
        var category: Category
        switch mode {
        case .edit(let existing): category = existing
        case .add: category = Category(id: newID, name: name, colorHex: colorHex, isDefault: false)
        }
        category.name = name
        category.colorHex = colorHex
        isSaving = true
        saveFailed = false
        Task { @MainActor [category] in
            defer { isSaving = false }
            guard await onSave(category, !isEditMode) else { saveFailed = true; return }
            Haptics.impact()
            dismiss()
            OperationBanner.success("カテゴリ「\(category.name)」を保存しました")
        }
    }

    private var isEditMode: Bool {
        if case .edit = mode { return true }
        return false
    }
}

#Preview("通常") {
    NavigationStack {
        CategoryManagementView()
    }
}

#Preview("ダークモード") {
    NavigationStack {
        CategoryManagementView()
    }
    .preferredColorScheme(.dark)
}
