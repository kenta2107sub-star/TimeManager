import SwiftUI

// 「いつもの日」（FR-27・基本設計14-4）。よくある1日を作っておき、まとめて予定に入れる

/// 作ってある「いつもの日」の一覧。`fixedDate`があるときは、選ぶとその日に入れる画面へ進む
struct SavedDaysView: View {
    @ObservedObject var service: FirestoreService
    let ownerID: String
    var fixedDate: Date?
    /// 入れ終わった後に呼ぶ
    var onApplied: () -> Void = {}

    @State private var isNaming = false
    @State private var newDay: SavedDayViewModel?
    /// 名前を決める画面が閉じ終わってから、中身の画面へ進む
    @State private var isShowingNewDay = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(fixedDate.map { "\(SavedScheduleApplyViewModel.dateLabel($0, includeWeekday: true))に入れる日を選んでください" }
                     ?? "よくある1日を作っておくと、まとめて予定に入れられます。")
                    .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
                list
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("いつもの日")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isNaming, onDismiss: { isShowingNewDay = newDay != nil }) {
            SavedDayNameSheet(title: "いつもの日を作る", name: "") { name in
                newDay = .new(name: name, service: service, ownerID: ownerID)
                return nil
            }
        }
        .navigationDestination(isPresented: $isShowingNewDay) {
            if let newDay { SavedDayView(viewModel: newDay).id(newDay.day.id) }
        }
    }

    @ViewBuilder
    private var list: some View {
        switch service.savedScheduleLoadState {
        case .loading:
            HStack(spacing: 10) { ProgressView(); Text("読み込み中…").font(.appFont(.subheadline)).foregroundStyle(Color.appInkMuted) }
                .frame(maxWidth: .infinity, minHeight: 88)
        case .failed:
            OperationResultBanner(message: "いつもの日を読み込めませんでした。", isError: true, retry: { service.retrySavedSchedules() })
        case .loaded:
            ForEach(service.savedSchedules) { day in
                NavigationLink {
                    if let fixedDate {
                        PutSavedDayView(model: SavedScheduleApplyViewModel(service: service, ownerID: ownerID, fixedDate: fixedDate), day: day, onApplied: onApplied)
                    } else {
                        SavedDayView(viewModel: SavedDayViewModel(service: service, ownerID: ownerID, day: day))
                    }
                } label: { card(day) }
                .buttonStyle(.plain)
            }
            if service.savedSchedules.isEmpty {
                Text(fixedDate == nil ? "まだありません" : "まだありません。「設定」の「いつもの日」で作るか、カレンダーの「この日を、いつもの日にする」で作れます")
                    .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 66)
            }
            if fixedDate == nil {
                DashedAddButton(title: "いつもの日を作る") {
                    newDay = nil
                    isNaming = true
                }
            }
        }
    }

    /// 名前と件数と、先頭の4件
    private func card(_ day: SavedSchedule) -> some View {
        let rows = DayTableRow.sorted(day.rows.map { DayTableRow($0) }), promises = rows.filter(\.isPromise).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.name).font(.appFont(.headline)).foregroundStyle(Color.appInk).multilineTextAlignment(.leading)
                    Text("予定 \(rows.count)件・約束 \(promises)件").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
            }
            ForEach(rows.prefix(4)) { row in
                HStack(spacing: 8) {
                    Text(ClockText.short(row.start)).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                    Circle().fill(Color(hex: service.colorHex(of: row.categoryID))).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text(row.title).lineLimit(1)
                }
                .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInk)
            }
            if rows.count > 4 { Text("ほか\(rows.count - 4)件").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension FirestoreService {
    /// いまのカテゴリの色。消えたカテゴリは、時間軸と同じ灰色
    func colorHex(of categoryID: String) -> String {
        categories.first { $0.id == categoryID }?.colorHex ?? ScheduleTimelineView.fallbackHex
    }
}

/// 点線の枠の「＋」
struct DashedAddButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 8) { Image(systemName: "plus").accessibilityHidden(true); Text(title) }
                .font(.appFont(.body)).foregroundStyle(Color.appLeafText)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous)
                        .strokeBorder(Color.appOutline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 1日の表

/// 時刻と名前が読める1日の表。空いている時間も言葉で出す
struct DayTable: View {
    let rows: [DayTableRow]
    let colorHex: (String) -> String
    var showsGaps = false
    /// 押すと直せるときだけ渡す
    var onTap: ((DayTableRow) -> Void)?
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 46
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let gaps = showsGaps ? DayTableRow.gaps(rows) : [:]
        // 空き時間を書いた所には、線を引かない
        let lined = Set(zip(rows, rows.dropFirst()).filter { gaps[$0.0.id] == nil }.map(\.1.id))
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if lined.contains(row.id) { Divider() }
                if let onTap {
                    Button { onTap(row) } label: { line(row) }.buttonStyle(.plain).accessibilityHint("押すと直せます")
                } else {
                    line(row)
                }
                if let gap = gaps[row.id] { gapLine(gap) }
            }
        }
    }

    private func line(_ row: DayTableRow) -> some View {
        let isOut = row.mark == .removed
        // 大きい文字では、時刻と札を上の段に置き、名前の幅を残す
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let time = Text(ClockText.short(row.start)).font(.appFont(.subheadline).monospacedDigit()).strikethrough(isOut).lineLimit(1)
        return HStack(spacing: 10) {
            if !isLarge { time.minimumScaleFactor(0.7).frame(width: timeWidth, alignment: .trailing) }
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: colorHex(row.categoryID))).frame(width: 8).padding(.vertical, 7)
            VStack(alignment: .leading, spacing: 1) {
                if isLarge { HStack(spacing: 10) { time; mark(row) } }
                HStack(spacing: 5) {
                    if row.isPromise { Image(systemName: AppSymbol.promise).font(.system(size: 12, weight: .semibold)).accessibilityLabel("約束") }
                    Text(row.title).font(.appFont(.subheadline)).strikethrough(isOut).multilineTextAlignment(.leading)
                }
                Text(row.detail).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            }
            Spacer(minLength: 4)
            if !isLarge { mark(row) }
        }
        .foregroundStyle(isOut ? Color.appInkMuted : Color.appInk)
        .frame(minHeight: 54)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func mark(_ row: DayTableRow) -> some View {
        if let mark = row.mark {
            LockBadge(text: mark == .added ? "入る" : mark == .removed ? "外れる" : "そのまま",
                      color: mark == .added ? .appLeafText : mark == .removed ? .appDuskText : .appInkMuted)
        } else if onTap != nil {
            Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
        }
    }

    private func gapLine(_ minutes: Int) -> some View {
        HStack(spacing: 10) {
            if !dynamicTypeSize.isAccessibilitySize { Color.clear.frame(width: timeWidth, height: 1) }
            VStack(spacing: 4) { ForEach(0..<4, id: \.self) { _ in Circle().fill(Color.appOutline).frame(width: 3, height: 3) } }.frame(width: 8)
            Text("空き \(ClockText.length(minutes))").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 34)
    }
}

