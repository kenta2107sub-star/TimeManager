import SwiftUI

/// SCR-07 絵と色（FR-11。基本設計12-1）。カテゴリを絵で並べ、押すと編集、「追加」で新しく作る
struct CategoryManagementView: View {
    @StateObject private var viewModel: CategoryViewModel
    @State private var showAddSheet = false
    @State private var editingCategory: Category?
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth: CGFloat = 92

    @MainActor
    init(viewModel: CategoryViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? CategoryViewModel())
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 8, alignment: .top)], spacing: 14) {
                ForEach(viewModel.categories) { category in
                    tile(category.name, action: { editingCategory = category }) { CategoryFace(category: category, isFilled: true, size: 54) }
                        .accessibilityHint("押すと、名前・絵・色を変えられます")
                }
                tile("追加", action: { showAddSheet = true }) {
                    Image(systemName: "plus").font(.system(size: 24, weight: .medium)).foregroundStyle(Color.appLeafText)
                        .frame(width: 54, height: 54)
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.appOutline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                        .padding(4)
                }
            }
            .settingCard()
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("カテゴリ")
        .safeAreaInset(edge: .top) {
            if let message = viewModel.deleteErrorMessage {
                OperationResultBanner(message: message, isError: true, dismiss: { viewModel.deleteErrorMessage = nil })
                    .padding(.horizontal)
            }
        }
        .sheet(isPresented: $showAddSheet) {
            CategoryFormSheet(editing: nil, viewModel: viewModel)
        }
        .sheet(item: $editingCategory) { CategoryFormSheet(editing: $0, viewModel: viewModel) }
    }

    private func tile<Face: View>(_ title: String, action: @escaping () -> Void, @ViewBuilder face: () -> Face) -> some View {
        let face = face()
        return Button {
            Haptics.impact(.light)
            action()
        } label: {
            VStack(spacing: 4) {
                face.accessibilityHidden(true)
                Text(title).font(.appFont(.subheadline)).foregroundStyle(Color.appInk).lineLimit(4).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// カテゴリの名前・絵・色を選ぶ
private struct CategoryFormSheet: View {
    let editing: Category?
    @ObservedObject var viewModel: CategoryViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var draft: Category
    @State private var opened: Category
    @State private var errorMessage: String?
    @State private var saveFailed = false
    @State private var isSaving = false
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingDeletion = false
    private var hasChanges: Bool { draft != opened }

    init(editing: Category?, viewModel: CategoryViewModel) {
        self.editing = editing
        self.viewModel = viewModel
        var category = editing ?? Category(id: "cat_\(UUID().uuidString.prefix(8))", name: "", colorHex: EventColorPicker.presets[3],
                                           isDefault: false, icon: CategoryIcon.heart.rawValue)
        // 最初からあるカテゴリの絵を、名前を変えた後も残す（IDがばらばらの古いものは、名前で絵を決めているため）
        if category.icon == nil { category.icon = category.shownIcon?.rawValue }
        _draft = State(initialValue: category)
        _opened = State(initialValue: category)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 10) {
                        CategoryFace(category: draft, isFilled: true, size: 72)
                        TextField("名前", text: $draft.name)
                            .font(.appFont(.headline)).foregroundStyle(Color.appInk).multilineTextAlignment(.center)
                            .padding(.horizontal, 14).frame(minHeight: 48)
                            .background(Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
                            .accessibilityLabel("カテゴリの名前")
                            .onChange(of: draft.name) { _ in errorMessage = nil }
                        if let errorMessage { FormErrorText(message: errorMessage) }
                    }
                    .settingCard()
                    icons.settingCard()
                    EventColorPicker(colorHex: $draft.colorHex).settingCard()
                    if let editing { deletion(editing) }
                }
                .padding(16)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(editing == nil ? "新規" : "編集")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                if saveFailed {
                    OperationResultBanner(message: "カテゴリを保存できませんでした", isError: true, retry: { save() })
                        .padding(.horizontal)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if hasChanges { isConfirmingDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                }
            }
            .safeAreaInset(edge: .bottom) { SaveBar(isBusy: isSaving) { save() } }
        }
        .tint(Color.appLeafText)
        .disabled(isSaving)
        .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: hasChanges, isSaving: isSaving) { dismiss() })
    }

    private var icons: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
            ForEach(CategoryIcon.allCases, id: \.self) { icon in
                let isSelected = draft.shownIcon == icon, shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous)
                Button {
                    Haptics.impact(.light)
                    draft.icon = icon.rawValue
                } label: {
                    Image(systemName: icon.symbolName).font(.system(size: 22)).foregroundStyle(isSelected ? Color.appLeafText : .appInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(isSelected ? Color.appLeafFaint : .appPaper, in: shape)
                        .overlay { if isSelected { shape.strokeBorder(Color.appLeaf, lineWidth: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("絵、\(icon.label)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func deletion(_ category: Category) -> some View {
        if let reason = viewModel.deletionReasons[category.id] {
            Text(reason.hasSuffix("使用中") ? "\(reason)のため、削除できません" : reason).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
        } else {
            Button("削除", role: .destructive) { isConfirmingDeletion = true }
                .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                .disabled(viewModel.deletingIDs.contains(category.id))
                .confirmationDialog("「\(category.name)」を削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                    Button("削除", role: .destructive) {
                        viewModel.deleteCategory(category)
                        dismiss()
                    }
                    Button("やめる", role: .cancel) {}
                }
        }
    }

    @MainActor private func save() {
        guard !isSaving else { return }
        errorMessage = viewModel.validateName(draft.name, editing: editing)
        if let errorMessage {
            UIAccessibility.post(notification: .announcement, argument: errorMessage)
            return
        }
        var category = draft
        category.name = draft.name.trimmingCharacters(in: .whitespaces)
        isSaving = true
        saveFailed = false
        Task { @MainActor [category] in
            defer { isSaving = false }
            guard await viewModel.save(category, isNew: editing == nil) else { saveFailed = true; return }
            Haptics.impact()
            dismiss()
        }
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
