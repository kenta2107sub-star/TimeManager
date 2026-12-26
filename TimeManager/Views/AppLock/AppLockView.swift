import SwiftUI
import UIKit
import FamilyControls
import DeviceActivity
import ManagedSettings  // 2026-08-07：`ApplicationToken`/`ActivityCategoryToken`は`ManagedSettings`の
                        // typealias（`FamilyControls`ではない）のため、`makeFilter(now:)`で明示的に
                        // 型名を書いている箇所にこのimportが必要（実機ビルドで発覚）

/// SCR-12 アプリロック画面（FR-22。2026-07-29新設）。Screen Time連携によるアプリ利用制限の
/// 権限リクエスト・対象アプリ選択・予算設定を行う。
///
/// 権限状態（`notDetermined`/`denied`/`approved`）で画面全体を出し分ける：`notDetermined`は
/// 「権限をリクエスト」ボタンのみ、`denied`は拒否メッセージのみ（文言は実機確認で「設定アプリの
/// 『TimeManager』からスクリーンタイムのアクセスを許可してください」に訂正済み）、`approved`は
/// 権限UI自体を表示せず枠一覧を表示する。
///
/// 2026-08-05（複数枠対応・全面改訂）：ロック対象を複数の独立した「枠」として持てるようにした
/// ユーザー要望に対応し、単一の対象アプリ・予算・ペナルティのセット＋①今日の状態／②設定の
/// 2ブロック構成から、**「①今日の状態」（`active.frames`ぶんのカード一覧）＋「＋ 枠を追加」**
/// という構成に全面改訂した。旧②設定ブロック（draftを読み取り専用で要約表示するブロック）は
/// 廃止し、「編集」の起点は各枠カードのタップに一本化した。
///
/// 2026-08-07（実機確認後・ユーザー要望）：残り時間ゲージは当初カード一覧の下に別ブロックとして
/// 配置していたが、「各カードの中にゲージを入れてほしい」との要望を受け、**単一の
/// `DeviceActivityReport`をカード一覧の背景に重ねて表示する**方式に変更した（Apple公式が
/// 複数の`DeviceActivityReport`を画面に同時配置することを非推奨としているため、枠ごとに個別の
/// レポートは配置できない。詳細はdetailed_design.md 7-5参照）。この方式はカード側・拡張側の
/// 行の高さを完全に一致させる必要があるため、両方が固定高さ（`AppLockLayoutMetrics`参照）に
/// なった。これに伴い、カードの高さが変わってしまう「前日の遅れ」のインライン展開（タップで
/// 開閉）は廃止し、タップで別画面（`FrameDelayBreakdownDetailView`）に遷移する方式に変更した。
struct AppLockView: View {
    @StateObject private var viewModel: AppLockViewModel
    @State private var reservationToCancel: ScheduledLockFrame?