// MARK: - 1つの「いつもの日」

/// 中身を見て直す画面。1つ直すたびに保存する
struct SavedDayView: View {
    @StateObject private var viewModel: SavedDayViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EditedRow?
    @State private var isNaming = false
    @State private var isConfirmingDelete = false

    private struct EditedRow: Identifiable {
        let draft: SavedRowDraft
        var id: String { draft.row.id }
    }

    init(viewModel: @autoclosure @escaping () -> SavedDayViewModel) { _viewModel = StateObject(wrappedValue: viewModel()) }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let error = viewModel.errorMessage {
                    OperationResultBanner(message: error, isError: true, dismiss: viewModel.clearError)
                }
                if viewModel.deletion == .elsewhere {
                    Text("この「いつもの日」は、ほかの端末で削除されました。もう入れた予定は残っています。").font(.appFont(.subheadline)).foregroundStyle(Color.appDuskText)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 66).settingCard()
                } else {
                    content
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .disabled(viewModel.isBusy)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle(viewModel.day.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isNaming = true } label: { Image(systemName: "pencil") }.tint(Color.appLeafText).accessibilityLabel("名前を変える")
                    .disabled(viewModel.isBusy || viewModel.deletion != nil)
            }
        }
        .sheet(item: $editing) { edited in
            SavedRowSheet(viewModel: viewModel, draft: edited.draft)
        }
        .sheet(isPresented: $isNaming) {
            SavedDayNameSheet(title: "名前を変える", name: viewModel.day.name) { name in
                await viewModel.rename(name) ? nil : viewModel.errorMessage ?? "名前を変えられませんでした"
            }
        }
        .confirmationDialog("「\(viewModel.day.name)」を削除しますか？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                Task { if await viewModel.delete() { OperationBanner.success("削除しました。もう入れた予定は残っています") } }
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("もう入れた予定は消えません。")
        }
        .onChange(of: viewModel.deletion) { if $0 == .here { dismiss() } }
    }

    @ViewBuilder
    private var content: some View {
        let service = viewModel.service
        if viewModel.day.rows.isEmpty {
            Text("まだ予定がありません。1件足すと保存されます").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                .frame(maxWidth: .infinity, minHeight: 66).settingCard()
        } else {
            DayTable(rows: DayTableRow.sorted(viewModel.day.rows.map { DayTableRow($0) }), colorHex: service.colorHex, showsGaps: true) { tapped in
                if let row = viewModel.day.rows.first(where: { $0.id == tapped.id }) { editing = EditedRow(draft: SavedRowDraft(row)) }
            }
            .settingCard()
        }
        DashedAddButton(title: "予定を足す") { editing = EditedRow(draft: SavedRowDraft(after: viewModel.day.rows)) }
        if viewModel.isSaved {
            NavigationLink {
                PutSavedDayView(model: SavedScheduleApplyViewModel(service: service, ownerID: viewModel.ownerID), day: viewModel.day)
            } label: { Text("この1日を予定に入れる") }
                .buttonStyle(PrimaryButtonStyle()).padding(.top, 8)
            Button("このいつもの日を削除", role: .destructive) { isConfirmingDelete = true }
                .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
        }
    }
}

