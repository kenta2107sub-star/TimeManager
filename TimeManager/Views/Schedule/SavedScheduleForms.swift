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
                    } else {
                        VStack(spacing: 4) {
                            ScheduleBandBar(items: snapshot.rows.map { service.bandItem(for: $0) })
                            DayAxis()
                        }
                        .padding(.vertical, 4)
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
    /// 中身（行）を直す画面を出しているか
    @State private var isEditingRows = false

    private enum Discard: Identifiable {
        case reselect(SavedSchedule), close

        var id: String {
            if case .reselect(let source) = self { return source.id }
            return "close"
        }
        var title: String { id == "close" ? "今回の編集を破棄しますか？" : "今回の編集を破棄して選び直しますか？" }
        var message: String { id == "close" ? "編集した予定と適用条件が破棄されます" : "編集した予定が破棄されます。入れる日と入れ方は残ります" }
        var action: String { id == "close" ? "破棄して閉じる" : "破棄して選び直す" }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let confirmation = model.confirmation {
                    List { Group { reviewSections(confirmation) }.listRowBackground(Color.appCard) }.scrollContentBackground(.hidden)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            candidates
                            if model.source != nil { draftCards }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { applyBar }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.confirmation != nil {
                        Button("編集に戻る") { model.cancelConfirmation() }
                    } else {
                        Button { leaveDraft(.close) } label: { Image(systemName: "xmark") }
                            .foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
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
        .tint(Color.appLeafText)
        .onAppear(perform: chooseFirst)
        .onChange(of: service.savedSchedules.map(\.id)) { _ in chooseFirst() }
        .onChange(of: service.savedScheduleLoadState) { _ in chooseFirst() }
        .sheet(isPresented: $isEditingRows, onDismiss: model.cancelRowEdit) { rowsSheet }
        .modifier(OperationAppearance())
        .interactiveDismissDisabled(model.isBusy || model.hasDraftChanges || model.editingRow != nil)
        .alert(item: $discard) { action in
            Alert(title: Text(action.title), message: Text(action.message),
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
        model.confirmation == nil ? "いつもの日" : "適用内容の確認"
    }

    /// 最初の1つを選んだ形から始める。選び直しは、一覧を押すだけでできる
    private func chooseFirst() {
        guard model.source == nil, service.savedScheduleLoadState == .loaded, let first = service.savedSchedules.first else { return }
        model.choose(first)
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
        case .loaded:
            if service.savedSchedules.isEmpty {
                Text("いつもの日がありません。ホームやカレンダーから、この日の予定を保存できます")
                    .font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk).frame(maxWidth: .infinity, alignment: .leading).settingCard()
            } else {
                ForEach(service.savedSchedules, content: candidate)
                DayAxis().padding(.horizontal, 12)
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
    }

    /// 保存した1日を、色の帯で見せる。文字を読まなくても見分けられるように
    private func candidate(_ source: SavedSchedule) -> some View {
        let isSelected = model.source?.id == source.id
        return Button {
            guard !isSelected else { return }
            Haptics.impact(.light)
            // 直した行があるときだけ、捨ててよいかを確かめる
            if model.hasEditedRows { discard = .reselect(source) } else { model.replaceSource(source) }
        } label: {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text(source.name).font(.appFont(.headline)).foregroundStyle(Color.appInk).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text("\(source.rows.count)件").font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInkMuted)
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.appLeafText).accessibilityHidden(true) }
                }
                ScheduleBandBar(items: source.rows.map { service.bandItem(for: $0) })
            }
            .settingCard()
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous).strokeBorder(Color.appLeaf, lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var draftCards: some View {
        targetCard.settingCard()
        comparisonCard.settingCard()
        VStack(alignment: .leading, spacing: 8) {
            OptionHeading(systemName: "square.stack", title: "今ある予定は")
            modeOption(.keep, detail: "すべて同じ内容の予定は増やしません")
            modeOption(.overlap, detail: "一部でも重なれば、その予定全体が外れます")
            modeOption(.all, detail: "重ならない時間帯も対象です")
        }
        .settingCard()
    }

    // MARK: - 入れる前と後

    private var comparisonCard: some View {
        let before = model.schedulesBefore
        return VStack(alignment: .leading, spacing: 8) {
            Text(model.isRepeating ? "今（\(SavedScheduleApplyViewModel.dateLabel(model.sampleDate, includeWeekday: true))の例）" : "今")
                .font(.appFont(.subheadline)).foregroundStyle(Color.appInkMuted)
            ScheduleBandBar(items: before.map(service.bandItem))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { afterTitle; Spacer(minLength: 8); editRowsButton }
                VStack(alignment: .leading, spacing: 0) { afterTitle; editRowsButton }
            }
            if let after = model.schedulesAfter {
                ScheduleBandBar(items: after.map(service.bandItem))
                DayAxis()
            } else {
                // 計算の途中も、計算できないときも同じ高さにして、下の欄が動かないようにする
                Text("入れた後の1日は、まだ出せません").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous))
                DayAxis()
            }
            if model.hasNoWork { scheduleFormError("適用する予定を1件以上追加してください") }
            if model.allRowsElapsed { scheduleFormError(elapsedIssue) }
            if let plan = model.plan { impact(plan, hasPlans: !before.isEmpty) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var afterTitle: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.appLeafText).accessibilityHidden(true)
            Text("入れた後").font(.appFont(.subheadline)).foregroundStyle(Color.appInk)
        }
    }

    private var editRowsButton: some View {
        Button { isEditingRows = true } label: {
            HStack(spacing: 6) { Image(systemName: "pencil").accessibilityHidden(true); Text("中身を直す") }
        }
        .buttonStyle(TextButtonStyle())
    }

    /// 外れる予定の件数。1件ずつの内容は、確認の画面で見せる
    @ViewBuilder
    private func impact(_ plan: SavedScheduleApplyPlan, hasPlans: Bool) -> some View {
        if plan.overwriteNeedsHolidayStatus {
            scheduleFormError(WeeklyDayCondition.unavailableHolidayMessage + "。上書きを確定できません。適用方法か日付を変更してください")
        } else if plan.result.removed > 0 {
            scheduleFormError("今ある予定が\(plan.result.removed)件外れます")
        } else if hasPlans {
            caption("今ある予定は外れません")
        }
        if !plan.elapsedRows.isEmpty, !model.allRowsElapsed { caption("開始時刻を過ぎた\(plan.elapsedRows.count)件は、今日は追加しません") }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 中身を直す

    private var rowsSheet: some View {
        NavigationStack {
            List { rowsSection.listRowBackground(Color.appCard) }
                .scrollContentBackground(.hidden)
                .background(Color.appPaper.ignoresSafeArea())
                .navigationTitle(model.source?.name ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) { SaveBar(title: "完了", isDisabled: model.editingRow != nil) { isEditingRows = false } }
        }
        .tint(Color.appLeafText)
        .interactiveDismissDisabled(model.editingRow != nil)
    }

    private var rowsSection: some View {
        Section {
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
        }
    }

    // MARK: - 入れる日

    /// 曜日を押すと毎週、押さなければ、カレンダーで選んだ1日だけ
    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.fixedDate != nil {
                Text("\(model.targetLabel)に適用").font(.appFont(.headline)).foregroundStyle(Color.appInk)
            } else {
                WeekdaySelector(selectedDays: Binding(get: { model.weekdays }, set: { model.selectDays($0) }))
                if model.isRepeating {
                    if model.canRestOnHolidays {
                        let isOn = model.condition == .businessDaysOnly
                        HolidayRestButton(isOn: isOn) { model.setCondition(isOn ? .includeHolidays : .businessDaysOnly) }
                    }
                    Text("\(model.targetLabel)に入れます").font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
                } else {
                    DatePicker("入れる日", selection: $model.selectedDate, in: model.today..., displayedComponents: .date)
                        .datePickerStyle(.graphical).tint(Color.appLeaf)
                    caption("曜日を押すと、毎週その曜日に入れます")
                }
            }
            if let error = model.dateError { scheduleFormError(error) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        case .reselect(let source): model.replaceSource(source)
        case .close: dismiss()
        }
    }
}

private extension FirestoreService {
    /// 帯の色は、いまのカテゴリの色にする。消えたカテゴリは、時間軸と同じ灰色
    func bandItem(id: String, title: String, start: String, end: String, categoryID: String) -> ScheduleBandBar.Item {
        ScheduleBandBar.Item(id: id, title: title, start: start, end: end,
                             colorHex: categories.first { $0.id == categoryID }?.colorHex ?? ScheduleTimelineView.fallbackHex)
    }

    func bandItem(for row: SavedScheduleRow) -> ScheduleBandBar.Item {
        bandItem(id: row.id, title: row.title, start: row.startTime, end: row.endTime, categoryID: row.categoryId)
    }

    func bandItem(_ schedule: Schedule) -> ScheduleBandBar.Item {
        bandItem(id: schedule.id, title: schedule.title, start: schedule.startTime, end: schedule.endTime, categoryID: schedule.categoryId)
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