    @MainActor
    init(viewModel: AppLockViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? AppLockViewModel())
    }

    var body: some View {
        content
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("アプリロック")
            .sheet(isPresented: isPresentingFrameEditSheet) {
                AppLockFrameEditSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.isScheduledLockEditorPresented) {
                ScheduledLockFrameEditSheet(viewModel: viewModel)
            }
            .confirmationDialog(
                "この予約を削除しますか？",
                isPresented: Binding(
                    get: { reservationToCancel != nil },
                    set: { if !$0 { reservationToCancel = nil } }
                ),
                titleVisibility: .visible,
                presenting: reservationToCancel
            ) { frame in
                Button("削除", role: .destructive) {
                    viewModel.cancelScheduledLockReservation(frame)
                }
                Button("キャンセル", role: .cancel) {}
            } message: { frame in
                if let range = frame.dateRange {
                    Text("\(range.start.formatted(date: .abbreviated, time: .shortened)) 〜 \(range.end.formatted(date: .abbreviated, time: .shortened))")
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.authorizationStatus {
        case .notDetermined:
            notDeterminedView
        case .denied:
            deniedView
        case .approved:
            approvedView
        @unknown default:
            notDeterminedView
        }
    }

    // MARK: - 初回インストール直後（2026-07-30新設）

    /// 権限が`notDetermined`の間はこのボタンのみを表示し、枠一覧は一切表示しない
    private var notDeterminedView: some View {
        VStack {
            Spacer()
            Text("選んだアプリの使いすぎを、時間で止めます。使うには、スクリーンタイムの許可が必要です")
                .font(.appFont(.body, weight: .regular))
                .foregroundStyle(Color.appInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.bottom, 20)
            Button("許可に進む") {
                viewModel.requestAuthorization()
            }
            .font(.appFont(.body, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Capsule().fill(Color.appButton))
            .padding(.horizontal, 40)
            Spacer()
        }
    }

    // MARK: - 権限拒否済み（2026-07-30新設・同日文言修正）

    private var deniedView: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("スクリーンタイムの許可がオフのため、ロックが効きません。「設定を開く」から、スクリーンタイムの項目をオンにしてください")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appDuskText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button("設定を開く") {
                openAppSettings()
            }
            .font(.appFont(.body, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 32)
            .padding(.vertical, 12)
            .background(Capsule().fill(Color.appButton))

            Spacer()
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - 通常表示（approved。枠一覧＋追加ボタン）

    private var approvedView: some View {
        let nextReservationEnd = viewModel.nextScheduledLockReservationEnd
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                lockTab("利用上限", tab: .usageLimit)
                lockTab("時間帯ロック", tab: .scheduledLock)
            }
            .background(alignment: .bottom) {
                Rectangle().fill(Color.appInkMuted.opacity(0.2)).frame(height: 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            switch viewModel.selectedTab {
            case .usageLimit:
                List {
                    nowSection
                    if let message = viewModel.usageLimitErrorMessage {
                        Section {
                            OperationResultBanner(message: message, isError: true,
                                                  retry: { viewModel.retryUsageLimitRegistration() })
                        }
                        .listRowBackground(Color.appDestructive.opacity(0.08))
                    }
                    frameListSection
                    if viewModel.canAddFrame {
                        addFrameSection
                    }
                }
                .scrollContentBackground(.hidden)
            case .scheduledLock:
                scheduledLockList
            }
        }
        .task(id: nextReservationEnd) {
            guard let nextReservationEnd else { return }
            await viewModel.reconcileWhenScheduledLockReservationEnds(at: nextReservationEnd)
        }
    }

    private func lockTab(_ title: String, tab: AppLockViewModel.LockTab) -> some View {
        let isSelected = viewModel.selectedTab == tab
        return Button {
            viewModel.selectedTab = tab
        } label: {
            Text(title)
                .font(.appFont(.subheadline, weight: .bold))
                .foregroundStyle(isSelected ? Color.appLeafText : Color.appInkMuted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Rectangle().fill(Color.appLeafText).frame(height: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var scheduledLockList: some View {
        let isDated = viewModel.scheduledLockRepeat == .date
        return List {
            nowSection
            scheduledLockRepeatMenu
            if let error = viewModel.scheduledLockRegistrationError {
                Section {
                    OperationResultBanner(message: error.message, isError: true,
                                          dismiss: { viewModel.clearScheduledLockRegistrationError() })
                }
                .listRowBackground(Color.appDestructive.opacity(0.08))
            }

            Section {
                if viewModel.visibleScheduledLockFrames.isEmpty {
                    Text(isDated ? "予約はまだありません" : "時間帯ロックはまだありません")
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                } else {
                    ForEach(viewModel.visibleScheduledLockFrames) { frame in
                        if let range = frame.dateRange {
                            ScheduledLockReservationCard(frame: frame, range: range) {
                                reservationToCancel = frame
                            }
                        } else {
                            ScheduledLockFrameCard(
                                frame: frame,
                                pendingChange: viewModel.scheduledLockPendingChange(for: frame)
                            ) {
                                viewModel.beginEditingScheduledLockFrame(frame)
                            }
                            if viewModel.scheduledLockPendingChange(for: frame) == .pendingDeletion {
                                Button("削除をやめる") { viewModel.restoreScheduledLockFrame(frame) }
                                    .font(.appFont(.footnote, weight: .bold))
                                    .foregroundStyle(Color.appLeafText)
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(isDated ? "予約済み" : "現在有効な枠")
                    if isDated, viewModel.canAddScheduledLockFrame {
                        Spacer()
                        Button(action: beginAddingScheduledLockFrame) {
                            Label("枠を追加", systemImage: "plus")
                                .font(.appFont(.footnote, weight: .bold))
                                .foregroundStyle(Color.appLeafText)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            if !isDated, viewModel.canAddScheduledLockFrame {
                Section {
                    Button(action: beginAddingScheduledLockFrame) {
                        HStack {
                            Spacer()
                            Label("枠を追加", systemImage: "plus.circle.fill")
                                .font(.appFont(.body, weight: .bold))
                                .foregroundStyle(Color.appLeafText)
                            Spacer()
                        }
                    }
                }
                .listRowBackground(Color.appCard)
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// 今日に関わるロックを、種類に関わらず1か所にまとめる（詳細設計14-5）
    @ViewBuilder
    private var nowSection: some View {
        if !viewModel.activeFrames.isEmpty || !viewModel.scheduledLockActiveFrames.isEmpty {
            Section("いまのロック") {
                TimelineView(.everyMinute) { context in
                    let locks = viewModel.nowLocks(at: context.date)
                    VStack(alignment: .leading, spacing: 12) {
                        if locks.isEmpty {
                            Text("今日のロックはありません").foregroundStyle(Color.appInkMuted)
                        }
                        ForEach(locks) { lock in
                            VStack(alignment: .leading, spacing: 4) {
                                SelectedAppsIconRow(selection: lock.selection)
                                Text(lock.text)
                                    .fontWeight(lock.isLocked ? .bold : .regular)
                                    .foregroundStyle(lock.isLocked ? Color.appDuskText : Color.appInk)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .font(.appFont(.subheadline, weight: .regular))
                }
            }
            .listRowBackground(Color.appCard)
        }
    }

    private var scheduledLockRepeatMenu: some View {
        Menu {
            ForEach(AppLockViewModel.ScheduledLockRepeat.allCases, id: \.self) { option in
                Button {
                    viewModel.selectScheduledLockRepeat(option)
                } label: {
                    if option == viewModel.scheduledLockRepeat {
                        Label(option.rawValue, systemImage: "checkmark")
                    } else {
                        Text(option.rawValue)
                    }
                }
            }
        } label: {
            HStack {
                Text("繰り返し").foregroundStyle(Color.appInk)
                Spacer()
                Text(viewModel.scheduledLockRepeat.rawValue)
                Image(systemName: "chevron.down").font(.caption)
            }
            .foregroundStyle(Color.appLeafText)
        }
        .accessibilityLabel("繰り返し")
        .accessibilityValue(viewModel.scheduledLockRepeat.rawValue)
        .listRowBackground(Color.appCard)
    }

    private func beginAddingScheduledLockFrame() {
        Haptics.impact(.light)
        viewModel.beginAddingScheduledLockFrame()
    }

    // MARK: - ①今日の状態（枠カード一覧＋残り時間ゲージ。2026-08-05新設。2026-08-07：ゲージを
    // カード一覧の背景に重ねる方式に変更）

    private var frameListSection: some View {
        Section {
            if viewModel.activeFrames.isEmpty {
                Text("まだ枠がありません")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                    .listRowBackground(Color.appCard)
            } else {
                ZStack(alignment: .top) {
                    // 背面：モード・アイコン・前日の遅れへの導線を持つカード本体（自前の不透明な
                    // 背景を持つ）。各カードの高さは`AppLockLayoutMetrics.frameCardHeight`で
                    // 固定し、前面のゲージ行と一致させる
                    VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
                        ForEach(viewModel.activeFrames) { frame in
                            // ⚠️ 2026-08-13バグ修正（2回目）：`Button`でカード全体（`NavigationLink`を
                            // 含む）を包む1回目の修正では直らなかった（`NavigationLink`を`Button`の
                            // labelへ入れ子にする構成自体がSwiftUIでは未定義に近い挙動になり、
                            // タップが依然届かないうえ「合計◯分」の表示位置もおかしくなる副作用が
                            // 実機で確認された）。`AppLockFrameInfoCard`内部で「編集を開くタップ領域
                            // （背面のColor.clear）」と「前日の遅れのNavigationLink（前面の兄弟要素）」
                            // をZStackの兄弟同士にし、`NavigationLink`側は`allowsHitTesting`を
                            // 明示的に外さないことで自分の領域のタップを正しく受け取れるようにした
                            // （`onTap`クロージャで`beginEditing`を渡す設計に変更。詳細はカード側の
                            // 実装コメント参照）
                            //
                            // ⚠️ 2026-08-13バグ修正（4回目）：上記のZStack兄弟要素分離でも直らず
                            // （タップすると詳細ではなく編集モーダルが開いてしまうことが実機で判明）、
                            // ZStackで領域が重なる兄弟要素同士のタップ優先度に頼る設計自体を廃止した。
                            // `onTap`クロージャを渡す構成は変わらないが、`AppLockFrameInfoCard.body`側を
                            // ZStackからHStackへ変更し、編集タップ領域と`rightSideInfo`を構造的に
                            // 重ならない領域へ分離した（詳細はカード側の実装コメント参照）
                            AppLockFrameInfoCard(
                                frame: frame,
                                delayBreakdown: viewModel.yesterdayDelayBreakdownByFrameId[frame.id] ?? [],
                                todayAllowance: viewModel.todayAllowance(for: frame),
                                pendingChange: viewModel.pendingChange(for: frame),
                                onTap: { beginEditing(frame) }
                            )
                            .frame(height: AppLockLayoutMetrics.cardHeight(for: frame.mode))
                        }
                    }

                    // 前面：全active枠を合算した単一DeviceActivityReport（拡張内部で枠ごとに
                    // 再集計したゲージ一覧を描画する）。ゲージ自体は各行の下半分にのみ描画され
                    // 上半分は透明なため、背面のカード上部（モード・アイコン・遅れへの導線）は
                    // 隠れずに見える。タップはすべて`allowsHitTesting(false)`で背面のカードへ通す
                    //
                    // ⚠️ 2026-08-07修正：当初はこの2つを逆順（ゲージが背面）で配置していたが、
                    // カード側が全域を覆う不透明な背景を持つため、ZStackの重なり順（後に書いた
                    // 方が手前に描画される）によりゲージが完全に隠れて見えなくなっていた
                    // （実機確認で発見）。カードを先・ゲージを後に書く順序に入れ替えて解消した
                    remainingGaugeOverlay
                        .allowsHitTesting(false)
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        } header: {
            Text("今日の状態")
        } footer: {
            if !viewModel.activeFrames.isEmpty {
                Text("本日の実使用時間を反映した残り時間です。60秒ごとに自動更新されます")
                    .font(.appFont(.caption2, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }

    /// カードタップで編集モーダルを開く（2026-08-05新設）。編集対象はdraft側の同idの枠
    /// （今日すでに一度編集済みならその内容、まだなら`active`のコピー）を渡す
    private func beginEditing(_ activeFrame: AppLockFrame) {
        Haptics.impact(.light)
        let draftFrame = viewModel.draftFrames.first { $0.id == activeFrame.id } ?? activeFrame
        viewModel.beginEditing(draftFrame)
    }

    // MARK: - 残り時間（全active枠を合算した単一DeviceActivityReport。2026-08-05新設）

    /// 本日の実使用時間を反映した残り時間ゲージ一覧（2026-07-29追加。2026-08-05：単一ゲージから
    /// 拡張内部で枠ごとに再集計するリストへ全面改訂。2026-08-07：独立したセクションから
    /// カード一覧の背景オーバーレイへ変更）。`DeviceActivityReport`は自動更新されないため、
    /// `TimelineView`で60秒ごとにfilterを再構築し再描画をトリガーする（`RecordDetailPanel`の
    /// ストップウォッチ表示と同じ手法。detailed_design.md 7-5参照）
    ///
    /// ⚠️ 2026-08-07修正：`ZStack`は各子ビューを「自分自身の理想サイズ」で配置するため、
    /// `DeviceActivityReport`にサイズ指定がないと、兄弟の`VStack`（カード一覧）がどれだけ
    /// 大きくても本ビューは0サイズのまま描画され実質的に表示されない（実機確認で発見）。
    /// カード一覧と同じ高さ（`totalFrameListHeight`）を明示することで解消する
    private var remainingGaugeOverlay: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            DeviceActivityReport(.remainingScreenTime, filter: makeFilter(now: context.date))
        }
        .id(viewModel.usageLimitErrors.keys.map(\.uuidString).sorted())
        .frame(maxWidth: .infinity)
        .frame(height: totalFrameListHeight)
    }

    /// カード一覧全体の高さ（2026-08-07新設）。`remainingGaugeOverlay`に明示的なサイズを
    /// 与えるために、`AppLockFrameInfoCard`の固定高さ×枚数＋カード間の余白から算出する
    private var totalFrameListHeight: CGFloat {
        let count = viewModel.activeFrames.count
        guard count > 0 else { return 0 }
        return viewModel.activeFrames.reduce(0) { $0 + AppLockLayoutMetrics.cardHeight(for: $1.mode) }
            + CGFloat(count - 1) * AppLockLayoutMetrics.frameCardSpacing
    }

    /// 全active枠の対象アプリ・カテゴリを合算したfilterを作る（2026-08-05新設。技術前提
    /// 「DeviceActivityReportを画面内に複数同時にインスタンス化することは避ける」に対応するため、
    /// 枠ごとに個別のfilterを持つ複数のDeviceActivityReportは配置しない）
    private func makeFilter(now: Date) -> DeviceActivityFilter {
        let startOfDay = Calendar.current.startOfDay(for: now)
        let apps = viewModel.activeFrames.reduce(into: Set<ApplicationToken>()) {
            $0.formUnion($1.restrictedSelection.applicationTokens)
        }
        let categories = viewModel.activeFrames.reduce(into: Set<ActivityCategoryToken>()) {
            $0.formUnion($1.restrictedSelection.categoryTokens)
        }
        let websites = viewModel.activeFrames.reduce(into: Set<WebDomainToken>()) {
            $0.formUnion($1.restrictedSelection.webDomainTokens)
        }
        return DeviceActivityFilter(
            segment: .daily(during: DateInterval(start: startOfDay, end: now)),
            users: .all,
            devices: .init([.iPhone]),
            applications: apps,
            categories: categories,
            webDomains: websites
        )
    }

    // MARK: - ＋ 枠を追加（2026-08-05新設。ERR-18：draft.framesが10件でボタン自体を非表示）

    private var addFrameSection: some View {
        Section {
            Button {
                Haptics.impact(.light)
                viewModel.beginAddingFrame()
            } label: {
                HStack {
                    Spacer()
                    Label("枠を追加", systemImage: "plus.circle.fill")
                        .font(.appFont(.body, weight: .bold))
                        .foregroundStyle(Color.appLeafText)
                    Spacer()
                }
            }
        }
        .listRowBackground(Color.appCard)
    }

    // MARK: - 編集モーダルの表示制御（2026-08-05新設）

    /// `editingFrame`（既存枠の編集）または`isSelectingModeForNewFrame`（新規追加のモード選択中）
    /// のいずれかが`true`の間シートを表示する。スワイプ等で閉じられた場合は`closeEditSheet()`で
    /// ViewModel側の状態も揃える
    private var isPresentingFrameEditSheet: Binding<Bool> {
        Binding(
            get: { viewModel.editingFrame != nil || viewModel.isSelectingModeForNewFrame },
            set: { isPresented in
                if !isPresented { viewModel.closeEditSheet() }
            }
        )
    }
}

// MARK: - 枠カード（2026-08-05新設。2026-08-07：自前の背景を持つ固定高さカードに変更）

/// 枠1件ぶんの情報カード：モード・対象アプリのアイコン一覧・（`timeLimitWithDelay`のみ）
/// 前日の遅れへの導線。カード自体のタップは`AppLockView.beginEditing(_:)`が処理する。
///
/// 2026-08-07：残り時間ゲージ（背景に重なる単一`DeviceActivityReport`）と高さを一致させる
/// 必要があるため、`.background()`で自前の角丸背景を持つ固定高さカードに変更した（以前は
/// `List`の`.listRowBackground`に頼っていたが、複数カードを1つのZStackにまとめたことで
/// 各カード自身が背景を持つ必要がある）。上部にテキスト、下部（背景ゲージと重なる領域）は
/// あえて空けている
private struct AppLockFrameInfoCard: View {
    let frame: AppLockFrame
    let delayBreakdown: [DelayBreakdownItem]
    /// 今日の上限。今日が対象の曜日でなければ`nil`
    let todayAllowance: Int?
    /// カードに「翌日反映予定」／「翌日削除予定」バッジを表示するかどうか（2026-08-07新設。
    /// ユーザー要望：編集を確定した後、リスト画面に戻っても見た目が変わらず「保存されたか
    /// 分からない」との指摘を受け、確認ダイアログ〔`AppLockFrameEditSheet`〕とあわせて
    /// カード側にも常時表示のバッジを追加した）
    let pendingChange: PendingFrameChange?
    /// 2026-08-13新設：カードタップで編集モーダルを開く処理を呼び出し元（`AppLockView`）から
    /// 受け取る。以前は呼び出し元が`.onTapGesture`/`Button`でカード全体を包んでいたが、
    /// カード内部の`NavigationLink`（「前日の遅れ」）のタップと競合したため、タップ領域の
    /// 設計自体をこのカード内部に持たせる方式に変更した（下記`body`参照）
    let onTap: () -> Void

    /// 今日がこの枠の対象曜日かどうか（2026-08-07新設）。`Date.weekday`拡張を直接使う
    /// （このカードはstruct自体が軽量な表示専用のため、ViewModelを介さず自己完結で判定する）
    private var isActiveToday: Bool { frame.activeWeekdays.contains(Date().weekday) }

    /// 2026-08-13バグ修正（4回目）で新設：「前日の遅れ」タップ時のシート表示状態。カード（枠）
    /// ごとに独立したstructインスタンスが持つため、行ごとに独立して開閉する
    @State private var showingDelayDetail = false

    /// ⚠️ 2026-08-13バグ修正（4回目・根本原因判明）：2回目の修正は、ZStackで領域が重なる
    /// 兄弟要素同士（背面のColor.clearタップ領域／前面のNavigationLink）の間で「後に書いた方
    /// （手前）がタップを受け取る」という前提に頼っていたが、実機確認で「矢印をタップすると
    /// 前日の遅れの詳細ではなく編集モーダルが開いてしまう」ことが判明し、背面のColor.clearが
    /// 依然タップを奪っていたと分かった（`debugging-approach`スキルの「3回直らなければ止まる」
    /// 原則に従いユーザーへ相談し、方針転換の承認を得た）。ZStackで領域が重なる兄弟要素同士の
    /// タップ優先度はSwiftUI上信頼できないと判断し、構造自体をHStackに変更して「編集タップ領域
    /// （左：モード名・アイコン等）」と「`rightSideInfo`（右：対象曜日・前日の遅れ）」を
    /// **そもそも重ならない領域**に分離した。これによりタップ優先度に依存せず確実に分離できる
    var body: some View {
        VStack(alignment: .leading, spacing: AppLockLayoutMetrics.formulaSpacing) {
            summary
                .frame(height: AppLockLayoutMetrics.frameCardHeight - 32)
            if frame.mode == .timeLimitWithDelay {
                formula
                    .frame(height: AppLockLayoutMetrics.formulaHeight)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.appCard))
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(modeLabel)
                        .font(.appFont(.body, weight: .bold))
                        .foregroundStyle(Color.appInk)
                    if !isActiveToday {
                        offDayBadge
                    }
                    if let pendingChange {
                        pendingChangeBadge(pendingChange)
                    }
                }

                SelectedAppsIconRow(selection: frame.restrictedSelection)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("枠を編集します")

            // 2026-08-13改訂：対象曜日・前日の遅れを、ゲージ（拡張側`RemainingGaugeListView`が
            // 左寄せで描画する120x120のリング）の右側にまとめて縦に並べる。対象曜日が上・
            // 前日の遅れが下の順（ユーザー要望）。以前は「前日の遅れ」を左側の縦積みに、
            // 「対象曜日」を右下に別々に配置していたが、見た目を統一してほしいとの指摘を受け、
            // 同じ右側ブロックにまとめた。2026-08-13・2回目：右下ではなく右側の垂直中央に配置し
            // （`ZStack`のalignmentを`.bottomTrailing`→`.trailing`に変更）、各ブロック内の
            // ラベル・内容は`.trailing`ではなく`.leading`寄せに変更した（ユーザー要望）。
            // ゲージ自体は拡張のサンドボックス内で描画されるためこのカード側から座標を合わせる
            // ことはできないが、ゲージは常に左寄せ・カード幅より十分小さいため、カード右側に
            // このブロックを置けば重ならずに収まる。2026-08-13・4回目：`ZStack`→`HStack`への
            // 変更後も、`HStack(alignment: .center)`は左側VStack（`Spacer`で行の全高まで伸びる）
            // に対してこのブロックを垂直中央に配置するため、見た目は変更前と同じになる
            rightSideInfo
                .padding(.trailing, 4)
        }
    }

    /// ⚠️ 2026-08-13バグ修正（3回目）：`delaySection`（`timeLimitWithDelay`モードのみ）が
    /// 加わると、このブロックがゲージ（左寄せ・120pt円）と重なって表示される不具合が実機で発覚
    /// した。`weekdaysIndicator`単体（`timeLimitOnly`モード）では起きず、`delaySection`を
    /// 含む場合のみ再現したことから、`delaySection`内`NavigationLink`のlabelに付けていた
    /// `.fixedSize()`（前回・2026-08-13の1つ前の修正で追加）が、親の`VStack`の幅計算を
    /// 意図しない形で変えてしまい、`ZStack`の`.trailing`寄せが効かなくなっていたと判断した
    /// （このセッションで以前発生したLive Activityの`.fixedSize()`起因の重なりバグと同種の
    /// パターン）。`.fixedSize()`を削除し、代わりにこのブロック自体に固定幅（`150pt`。
    /// 曜日バッジ7個分の実測幅`144pt`に余裕を持たせた値）を明示することで、内部の要素が何を
    /// しても列全体の幅が揺れないようにした
    private var rightSideInfo: some View {
        VStack(alignment: .leading, spacing: 20) {
            weekdaysIndicator
                .allowsHitTesting(false)
        }
        .frame(width: 150, alignment: .leading)
    }

    /// 2026-08-12新設・2026-08-13改訂：対象曜日（`frame.activeWeekdays`）を表示する。
    /// 当初は「月火水木金土日」の1行テキストで対象日だけ色を変えていたが、「編集画面
    /// （`WeekdaySelector`）と同じように丸で囲ってほしい」との指摘を受け、`WeekdaySelector`と
    /// 同じ配色（対象＝appLeaf〜appLeafDeepのグラデーション塗りつぶし＋白文字、対象外＝appPaper
    /// 塗りつぶし＋appInkFaint枠線）の読み取り専用の小さな丸バッジ（18pt）に変更した
    /// （`WeekdaySelector`自体はタップ操作・30pt固定のため、この読み取り専用表示にはサイズを
    /// 縮小したうえで見た目だけを揃えた別実装とした）。2026-08-13・2回目：ラベル・バッジ列とも
    /// `.trailing`→`.leading`寄せに変更（ユーザー要望）
    private var weekdaysIndicator: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("対象曜日")
                .font(.appFont(.caption2, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
            HStack(spacing: 3) {
                ForEach(Weekday.allCases) { day in
                    let isActive = frame.activeWeekdays.contains(day)
                    Text(day.shortLabel)
                        .font(.appFont(.caption2, weight: .bold))
                        .frame(width: 18, height: 18)
                        .background {
                            if isActive {
                                Circle().fill(
                                    LinearGradient(
                                        colors: [.appButton, .appButtonDeep],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            } else {
                                Circle().fill(Color.appPaper)
                            }
                        }
                        .foregroundStyle(isActive ? Color.white : Color.appInkMuted)
                        .overlay(Circle().stroke(Color.appInkFaint, lineWidth: isActive ? 0 : 1))
                        .clipShape(Circle())
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("対象曜日、" + Weekday.allCases.filter(frame.activeWeekdays.contains).map(\.shortLabel).joined(separator: "、"))
    }

    private var modeLabel: String {
        switch frame.mode {
        case .timeLimitOnly: return "時間だけで止める"
        case .timeLimitWithDelay: return "遅れた分を引く"
        }
    }

    private var totalDelayMinutes: Int {
        delayBreakdown.reduce(0) { $0 + $1.delayMinutes }
    }

    /// 「翌日反映予定」／「翌日削除予定」バッジ（2026-08-07新設）
    private func pendingChangeBadge(_ change: PendingFrameChange) -> some View {
        Text(change == .pendingDeletion ? "翌日削除予定" : "翌日反映予定")
            .font(.appFont(.caption2, weight: .bold))
            .foregroundStyle(Color.appDuskText)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.appDuskText.opacity(0.15)))
    }

    /// 「本日は対象外」バッジ（2026-08-07新設。曜日指定機能）。今日がこの枠の`activeWeekdays`に
    /// 含まれない場合に表示する。ゲージ自体の「本日は対象曜日ではありません」表示は拡張側
    /// （`RemainingScreenTimeReport.swift`）が担当する
    private var offDayBadge: some View {
        Text("本日は対象外")
            .font(.appFont(.caption2, weight: .bold))
            .foregroundStyle(Color.appInkMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.appInkFaint.opacity(0.5)))
    }

    /// 今日の上限を、計算と内訳ごと見せる（詳細設計14-5）。押すと内訳をすべて出す
    private var formula: some View {
        Button { showingDelayDetail = true } label: {
            VStack(alignment: .leading, spacing: 3) {
                if let todayAllowance {
                    (Text("今日の上限 ").font(.appFont(.footnote, weight: .regular)) + Text("\(todayAllowance)分").font(.appFont(.body, weight: .bold)))
                        .foregroundColor(Color.appInk)
                    Text(AppLockStatusText.formula(base: frame.baseBudgetMinutes, delay: totalDelayMinutes, allowance: todayAllowance))
                        .foregroundStyle(Color.appInkMuted)
                } else {
                    Text("今日は対象の曜日ではありません").foregroundStyle(Color.appInkMuted)
                }
                if delayBreakdown.isEmpty {
                    Text("前日に約束の時間はありませんでした").foregroundStyle(Color.appInkMuted)
                }
                ForEach(delayBreakdown.sorted { $0.delayMinutes > $1.delayMinutes }.prefix(2)) { item in
                    HStack {
                        Text(item.title).foregroundStyle(Color.appInk)
                        Spacer(minLength: 8)
                        Text(item.label).monospacedDigit().foregroundStyle(item.delayMinutes > 0 ? Color.appDuskText : Color.appInkMuted)
                    }
                }
                if delayBreakdown.count > 2 {
                    Text("ほか\(delayBreakdown.count - 2)件の内訳を見る").fontWeight(.bold).foregroundStyle(Color.appLeafText)
                }
            }
            .font(.appFont(.caption, weight: .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            // カードの高さは円グラフの拡張と合わせて固定のため、文字の拡大に上限を付ける。全部の内訳は押すと読める
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.appPaper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(delayBreakdown.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityHint(delayBreakdown.isEmpty ? "" : "内訳をすべて表示します")
        .sheet(isPresented: $showingDelayDetail) {
            NavigationStack {
                FrameDelayBreakdownDetailView(breakdown: delayBreakdown, missedPenaltyMinutes: frame.missedPenaltyMinutes ?? 0)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("閉じる") { showingDelayDetail = false }
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
            }
        }
    }
}

/// 「前日の遅れ」タップ時に開く内訳一覧（2026-08-07新設。枠カードのインライン展開を
/// 廃止した代わりの遷移先。カードの高さを固定に保つための変更。2026-08-13・4回目：
/// `NavigationLink`によるpush遷移から`.sheet`表示に変更したため、呼び出し側（`delaySection`）で
/// `NavigationStack`に包んで表示する。`navigationTitle`等の指定はこのView自身が持ったままでよい）
private struct FrameDelayBreakdownDetailView: View {
    let breakdown: [DelayBreakdownItem]
    let missedPenaltyMinutes: Int

    private var raisedPenalty: Int? {
        breakdown.first { $0.kind == .missed && $0.delayMinutes > missedPenaltyMinutes }?.delayMinutes
    }

    var body: some View {
        List {
            ForEach(breakdown) { item in
                HStack {
                    Text(item.title)
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    Spacer()
                    delayBadge(for: item)
                }
                .listRowBackground(Color.appCard)
            }
            if let raisedPenalty {
                Text("未実施は、この日の一番大きい遅れ（\(raisedPenalty)分）に合わせています")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("前日の遅れ内訳")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// SCR-03の遅れバッジ（`StartStopButton.delayBadge`）と表現を揃えた簡潔なバッジ
    private func delayBadge(for item: DelayBreakdownItem) -> some View {
        let isClean = item.kind == .delay && item.delayMinutes == 0
        return Text(item.label)
            .font(.appFont(.caption, weight: .bold).monospacedDigit())
            .foregroundStyle(isClean ? Color.appLeafText : Color.appDuskText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill((isClean ? Color.appLeafText : Color.appDuskText).opacity(0.15)))
    }
}

// MARK: - 選択済みアプリのアイコン一覧（2026-08-01新設・同日2回目でアイコンのみに変更）

/// 選択済みアプリ・カテゴリをアイコンのみで横並び表示する。`Label(ApplicationToken)`/
/// `Label(ActivityCategoryToken)`はApple公式APIで、bundle identifier等の文字列は取得できないが
/// アイコン・名前は安全に描画できる（requirements.md FR-22技術前提参照）。
/// `.labelStyle(.iconOnly)`で名前部分を隠す：アイコン付きの名前は1文字に省略されて読みにくく、
/// 件数が多いと縦に潰れて見えたため（2026-08-01・2回目、実機スクリーンショットでの指摘）。
/// 件数が多い場合に備え横スクロールにしている。
struct SelectedAppsIconRow: View {
    let selection: FamilyActivitySelection

    var body: some View {
        let appTokens = Array(selection.applicationTokens)
        let categoryTokens = Array(selection.categoryTokens)
        let webDomainTokens = Array(selection.webDomainTokens)
        if !selection.hasTargets {
            Text("対象が選択されていません")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appDuskText)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(appTokens, id: \.self) { token in
                        chip { Label(token) }
                    }
                    ForEach(categoryTokens, id: \.self) { token in
                        chip { Label(token) }
                    }
                    ForEach(webDomainTokens, id: \.self) { token in
                        chip { Label(token) }
                    }
                }
            }
        }
    }

    private func chip<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .labelStyle(.iconOnly)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.appLeafFaint))
            .clipShape(Circle())
    }
}

// MARK: - 「枠を追加/編集」モーダル（2026-08-05新設。旧`AppLockSettingsEditSheet`を置き換える）

/// `CategoryFormSheet`（SCR-07）と同じ`Form`＋`.listRowBackground(Color.appCard)`構成のモーダル。
/// 新規追加時は`viewModel.isSelectingModeForNewFrame`の間モード選択のみを表示し、モードを選ぶと
/// （＝`viewModel.editingFrame`が生成された後）対象アプリ・予算・（`timeLimitWithDelay`のみ）
/// ペナルティのフィールドを表示する。既存枠の編集時は最初から後者のみを表示する
private struct AppLockFrameEditSheet: View {
    @ObservedObject var viewModel: AppLockViewModel

    /// 5分刻みのプリセット値のみを選択させるホイールピッカー（2026-07-29改訂）。
    /// 数値キーボードの`TextField`は`.numberPad`に「完了」ボタンが無くキーボードを閉じられなく
    /// なる不具合が実機で見つかったため、キーボードを使わないこの方式に変更した
    private static let minuteOptions: [Int] = Array(stride(from: 5, through: 300, by: 5))

    /// 確定・削除の前に確認ダイアログを挟むための一時状態（2026-08-07新設）。新規追加は即座に
    /// 反映されるため対象外（既存枠の編集・削除のみ、翌日0:00反映であることを確認してもらう）
    @State private var pendingConfirmAction: PendingConfirmAction?

    private enum PendingConfirmAction {
        case save
        case delete
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isSelectingModeForNewFrame {
                    modeSelectionView
                } else if let frame = viewModel.editingFrame {
                    frameFieldsView(frame: frame)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .tint(Color.appLeafText)
            .navigationTitle(viewModel.isSelectingModeForNewFrame ? "枠を追加" : "枠を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { viewModel.closeEditSheet() }
                        .foregroundStyle(Color.appInkMuted)
                }
                if !viewModel.isSelectingModeForNewFrame {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("確定") {
                            // 既存枠の編集のみ確認ダイアログを挟む。新規追加は即座に反映されるため
                            // 「翌日から」という文言が当てはまらず、ダイアログなしで確定する
                            if let frame = viewModel.editingFrame, isEditingExistingFrame(frame) {
                                pendingConfirmAction = .save
                            } else {
                                viewModel.confirmEditingFrame()
                            }
                        }
                        .foregroundStyle(Color.appLeafText)
                        .disabled(!viewModel.canConfirmEditingFrame)
                    }
                }
            }
            .familyActivityPicker(isPresented: $viewModel.isPickerPresented, selection: pickerSelectionBinding)
            .alert(
                "変更の確認",
                isPresented: Binding(
                    get: { pendingConfirmAction != nil },
                    set: { isPresented in if !isPresented { pendingConfirmAction = nil } }
                ),
                presenting: pendingConfirmAction
            ) { action in
                Button("キャンセル", role: .cancel) { pendingConfirmAction = nil }
                Button(action == .delete ? "削除する" : "保存する", role: action == .delete ? .destructive : nil) {
                    switch action {
                    case .save: viewModel.confirmEditingFrame()
                    case .delete: viewModel.deleteEditingFrame()
                    }
                    pendingConfirmAction = nil
                }
            } message: { action in
                Text(action == .delete
                    ? "明日、アプリを最初に開いたときに消えます。それまではロックが続きます。"
                    : "明日、アプリを最初に開いたときから変わります。")
            }
        }
    }

    // MARK: - モード選択（新規追加のみ。requirements.md Step2.1）

    private var modeSelectionView: some View {
        Form {
            Section("モードを選択") {
                Button {
                    viewModel.selectMode(.timeLimitOnly)
                } label: {
                    modeOptionLabel(title: "時間だけで止める", description: "1日の許容時間だけで制限します")
                }
                Button {
                    viewModel.selectMode(.timeLimitWithDelay)
                } label: {
                    modeOptionLabel(title: "遅れた分を引く", description: "前日の約束の時間の遅れ・未実施ぶんを許容時間から差し引きます")
                }
            }
            .listRowBackground(Color.appCard)
        }
    }

    private func modeOptionLabel(title: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.appFont(.body, weight: .bold))
                .foregroundStyle(Color.appInk)
            Text(description)
                .font(.appFont(.caption, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - 対象アプリ・予算・ペナルティ（requirements.md Step2.2・Step3）

    private func frameFieldsView(frame: AppLockFrame) -> some View {
        Form {
            Section("モード") {
                Picker("モード", selection: modeBinding) {
                    Text("時間だけで止める").tag(AppLockMode.timeLimitOnly)
                    Text("遅れた分を引く").tag(AppLockMode.timeLimitWithDelay)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.appCard)

            Section("対象アプリ") {
                Button {
                    viewModel.isPickerPresented = true
                } label: {
                    HStack {
                        Text("対象アプリを選択")
                            .font(.appFont(.body, weight: .regular))
                            .foregroundStyle(Color.appInk)
                        Spacer()
                        Text("\(selectionCount(frame))件")
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(Color.appInkMuted)
                    }
                }
                SelectedAppsIconRow(selection: frame.restrictedSelection)
                // ERR-17（2026-08-05追加）：選択後に他の枠との重複を検知して表示する
                if viewModel.hasDuplicateSelectionError {
                    Text("このアプリは既に別の枠で使用されています。別のアプリを選択してください")
                        .font(.appFont(.caption, weight: .regular))
                        .foregroundStyle(Color.appDuskText)
                }
            }
            .listRowBackground(Color.appCard)

            // 2026-08-12改訂：「1日の許容時間」「未実施ペナルティ」を別々のSection（縦並び）から
            // 単一Section内のHStack（横並び）に変更した（ユーザー要望）。`frame.mode`によって
            // ペナルティ列の有無が変わるため、`timeLimitOnly`時は許容時間のみが幅いっぱいに表示される
            Section {
                HStack(spacing: 0) {
                    VStack(spacing: 4) {
                        Text("1日の許容時間")
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(Color.appInkMuted)
                        Picker("1日の許容時間", selection: budgetBinding) {
                            ForEach(Self.minuteOptions, id: \.self) { minutes in
                                Text("\(minutes)分").tag(minutes)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                    }
                    .frame(maxWidth: .infinity)

                    if frame.mode == .timeLimitWithDelay {
                        VStack(spacing: 4) {
                            Text("未実施ペナルティ")
                                .font(.appFont(.footnote, weight: .regular))
                                .foregroundStyle(Color.appInkMuted)
                            Picker("未実施ペナルティ", selection: penaltyBinding) {
                                ForEach(Self.minuteOptions, id: \.self) { minutes in
                                    Text("\(minutes)分").tag(minutes)
                                }
                            }
                            .pickerStyle(.wheel)
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            // 対象曜日（2026-08-07新設）。SCR-04（スケジュール登録）と同じ`WeekdaySelector`を再利用する
            Section("対象曜日") {
                WeekdaySelector(selectedDays: weekdaysBinding)
                    .padding(.vertical, 4)
                // ERR-19：1つも選択していない状態で「確定」しようとした場合の案内
                if frame.activeWeekdays.isEmpty {
                    Text("対象曜日が選択されていません。1日以上選択してください")
                        .font(.appFont(.caption, weight: .regular))
                        .foregroundStyle(Color.appDuskText)
                }
            }
            .listRowBackground(Color.appCard)

            // 既存枠の編集時のみ表示する（新規追加中はまだdraftに存在しないため表示しない）
            if isEditingExistingFrame(frame) {
                Section {
                    Button("この枠を削除", role: .destructive) {
                        pendingConfirmAction = .delete
                    }
                }
                .listRowBackground(Color.appCard)
            }

            Section {
            } footer: {
                // 2026-08-07：新規追加は即座に反映されるため文言を分岐する（既存枠の編集・削除は
                // 引き続き翌日0:00から反映。requirements.md FR-22 Step2.3/Step3参照）
                Text(isEditingExistingFrame(frame) ? "変更は、明日アプリを最初に開いたときから効きます" : "今すぐ反映されます")
                    .font(.appFont(.caption2, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }

    /// ⚠️ 2026-08-19修正（Phase 7ループ2周目・コードレビュー🔴1件目）：以前はdraft側のみを見ており、
    /// 「翌日削除予定」の枠（draftからは削除済み・activeにはまだ残っている）を開いた場合に
    /// 「新規追加」と誤判定されていた（削除ボタンが出ない・footerの文言が誤る・確認ダイアログを
    /// 経由せず`addFrameImmediately`が呼ばれてactive配列にid重複が生じる、の3点が実害だった）。
    /// active側も見るよう修正し、`AppLockViewModel.confirmEditingFrame()`の判定と揃えた
    private func isEditingExistingFrame(_ frame: AppLockFrame) -> Bool {
        viewModel.draftFrames.contains { $0.id == frame.id } || viewModel.activeFrames.contains { $0.id == frame.id }
    }

    private func selectionCount(_ frame: AppLockFrame) -> Int {
        frame.restrictedSelection.targetCount
    }

    // MARK: - Bindings（`viewModel.editingFrame`への読み書きをViewModelのメソッド経由に仲介する）

    private var modeBinding: Binding<AppLockMode> {
        Binding(
            get: { viewModel.editingFrame?.mode ?? .timeLimitOnly },
            set: { viewModel.changeEditingMode($0) }
        )
    }

    private var budgetBinding: Binding<Int> {
        Binding(
            get: { viewModel.editingFrame?.baseBudgetMinutes ?? 60 },
            set: { viewModel.changeEditingBudget($0) }
        )
    }

    private var penaltyBinding: Binding<Int> {
        Binding(
            get: { viewModel.editingFrame?.missedPenaltyMinutes ?? 60 },
            set: { viewModel.changeEditingPenalty($0) }
        )
    }

    private var pickerSelectionBinding: Binding<FamilyActivitySelection> {
        Binding(
            get: { viewModel.editingFrame?.restrictedSelection ?? FamilyActivitySelection() },
            set: { viewModel.onPickerSelectionChanged($0) }
        )
    }

    private var weekdaysBinding: Binding<Set<Weekday>> {
        Binding(
            get: { viewModel.editingFrame?.activeWeekdays ?? Set(Weekday.allCases) },
            set: { viewModel.changeEditingWeekdays($0) }
        )
    }
}

// MARK: - FR-25 時間帯ロック

private struct ScheduledLockFrameCard: View {
    let frame: ScheduledLockFrame
    let pendingChange: PendingFrameChange?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(frame.startTime) 〜 \(frame.endTime)")
                        .font(.appFont(.title3, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                    Spacer()
                    if let pendingChange {
                        Text(pendingChange == .pendingDeletion ? "翌日削除予定" : "翌日反映予定")
                            .font(.appFont(.caption2, weight: .bold))
                            .foregroundStyle(Color.appDuskText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.appDuskText.opacity(0.14)))
                    }
                }

                Text(weekdayText)
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                SelectedAppsIconRow(selection: frame.restrictedSelection)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var weekdayText: String {
        Weekday.allCases
            .filter { frame.activeWeekdays.contains($0) }
            .map(\.shortLabel)
            .joined(separator: " ")
    }
}

private struct ScheduledLockReservationCard: View {
    let frame: ScheduledLockFrame
    let range: ScheduledLockDateRange
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                endpoint("開始", date: range.start)
                Image(systemName: "arrow.right")
                    .foregroundStyle(Color.appInkMuted)
                    .accessibilityHidden(true)
                endpoint("終了", date: range.end)
            }
            HStack {
                SelectedAppsIconRow(selection: frame.restrictedSelection)
                Spacer()
                Button("削除", role: .destructive, action: onCancel)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(range.start.formatted(date: .abbreviated, time: .shortened))の予約を削除")
            }
        }
        .padding(.vertical, 4)
    }

    private func endpoint(_ label: String, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(date, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
                .font(.appFont(.subheadline, weight: .bold))
            Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                .font(.appFont(.title2, weight: .bold))
        }
        .monospacedDigit()
        .foregroundStyle(Color.appInk)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(date.formatted(date: .abbreviated, time: .shortened))")
    }
}

private struct ScheduledLockFrameEditSheet: View {
    @ObservedObject var viewModel: AppLockViewModel
    @State private var didSubmit = false
    @State private var isConfirmingDeletion = false

    var body: some View {
        NavigationStack {
            Form {
                if let frame = viewModel.scheduledLockEditingFrame {
                    targetSection(frame)
                    if let range = frame.dateRange {
                        dateSections(range)
                    } else {
                        timeSection(frame)
                        weekdaySection(frame)
                    }

                    if let error = viewModel.scheduledLockRegistrationError {
                        Section {
                            OperationResultBanner(message: error.message, isError: true)
                        }
                        .listRowBackground(Color.appDestructive.opacity(0.08))
                    }

                    if let error = viewModel.scheduledLockValidationError,
                       frame.dateRange != nil ? error == .maximumFrames : frame.validationError == nil {
                        Section {
                            Text(error.message)
                                .font(.appFont(.caption, weight: .regular))
                                .foregroundStyle(Color.appDuskText)
                        }
                        .listRowBackground(Color.appDestructive.opacity(0.08))
                    }

                    if isExisting(frame) {
                        Section {
                            Button("この枠を削除", role: .destructive) { isConfirmingDeletion = true }
                                .confirmationDialog("この枠を削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                                    Button("枠を削除", role: .destructive) { viewModel.deleteScheduledLockEditingFrame() }
                                    Button("やめる", role: .cancel) {}
                                } message: {
                                    Text("明日、アプリを最初に開いたときに消えます。それまではロックが続きます。")
                                }
                        }
                        .listRowBackground(Color.appCard)
                    }

                    if frame.dateRange == nil {
                        Section {
                        } footer: {
                            Text(isExisting(frame) ? "変更・削除は、明日アプリを最初に開いたときから効きます" : "新規追加は登録成功後に今すぐ反映されます")
                                .font(.appFont(.caption2, weight: .regular))
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(isNew ? "時間帯ロック枠を追加" : "時間帯ロック枠を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { viewModel.closeScheduledLockEditor() }
                        .foregroundStyle(Color.appInkMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("確定") {
                        didSubmit = true
                        Task { await viewModel.confirmScheduledLockFrame() }
                    }
                    .foregroundStyle(Color.appLeafText)
                    .disabled(!viewModel.canConfirmScheduledLockFrame)
                }
            }
            .familyActivityPicker(
                isPresented: $viewModel.isScheduledLockPickerPresented,
                selection: selectionBinding
            )
        }
    }

    private func targetSection(_ frame: ScheduledLockFrame) -> some View {
        Section("対象アプリ・カテゴリ") {
            Button {
                viewModel.isScheduledLockPickerPresented = true
            } label: {
                HStack {
                    Text("対象アプリを選択")
                        .foregroundStyle(Color.appInk)
                    Spacer()
                    Text("\(selectionCount(frame))件")
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            SelectedAppsIconRow(selection: frame.restrictedSelection)
            if (frame.dateRange == nil || didSubmit), frame.validationError == .missingTargets {
                validationText(ScheduledLockValidationError.missingTargets.message)
            }
        }
        .listRowBackground(Color.appCard)
    }

    @ViewBuilder
    private func dateSections(_ range: ScheduledLockDateRange) -> some View {
        Section {
            DatePicker(
                "開始日時", selection: dateBinding(\.start, fallback: range.start),
                displayedComponents: [.date, .hourAndMinute]
            )
            if didSubmit, range.start <= Date() {
                validationText(ScheduledLockValidationError.startNotFuture.message)
            }
        }
        .listRowBackground(Color.appCard)

        Section {
            DatePicker(
                "終了日時", selection: dateBinding(\.end, fallback: range.end),
                displayedComponents: [.date, .hourAndMinute]
            )
            if didSubmit, !range.hasValidDuration {
                validationText(ScheduledLockValidationError.invalidDateRange.message)
            }
        } footer: {
            Text("15分以上、1週間以内")
                .font(.appFont(.caption, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
        }
        .listRowBackground(Color.appCard)
    }

    private func dateBinding(
        _ endpoint: WritableKeyPath<ScheduledLockDateRange, Date>,
        fallback: Date
    ) -> Binding<Date> {
        Binding(
            get: { viewModel.scheduledLockEditingFrame?.dateRange?[keyPath: endpoint] ?? fallback },
            set: { viewModel.changeScheduledLockDate($0, at: endpoint) }
        )
    }

    private func timeSection(_ frame: ScheduledLockFrame) -> some View {
        Section("時間帯") {
            DatePicker("開始時刻", selection: startTimeBinding, displayedComponents: .hourAndMinute)
            DatePicker("終了時刻", selection: endTimeBinding, displayedComponents: .hourAndMinute)
            if frame.validationError == .invalidInterval {
                validationText(ScheduledLockValidationError.invalidInterval.message)
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func weekdaySection(_ frame: ScheduledLockFrame) -> some View {
        Section("対象曜日") {
            WeekdaySelector(selectedDays: weekdayBinding)
                .padding(.vertical, 4)
            if frame.validationError == .missingWeekdays {
                validationText(ScheduledLockValidationError.missingWeekdays.message)
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func validationText(_ message: String) -> some View {
        Text(message)
            .font(.appFont(.caption, weight: .regular))
            .foregroundStyle(Color.appDuskText)
    }

    private var isNew: Bool {
        guard let frame = viewModel.scheduledLockEditingFrame else { return true }
        return !isExisting(frame)
    }

    private func isExisting(_ frame: ScheduledLockFrame) -> Bool {
        viewModel.scheduledLockActiveFrames.contains { $0.id == frame.id }
            || viewModel.scheduledLockDraftFrames.contains { $0.id == frame.id }
    }

    private func selectionCount(_ frame: ScheduledLockFrame) -> Int {
        frame.restrictedSelection.targetCount
    }

    private var selectionBinding: Binding<FamilyActivitySelection> {
        Binding(
            get: { viewModel.scheduledLockEditingFrame?.restrictedSelection ?? FamilyActivitySelection() },
            set: { viewModel.changeScheduledLockSelection($0) }
        )
    }

    private var weekdayBinding: Binding<Set<Weekday>> {
        Binding(
            get: { viewModel.scheduledLockEditingFrame?.activeWeekdays ?? Set(Weekday.allCases) },
            set: { viewModel.changeScheduledLockWeekdays($0) }
        )
    }

    private var startTimeBinding: Binding<Date> {
        timeBinding(
            value: viewModel.scheduledLockEditingFrame?.startTime ?? "22:00",
            update: viewModel.changeScheduledLockStartTime
        )
    }

    private var endTimeBinding: Binding<Date> {
        timeBinding(
            value: viewModel.scheduledLockEditingFrame?.endTime ?? "07:00",
            update: viewModel.changeScheduledLockEndTime
        )
    }

    private func timeBinding(value: String, update: @escaping (String) -> Void) -> Binding<Date> {
        Binding(
            get: { date(from: value) },
            set: { update(timeString(from: $0)) }
        )
    }

    private func date(from value: String) -> Date {
        let time = ScheduledLockTime(hhmm: value) ?? ScheduledLockTime(hhmm: "00:00")!
        return Calendar.current.date(
            bySettingHour: time.hour,
            minute: time.minute,
            second: 0,
            of: Date()
        ) ?? Date()
    }

    private func timeString(from date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }
}

#Preview {
    NavigationStack {
        AppLockView()
    }
}

#Preview("ダークモード") {
    NavigationStack {
        AppLockView()
    }
    .preferredColorScheme(.dark)
}