/// 「いつもの日」の名前を決める画面
struct SavedDayNameSheet: View {
    let title: String
    @State var name: String
    /// 保存できなければ、その理由を返す
    let onSave: (String) async -> String?
    @State private var error: String?
    @State private var isBusy = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                TextField("例：仕事の日", text: $name).font(.appFont(.body)).focused($isFocused).submitLabel(.done).onSubmit(save)
                    .frame(minHeight: 44).settingCard().accessibilityLabel("いつもの日の名前")
                if let error { FormErrorText(message: error) }
                Spacer(minLength: 0)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { SaveBar(isBusy: isBusy, action: save) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる").disabled(isBusy)
                }
            }
        }
        .presentationDetents([.height(260), .large])
        .interactiveDismissDisabled(isBusy)
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !isBusy else { return }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return error = "名前を入れてください。例：仕事の日" }
        isBusy = true
        Task {
            error = await onSave(name)
            isBusy = false
            if error == nil { dismiss() }
        }
    }
}

/// 予定1件を足す、直す画面
private struct SavedRowSheet: View {
    @ObservedObject var viewModel: SavedDayViewModel
    @State private var draft: SavedRowDraft
    private let opened: SavedRowDraft
    @State private var showsErrors = false
    @State private var isConfirmingDiscard = false
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .footnote) private var nameWidth: CGFloat = 96

    init(viewModel: SavedDayViewModel, draft: SavedRowDraft) {
        self.viewModel = viewModel
        opened = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        let categories = viewModel.service.categories
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = viewModel.errorMessage { FormErrorText(message: error) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) { ForEach(categories) { choice($0, from: categories) } }.padding(.vertical, 2)
                    }
                    .settingCard()
                    if showsErrors, let error = draft.categoryError { FormErrorText(message: error) }
                    TextField("例：読書", text: $draft.title).font(.appFont(.body)).frame(minHeight: 44).settingCard().accessibilityLabel("予定の名前")
                    if showsErrors, let error = draft.titleError { FormErrorText(message: error) }
                    OptionHeading(systemName: "clock", title: "始まり")
                    StepperCard(label: "始まり", step: "15分", value: ClockText.short(draft.start), isClock: true) {
                        draft.start = ClockText.hhmm(ClockText.minutes(draft.start) + $0 * 15)
                    } center: {
                        DatePicker("始まり", selection: Binding(get: { ScheduleFormViewModel.date(fromHHmm: draft.start) }, set: { draft.start = ScheduleFormViewModel.hhmm(from: $0) }),
                                   displayedComponents: .hourAndMinute).labelsHidden().tint(Color.appLeafText)
                    }
                    OptionHeading(systemName: "hourglass.bottomhalf.filled", title: "長さ")
                    StepperCard(label: "長さ", step: "15分", value: ClockText.length(draft.length), canDecrease: draft.length > SavedRowDraft.lengths.lowerBound,
                                canIncrease: draft.length < SavedRowDraft.lengths.upperBound) {
                        draft.length = min(max(SavedRowDraft.lengths.lowerBound, draft.length + $0 * 15), SavedRowDraft.lengths.upperBound)
                    }
                    Toggle(isOn: $draft.isPromise) {
                        HStack(spacing: 10) {
                            Image(systemName: AppSymbol.promise).font(.system(size: 18)).foregroundStyle(Color.appLeafText).frame(width: 26).accessibilityHidden(true)
                            Text("約束にする").font(.appFont(.body)).foregroundStyle(Color.appInk)
                        }
                    }
                    .tint(Color.appLeaf).settingCard()
                    if let original = draft.original {
                        if viewModel.canRemoveRow {
                            Button("この予定を削除", role: .destructive) { finish { await viewModel.remove(original) } }
                                .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                        } else {
                            Text("最後の1件は消せません。いらなければ、前の画面で「いつもの日」ごと削除してください").font(.appFont(.footnote, weight: .regular))
                                .foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
            }
            .disabled(viewModel.isBusy)
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                SaveBar(isBusy: viewModel.isBusy) {
                    showsErrors = true
                    if draft.titleError == nil, draft.categoryError == nil { finish { await viewModel.put(draft.row, replacing: draft.original) } }
                }
            }
            .navigationTitle(draft.original == nil ? "予定を足す" : "予定を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if draft != opened { isConfirmingDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる").disabled(viewModel.isBusy)
                }
            }
        }
        .tint(Color.appLeafText)
        .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: draft != opened, isSaving: viewModel.isBusy) { dismiss() })
        .onAppear(perform: viewModel.clearError)
    }

    private func finish(_ work: @escaping () async -> Bool) {
        // ほかの端末で変わったか消えていたら、ここを閉じて新しい表と理由を見せる
        Task {
            let isDone = await work()
            if isDone || viewModel.needsReview || viewModel.deletion != nil { dismiss() }
        }
    }

    private func choice(_ category: Category, from categories: [Category]) -> some View {
        let isSelected = draft.row.categoryId == category.id
        return Button {
            Haptics.impact(.light)
            draft.choose(category, from: categories)
        } label: {
            VStack(spacing: 6) {
                CategoryFace(category: category, isSelected: isSelected)
                Text(category.name).font(.appFont(.footnote)).foregroundStyle(isSelected ? Color.appInk : Color.appInkMuted).lineLimit(1).frame(maxWidth: nameWidth)
            }
            .frame(minWidth: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 予定に入れる

/// 入れる日と、前からある予定をどうするかを決める。入れた後の1日を表で見せてから入れる
struct PutSavedDayView: View {
    private enum When { case tomorrow, date, week }

    @StateObject private var model: SavedScheduleApplyViewModel
    private let day: SavedSchedule
    private let onApplied: () -> Void
    @State private var when = When.tomorrow
    @Environment(\.dismiss) private var dismiss

    init(model: @autoclosure @escaping () -> SavedScheduleApplyViewModel, day: SavedSchedule, onApplied: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: model())
        self.day = day
        self.onApplied = onApplied
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.errorMessage {
                    OperationResultBanner(message: error, isError: true, retry: { Task { await model.retry() } }, dismiss: model.clearError)
                }
                if model.fixedDate == nil {
                    heading("1. いつ入れますか？")
                    target
                }
                heading(model.fixedDate == nil ? "2. 前からある予定は？" : "前からある予定は？")
                mode(.overlap, "重なる予定だけ入れ替える", "時間がぶつからない予定は残ります")
                mode(.keep, "全部残す", "時間が重なっても、両方が残ります")
                mode(.all, "全部入れ替える", model.isRepeating ? "その曜日のくり返しの予定は、全部外れます" : "その日の時間の予定は、全部外れます")
                heading(model.fixedDate == nil ? "3. こうなります" : "こうなります", sampleText)
                outcome
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .disabled(model.isBusy)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("「\(day.name)」を入れる")
        .navigationBarTitleDisplayMode(.inline)
        // 途中で閉じると、やめたつもりでも予定が入れ替わる。結果が出るまで、戻る操作を止める
        .navigationBarBackButtonHidden(model.isBusy)
        .interactiveDismissDisabled(model.isBusy)
        .safeAreaInset(edge: .bottom) {
            SaveBar(title: "\(model.buttonLabel)に入れる", busyTitle: "確かめています…", isBusy: model.isBusy, isDisabled: !canPut,
                    isDestructive: model.plan?.removals.isEmpty == false) { Task { await model.apply() } }
        }
        .task(id: model.revision) { await model.loadPreview() }
        .onAppear(perform: start)
        .onChange(of: model.result) { result in
            guard let result else { return }
            OperationBanner.success(model.resultMessage(result))
            dismiss()
            onApplied()
        }
    }

    private var canPut: Bool {
        guard let plan = model.plan, !plan.overwriteNeedsHolidayStatus else { return false }
        return model.confirmation == nil ? model.canSubmit : model.canConfirm
    }

    /// 開いたときは、明日に、重なる予定だけ入れ替える形にする
    private func start() {
        guard model.source == nil else { return }
        model.choose(day)
        model.mode = .overlap
        if model.fixedDate == nil { model.selectedDate = tomorrow }
    }

    private var tomorrow: Date { Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: model.today) ?? model.today }

    private func heading(_ text: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.appFont(.body)).foregroundStyle(Color.appInk).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let detail { Text(detail).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted) }
        }
        .padding(.top, 8)
    }

    // MARK: 1. いつ

    private var target: some View {
        VStack(spacing: 10) {
            SegmentTabs(options: [(.tomorrow, "明日"), (.date, "日を選ぶ"), (.week, "毎週")], selection: Binding(get: { when }, set: choose))
            switch when {
            case .tomorrow:
                EmptyView()
            case .date:
                DatePicker("入れる日", selection: $model.selectedDate, in: model.today..., displayedComponents: .date)
                    .datePickerStyle(.graphical).tint(Color.appLeaf).settingCard()
            case .week:
                // 最後の1つは外せない。0個にすると、1日だけ入れる形に変わってしまうため
                WeekdaySelector(selectedDays: Binding(get: { model.weekdays }, set: { if !$0.isEmpty { model.selectDays($0) } })).settingCard()
                if model.canRestOnHolidays {
                    let isOn = model.condition == .businessDaysOnly
                    HolidayRestButton(isOn: isOn) { model.setCondition(isOn ? .includeHolidays : .businessDaysOnly) }
                }
            }
        }
    }

    private func choose(_ value: When) {
        when = value
        model.selectDays(value == .week ? [.mon, .tue, .wed, .thu, .fri] : [])
        if value == .tomorrow { model.selectedDate = tomorrow }
    }

    // MARK: 2. 前からある予定

    private func mode(_ value: SavedScheduleApplyMode, _ title: String, _ detail: String) -> some View {
        let isOn = model.mode == value, shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous)
        return Button {
            Haptics.impact(.light)
            model.mode = value
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 21)).foregroundStyle(isOn ? Color.appLeaf : .appOutline).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.appFont(.body)).foregroundStyle(Color.appInk)
                    Text(detail).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .settingCard()
            .overlay { if isOn { shape.strokeBorder(Color.appLeaf, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: 3. こうなります

    private var sampleText: String {
        SavedScheduleApplyViewModel.dateLabel(model.sampleDate, includeWeekday: true) + (model.isRepeating ? "の例" : "")
    }

    @ViewBuilder
    private var outcome: some View {
        if model.confirmationChanged { FormErrorText(message: "予定が変わっていました。新しい内容を確かめて、もう一度押してください") }
        if let error = model.dateError {
            FormErrorText(message: error)
        } else if let after = model.schedulesAfter {
            DayTable(rows: DayTableRow.comparison(before: model.schedulesBefore, after: after), colorHex: model.service.colorHex).settingCard()
        } else {
            Text(model.errorMessage == nil ? "計算しています…" : "入れた後の1日を、まだ出せません").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                .frame(maxWidth: .infinity, minHeight: 66).settingCard()
        }
        if let plan = model.plan { notes(plan) }
    }

    @ViewBuilder
    private func notes(_ plan: SavedScheduleApplyPlan) -> some View {
        if plan.overwriteNeedsHolidayStatus {
            FormErrorText(message: WeeklyDayCondition.unavailableHolidayMessage + "。このままでは入れられません。「全部残す」を選ぶか、日を変えてください")
        } else if plan.result.removed > 0 {
            FormErrorText(message: "前からある予定が\(plan.result.removed)件外れます")
            // 表に出るのは1日の例だけなので、毎週のときは外れる予定を全部書く
            if model.isRepeating {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(plan.removals.enumerated()), id: \.offset) { _, removal in
                        Text("\(removal.weekday.shortLabel)曜　\(ClockText.short(removal.startTime))–\(ClockText.short(removal.endTime))　\(removal.title)")
                            .font(.appFont(.subheadline, weight: .regular).monospacedDigit()).foregroundStyle(Color.appInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).settingCard()
            }
        }
        if model.allRowsElapsed {
            FormErrorText(message: "今日はすべての開始時刻が過ぎています。ほかの日を選んでください")
        } else if !plan.elapsedRows.isEmpty {
            caption("開始時刻を過ぎた\(plan.elapsedRows.count)件は、今日は入りません")
        }
        if plan.result.skippedDuplicates > 0 { caption("同じ内容の予定\(plan.result.skippedDuplicates)件は、増やしません") }
        if plan.hasCarryover { caption("前の日から続く予定は残ります") }
        if model.isRepeating { caption("1回だけの予定は残ります") }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
    }
}
