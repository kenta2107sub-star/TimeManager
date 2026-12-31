import SwiftUI
import UIKit

struct PrivateEventFormSheet: View {
    @StateObject private var viewModel: PrivateEventFormViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var confirmSave = false

    init(event: PrivateEvent? = nil, occurrence: PrivateEventOccurrence? = nil, initialDate: Date = Date(), service: FirestoreService = .shared) {
        _viewModel = StateObject(wrappedValue: PrivateEventFormViewModel(event: event, occurrence: occurrence, initialDate: initialDate, service: service))
    }

    @State private var isConfirmingDiscard = false
    @State private var openedInput: [String]?
    private var hasChanges: Bool { openedInput.map { $0 != viewModel.input } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                if viewModel.isWholeSeriesContext {
                    Section {
                        Text("シリーズ全体の共通設定を編集しています。")
                            .font(.appFont(.footnote, weight: .regular))
                    }
                }
                Section(titled: "予定名") {
                    TextField("例：買い物", text: $viewModel.title)
                        .accessibilityIdentifier("private-title")
                    fieldError("title")
                }
                Section(titled: "期間") {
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
                        Text("元の回：\(original)／実期間：\(viewModel.dateRangeText)").font(.appFont(.footnote, weight: .regular))
                    }
                }
                Section(titled: "繰り返し") {
                    Picker("周期", selection: $viewModel.frequency) {
                        ForEach(PrivateEventRule.Frequency.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if viewModel.frequency == .weekly {
                        WeekdaySelector(selectedDays: weekdays, condition: viewModel.weekdayCondition)
                            .buttonStyle(.borderless)
                        Picker("曜日条件", selection: Binding(
                            get: { viewModel.weekdayCondition }, set: { viewModel.setWeekdayCondition($0) }
                        )) {
                            ForEach(WeeklyDayCondition.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("private-weekday-condition")
                        if viewModel.weekdayCondition == .businessDaysOnly {
                            Text(WeeklyDayCondition.businessDaysDescription).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        }
                        if let notice = viewModel.weekdayConditionNotice {
                            Text(notice).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        }
                        if let error = viewModel.businessDaysError {
                            FormErrorText(message: error)
                        }
                    }
                    if viewModel.businessDaysError == nil { fieldError("repeat") }
                    if viewModel.frequency != .once {
                        Picker("繰り返し終了", selection: $viewModel.endsOnDate) {
                            Text("終了なし").tag(false); Text("指定日まで").tag(true)
                        }
                        if viewModel.endsOnDate {
                            DatePicker("回の開始日がこの日まで", selection: Binding(
                                get: { (try? PrivateEventDay(viewModel.repeatUntil).localDate) ?? Date() },
                                set: { if let day = try? PrivateEventDay(localDate: $0) { viewModel.repeatUntil = day.raw } }
                            ), displayedComponents: .date)
                        }
                        Text("指定日までの場合、自動生成する回の開始日がこの日まで。最終回の期間末尾や個別に編集した回は上限を越えて保持されます。")
                            .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        if viewModel.frequency == .monthly || viewModel.frequency == .yearly {
                            Text("31日や2月29日がない月・年には、その回を作りません。")
                                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        }
                        fieldError("repeatUntil")
                    }
                }
                Section(titled: "色") {
                    EventColorPicker(colorHex: $viewModel.colorHex)
                    fieldError("colorHex")
                }
                Section(titled: "メモ（任意）") {
                    TextField("メモ", text: $viewModel.memo, axis: .vertical)
                        .lineLimit(3...6)
                        .multilineInputText()
                        .accessibilityIdentifier("private-memo")
                    fieldError("memo")
                }
                if viewModel.isEditing {
                    Section {
                        Button(viewModel.isWholeSeriesContext ? "シリーズ全体を削除" : "この予定を削除",
                               role: .destructive) { confirmDelete = true }
                            .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                    }
                }
                }
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .disabled(viewModel.isSaving)
            .safeAreaInset(edge: .bottom) {
                SaveBar(isBusy: viewModel.isSaving, isDisabled: viewModel.businessDaysError != nil, identifier: "private-save") {
                    if viewModel.isSeries && !viewModel.isWholeSeriesContext { confirmSave = true }
                    else { Task { if await viewModel.save() { dismiss() } } }
                }
            }
            .safeAreaInset(edge: .top) {
                if viewModel.canRetryOperation, let message = viewModel.errorMessage {
                    OperationResultBanner(message: message, isError: true, retry: {
                        Task { if await viewModel.retryFailedOperation() { dismiss() } }
                    }, dismiss: { viewModel.clearError() })
                    .padding(12)
                }
            }
            .onChange(of: viewModel.errorMessage) { message in
                if viewModel.canRetryOperation, let message {
                    UIAccessibility.post(notification: .announcement, argument: message)
                }
            }
            .navigationTitle(viewModel.isEditing ? "プライベートの予定を編集" : "プライベートの予定を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { if hasChanges { isConfirmingDiscard = true } else { dismiss() } }
                        .foregroundStyle(Color.appInkMuted)
                        .disabled(viewModel.isSaving)
                }
            }
            .confirmationDialog("保存する範囲（元の回：\(viewModel.originalStartDate ?? viewModel.date)、実期間：\(viewModel.dateRangeText)）", isPresented: $confirmSave, titleVisibility: .visible) {
                ForEach(PrivateEventEditScope.allCases, id: \.self) { scope in
                    Button(scope.label) { Task { if await viewModel.save(scope: scope) { dismiss() } } }
                }
                Button("やめる", role: .cancel) {}
            }
            .confirmationDialog(deletePrompt, isPresented: $confirmDelete, titleVisibility: .visible) {
                if viewModel.isWholeSeriesContext {
                    Button("シリーズ全体を削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
                } else if viewModel.isSeries {
                    ForEach(PrivateEventEditScope.allCases, id: \.self) { scope in
                        Button(scope.label, role: .destructive) { Task { if await viewModel.delete(scope: scope) { dismiss() } } }
                    }
                } else {
                    Button("この予定全体を削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
                }
                Button("やめる", role: .cancel) {}
            }
            .alert("プライベートの予定", isPresented: Binding(
                get: { viewModel.errorMessage != nil && !viewModel.canRetryOperation },
                set: { if !$0 { viewModel.clearError() } }
            )) {
                Button("OK") { viewModel.clearError() }
            } message: { Text(viewModel.errorMessage ?? "") }
        }
        .onAppear { if openedInput == nil { openedInput = viewModel.input } }
        .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: hasChanges, isSaving: viewModel.isSaving) { dismiss() })
        .tint(Color.appLeafText)
    }

    /// 曜日の番号（1=日曜）で持つ値を、共通の曜日の部品へ渡す
    private var weekdays: Binding<Set<Weekday>> {
        Binding(
            get: { Set(viewModel.repeatWeekdays.compactMap(Weekday.init(calendarWeekday:))) },
            set: { days in
                for number in 1...7 {
                    guard let day = Weekday(calendarWeekday: number) else { continue }
                    if days.contains(day) != viewModel.repeatWeekdays.contains(number) { viewModel.toggleWeekday(number) }
                }
            }
        )
    }

    private var deletePrompt: String {
        if viewModel.isWholeSeriesContext { return "このシリーズ全体を削除しますか？" }
        return "削除する範囲（元の回：\(viewModel.originalStartDate ?? viewModel.date)、実期間：\(viewModel.dateRangeText)）"
    }

    @ViewBuilder private func fieldError(_ key: String) -> some View {
        if let error = viewModel.validationErrors[key] {
            FormErrorText(message: error)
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
