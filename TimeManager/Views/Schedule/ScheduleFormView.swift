import SwiftUI
import UIKit

/// SCR-04 予定の登録・編集（FR-03/FR-04/FR-18）。絵と短い言葉を押して決める（基本設計12-1「予定の設定」）。
/// 新しい予定は、カテゴリの絵を1つ押せば保存できる。細かい時刻や通知は、押すと下から出る画面で選ぶ
struct ScheduleFormView: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var switches = PromiseSwitches()
    @State private var showDeleteConfirmation = false
    @State private var isConfirmingDiscard = false
    /// 約束の変更の画面で保存か削除が済んだ。画面が閉じ終わってから、この画面も閉じる
    @State private var didFinishReview = false
    /// 開いたときの入力。変えたまま閉じるときの確認に使う
    @State private var openedInput: Schedule?
    @ScaledMetric(relativeTo: .subheadline) private var lengthWidth: CGFloat = 74
    @ScaledMetric(relativeTo: .subheadline) private var helpWidth: CGFloat = 96
    @ScaledMetric(relativeTo: .footnote) private var nameWidth: CGFloat = 96

    private var hasChanges: Bool { viewModel.changesLockApps || openedInput.map { $0 != viewModel.input } ?? false }
    /// 新しい予定で、まだカテゴリを選んでいない。選ぶまでは、ほかの欄を出さない
    private var isBlank: Bool { !viewModel.isEditMode && viewModel.categoryId.isEmpty }

    init(viewModel: ScheduleFormViewModel, onSaved: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onSaved = onSaved
    }

    // FR-18（Gemini連携）は環境制約により保留中のため、再開するまで「なぜこれを守りたいか」欄を非表示にする
    private let isMotivationEnabled = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                categoryCard
                if !isBlank {
                    timeCard
                    dayCard
                    promiseCard
                    if viewModel.isProtectedTime { PromiseFlowBar(flow: PromiseFlow(viewModel.input)) }
                    if isMotivationEnabled { motivationCard }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .disabled(viewModel.isSaving)
        .background(Color.appPaper.ignoresSafeArea())
        .safeAreaInset(edge: .top) {
            if let message = viewModel.saveErrorMessage {
                OperationResultBanner(message: message, isError: true, retry: {
                    Task { if await viewModel.retryFailedOperation() { onSaved() } }
                }, dismiss: { viewModel.clearOperationError() })
                    .padding(12).frame(maxWidth: .infinity).background(Color.appPaper)
                    .accessibilityIdentifier("schedule-save-error")
            }
        }
        .safeAreaInset(edge: .bottom) {
            SaveBar(title: isBlank ? "カテゴリを選択" : "保存", isBusy: viewModel.isSaving, isDisabled: isBlank || viewModel.businessDaysError != nil) {
                Task { if await viewModel.save() { onSaved() } }
            }
        }
        .navigationTitle(viewModel.isEditMode ? "予定を編集" : "予定を追加")
        .navigationBarTitleDisplayMode(.inline)
        // 戻るボタンと端からのスワイプは、入力を確認なしで捨ててしまう。閉じる操作は左上の印にまとめる
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { if hasChanges { isConfirmingDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                    .foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                    .disabled(viewModel.isSaving)
            }
            if viewModel.isEditMode {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Haptics.impact(.medium)
                        showDeleteConfirmation = true
                    } label: { Image(systemName: "trash") }
                        .foregroundStyle(Color.appDestructive).accessibilityLabel("この予定を削除")
                        .disabled(viewModel.isSaving)
                }
            }
        }
        .onAppear { if openedInput == nil { openedInput = viewModel.input } }
        .sheet(item: $switches.option) { PromiseOptionSheet(option: $0, viewModel: viewModel) }
        .sheet(isPresented: $viewModel.isReviewingChange, onDismiss: finishReview) {
            PromiseChangeView(viewModel: viewModel, onSave: { scope in
                review { await viewModel.save(scope: scope) }
            }, onDelete: {
                review { await viewModel.delete(scope: .all) }
            })
        }
        .modifier(DiscardConfirmation(isPresented: $isConfirmingDiscard, hasChanges: hasChanges, isSaving: viewModel.isSaving) { dismiss() })
        .confirmationDialog(
            "どの回を変えますか？",
            isPresented: Binding(
                get: { viewModel.pendingEditScopeSchedule != nil },
                set: { isPresented in
                    if !isPresented { viewModel.pendingEditScopeSchedule = nil }
                }
            ),
            titleVisibility: .visible
        ) {
            if viewModel.allowsSingleOccurrenceEdit {
                Button(viewModel.singleScopeLabel) {
                    Task {
                        if await viewModel.save(scope: .thisOnly) {
                            onSaved()
                        }
                    }
                }
            }
            Button("今後すべて") {
                Task {
                    if await viewModel.save(scope: .all) {
                        onSaved()
                    }
                }
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text((viewModel.singleOccurrenceSkipsLock ? ScheduleFormViewModel.skipsLockMessage : "")
                + "「今後すべて」は、今日以降の回が変わります。過去の回と成績は残ります。今日の回が始まっていれば、明日からです。")
        }
        .confirmationDialog(
            viewModel.editingSchedule?.repeatType == .once ? "この予定を削除しますか？" : "どの回を削除しますか？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            if viewModel.editingSchedule?.repeatType != .once, viewModel.allowsSingleOccurrenceDelete {
                Button(viewModel.singleScopeLabel, role: .destructive) {
                    Task {
                        if await viewModel.delete(scope: .thisOnly) { onSaved() }
                    }
                }
            }
            Button(viewModel.editingSchedule?.repeatType == .once ? "削除" : "今後すべて", role: .destructive) {
                Task {
                    if await viewModel.delete(scope: .all) { onSaved() }
                }
            }
            Button("やめる", role: .cancel) {}
        } message: {
            if viewModel.editingSchedule?.repeatType != .once {
                Text(viewModel.deletesPromiseFromTomorrow
                    ? "今日の約束は残ります。「今後すべて」は、明日からの回を消します。過去の回と成績も残ります。"
                    : "「今後すべて」は、今日以降の回を消します。過去の回と成績は残ります。今日の回が始まっていれば、明日からです。")
            }
        }
        .onChange(of: viewModel.saveErrorMessage) { message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
        .alert(
            "この予定は既に削除されています",
            isPresented: $viewModel.showDocumentNotFoundAlert
        ) {
            // FR-04 Step4・ERR-11（2026-07-30追加）：一覧はFirestoreのリスナーで常時同期しているため、
            // 「一覧を再取得する」は一覧画面へ戻るだけで満たせる（手動での再フェッチは不要）
            Button("OK") { dismiss() }
        }
    }

    // MARK: - 約束の変更

    /// 入力の誤りなら、約束の変更の画面に理由を出したまま残す。保存できなかったときは閉じ、この画面の上に理由と再試行を出す
    private func review(_ work: @escaping () async -> Bool) {
        guard !viewModel.isSaving else { return }
        Task {
            didFinishReview = await work()
            if didFinishReview || viewModel.validationErrors.isEmpty { viewModel.isReviewingChange = false }
        }
    }

    private func finishReview() {
        if didFinishReview { onSaved() } else { viewModel.reviewDidClose() }
    }

    // MARK: - カテゴリと名前

    private var categoryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(viewModel.categories) { category in
                        let isSelected = viewModel.categoryId == category.id
                        Button {
                            Haptics.impact()
                            withAnimation(DesignTokens.completionAnimation) { viewModel.selectCategory(category.id) }
                        } label: {
                            VStack(spacing: 6) {
                                CategoryFace(category: category, isSelected: isSelected)
                                Text(category.name).font(.appFont(.footnote)).foregroundStyle(isSelected ? Color.appInk : Color.appInkMuted)
                                    .lineLimit(1).frame(maxWidth: nameWidth)
                            }
                            .frame(minWidth: 60)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            if let error = viewModel.validationErrors[.category] { FormErrorText(message: error) }
            if !isBlank {
                HStack(spacing: 8) {
                    TextField("予定名", text: $viewModel.title)
                        .font(.appFont(.headline)).foregroundStyle(Color.appInk).accessibilityLabel("予定名")
                    Image(systemName: "pencil").font(.system(size: 17)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
                }
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
                if let error = viewModel.validationErrors[.title] { FormErrorText(message: error) }
            }
        }
        .settingCard()
    }

    // MARK: - 時刻と長さ

    private var timeCard: some View {
        let start = ScheduleFormViewModel.hhmm(from: viewModel.startTime), end = ScheduleFormViewModel.hhmm(from: viewModel.endTime)
        let endText = (end <= start ? "翌" : "") + ClockText.short(end)
        return VStack(spacing: 8) {
            HStack(spacing: 4) {
                RoundIconButton(systemName: "minus", label: "15分早く", value: ClockText.short(start)) { viewModel.moveStart(by: -15) }
                Button { switches.option = .time } label: {
                    VStack(spacing: 0) {
                        Text(ClockText.short(start)).font(.appFont(.largeTitle, weight: .medium).monospacedDigit()).foregroundStyle(Color.appInk)
                        Text("→ \(endText)").font(.appFont(.callout).monospacedDigit()).foregroundStyle(Color.appInkMuted)
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ClockText.short(start))から\(endText)")
                .accessibilityHint("押すと、時刻を細かく選べます")
                RoundIconButton(systemName: "plus", label: "15分遅く", value: ClockText.short(start)) { viewModel.moveStart(by: 15) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: lengthWidth), spacing: 6)], spacing: 6) {
                ForEach([15, 30, 60, 90], id: \.self) { lengthButton($0) }
            }
            if let error = viewModel.validationErrors[.endTime] { FormErrorText(message: error) }
        }
        .settingCard()
    }

    private func lengthButton(_ minutes: Int) -> some View {
        let isSelected = viewModel.lengthMinutes == minutes
        return Button {
            Haptics.impact(.light)
            viewModel.setLength(minutes)
        } label: {
            VStack(spacing: 4) {
                Capsule().fill(isSelected ? Color.appButtonText : Color.appOutline).frame(width: CGFloat(minutes) * 0.6, height: 8)
                Text(minutes == 90 ? "1時間半" : ClockText.length(minutes)).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isSelected ? Color.appButtonText : Color.appInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isSelected ? Color.appButton : Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("長さ、\(ClockText.length(minutes))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 曜日

    private var dayCard: some View {
        VStack(spacing: 8) {
            WeekdaySelector(selectedDays: Binding(
                get: { viewModel.selectedDays },
                set: { days in days.symmetricDifference(viewModel.selectedDays).forEach(viewModel.toggleDay) }
            ), excludedDays: viewModel.excludedWeekdays)
            if !viewModel.repeatsEnabled {
                Button { switches.option = .date } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar").accessibilityHidden(true)
                        Text(viewModel.input.repeatText)
                    }
                    .font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("押すと、日付を選べます")
            } else if viewModel.canRestOnHolidays {
                holidaySwitch
            } else {
                Text(viewModel.input.repeatText).font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
            }
            VStack(alignment: .leading, spacing: 6) {
                if let notice = viewModel.weekdayConditionNotice { noticeText(notice) }
                if let error = viewModel.businessDaysError ?? viewModel.validationErrors[.weekdays] { FormErrorText(message: error) }
                if let notice = viewModel.excludedWeekdayNotice {
                    noticeText(notice)
                    if viewModel.repeatType == .daily, !viewModel.stillExcludedWeekdays.isEmpty {
                        Button("\(viewModel.stillExcludedWeekdays.map(\.shortLabel).joined(separator: "・"))曜を戻す") {
                            viewModel.restoreExcludedWeekdays()
                        }
                        .buttonStyle(TextButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .settingCard()
    }

    private var holidaySwitch: some View {
        let isOn = viewModel.weekdayCondition == .businessDaysOnly
        return Button {
            Haptics.impact(.light)
            viewModel.setWeekdayCondition(isOn ? .includeHolidays : .businessDaysOnly)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark" : "calendar").font(.system(size: 17, weight: .medium)).accessibilityHidden(true)
                Text("祝日は休み").font(.appFont(.subheadline))
            }
            .foregroundStyle(isOn ? Color.appLeafText : Color.appInkMuted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? Color.appLeafFaint : Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "オン" : "オフ")
        .accessibilityHint(WeeklyDayCondition.businessDaysDescription)
    }

    private func noticeText(_ text: String) -> some View {
        Text(text).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 約束（FR-06〜08・FR-29〜31）

    private var promiseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $viewModel.isProtectedTime.animation(DesignTokens.completionAnimation)) {
                HStack(spacing: 10) {
                    Image(systemName: "circle.circle").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(viewModel.isProtectedTime ? Color.appLeafText : Color.appOutline)
                        .frame(width: 34, height: 34)
                        .background(viewModel.isProtectedTime ? Color.appLeafFaint : Color.appPaper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                    Text("約束にする").font(.appFont(.headline)).foregroundStyle(Color.appInk)
                }
            }
            .tint(Color.appLeaf)
            if viewModel.isProtectedTime {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: helpWidth), spacing: 8, alignment: .top)], spacing: 8) {
                    help("bell", "知らせる", isOn: viewModel.notifies, detail: noticeDetail, option: .notices) { viewModel.toggleNotifies() }
                    help("barcode.viewfinder", "バーコード", isOn: viewModel.code != nil, detail: viewModel.code?.name ?? "", option: .code) {
                        switches.toggleCode(viewModel)
                    }
                    help("lock", "アプリ休み", isOn: viewModel.lock != nil, detail: lockDetail, option: .lock) { switches.toggleLock(viewModel) }
                }
                PromiseLockNotice(viewModel: viewModel, switches: switches)
            }
        }
        .settingCard()
    }

    private var noticeDetail: String {
        if let nag = viewModel.nag { return "\(nag.everyMinutes)分おき" }
        return viewModel.preNotifyMinutesList.max().map { "\($0)分前" } ?? "終わった後"
    }

    private var lockDetail: String {
        guard let lock = viewModel.lock else { return "" }
        let start = ScheduleFormViewModel.hhmm(from: viewModel.startTime), end = lock.end(scheduleEnd: ScheduleFormViewModel.hhmm(from: viewModel.endTime))
        return (end <= start ? "翌" : "") + ClockText.short(end) + "まで"
    }

    /// 上の絵を押すと入り切り、下の文字を押すと細かく決める画面が出る
    private func help(_ symbol: String, _ title: String, isOn: Bool, detail: String, option: PromiseOption, toggle: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button {
                Haptics.impact(.light)
                toggle()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: symbol).font(.system(size: 22)).frame(height: 28).accessibilityHidden(true)
                    Text(title).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(isOn ? Color.appLeafText : Color.appInkMuted)
                .padding(.top, 12).padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 64)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 18))
                        .foregroundStyle(isOn ? Color.appLeaf : Color.appOutline).padding(6).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(title).accessibilityValue(isOn ? "オン" : "オフ")
            Button { switches.option = option } label: {
                HStack(spacing: 2) {
                    Text(isOn ? detail : "なし").lineLimit(1).minimumScaleFactor(0.7)
                    if isOn { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
                }
                .font(.appFont(.footnote)).foregroundStyle(isOn ? Color.appLeafText : Color.appInkMuted)
                .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!isOn)
            .accessibilityLabel("\(title)を細かく決める").accessibilityValue(isOn ? detail : "なし")
        }
        .buttonStyle(.plain)
        .background(isOn ? Color.appLeafFaint : Color.appPaper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 誓いの言葉（FR-18）

    private var motivationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("なぜこれを守りたいですか？（任意）").font(.appFont(.caption)).foregroundStyle(Color.appInkMuted)
            TextField("例：三日坊主を今度こそ克服したいから", text: $viewModel.motivationText, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(InkUnderlineTextFieldStyle(isMultiline: true))
        }
        .settingCard()
    }
}

