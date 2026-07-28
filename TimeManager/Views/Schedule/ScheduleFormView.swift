import SwiftUI

/// ホーム画面・カレンダー画面のどちらから遷移しても「この回のみ」編集・削除が
/// 正しい対象日に適用されるよう、スケジュールと対象日をセットでナビゲーションに渡す。
/// 2026-07-22：旧ScheduleDetailView.swift（SCR-08廃止）からこちらに移設。
struct ScheduleOccurrence: Hashable {
    let schedule: Schedule
    let date: Date
}

/// SCR-04 スケジュール登録・編集画面（FR-03/FR-04/FR-12/FR-18）。
/// デザイン：「絵日記帳」— 日記に書き込むフォーム。カテゴリは色のインク壺、
/// 「誓いの時間」は朱の角印「誓」、AI解析には朱筆先生を添える。
/// 2026-07-22：詳細参照専用のSCR-08を廃止し、一覧からのタップは直接この画面（編集モード）を
/// 開くようにした。削除もこの画面で行う（`ScheduleEditDestination`参照）。
struct ScheduleFormView: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirmation = false

    init(viewModel: ScheduleFormViewModel, onSaved: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onSaved = onSaved
    }

    // FR-12（Gemini連携）は環境制約により保留中のため、再開するまでAI解析UIを非表示にする
    private let isAIParsingEnabled = false
    // FR-18（Gemini連携）は環境制約により保留中のため、再開するまで「なぜこれを守りたいか」欄を非表示にする
    private let isMotivationEnabled = false

    var body: some View {
        ScrollView {
            // 2026-07-24デザイン刷新：区切り線で仕切るのをやめ、1セクション＝1枚の浮いたカードにした
            VStack(alignment: .leading, spacing: 16) {
                if isAIParsingEnabled {
                    naturalLanguageSection
                        .padding(16)
                        .softCard()
                }
                basicFieldsSection
                    .padding(16)
                    .softCard()
                protectedTimeSection
                    .padding(16)
                    .softCard()
                if isMotivationEnabled {
                    motivationSection
                        .padding(16)
                        .softCard()
                }
            }
            .padding(20)
            .padding(.bottom, 100) // 画面下部中央の保存ボタンに隠れないよう余白を確保（2026-07-24変更）
        }
        .background(Color.appPaper.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            saveButton
        }
        .navigationTitle(viewModel.isEditMode ? "スケジュール編集" : "スケジュール登録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { dismiss() }
                    .foregroundStyle(Color.appInkMuted)
            }
            if viewModel.isEditMode {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("削除", role: .destructive) {
                        Haptics.impact(.medium)
                        // 単発予定には「この回のみ／今後すべて」の区別が無いため、
                        // 選択なしで直接削除する（2026-07-24追加）
                        if viewModel.editingSchedule?.repeatType == .once {
                            Task {
                                await viewModel.delete(scope: .all)
                                onSaved()
                            }
                        } else {
                            showDeleteConfirmation = true
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "編集の範囲を選択してください",
            isPresented: Binding(
                get: { viewModel.pendingEditScopeSchedule != nil },
                set: { isPresented in
                    if !isPresented { viewModel.pendingEditScopeSchedule = nil }
                }
            )
        ) {
            Button("この回のみ") {
                Task {
                    if await viewModel.save(scope: .thisOnly) {
                        onSaved()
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
            Button("キャンセル", role: .cancel) {}
        }
        .confirmationDialog(
            "削除の範囲を選択してください",
            isPresented: $showDeleteConfirmation
        ) {
            Button("この回のみ", role: .destructive) {
                Task {
                    await viewModel.delete(scope: .thisOnly)
                    onSaved()
                }
            }
            Button("今後すべて", role: .destructive) {
                Task {
                    await viewModel.delete(scope: .all)
                    onSaved()
                }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    /// 画面下部中央に固定表示する保存ボタン（2026-07-24：ナビゲーションバー右上から変更。
    /// スクロールしても位置が変わらないよう`ScrollView`の`overlay`として配置する）
    private var saveButton: some View {
        Button {
            Haptics.impact()
            Task {
                if await viewModel.save() {
                    onSaved()
                }
            }
        } label: {
            Text(viewModel.isSaving ? "保存中..." : "保存")
                .font(.appFont(.body, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [.appLeaf, .appLeafDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .appShadow(.raised)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .disabled(viewModel.isSaving)
        .opacity(viewModel.isSaving ? 0.6 : 1)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.appFont(.caption))
            .foregroundStyle(Color.appInkMuted)
            .tracking(1)
    }

    /// バリデーション・業務エラーの文言。警告・エラーは茜色（appDuskText）に固定する
    /// （2026-07-24：緑基調に統一したところ「エラーだと気づきにくい」との指摘を受けて復旧。
    /// 時間帯パレットの色を流用し、新規トークンは追加しない）
    private func errorText(_ message: String) -> some View {
        Text(message)
            .font(.appFont(.footnote, weight: .regular))
            .foregroundStyle(Color.appDuskText)
    }

    // MARK: - 自然言語入力（FR-12）

    private var naturalLanguageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("自然言語で入力（任意）")
            TextField("例：毎日23時に寝る", text: $viewModel.naturalLanguageInput)
                .textFieldStyle(InkUnderlineTextFieldStyle())

            HStack {
                Spacer()
                Button {
                    Task { await viewModel.parseWithAI() }
                } label: {
                    HStack(spacing: 6) {
                        SenseiFace(size: 20)
                        if viewModel.isParsingNaturalLanguage {
                            ProgressView()
                                .tint(Color.appLeafText)
                        } else {
                            Text("AIで解析")
                                .font(.appFont(.footnote))
                        }
                    }
                }
                .foregroundStyle(Color.appLeafText)
                .disabled(viewModel.naturalLanguageInput.isEmpty || viewModel.isParsingNaturalLanguage)
                .opacity(viewModel.naturalLanguageInput.isEmpty ? 0.4 : 1)
            }

            if let errorMessage = viewModel.naturalLanguageErrorMessage {
                errorText(errorMessage)
            }
        }
    }

    // MARK: - 基本項目

    private var basicFieldsSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                fieldLabel("カテゴリ")
                CategoryInkPotPicker(
                    categories: viewModel.categories,
                    selection: viewModel.categoryId,
                    onSelect: viewModel.selectCategory
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("タイトル")
                TextField("読書", text: $viewModel.title)
                    .textFieldStyle(InkUnderlineTextFieldStyle())
                if let error = viewModel.validationErrors[.title] {
                    errorText(error)
                }
            }

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("開始時刻")
                    DatePicker("", selection: $viewModel.startTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .scaleEffect(1.25, anchor: .leading)
                        .tint(Color.appLeafText)
                        .onChange(of: viewModel.startTime) { _ in
                            viewModel.startTimeDidChange()
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("終了時刻")
                    DatePicker("", selection: $viewModel.endTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .scaleEffect(1.25, anchor: .leading)
                        .tint(Color.appLeafText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            if let error = viewModel.validationErrors[.endTime] {
                errorText(error)
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $viewModel.repeatsEnabled.animation(DesignTokens.completionAnimation)) {
                    Text("繰り返す")
                        .font(.appFont(.body, weight: .regular))
                        .foregroundStyle(Color.appInk)
                }
                .tint(Color.appLeaf)

                if viewModel.repeatsEnabled {
                    InkTabSwitcher(
                        options: [(RepeatType.daily, "毎日"), (RepeatType.weekly, "曜日指定")],
                        selection: $viewModel.repeatType,
                        distributeEvenly: true
                    )
                    if viewModel.repeatType == .weekly {
                        WeekdaySelector(selectedDays: $viewModel.repeatDays)
                            .padding(.top, 4)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        fieldLabel("日付")
                        DatePicker("", selection: $viewModel.onceDate, displayedComponents: .date)
                            .labelsHidden()
                            .scaleEffect(1.25, anchor: .leading)
                            .tint(Color.appLeafText)
                    }
                    .padding(.top, 4)
                    .transition(.opacity)
                }
            }
        }
    }

    // MARK: - 誓いの時間（FR-06〜08）

    private var protectedTimeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $viewModel.isProtectedTime.animation(DesignTokens.completionAnimation)) {
                HStack(spacing: 6) {
                    if viewModel.isProtectedTime {
                        OathMark()
                    }
                    Text("誓いの時間にする")
                        .font(.appFont(.body, weight: .regular))
                        .foregroundStyle(Color.appInk)
                }
            }
            .tint(Color.appLeaf)

            if viewModel.isProtectedTime {
                VStack(alignment: .leading, spacing: 14) {
                    NotifyRuleCard(
                        icon: "bell",
                        title: "事前通知",
                        caption: "開始前にそっと知らせる",
                        isOn: $viewModel.preNotifyEnabled,
                        count: $viewModel.preNotifyCount,
                        intervalMinutes: $viewModel.preNotifyIntervalMinutes,
                        countError: viewModel.validationErrors[.preNotifyCount],
                        intervalError: viewModel.validationErrors[.preNotifyIntervalMinutes],
                        errorText: { AnyView(errorText($0)) }
                    )

                    NotifyRuleCard(
                        icon: "arrow.triangle.2.circlepath",
                        title: "フォローアップ通知",
                        caption: "終了後もまだなら追いかける",
                        isOn: $viewModel.followUpEnabled,
                        count: $viewModel.followUpCount,
                        intervalMinutes: $viewModel.followUpIntervalMinutes,
                        countError: viewModel.validationErrors[.followUpCount],
                        intervalError: viewModel.validationErrors[.followUpIntervalMinutes],
                        errorText: { AnyView(errorText($0)) }
                    )
                }
                .padding(.leading, 4)
                .transition(.opacity)
            }
        }
    }

    // MARK: - 誓いの言葉（FR-18）

    private var motivationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("なぜこれを守りたいですか？（任意）")
            TextField("例：三日坊主を今度こそ克服したいから", text: $viewModel.motivationText, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(InkUnderlineTextFieldStyle())
        }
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

    init(occurrence: ScheduleOccurrence) {
        _viewModel = StateObject(wrappedValue: ScheduleFormViewModel(editing: occurrence.schedule, targetDate: occurrence.date))
    }

    var body: some View {
        ScheduleFormView(
            viewModel: viewModel,
            onSaved: { dismiss() }
        )
    }
}

/// SCR-03・SCR-02から新規登録用シートの内容として使う起点。`ScheduleEditDestination`と同じ理由で
/// `ScheduleFormViewModel`を`@StateObject`で保持する（2026-07-24追加。以前は`.sheet`の内容クロージャ
/// 内で直接`ScheduleFormViewModel()`を生成しており、同種の不具合が起こりうる構造だったため）。
struct ScheduleNewDestination: View {
    @StateObject private var viewModel = ScheduleFormViewModel()
    let onSaved: () -> Void

    var body: some View {
        NavigationStack {
            ScheduleFormView(viewModel: viewModel, onSaved: onSaved)
        }
    }
}

/// カテゴリをカテゴリ色の「インク壺」として横並びに表示するピッカー。
private struct CategoryInkPotPicker: View {
    let categories: [Category]
    let selection: String
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(categories) { category in
                    let isSelected = selection == category.id
                    Button {
                        Haptics.impact()
                        onSelect(category.id)
                    } label: {
                        VStack(spacing: 6) {
                            // 2026-07-24の3D拡張：色の丸から3Dのインクの壺に変更
                            InkPotIcon(colorHex: category.colorHex, size: 38)
                                .padding(4)
                                .background {
                                    if isSelected {
                                        Circle().fill(Color.appLeafFaint)
                                        Circle().stroke(Color.appLeaf, lineWidth: 2)
                                    }
                                }
                            Text(category.name)
                                .font(.appFont(.caption2, weight: isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? Color.appInk : Color.appInkMuted)
                        }
                    }
                    .buttonStyle(.plain)
                    .animation(DesignTokens.completionAnimation, value: isSelected)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct WeekdaySelector: View {
    @Binding var selectedDays: Set<Weekday>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Weekday.allCases) { day in
                let isSelected = selectedDays.contains(day)
                Text(day.shortLabel)
                    .font(.appFont(.caption, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background {
                        if isSelected {
                            Circle().fill(
                                LinearGradient(
                                    colors: [.appLeaf, .appLeafDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        } else {
                            Circle().fill(Color.appPaper)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.appInkMuted)
                    .overlay(
                        Circle().stroke(Color.appInkFaint, lineWidth: isSelected ? 0 : 1)
                    )
                    .clipShape(Circle())
                    .appShadow(.raised, isPressed: !isSelected)
                    .animation(DesignTokens.completionAnimation, value: isSelected)
                    .onTapGesture {
                        Haptics.impact()
                        if isSelected {
                            selectedDays.remove(day)
                        } else {
                            selectedDays.insert(day)
                        }
                    }
            }
        }
    }
}

// MARK: - 事前通知・フォローアップの装飾カード（2026-07-22追加）

/// 「トグルON/OFF＋回数＋間隔」を、和紙質感のカードにアイコン・一言説明を添えて表示する。
/// `preNotifyEnabled`/`followUpEnabled`のどちらにも使い回せるよう、対象のBindingを受け取る。
private struct NotifyRuleCard: View {
    let icon: String
    let title: String
    let caption: String
    @Binding var isOn: Bool
    @Binding var count: Int
    @Binding var intervalMinutes: Int
    let countError: String?
    let intervalError: String?
    let errorText: (String) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $isOn.animation(DesignTokens.completionAnimation)) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color.appLeafText)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.appFont(.subheadline, weight: .regular))
                            .foregroundStyle(Color.appInk)
                        Text(caption)
                            .font(.appFont(.caption2, weight: .regular))
                            .foregroundStyle(Color.appInkMuted)
                    }
                }
            }
            .tint(Color.appLeaf)

            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    Stepper("回数：\(count)回", value: $count, in: 0...10)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    if let countError { errorText(countError) }

                    Stepper("間隔：\(intervalMinutes)分", value: $intervalMinutes, in: 0...60)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    if let intervalError { errorText(intervalError) }
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous)
                .fill(Color.appPaper)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous)
                        .strokeBorder(Color.appBorder, lineWidth: 1)
                )
        )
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
