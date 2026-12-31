import SwiftUI

struct SavedScheduleSnapshot: Identifiable {
    let id = UUID()
    let ownerID: String
    let rows: [SavedScheduleRow]
    let date: Date

    init(ownerID: String, rows: [SavedScheduleRow], date: Date = Date()) {
        self.ownerID = ownerID
        self.rows = rows
        self.date = date
    }
}

@MainActor
struct SaveScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: FirestoreService
    let snapshot: SavedScheduleSnapshot
    var onSuccess: (String) -> Void = { _ in }

    @State private var name = ""
    @State private var request: SavedSchedule?
    @State private var nameError = false
    @State private var saveError: String?
    @State private var isSaving = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Group {
                Section(titled: "いつもの日の名前") {
                    TextField("例：仕事の日", text: $name)
                        .accessibilityLabel("いつもの日の名前")
                        .accessibilityIdentifier("savedScheduleName")
                        .focused($nameFocused)
                        .onChange(of: name) { _ in nameError = false }
                    if nameError { scheduleFormError("名前を入力してください") }
                }
                Section {
                    if snapshot.rows.isEmpty {
                        Text("この日に開始する時間の予定がありません")
                    }
                    ForEach(snapshot.rows.sorted(by: savedScheduleRowOrder)) { row in
                        SavedScheduleRowLabel(row: row)
                    }
                } header: {
                    Text("\(SavedScheduleApplyViewModel.dateLabel(snapshot.date, includeWeekday: true)) · \(snapshot.rows.count)件")
                        .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                }
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper)
            .safeAreaInset(edge: .bottom) {
                SaveBar(isBusy: isSaving, isDisabled: snapshot.rows.isEmpty) { Task { await save() } }
            }
            .navigationTitle("この日の予定を保存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let saveError {
                    OperationResultBanner(message: saveError, isError: true, retry: {
                        Task { await save() }
                    }, dismiss: { self.saveError = nil })
                    .padding(.horizontal).padding(.vertical, 8)
                }
            }
            .disabled(isSaving)
        }
        .modifier(OperationAppearance())
        .interactiveDismissDisabled(isSaving)
    }

    private func save() async {
        guard !isSaving, !snapshot.rows.isEmpty, service.privateEventOwnerID == snapshot.ownerID else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            nameError = true
            nameFocused = true
            return
        }
        let command = request.flatMap { $0.name == trimmed ? $0 : nil }
            ?? SavedSchedule(id: UUID().uuidString, name: trimmed, rows: snapshot.rows)
        request = command
        saveError = nil
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.saveSavedSchedule(command, ownerID: snapshot.ownerID)
            guard service.privateEventOwnerID == snapshot.ownerID else { return }
            dismiss()
            onSuccess("「\(command.name)」を保存しました")
        } catch {
            guard service.privateEventOwnerID == snapshot.ownerID else { return }
            saveError = "いつもの日を保存できませんでした。もう一度お試しください"
        }
    }
}