/// SCR-03・SCR-05から`ScheduleOccurrence`のナビゲーション先として使う編集モード起点。
/// `dismiss()`を`ScheduleFormView`の`onSaved`に渡すことで、保存・削除完了時に
/// 遷移元の画面（ホームまたはカレンダー）へ戻る（2026-07-22：SCR-08廃止に伴い追加）。
///
/// `ScheduleFormViewModel`は`@StateObject`で保持する（2026-07-24修正）。以前は`body`内で
/// 毎回`ScheduleFormViewModel(editing:...)`を生成していたため、`.navigationDestination`が
/// 何らかの理由で`body`を再評価するたびに**別インスタンスが新規作成され、それまでの入力内容や
/// `pendingEditScopeSchedule`（「この回のみ／今後すべて」ダイアログの表示トリガー）が失われていた**。
/// これが「繰り返し予定を編集して保存すると、この回のみ／今後すべての選択肢が出てすぐ消える」
/// （保存を試みた直後に別インスタンスへ差し替わり、`pendingEditScopeSchedule`がnilに戻ってしまう）
/// という不具合の原因だった。`@StateObject`にすることで、この画面が表示されている間は
/// 常に同一インスタンスが使われるようにする。
struct ScheduleEditDestination: View {
    @StateObject private var viewModel: ScheduleFormViewModel
    @Environment(\.dismiss) private var dismiss

