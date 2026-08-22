import SwiftUI

/// SCR-07 カテゴリ管理画面（FR-11）。
/// デザイン：「絵日記帳」。2026-08-01：カテゴリ色は「インクの壺」（`InkPotIcon`）から
/// フラットな色ドットに変更した（SCR-03・SCR-04と表現を統一。ユーザー要望）。
struct CategoryManagementView: View {
    @StateObject private var viewModel: CategoryViewModel
    @State private var showAddSheet = false
    @State private var editingCategory: Category?

    @MainActor
    init(viewModel: CategoryViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? CategoryViewModel())
    }

    var body: some View {
        List {
            ForEach(viewModel.categories) { category in
                Button {
                    editingCategory = category
                } label: {
                    HStack(spacing: 10) {
                        // 2026-08-01：3Dの「インク壺」（InkPotIcon）からフラットな色ドットに変更
                        Circle()
                            .fill(Color(hex: category.colorHex))
                            .frame(width: 28, height: 28)
                        Text(category.name)
                            .font(.appFont(.body, weight: .regular))
                            .foregroundStyle(Color.appInk)
                        if !category.isDefault {
                            Text("自作")
                                .font(.appFont(.caption2, weight: .regular))
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                }
                .listRowBackground(Color.appCard)
                .swipeActions {
                    Button("削除", role: .destructive) {
                        viewModel.deleteCategory(category)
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
        .alert(
            "削除できません",
            isPresented: Binding(
                get: { viewModel.deleteErrorMessage != nil },
                set: { if !$0 { viewModel.deleteErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.deleteErrorMessage ?? "")
        }
        .sheet(isPresented: $showAddSheet) {
            CategoryFormSheet(mode: .add, validate: viewModel.validateName) { name, colorHex in
                viewModel.addCategory(name: name, colorHex: colorHex)
            }
        }
        .sheet(item: $editingCategory) { category in
            CategoryFormSheet(mode: .edit(category), validate: viewModel.validateName) { name, colorHex in
                viewModel.updateCategory(category, name: name, colorHex: colorHex)
            }
        }
    }
}

private struct CategoryFormSheet: View {
    enum Mode {
        case add
        case edit(Category)
    }

    let mode: Mode
    let validate: (String) -> String?
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colorHex: String
    @State private var errorMessage: String?

    private static let colorOptions = ["#FF6B6B", "#51CF66", "#4DABF7", "#9775FA", "#CED4DA", "#F4A261", "#FFD43B", "#20C997"]

    init(mode: Mode, validate: @escaping (String) -> String?, onSave: @escaping (String, String) -> Void) {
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
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(Self.colorOptions, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 40, height: 40)
                                .padding(4)
                                .background {
                                    // 選択中は背後を丸く抜いて、どれを選んでいるか分かるようにする
                                    if hex == colorHex {
                                        Circle().fill(Color.appLeafFaint)
                                        Circle().stroke(Color.appLeaf, lineWidth: 2)
                                    }
                                }
                                .contentShape(Circle())
                                .onTapGesture {
                                    Haptics.impact()
                                    colorHex = hex
                                }
                        }
                    }
                }
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .tint(Color.appLeafText)
            .navigationTitle(isEditMode ? "カテゴリ編集" : "カテゴリ追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                        .foregroundStyle(Color.appInkMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let validationError = validate(name) {
                            errorMessage = validationError
                            return
                        }
                        Haptics.impact()
                        onSave(name, colorHex)
                        dismiss()
                    }
                    .foregroundStyle(Color.appLeafText)
                }
            }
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
