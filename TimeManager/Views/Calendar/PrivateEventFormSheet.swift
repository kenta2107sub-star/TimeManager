import SwiftUI
import UIKit

/// プライベートの予定の追加・編集（FR-26。基本設計12-1「プライベート」）。
/// カレンダーの日を1回押すと1日、続けて後の日を押すと、そこまでの何日間かになる
struct PrivateEventFormSheet: View {
    @StateObject private var viewModel: PrivateEventFormViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var confirmSave = false
    @State private var isChoosingLimit = false
    /// メモの欄を開いたか。書いてあるときは、いつも出す
    @State private var isMemoOpen = false
    @FocusState private var isMemoFocused: Bool
    @ScaledMetric(relativeTo: .footnote) private var repeatWidth: CGFloat = 58

    init(event: PrivateEvent? = nil, occurrence: PrivateEventOccurrence? = nil, initialDate: Date = Date(), startsRepeating: Bool = false, service: FirestoreService = .shared) {
        _viewModel = StateObject(wrappedValue: PrivateEventFormViewModel(event: event, occurrence: occurrence, initialDate: initialDate,
                                                                         startsRepeating: startsRepeating, service: service))
    }

    @State private var isConfirmingDiscard = false
    @State private var openedInput: [String]?
    private var hasChanges: Bool { openedInput.map { $0 != viewModel.input } ?? false }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if viewModel.isWholeSeriesContext { note("くり返しの、全部の回を直しています。1回だけ直すときは、カレンダーでその日を開いてください。") }
                    nameCard
                    dateCard
                    repeatCard
                    memoCard
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .disabled(viewModel.isSaving)
            .background(Color.appPaper.ignoresSafeArea())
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
                if viewModel.canRetryOperation, let message { announce(message) }
            }
            // 直す欄が画面の外にあっても、理由が分かるようにする
            .onChange(of: viewModel.validationErrors) { errors in
                if let first = ["title", "date", "endDate", "repeat", "repeatUntil", "colorHex", "memo"].lazy.compactMap({ errors[$0] }).first { announce(first) }
            }
            .navigationTitle(viewModel.isEditing ? "プライベートを編集" : "プライベート")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if hasChanges { isConfirmingDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                        .disabled(viewModel.isSaving)
                }
                if viewModel.isEditing {
                    ToolbarItem(placement: .primaryAction) {
                        Button { confirmDelete = true } label: { Image(systemName: "trash") }
                            .foregroundStyle(Color.appDestructive)
                            .accessibilityLabel(viewModel.isWholeSeriesContext ? "全部の回を削除" : "この予定を削除")
                            .disabled(viewModel.isSaving)
                    }
                }
            }
            .confirmationDialog("どの回を変えますか？", isPresented: $confirmSave, titleVisibility: .visible) {
                ForEach(PrivateEventEditScope.allCases, id: \.self) { scope in
                    Button(scope.label) { Task { if await viewModel.save(scope: scope) { dismiss() } } }
                }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("元の回は\(viewModel.originalStartDate ?? viewModel.date)、いまの日にちは\(viewModel.dateRangeText)です。")
            }
            .confirmationDialog(deletePrompt, isPresented: $confirmDelete, titleVisibility: .visible) {
                if viewModel.isWholeSeriesContext {
                    Button("全部の回を削除", role: .destructive) { Task { if await viewModel.delete() { dismiss() } } }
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
        .sheet(isPresented: $isChoosingLimit) { limitSheet }
        .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: hasChanges, isSaving: viewModel.isSaving) { dismiss() })
        .tint(Color.appLeafText)
    }

    private func announce(_ message: String) { UIAccessibility.post(notification: .announcement, argument: message) }

    // MARK: - 名前と色

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("予定名", text: $viewModel.title)
                .font(.appFont(.headline)).foregroundStyle(Color.appInk)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
                .accessibilityIdentifier("private-title")
            fieldError("title")
            EventColorPicker(colorHex: $viewModel.colorHex)
            fieldError("colorHex")
        }
        .settingCard()
    }

    // MARK: - 日にち

    private var dateCard: some View {
        VStack(spacing: 8) {
            DayRangeCalendar(range: viewModel.range, colorHex: viewModel.colorHex, onPick: viewModel.pick)
                .accessibilityIdentifier("private-date")
            if let range = viewModel.range {
                Text(range.text(thisYear: Calendar(identifier: .gregorian).component(.year, from: Date())))
                    .font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInk).multilineTextAlignment(.center)
            }
            if viewModel.range?.dayCount == 1 { note("何日間かの予定は、始まりの日と終わりの日を続けて押します") }
            if let original = viewModel.originalStartDate, viewModel.isSeries { note("元の回：\(original)") }
            fieldError("date")
            fieldError("endDate")
        }
        .settingCard()
    }

    // MARK: - くり返し

    private var repeatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: repeatWidth), spacing: 6)], spacing: 6) {
                ForEach(PrivateEventRule.Frequency.allCases, id: \.self) { frequencyButton($0) }
            }
            if viewModel.frequency == .weekly {
                WeekdaySelector(selectedDays: Binding(
                    get: { viewModel.selectedWeekdays },
                    set: { days in days.symmetricDifference(viewModel.selectedWeekdays).forEach(viewModel.tapWeekday) }
                ))
                if viewModel.canRestOnHolidays || viewModel.weekdayCondition == .businessDaysOnly {
                    let isOn = viewModel.weekdayCondition == .businessDaysOnly
                    HolidayRestButton(isOn: isOn) { viewModel.setWeekdayCondition(isOn ? .includeHolidays : .businessDaysOnly) }
                        .accessibilityIdentifier("private-weekday-condition")
                }
                if let notice = viewModel.weekdayConditionNotice { note(notice) }
                if let error = viewModel.businessDaysError { FormErrorText(message: error) }
            }
            if viewModel.businessDaysError == nil { fieldError("repeat") }
            if viewModel.frequency != .once {
                ChipGrid(options: [(false, "期限なし"), (true, limitText)], isSelected: { viewModel.endsOnDate == $0 }) { hasLimit in
                    if hasLimit {
                        viewModel.turnOnRepeatLimit()
                        isChoosingLimit = true
                    } else {
                        viewModel.endsOnDate = false
                    }
                }
                if viewModel.frequency == .monthly || viewModel.frequency == .yearly { note("31日や2月29日がない月・年には、その回を作りません。") }
                fieldError("repeatUntil")
            }
        }
        .settingCard()
    }

    private func frequencyButton(_ frequency: PrivateEventRule.Frequency) -> some View {
        let isSelected = viewModel.frequency == frequency, shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous)
        let look: (symbol: String, title: String)
        switch frequency {
        case .once: look = ("1.circle", "1回")
        case .daily: look = ("sun.max", "毎日")
        case .weekly: look = ("repeat", "毎週")
        case .monthly: look = ("calendar", "毎月")
        case .yearly: look = ("gift", "毎年")
        }
        return Button {
            Haptics.impact(.light)
            viewModel.frequency = frequency
        } label: {
            VStack(spacing: 4) {
                Image(systemName: look.symbol).font(.system(size: 20)).frame(height: 24).accessibilityHidden(true)
                Text(look.title).font(.appFont(.footnote)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isSelected ? Color.appButtonText : .appInk)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(isSelected ? Color.appButton : .appPaper, in: shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(frequency.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var limitText: String {
        guard viewModel.endsOnDate, let day = try? PrivateEventDay(viewModel.repeatUntil) else { return "期限を設定" }
        return "\(day.parts[0])/\(day.parts[1])/\(day.parts[2])まで"
    }

    private var limitSheet: some View {
        OptionSheet(title: "くり返しの期限", detents: [.large]) {
            DatePicker("期限", selection: Binding(
                get: { (try? PrivateEventDay(viewModel.repeatUntil).localDate) ?? Date() },
                set: { if let day = try? PrivateEventDay(localDate: $0) { viewModel.repeatUntil = day.raw } }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical).tint(Color.appLeaf).settingCard()
            note("この日までに始まる回を作ります。何日も続く回は、この日を越えて終わることがあります。1回だけ直した回は、この日より後でも残ります。")
        }
    }

    // MARK: - メモ

    @ViewBuilder
    private var memoCard: some View {
        if isMemoOpen || !viewModel.memo.isEmpty || viewModel.validationErrors["memo"] != nil {
            VStack(alignment: .leading, spacing: 8) {
                TextField("メモ", text: $viewModel.memo, axis: .vertical)
                    .lineLimit(3...6)
                    .multilineInputText()
                    .focused($isMemoFocused)
                    .accessibilityIdentifier("private-memo")
                fieldError("memo")
            }
            .settingCard()
            .onAppear {
                // 押して開いたときは、欄が出てから入力を始める。出る前に頼むと、iOS 16でキーボードが出ないことがある
                if isMemoOpen { isMemoFocused = true }
                // 書いてあるメモを全部消しても、入力中の欄は閉じない
                isMemoOpen = true
            }
        } else {
            Button { isMemoOpen = true } label: {
                HStack(spacing: 8) { Image(systemName: "note.text").accessibilityHidden(true); Text("メモ") }
                    .font(.appFont(.body)).foregroundStyle(Color.appLeafText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay {
                        RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous)
                            .strokeBorder(Color.appOutline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("押すと、メモを書けます")
        }
    }

    private var deletePrompt: String {
        if viewModel.isWholeSeriesContext { return "過去も含めて、全部の回を削除しますか？" }
        guard viewModel.isSeries else { return "この予定を削除しますか？（\(viewModel.dateRangeText)）" }
        return "どの回を削除しますか？（元の回：\(viewModel.originalStartDate ?? viewModel.date)）"
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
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