    init(occurrence: ScheduleOccurrence, service: FirestoreService = .shared, allowsAppliedPersonalization: Bool = false) {
        _viewModel = StateObject(wrappedValue: ScheduleFormViewModel(editing: occurrence.schedule, firestoreService: service,
            targetDate: occurrence.date, allowsAppliedPersonalization: allowsAppliedPersonalization))
    }

    var body: some View {
        ScheduleFormView(
            viewModel: viewModel,
            onSaved: { dismiss() }
        )
    }
}

/// SCR-03・SCR-02・SCR-05から新規登録用シートの内容として使う起点。`ScheduleEditDestination`と
/// 同じ理由で`ScheduleFormViewModel`を`@StateObject`で保持する（2026-07-24追加。以前は`.sheet`の
/// 内容クロージャ内で直接`ScheduleFormViewModel()`を生成しており、同種の不具合が起こりうる構造
/// だったため）。
///
/// 2026-08-04追加：`initialDate`（デフォルトは今日）を`ScheduleFormViewModel(targetDate:)`に
/// そのまま渡すことで、新規スケジュールの対象日（単発予定の`onceDate`）を呼び出し元が
/// 指定できるようにした。SCR-03のFABは今日のまま呼び出すため挙動は変わらないが、SCR-05
/// （カレンダー画面）の「＋」からは選択中の日付を渡し、その日が入力済みの状態でこの画面を開く
struct ScheduleNewDestination: View {
    @StateObject private var viewModel: ScheduleFormViewModel
    let onSaved: () -> Void

    /// - Parameter startsWithLock: アプリ休みを入れた形から始める（アプリ休みの「約束と連動」から開くとき）
    init(initialDate: Date = Date(), service: FirestoreService = .shared, startsWithLock: Bool = false, onSaved: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: ScheduleFormViewModel(firestoreService: service, targetDate: initialDate, startsWithLock: startsWithLock))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            ScheduleFormView(viewModel: viewModel, onSaved: onSaved)
        }
    }
}

#Preview("新規登録") {
    NavigationStack {
        ScheduleFormView(viewModel: ScheduleFormViewModel(), onSaved: {})
    }
}

#Preview("編集") {
    NavigationStack {
        ScheduleFormView(viewModel: ScheduleFormViewModel(editing: MockData.schedules[2]), onSaved: {})
    }
}

#Preview("バリデーションエラー") {
    let viewModel = ScheduleFormViewModel()
    viewModel.validate()
    return NavigationStack {
        ScheduleFormView(viewModel: viewModel, onSaved: {})
    }
}

#Preview("ダークモード") {
    NavigationStack {
        ScheduleFormView(viewModel: ScheduleFormViewModel(), onSaved: {})
    }
    .preferredColorScheme(.dark)
}