@MainActor
struct ApplySavedScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var service: FirestoreService
    @ObservedObject var model: SavedScheduleApplyViewModel
    var onSuccess: (String) -> Void = { _ in }

    @State private var discard: Discard?
    @State private var lastAddedRowID: SavedScheduleRow.ID?

    private enum Discard: String, Identifiable {
        case reselect, close

        var id: Self { self }
        var title: String { self == .reselect ? "今回の編集を破棄して選び直しますか？" : "今回の編集を破棄しますか？" }
        var action: String { self == .reselect ? "破棄して選び直す" : "破棄して閉じる" }
    }

    var body: some View {
        NavigationStack {
            List {
                if let confirmation = model.confirmation {
                    Group { reviewSections(confirmation) }.listRowBackground(Color.appCard)
                } else if let source = model.source {
                    Group { draftSections(source) }.listRowBackground(Color.appCard)
                } else {
                    candidates
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper)
            .safeAreaInset(edge: .bottom) { applyBar }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.confirmation == nil ? "キャンセル" : "編集に戻る") {
                        if model.confirmation != nil { model.cancelConfirmation() } else { leaveDraft(.close) }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let error = model.errorMessage {
                    OperationResultBanner(message: error, isError: true, retry: {
                        Task { await model.retry() }
                    }, dismiss: { model.clearError() })
                    .padding(.horizontal).padding(.vertical, 8)
                }
            }
            .disabled(model.isBusy)
            .task(id: model.revision) { await model.loadPreview() }
        }
        .modifier(OperationAppearance())
        .interactiveDismissDisabled(model.isBusy || model.hasDraftChanges || model.editingRow != nil)
        .alert(item: $discard) { action in
            Alert(title: Text(action.title), message: Text("編集した予定と適用条件が破棄されます"),
                  primaryButton: .destructive(Text(action.action)) { discardDraft(action) },
                  secondaryButton: .cancel(Text("編集を続ける")))
        }
        .onChange(of: model.result) { result in
            guard let result else { return }
            dismiss()
            onSuccess(model.resultMessage(result))
        }
    }

    @ViewBuilder
    private var applyBar: some View {
        if let plan = model.confirmation {
            SaveBar(title: "\(model.targetLabel)に適用", busyTitle: "適用を確認中…", isBusy: model.isBusy, isDisabled: !model.canConfirm,
                    isDestructive: !plan.removals.isEmpty) { Task { await model.confirm(plan) } }
        } else if model.source != nil {
            SaveBar(title: "適用内容を確認", busyTitle: "適用を確認中…", isBusy: model.isBusy, isDisabled: !model.canSubmit) {
                Task { await model.submit() }
            }
        }
    }

    private var screenTitle: String {
        if model.confirmation != nil { return "適用内容の確認" }
        return model.source == nil ? "いつもの日を選択" : "いつもの日を適用"
    }

    @ViewBuilder
    private var candidates: some View {
        switch service.savedScheduleLoadState {
        case .loading:
            candidateLoadingCard
        case .failed:
            OperationResultBanner(
                message: "いつもの日を読み込めませんでした。",
                isError: true,
                retry: { service.retrySavedSchedules() }
            )
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        case .loaded:
            if service.savedSchedules.isEmpty {
                Text("いつもの日がありません。ホームやカレンダーから、この日の予定を保存できます")
                    .listRowBackground(Color.appCard)
            } else {
                ForEach(service.savedSchedules, content: candidate)
            }
        }
    }

    private var candidateLoadingCard: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("いつもの日を読み込み中…")
                Group {
                    if reduceMotion {
                        Image(systemName: "hourglass")
                    } else {
                        ProgressView()
                    }
                }
                .accessibilityHidden(true)
            }
            .foregroundStyle(Color.appInkMuted)

            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach([CGFloat(1), 0.65, 0.8], id: \.self) { fraction in
                        Capsule()
                            .fill(Color.appLeafFaint)
                            .frame(width: geometry.size.width * fraction, height: 9)
                    }
                }
            }
            .frame(height: 39)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCard, in: shape)
        .overlay { shape.strokeBorder(Color.appBorder) }
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func candidate(_ source: SavedSchedule) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        let name = Text(source.name).font(.appFont(.headline)).foregroundStyle(Color.appLeafText)
        let count = Text("\(source.rows.count)件").font(.appFont(.caption, weight: .regular)).foregroundStyle(Color.appInkMuted)
        return Button { model.choose(source) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name
                        Spacer(minLength: 8)
                        count
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        count
                    }
                }
                ForEach(source.rows.sorted(by: savedScheduleRowOrder).prefix(2)) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Divider()
                            .overlay(Color.appBorder)
                            .accessibilityHidden(true)
                        SavedScheduleRowLabel(row: row)
                    }
                    .font(.appFont(.subheadline, weight: .regular))
                }
                if source.rows.count > 2 {
                    Text("ほか\(source.rows.count - 2)件").font(.appFont(.caption, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
            }
            .foregroundStyle(Color.appInk)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appCard, in: shape)
            .overlay { shape.strokeBorder(Color.appBorder) }
            .shadow(color: Color.appShadowTint.opacity(0.08), radius: 3, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func draftSections(_ source: SavedSchedule) -> some View {
        Section {
            Text(source.name).font(.appFont(.headline))
            Button("選び直す") { leaveDraft(.reselect) }.buttonStyle(TextButtonStyle())
        }
        targetSection
        Section(titled: "適用方法") {
            modeOption(.keep, detail: "すべて同じ内容の予定は増やしません")
            modeOption(.overlap, detail: "一部でも重なれば、その予定全体が外れます")
            modeOption(.all, detail: "重ならない時間帯も対象です")
        }
        Section(titled: "今回適用する予定") {
            Text("ここでの編集は今回の適用分に反映します")
                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            ForEach(model.rows.sorted(by: savedScheduleRowOrder)) { row in
                if let editing = model.editingRow, editing.id == row.id {
                    rowEditor(editing)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        SavedScheduleRowLabel(row: row)
                        ViewThatFits(in: .horizontal) {
                            HStack { rowActions(row) }
                            VStack(alignment: .leading) { rowActions(row) }
                        }
                        .disabled(model.editingRow != nil)
                        .modifier(OperationAppearance(enabled: row.id == lastAddedRowID))
                        .onDisappear {
                            if lastAddedRowID == row.id { lastAddedRowID = nil }
                        }
                    }
                }
            }
            if let editing = model.editingRow, !model.rows.contains(where: { $0.id == editing.id }) {
                rowEditor(editing)
                    .modifier(OperationAppearance())
            }
            Button { model.beginRowEdit() } label: {
                HStack(spacing: 6) { Image(systemName: "plus").accessibilityHidden(true); Text("予定を追加") }
                    .frame(minHeight: 44)
            }
                .disabled(model.editingRow != nil)
            if model.hasNoWork { scheduleFormError("適用する予定を1件以上追加してください") }
            if model.allRowsElapsed { scheduleFormError(elapsedIssue) }
        }
        if let plan = model.plan { impactSections(plan) }
    }

    private var targetSection: some View {
        Section(titled: "適用先") {
            if model.fixedDate != nil {
                Text("\(model.targetLabel)に適用").font(.appFont(.headline))
            } else {
                Picker("適用先", selection: $model.isWeekly) {
                    Text("指定日").tag(false)
                    Text("毎週").tag(true)
                }
                .pickerStyle(.segmented)
                if model.isRepeating {
                    weekdayFields
                } else {
                    DatePicker("指定日", selection: $model.selectedDate, in: model.today..., displayedComponents: .date)
                }
            }
            if let error = model.dateError { scheduleFormError(error) }
        }
    }

    private var weekdayFields: some View {
        Group {
            Text("対象曜日").font(.appFont(.subheadline, weight: .regular))
            WeekdaySelector(selectedDays: Binding(
                get: { model.weekdays },
                set: { days in Weekday.allCases.filter { days.contains($0) != model.weekdays.contains($0) }.forEach { model.toggleWeekday($0) } }
            ), condition: model.condition)
            WeeklyDayConditionPicker(selection: Binding(get: { model.condition }, set: { model.setCondition($0) }))
            if model.condition == .businessDaysOnly {
                Text("選んだ月曜〜金曜から、日本の祝日・休日（振替休日を含む）を除きます")
                    .font(.appFont(.footnote, weight: .regular))
            }
            if let notice = model.weekendNotice { Text(notice).font(.appFont(.footnote, weight: .regular)) }
            if let error = model.weekdayError { scheduleFormError(error) }
        }
    }

    private func modeLabel(_ mode: SavedScheduleApplyMode) -> String {
        switch mode {
        case .keep: "両方を残す"
        case .overlap: "時間が重なる予定だけ上書き"
        case .all: model.isRepeating ? "対象曜日の繰り返し予定をすべて上書き" : "対象日の時間の予定をすべて上書き"
        }
    }

    private func modeOption(_ mode: SavedScheduleApplyMode, detail: String) -> some View {
        let selected = mode == model.mode
        let shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton)
        return Button { model.mode = mode } label: {
            HStack(alignment: .top) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Color.appLeafText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(modeLabel(mode))
                        .font(.appFont(.body, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color.appInk)
                    Text(detail).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
            }
            .padding(.horizontal, DesignTokens.spacingS)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(selected ? Color.appLeafFaint : Color.clear, in: shape)
            .overlay {
                shape.strokeBorder(selected ? Color.appLeafText : Color.appOutline)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func rowActions(_ row: SavedScheduleRow) -> some View {
        Button("編集") { model.beginRowEdit(row) }
            .buttonStyle(TextButtonStyle())
            .accessibilityLabel("\(row.title)を編集")
        Button("今回の適用から外す", role: .destructive) { model.removeRow(row.id) }
            .buttonStyle(TextButtonStyle(color: .appDestructive))
            .accessibilityLabel("\(row.title)を今回の適用から外す")
    }

    private func rowEditor(_ row: SavedScheduleRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("予定名", text: Binding(
                get: { model.editingRow?.title ?? row.title },
                set: { model.edit(title: $0) }
            ))
            if model.showRowValidation, let error = model.titleError(row) { scheduleFormError(error) }
            DatePicker("開始時刻", selection: timeBinding(row, isStart: true), displayedComponents: .hourAndMinute)
            DatePicker("終了時刻", selection: timeBinding(row, isStart: false), displayedComponents: .hourAndMinute)
            if row.endTime < row.startTime { Text("翌日終了").font(.appFont(.caption, weight: .regular)).foregroundStyle(Color.appInkMuted) }
            if model.showRowValidation, let error = model.timeError(row) { scheduleFormError(error) }
            if model.editingRequiresCategory {
                Picker("カテゴリ", selection: Binding(
                    get: { model.editingRow?.categoryId ?? row.categoryId },
                    set: { model.edit(categoryID: $0) }
                )) {
                    Text("選択してください").tag("")
                    ForEach(service.categories) { category in Text(category.name).tag(category.id) }
                }
                if model.showRowValidation, let error = model.categoryError(row) { scheduleFormError(error) }
            }
            ViewThatFits(in: .horizontal) {
                HStack { editorActions }
                VStack(alignment: .leading) { editorActions }
            }
        }
    }

    @ViewBuilder
    private var editorActions: some View {
        Button("編集を反映") { finishRowEdit() }.buttonStyle(PrimaryButtonStyle())
        Button("戻る") { model.cancelRowEdit() }.buttonStyle(TextButtonStyle(color: .appInkMuted))
    }

    private func finishRowEdit() {
        let editingRowID = model.editingRow?.id
        let previousCount = model.rows.count
        model.finishRowEdit()
        if model.rows.count > previousCount {
            lastAddedRowID = editingRowID
        }
    }

    private func timeBinding(_ row: SavedScheduleRow, isStart: Bool) -> Binding<Date> {
        Binding(
            get: {
                let current = model.editingRow ?? row
                return ScheduleFormViewModel.date(fromHHmm: isStart ? current.startTime : current.endTime)
            },
            set: { date in
                let time = ScheduleFormViewModel.hhmm(from: date)
                if isStart { model.edit(startTime: time) } else { model.edit(endTime: time) }
            }
        )
    }

    @ViewBuilder
    private func impactSections(_ plan: SavedScheduleApplyPlan) -> some View {
        Section(titled: plan.overwriteNeedsHolidayStatus ? "外れる予定 · 判定保留" : "外れる予定 · \(plan.result.removed)件") {
            if plan.overwriteNeedsHolidayStatus {
                scheduleFormError(WeeklyDayCondition.unavailableHolidayMessage + "。上書きを確定できません。適用方法か日付を変更してください")
            } else if plan.removals.isEmpty { Text("外れる予定はありません") }
            ForEach(plan.removals) { removal in
                VStack(alignment: .leading, spacing: 4) {
                    Text(removalLabel(removal))
                        .font(.appFont(.caption, weight: .regular))
                    SavedScheduleRowLabel(title: removal.title, start: removal.startTime, end: removal.endTime)
                }
                .accessibilityElement(children: .combine)
            }
            if plan.hasCarryover { Text("前日から続く予定は残ります").font(.appFont(.footnote, weight: .regular)) }
            if model.isRepeating { Text("単発の予定は残ります").font(.appFont(.footnote, weight: .regular)) }
        }
        if !plan.elapsedRows.isEmpty {
            Section(titled: "今日は開始時刻を過ぎたため追加しない予定") {
                ForEach(plan.elapsedRows.sorted(by: savedScheduleRowOrder)) { row in
                    SavedScheduleRowLabel(row: row)
                }
                if model.isRepeating { Text("次の該当曜日からは、この時刻の予定も追加します").font(.appFont(.footnote, weight: .regular)) }
            }
        }
    }

    @ViewBuilder
    private func reviewSections(_ plan: SavedScheduleApplyPlan) -> some View {
        Section {
            Text("\(model.targetLabel)に適用").font(.appFont(.headline))
            if model.isRepeating && model.condition == .businessDaysOnly { Text(model.condition.label) }
            Text(modeLabel(model.mode))
            if model.confirmationChanged { scheduleFormError("適用対象が変わりました。内訳を再確認してください") }
            if model.allRowsElapsed { scheduleFormError(elapsedIssue) }
            if let error = model.dateError { scheduleFormError(error) }
        }
        Section(titled: "追加する予定 · \(plan.result.added)件") {
            if plan.result.added == 0 { Text("追加はありません") }
            reviewAdditions(plan)
            if plan.result.skippedDuplicates > 0 {
                Text("同じ内容の予定 \(plan.result.skippedDuplicates)件はそのまま残します")
            }
        }
        impactSections(plan)
    }

    private var elapsedIssue: String {
        "今日はすべての開始時刻が過ぎています。予定は変更されません"
    }

    private func removalLabel(_ removal: SavedScheduleRemoval) -> String {
        if !model.isRepeating {
            return SavedScheduleApplyViewModel.dateLabel(model.targetDate, includeWeekday: true)
        }
        if let key = removal.day, let day = try? PrivateEventDay(key) {
            let components = PrivateEventDay.calendar.dateComponents([.year, .month, .day], from: day.value)
            if let date = Calendar(identifier: .gregorian).date(from: components) {
                return "\(SavedScheduleApplyViewModel.dateLabel(date, includeWeekday: true)) など"
            }
        }
        return "\(removal.weekday.shortLabel)曜"
    }

    @ViewBuilder
    private func reviewAdditions(_ plan: SavedScheduleApplyPlan) -> some View {
        let additions = Set(plan.result.scheduleIDs).subtracting(plan.removals.map(\.scheduleID))
        if model.isRepeating {
            let rows = plan.changes.filter { additions.contains($0.id) }.sorted {
                (Weekday.allCases.firstIndex(of: $0.weekday) ?? 0, $0.versions.last?.content.startTime ?? "", $0.id)
                    < (Weekday.allCases.firstIndex(of: $1.weekday) ?? 0, $1.versions.last?.content.startTime ?? "", $1.id)
            }
            ForEach(rows) { entry in
                if let row = entry.versions.last?.content {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(entry.weekday.shortLabel)曜").font(.appFont(.caption, weight: .regular))
                        SavedScheduleRowLabel(row: row)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            let rows = plan.manualChanges.filter { additions.contains($0.id) }
                .sorted { ($0.startTime, $0.endTime, $0.id) < ($1.startTime, $1.endTime, $1.id) }
            ForEach(rows) { row in
                SavedScheduleRowLabel(title: row.title, start: row.startTime, end: row.endTime)
            }
        }
    }

    private func leaveDraft(_ action: Discard) {
        if model.hasDraftChanges || model.editingRow != nil { discard = action } else { discardDraft(action) }
    }

    private func discardDraft(_ action: Discard) {
        switch action {
        case .reselect: model.choose(nil)
        case .close: dismiss()
        }
    }
}

struct WeeklyDayConditionPicker: View {
    @Binding var selection: WeeklyDayCondition

    var body: some View {
        Picker("曜日条件", selection: $selection) {
            ForEach(WeeklyDayCondition.allCases) { condition in
                Text(condition.label).tag(condition)
            }
        }
        .pickerStyle(.segmented)
    }
}

private func savedScheduleRowOrder(_ first: SavedScheduleRow, _ second: SavedScheduleRow) -> Bool {
    (first.startTime, first.endTime, first.id) < (second.startTime, second.endTime, second.id)
}

private struct SavedScheduleRowLabel: View {
    let title: String
    let start: String
    let end: String

    init(title: String, start: String, end: String) {
        self.title = title
        self.start = start
        self.end = end
    }

    init(row: SavedScheduleRow) {
        self.init(title: row.title, start: row.startTime, end: row.endTime)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { time; Text(title) }
            VStack(alignment: .leading) { time; Text(title) }
        }
        .accessibilityElement(children: .combine)
    }

    private var time: some View {
        Text("\(start)–\(end < start ? "翌日" : "")\(end)")
            .monospacedDigit().foregroundStyle(Color.appInkMuted)
    }
}

private func scheduleFormError(_ message: String) -> some View {
    FormErrorText(message: message)
}
