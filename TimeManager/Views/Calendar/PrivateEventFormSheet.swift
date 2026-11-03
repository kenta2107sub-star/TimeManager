import SwiftUI

struct PrivateEventFormSheet: View {
    @StateObject private var viewModel: PrivateEventFormViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(event: PrivateEvent? = nil, initialDate: Date = Date(), service: FirestoreService = .shared) {
        _viewModel = StateObject(wrappedValue: PrivateEventFormViewModel(event: event, initialDate: initialDate, service: service))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("予定名") {
                    TextField("例：買い物", text: $viewModel.title)
                        .accessibilityIdentifier("private-title")
                    fieldError("title")
                }
                Section("期間") {
                    DatePicker("開始日", selection: Binding(
                        get: { Date.mockDateFormatter.date(from: viewModel.date) ?? Date() },
                        set: { viewModel.date = $0.dateKey }
                    ), displayedComponents: .date)
                    .accessibilityIdentifier("private-date")
                    fieldError("date")
                    DatePicker("終了日", selection: Binding(
                        get: { Date.mockDateFormatter.date(from: viewModel.endDate) ?? Date() },
                        set: { viewModel.setEndDate($0.dateKey) }
                    ), displayedComponents: .date).accessibilityIdentifier("private-end-date")
                    fieldError("endDate")
                }
                Section("色") {
                    EventColorPicker(colorHex: $viewModel.colorHex)
                    fieldError("colorHex")
                }
                Section("メモ（任意）") {
                    TextField("メモ", text: $viewModel.memo, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("private-memo")
                    fieldError("memo")
                }
                if viewModel.isEditing {
                    Section {
                        Button("この予定を削除", role: .destructive) { confirmDelete = true }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .disabled(viewModel.isSaving)
            .navigationTitle(viewModel.isEditing ? "プライベートの予定を編集" : "プライベートの予定を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }.disabled(viewModel.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isSaving { ProgressView("保存中") }
                    else {
                        Button("保存") { Task { if await viewModel.save() { dismiss() } } }
                            .accessibilityIdentifier("private-save")
                    }
                }
            }
            .confirmationDialog("この予定全体（\(viewModel.dateRangeText)）を削除しますか？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
                Button("キャンセル", role: .cancel) {}
            }
            .alert("プライベートの予定", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.clearError() } }
            )) {
                Button("OK") { viewModel.clearError() }
            } message: { Text(viewModel.errorMessage ?? "") }
        }
        .interactiveDismissDisabled(viewModel.isSaving)
        .tint(Color.appLeafText)
    }

    @ViewBuilder private func fieldError(_ key: String) -> some View {
        if let error = viewModel.validationErrors[key] {
            Text(error).font(.caption).foregroundStyle(Color.appSeal)
        }
    }
}

/// Includes the initial date so new/edit sheets share one presentation route.
struct PrivateEventEditor: Identifiable {
    let id = UUID()
    var event: PrivateEvent?
    var date: Date
}
