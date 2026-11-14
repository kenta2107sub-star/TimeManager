import SwiftUI

struct PrivateEventFormSheet: View {
    @StateObject private var viewModel: PrivateEventFormViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var confirmSave = false

    init(event: PrivateEvent? = nil, occurrence: PrivateEventOccurrence? = nil, initialDate: Date = Date(), service: FirestoreService = .shared) {
        _viewModel = StateObject(wrappedValue: PrivateEventFormViewModel(event: event, occurrence: occurrence, initialDate: initialDate, service: service))
    }

    var body: some View {
        NavigationStack {
            Form {
                if viewModel.isWholeSeriesContext {
                    Section {
                        Text("シリーズ全体の共通設定を編集しています。")
                            .font(.footnote)
                    }
                }
                Section("予定名") {
                    TextField("例：買い物", text: $viewModel.title)
                        .accessibilityIdentifier("private-title")
                    fieldError("title")
                }
                Section("期間") {
                    DatePicker("開始日", selection: Binding(
                        get: { (try? PrivateEventDay(viewModel.date).localDate) ?? Date() },
                        set: { viewModel.date = (try? PrivateEventDay(localDate: $0).raw) ?? viewModel.date }
                    ), displayedComponents: .date)
                    .accessibilityIdentifier("private-date")
                    fieldError("date")
                    DatePicker("終了日", selection: Binding(
                        get: { (try? PrivateEventDay(viewModel.endDate).localDate) ?? Date() },
                        set: { if let day = try? PrivateEventDay(localDate: $0) { viewModel.setEndDate(day.raw) } }
                    ), displayedComponents: .date).accessibilityIdentifier("private-end-date")
                    fieldError("endDate")
                    if let original = viewModel.originalStartDate, viewModel.isSeries {
                        Text("元の回：\(original)／実期間：\(viewModel.dateRangeText)").font(.footnote)
                    }
                }
                Section("繰返し") {
                    Picker("周期", selection: $viewModel.frequency) {
                        ForEach(PrivateEventRule.Frequency.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if viewModel.frequency == .weekly {
                        HStack {
                            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                                Button(["日", "月", "火", "水", "木", "金", "土"][day - 1]) {
                                    if viewModel.repeatWeekdays.contains(day) { viewModel.repeatWeekdays.removeAll { $0 == day } }
                                    else { viewModel.repeatWeekdays.append(day) }
                                }
                                .buttonStyle(.borderless)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(viewModel.repeatWeekdays.contains(day) ? Color.appLeafFaint : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityAddTraits(viewModel.repeatWeekdays.contains(day) ? .isSelected : [])
                            }
                        }
                    }
                    fieldError("repeat")
                    if viewModel.frequency != .once {
                        Picker("繰返し終了", selection: $viewModel.endsOnDate) {
                            Text("終了なし").tag(false); Text("指定日まで").tag(true)
                        }
                        if viewModel.endsOnDate {
                            DatePicker("回の開始日がこの日まで", selection: Binding(
                                get: { (try? PrivateEventDay(viewModel.repeatUntil).localDate) ?? Date() },
                                set: { if let day = try? PrivateEventDay(localDate: $0) { viewModel.repeatUntil = day.raw } }
                            ), displayedComponents: .date)
                        }
                        Text("指定日までの場合、自動生成する回の開始日がこの日まで。最終回の期間末尾や個別に編集した回は上限を越えて保持されます。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("存在しない月31日・年2/29の回は作成せず、末日へ丸めません。")
                            .font(.footnote).foregroundStyle(.secondary)
                        fieldError("repeatUntil")
                    }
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
                        Button(viewModel.isWholeSeriesContext ? "シリーズ全体を削除" : "この予定を削除",
                               role: .destructive) { confirmDelete = true }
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
                        Button("保存") {
                            if viewModel.isSeries && !viewModel.isWholeSeriesContext { confirmSave = true }
                            else { Task { if await viewModel.save() { dismiss() } } }
                        }
                            .accessibilityIdentifier("private-save")
                    }
                }
            }
            .confirmationDialog("保存する範囲（元の回：\(viewModel.originalStartDate ?? viewModel.date)、実期間：\(viewModel.dateRangeText)）", isPresented: $confirmSave, titleVisibility: .visible) {
                ForEach(PrivateEventEditScope.allCases, id: \.self) { scope in
                    Button(scope.label) { Task { if await viewModel.save(scope: scope) { dismiss() } } }
                }
                Button("キャンセル", role: .cancel) {}
            }
            .confirmationDialog(deletePrompt, isPresented: $confirmDelete, titleVisibility: .visible) {
                if viewModel.isWholeSeriesContext {
                    Button("シリーズ全体を削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
                } else if viewModel.isSeries {
                    ForEach(PrivateEventEditScope.allCases, id: \.self) { scope in
                        Button(scope == .all ? "すべて（シリーズ全体）" : scope.label, role: .destructive) { Task { if await viewModel.delete(scope: scope) { dismiss() } } }
                    }
                } else {
                    Button("この予定全体を削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
                }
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

    private var deletePrompt: String {
        if viewModel.isWholeSeriesContext { return "このシリーズ全体を削除しますか？" }
        return "削除する範囲（元の回：\(viewModel.originalStartDate ?? viewModel.date)、実期間：\(viewModel.dateRangeText)）"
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
    var occurrence: PrivateEventOccurrence? = nil
    var date: Date
}
