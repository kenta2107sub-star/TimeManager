import SwiftUI
import UIKit

/// SCR-04 スケジュール登録・編集画面（FR-03/FR-04/FR-18）。
/// デザイン：「絵日記帳」— 日記に書き込むフォーム。カテゴリは色のインク壺。
/// 2026-08-12：FR-12（自然言語解析）はGemini未接続のモックスタブのまま放置されていたため、
/// フロント（本画面のUI）・バック（`ScheduleParserService`）とも撤去した（下記参照）。
/// 2026-07-30：「約束の時間」トグルの「誓」印（`OathMark`）は廃止した（下記参照）。
/// 2026-07-22：詳細参照専用のSCR-08を廃止し、一覧からのタップは直接この画面（編集モード）を
/// 開くようにした。削除もこの画面で行う（`ScheduleEditDestination`参照）。
struct ScheduleFormView: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirmation = false
    @State private var isConfirmingDiscard = false
    /// 開いたときの入力。変えたまま閉じるときの確認に使う
    @State private var openedInput: Schedule?
    private var hasChanges: Bool { openedInput.map { $0 != viewModel.input } ?? false }

    init(viewModel: ScheduleFormViewModel, onSaved: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onSaved = onSaved
    }

    // FR-18（Gemini連携）は環境制約により保留中のため、再開するまで「なぜこれを守りたいか」欄を非表示にする
    private let isMotivationEnabled = false

    var body: some View {
        ScrollView {
            // 2026-07-24デザイン刷新：区切り線で仕切るのをやめ、1セクション＝1枚の浮いたカードにした
            VStack(alignment: .leading, spacing: 16) {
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
        .overlay(alignment: .bottom) {
            saveButton
        }
        .navigationTitle(viewModel.isEditMode ? "時間の予定を編集" : "時間の予定を追加")
        .navigationBarTitleDisplayMode(.inline)
        // 戻るボタンと端からのスワイプは、入力を確認なしで捨ててしまう。閉じる操作は「キャンセル」にまとめる
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { if hasChanges { isConfirmingDiscard = true } else { dismiss() } }
                    .foregroundStyle(Color.appInkMuted)
                    .disabled(viewModel.isSaving)
            }
            if viewModel.isEditMode {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("削除", role: .destructive) {
                        Haptics.impact(.medium)
                        showDeleteConfirmation = true
                    }
                    .disabled(viewModel.isSaving)
                }
            }
        }
        .onAppear { if openedInput == nil { openedInput = viewModel.input } }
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
            Text(viewModel.changesPromiseFromTomorrow
                ? "今日の約束は変わりません。「今後すべて」は、明日からの回が変わります。過去の回と成績は残ります。"
                : "「今後すべて」は、今日以降の回が変わります。過去の回と成績は残ります。今日の回が始まっていれば、明日からです。")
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
                            colors: [.appButton, .appButtonDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .appShadow(.raised)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .disabled(viewModel.isSaving || viewModel.businessDaysError != nil)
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

    // MARK: - 基本項目

    private var basicFieldsSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                fieldLabel("カテゴリ")
                CategoryInkPotPicker(
                    categories: viewModel.categories,
                    selection: viewModel.categoryId,
                    // ⚠️ 2026-08-13警告修正：`viewModel.selectCategory`（`@MainActor`メソッド）を
                    // 関数値としてそのまま非isolatedな`(String) -> Void`に渡すと「loses global
                    // actor 'MainActor'」という警告が出る。クロージャリテラルで包むことで解消する
                    // （呼び出し元は`Button`のaction内＝常にメインスレッドのため安全）
                    onSelect: { viewModel.selectCategory($0) }
                )
                if let error = viewModel.validationErrors[.category] {
                    errorText(error)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("予定名")
                    // 2026-08-04：右隣の「実施時刻」の時刻チップ（システム標準`DatePicker`は下線より
                    // 縦に大きい）と下線の位置が揃わないとの指摘。テキストと見出しの位置は変えずに
                    // 下線だけ下げたいため、`InkUnderlineTextFieldStyle`（テキスト直下に下線が
                    // 密着する共通スタイル）ではなく、テキストと下線の間に`Spacer`を挟んだ構成に
                    // 個別実装した。この`VStack`に`.frame(maxHeight: .infinity)`を与えることで、
                    // 右隣の`実施時刻`ブロック（この行の高さを決める、より背の高い方）と同じ高さまで
                    // 引き伸ばされ、`Spacer`がその差分を吸収して下線をちょうど時刻チップの下端に揃える
                    VStack(spacing: 0) {
                        TextField("読書", text: $viewModel.title)
                            .font(.appFont(.body, weight: .regular))
                            .foregroundStyle(Color.appInk)
                        Spacer(minLength: 4)
                        InkRule()
                            .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                            .frame(height: 3)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    if let error = viewModel.validationErrors[.title] {
                        errorText(error)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("実施時刻")
                    HStack(spacing: 10) {
                        DatePicker("", selection: $viewModel.startTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .tint(Color.appLeafText)
                            .onChange(of: viewModel.startTime) { _ in
                                viewModel.startTimeDidChange()
                            }
                        // 2026-08-05：`Text("→")`（矢印1文字）が実機で欠けて表示される不具合報告。
                        // フォントのグリフとして描画すると、この行の中で幅が詰まった際にレンダリングが
                        // 崩れる可能性があるため、幅に依存せず常に完全な形で描画されるベクター素材の
                        // SF Symbolに置き換えた（アプリ内の他の矢印・アイコン類と同じ方式に統一）
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appInkFaint)
                            .fixedSize()
                        DatePicker("", selection: $viewModel.endTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .tint(Color.appLeafText)
                    }
                }
            }
            .padding(.vertical, 4)
            if let interval = viewModel.resolvedInterval {
                Text("終了：" + interval.end.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "ja_JP"))))
                    .font(.footnote).foregroundStyle(Color.appInkMuted)
            }
            if let error = viewModel.validationErrors[.endTime] {
                errorText(error)
            }

            VStack(alignment: .leading, spacing: 10) {
                // 2026-08-04：「繰り返す」ラベルは右端のトグルのすぐ左に固定し、OFF時のみ左側に
                // 「日付」欄を配置する構成に変更した（ユーザー要望）。`Toggle`本来のラベル
                // （`Text`を渡す形）は空きスペースをラベルとスイッチの間に広げてしまうため、
                // ラベルをトグルの外の兄弟`Text`として切り出し、トグル自体は`labelsHidden()`で
                // 空ラベルの`Toggle("", isOn:)`にした（VoiceOver用に`accessibilityLabel`を別途付与）
                HStack(alignment: .center, spacing: 12) {
                    if !viewModel.repeatsEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("日付")
                            DatePicker("", selection: $viewModel.onceDate, displayedComponents: .date)
                                .labelsHidden()
                                .tint(Color.appLeafText)
                        }
                        .transition(.opacity)
                    }
                    Spacer(minLength: 12)
                    Text("繰り返す")
                        .font(.appFont(.body, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    Toggle("", isOn: $viewModel.repeatsEnabled.animation(DesignTokens.completionAnimation))
                        .labelsHidden()
                        .tint(Color.appLeaf)
                        .accessibilityLabel("繰り返す")
                }

                if viewModel.repeatsEnabled {
                    InkTabSwitcher(
                        options: [(RepeatType.daily, "毎日"), (RepeatType.weekly, "曜日指定")],
                        selection: $viewModel.repeatType,
                        distributeEvenly: true
                    )
                    .padding(.top, 6)
                    if viewModel.repeatType == .weekly {
                        WeekdaySelector(selectedDays: Binding(
                            get: { viewModel.repeatDays },
                            set: {
                                viewModel.repeatDays = $0
                                viewModel.validationErrors.removeValue(forKey: .weekdays)
                            }
                        ), condition: viewModel.weekdayCondition, excludedDays: viewModel.excludedWeekdays)
                            .padding(.top, 4)
                        WeeklyDayConditionPicker(selection: Binding(
                            get: { viewModel.weekdayCondition }, set: { viewModel.setWeekdayCondition($0) }
                        ))
                        if viewModel.weekdayCondition == .businessDaysOnly {
                            Text(WeeklyDayCondition.businessDaysDescription).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let notice = viewModel.weekdayConditionNotice {
                            Text(notice).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let error = viewModel.businessDaysError ?? viewModel.validationErrors[.weekdays] {
                            errorText(error)
                        }
                    }
                    if let notice = viewModel.excludedWeekdayNotice {
                        Text(notice).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if viewModel.repeatType == .daily, !viewModel.stillExcludedWeekdays.isEmpty {
                            Button("\(viewModel.stillExcludedWeekdays.map(\.shortLabel).joined(separator: "・"))曜を戻す") {
                                viewModel.restoreExcludedWeekdays()
                            }
                            .font(.appFont(.footnote, weight: .bold))
                            .foregroundStyle(Color.appLeafText)
                            .frame(minHeight: 44)
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 約束の時間（FR-06〜08。2026-07-30：「誓いの時間」から改称）

    private var protectedTimeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $viewModel.isProtectedTime.animation(DesignTokens.completionAnimation)) {
                Text("約束の時間にする")
                    .font(.appFont(.body, weight: .regular))
                    .foregroundStyle(Color.appInk)
            }
            .tint(Color.appLeaf)

            if viewModel.isProtectedTime {
                HStack(alignment: .top, spacing: 12) {
                    NotifyTimesCard(
                        icon: "bell",
                        title: "事前通知",
                        timingSuffix: "前",
                        minutes: $viewModel.preNotifyMinutesList
                    )
                    NotifyTimesCard(
                        icon: "arrow.triangle.2.circlepath",
                        title: "フォローアップ通知",
                        timingSuffix: "後",
                        minutes: $viewModel.followUpMinutesList
                    )
                }
                .transition(.opacity)
                NagPicker(nag: $viewModel.nag)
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

    init(initialDate: Date = Date(), service: FirestoreService = .shared, onSaved: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: ScheduleFormViewModel(firestoreService: service, targetDate: initialDate))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            ScheduleFormView(viewModel: viewModel, onSaved: onSaved)
        }
    }
}

/// カテゴリをカテゴリ色のドットとして横並びに表示するピッカー。
/// 2026-07-30改訂：3Dの「インク壺」イラスト（`InkPotIcon`）から、色ドットのみのシンプルな
/// 表現に簡略化した（ユーザーがHomeView（SCR-03）のカテゴリ表示簡略化案「C. 色ドットのみ」を
/// 選択したことに伴い、SCR-04の同じカテゴリ選択UIにも揃えた）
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
                            Circle()
                                .fill(Color(hex: category.colorHex))
                                .frame(width: 38, height: 38)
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
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .animation(DesignTokens.completionAnimation, value: isSelected)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// `WeekdaySelector`は2026-08-07にFR-22（アプリロック対象曜日設定）との共有のため
// `Views/Components/WeekdaySelector.swift`へ切り出した（見た目・挙動は変更なし）

// MARK: - 事前通知・フォローアップの装飾カード（2026-07-22追加。2026-08-01：ホイールピッカー化。
// 2026-08-04：横並びレイアウト＋「通知時間」への改称。同日、トグル・回数概念を廃止し「＋」で
// 個別の時刻を追加していく方式に全面刷新）

/// 「通知時間」の配列（`preNotifyMinutesList`/`followUpMinutesList`）を、和紙質感のカードに
/// アイコン付きラベルを添えて表示する。トグルはなく、**配列が空＝OFF、1件以上＝ON**を表す。
///
/// 2026-08-04（8回目）：ユーザーから「トグル・説明文・回数の概念そのものが不要」との要望を受け、
/// 「＋」ボタンで時刻を1件ずつ追加していく方式に全面刷新した。
/// - 「＋」タップ：配列末尾にデフォルト15分の要素を追加すると同時に、そのホイールピッカーを
///   自動展開する（`editingIndex`をその新要素のインデックスにする）
/// - 追加済みチップをタップ：そのインデックスのホイールピッカーを再展開して値を変更できる
/// - チップの「×」：その1件を削除する（＋で増やせるのに減らす手段がないのはUX上の欠陥のため、
///   プロのUIデザイナーとしての判断で追加した）
/// - ホイールピッカーは常に1つだけ開く（`editingIndex`は単一のOptional）。チップの「値」部分と
///   「×」削除ボタンは、ボタンの入れ子（SwiftUIで正しく反応しないことがある）を避けるため
///   `HStack`内の兄弟`Button`として分離して配置している
/// - 上限10件（旧`preNotifyCount`の上限を踏襲）。上限に達すると「＋」ボタンは非表示になる
/// - ブロック見出し（アイコン＋タイトル）はトグルの見出しではなくなったため、他のフィールド
///   ラベル（カテゴリ・開始時刻等）と同じ`.caption`・`tracking(1)`・`appInkMuted`スタイルに変更した
private struct NotifyTimesCard: View {
    let icon: String
    let title: String
    /// 通知時間の値に付ける方向のサフィックス（事前通知＝「前」・フォローアップ通知＝「後」）
    let timingSuffix: String
    @Binding var minutes: [Int]

    @State private var editingIndex: Int?

    private static let options = Array(stride(from: 5, through: 60, by: 5))
    private static let defaultMinutes = 15
    private static let maxCount = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.appLeafText)
                Text(title)
                    .font(.appFont(.footnote))
                    .tracking(1)
                    .foregroundStyle(Color.appInkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if !minutes.isEmpty {
                VStack(spacing: 6) {
                    ForEach(Array(minutes.indices), id: \.self) { index in
                        chipRow(index: index)
                    }
                }
            }

            if let editingIndex, minutes.indices.contains(editingIndex) {
                Picker(title, selection: Binding(
                    get: { minutes[editingIndex] },
                    set: { minutes[editingIndex] = $0 }
                )) {
                    ForEach(Self.options, id: \.self) { value in
                        Text("\(value)分\(timingSuffix)").tag(value)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 120)
                doneButton { withAnimation { self.editingIndex = nil } }
            }

            if minutes.count < Self.maxCount {
                addButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// 追加済みの1件を表す行。値タップで編集、「×」で削除（入れ子Buttonを避け兄弟`Button`にする）
    private func chipRow(index: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                Haptics.impact(.light)
                withAnimation { editingIndex = (editingIndex == index) ? nil : index }
            } label: {
                Text("\(minutes[index])分\(timingSuffix)")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInk)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.impact(.light)
                remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.appInkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(minutes[index])分\(timingSuffix)の通知を消す")
        }
        .padding(.leading, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.appCard)
        )
    }

    private var addButton: some View {
        Button(action: addTime) {
            HStack(spacing: 4) {
                Image(systemName: "plus.circle.fill")
                Text("追加")
            }
            .font(.appFont(.footnote, weight: .bold))
            .foregroundStyle(Color.appLeafText)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func addTime() {
        Haptics.impact(.light)
        minutes.append(Self.defaultMinutes)
        withAnimation { editingIndex = minutes.count - 1 }
    }

    private func remove(at index: Int) {
        withAnimation {
            minutes.remove(at: index)
            if editingIndex == index {
                editingIndex = nil
            } else if let current = editingIndex, current > index {
                editingIndex = current - 1
            }
        }
    }

    /// ホイールピッカーを閉じる「完了」ボタン(SCR-12の`AppLockView.doneButton`と同じ見た目)
    private func doneButton(action: @escaping () -> Void) -> some View {
        Button("完了", action: action)
            .font(.appFont(.footnote, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.appButton))
    }
}

/// 開始するまでの催促（FR-29）。間隔を選ぶと入り、もう一度押すと切れる
private struct NagPicker: View {
    @Binding var nag: PromiseNag?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("開始するまで繰り返す", systemImage: "bell")
                .font(.appFont(.footnote))
                .foregroundStyle(Color.appInkMuted)
            HStack(spacing: 8) {
                ForEach(PromiseNag.intervals, id: \.self) { minutes in
                    chip("\(minutes)分おき", isSelected: nag?.everyMinutes == minutes) {
                        nag = nag?.everyMinutes == minutes ? nil : PromiseNag(everyMinutes: minutes, times: nag?.times ?? PromiseNag.standard.times)
                    }
                }
            }
            if let nag {
                HStack(spacing: 8) {
                    ForEach(PromiseNag.counts, id: \.self) { times in
                        chip("\(times)回まで", isSelected: nag.times == times) { self.nag?.times = times }
                    }
                }
            }
        }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.impact(.light)
            withAnimation(DesignTokens.completionAnimation) { action() }
        } label: {
            Text(title)
                .font(.appFont(.subheadline))
                .foregroundStyle(isSelected ? Color.white : Color.appInk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous)
                    .fill(isSelected ? Color.appButton : Color.appPaper))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
