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
    /// 約束の枠から開いた予定
    @State private var editingPromise: ScheduleOccurrence?

    @MainActor
    init(viewModel: AppLockViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? AppLockViewModel())
    }

    var body: some View {
        content
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("アプリ休み")
            .sheet(isPresented: isPresentingFrameEditSheet) {
                AppLockFrameEditSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.isScheduledLockEditorPresented) {
                ScheduledLockFrameEditSheet(viewModel: viewModel)
            }
            .sheet(item: $editingPromise) { occurrence in
                NavigationStack { ScheduleEditDestination(occurrence: occurrence) }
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
                Button("やめる", role: .cancel) {}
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
            .buttonStyle(PrimaryButtonStyle())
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
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 40)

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
                lockTab("使える時間", tab: .usageLimit)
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
                    if let message = viewModel.usageLimitErrorMessage {
                        Section {
                            OperationResultBanner(message: message, isError: true,
                                                  retry: { viewModel.retryUsageLimitRegistration() })
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    frameListSection
                    otherTabSection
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
            VStack(alignment: .leading, spacing: 0) {
                scheduledLockRepeatMenu.frame(minHeight: 32)
                // 選んでいない側の枠は一覧に出ないので、ロック中か効いていないときだけ知らせる
                TimelineView(.everyMinute) { context in
                    if let hidden = AppLockViewModel.hiddenLock(viewModel.nowLocks(at: context.date), selected: viewModel.scheduledLockRepeat) {
                        lockRow(title: hidden.lock.kind?.rawValue ?? "時間帯ロック", hidden) { viewModel.show(hidden.lock, in: .scheduledLock) }
                    }
                }
            }
            .listRowBackground(Color.appCard)
            if let error = viewModel.scheduledLockRegistrationError {
                Section {
                    OperationResultBanner(message: error.message, isError: true,
                                          dismiss: { viewModel.clearScheduledLockRegistrationError() })
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                if viewModel.visibleScheduledLockFrames.isEmpty {
                    Text(isDated ? "予約はまだありません" : "時間帯ロックはまだありません")
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                } else {
                    ForEach(viewModel.visibleScheduledLockFrames) { frame in
                        if let range = frame.dateRange {
                            VStack(alignment: .leading, spacing: 0) {
                                scheduledLockNotice(frame)
                                ScheduledLockReservationCard(frame: frame, range: range) {
                                    reservationToCancel = frame
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                scheduledLockNotice(frame)
                                ScheduledLockFrameCard(
                                    frame: frame,
                                    pendingChange: viewModel.scheduledLockPendingChange(for: frame)
                                ) {
                                    viewModel.beginEditingScheduledLockFrame(frame)
                                }
                            }
                            if viewModel.scheduledLockPendingChange(for: frame) == .pendingDeletion {
                                Button("削除をやめる") { viewModel.restoreScheduledLockFrame(frame) }
                                    .buttonStyle(TextButtonStyle())
                                    .accessibilityLabel("\(frame.startTime)からの枠の削除をやめる")
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(isDated ? "予約済み" : "時間帯ロック").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    if isDated, viewModel.canAddScheduledLockFrame {
                        Spacer()
                        Button(action: beginAddingScheduledLockFrame) {
                            HStack(spacing: 4) { Image(systemName: "plus").accessibilityHidden(true); Text("予約を追加") }
                                .font(.appFont(.subheadline, weight: .bold))
                                .foregroundStyle(Color.appLeafText)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            if !isDated, !viewModel.promiseLocks.isEmpty {
                Section(titled: "約束の休み") {
                    ForEach(viewModel.promiseLocks) { entry in promiseLockCard(entry) }
                }
                .listRowBackground(Color.appCard)
            }

            otherTabSection

            if !isDated, viewModel.canAddScheduledLockFrame {
                Section {
                    Button(action: beginAddingScheduledLockFrame) { addLabel("時間帯ロックを追加") }
                }
                .listRowBackground(Color.appCard)
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// 約束から作った休み。時刻は予定に合わせて動くので、変えるときは予定の設定を開く（FR-31）
    private func promiseLockCard(_ entry: PromiseLockService.Entry) -> some View {
        TimelineView(.everyMinute) { context in promiseLockCard(entry, at: context.date) }
    }

    private func promiseLockCard(_ entry: PromiseLockService.Entry, at now: Date) -> some View {
        // 休みの最中は、その次の回を出す。次の回がなければ、最中の回の予定を開けるようにする
        let upcoming = entry.group.upcomingDay(after: now), running = entry.group.runningDay(at: now)
        let day = (upcoming ?? running).flatMap(Date.mockDateFormatter.date(from:))
        let next = upcoming.flatMap(Date.mockDateFormatter.date(from:))
        let schedule = day.flatMap { day in FirestoreService.shared.schedules(on: day).first { $0.id == entry.group.scheduleID } }
        return Button {
            if let schedule, let day { editingPromise = ScheduleOccurrence(schedule: schedule, startDate: day) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                if let problem = entry.problem {
                    FormErrorText(message: problem.message)
                } else if running != nil, let text = entry.group.statusText(at: now) {
                    Text(text).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appDuskText)
                }
                HStack {
                    Text(entry.group.timeText).font(.appFont(.title3, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                    Spacer()
                    Text("約束").font(.appFont(.caption, weight: .bold)).foregroundStyle(Color.appLeafText)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.appLeafFaint))
                }
                Text([schedule.map { "「\($0.title)」" }, next.map { "次は" + $0.formatted(.dateTime.month().day().weekday().locale(Locale(identifier: "ja_JP"))) }]
                    .compactMap { $0 }.joined(separator: " "))
                    .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                HStack {
                    SelectedAppsIconRow(selection: viewModel.promiseLockSelection(entry))
                    if schedule != nil {
                        Text("予定を編集").font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appLeafText)
                    }
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(schedule == nil)
    }

    /// もう一方のタブにあるロックを1行で知らせる。押すとそのタブへ移る（詳細設計16-5）
    @ViewBuilder
    private var otherTabSection: some View {
        let isUsageLimit = viewModel.selectedTab == .usageLimit
        let hasScheduledLocks = !viewModel.scheduledLockActiveFrames.isEmpty || !viewModel.promiseLocks.isEmpty
        if isUsageLimit ? hasScheduledLocks : !viewModel.activeFrames.isEmpty {
            Section {
                // 行があるかどうかは時刻で変えない。時刻で消すと、毎分の更新も止まって出てこなくなる
                TimelineView(.everyMinute) { context in
                    let next = AppLockViewModel.otherTabLock(viewModel.nowLocks(at: context.date), selectedTab: viewModel.selectedTab)
                    lockRow(title: isUsageLimit ? "時間帯ロック" : "使える時間", next) {
                        viewModel.show(next?.lock, in: isUsageLimit ? .scheduledLock : .usageLimit)
                    }
                }
            }
            .listRowBackground(Color.appCard)
        }
    }

    private func lockRow(title: String, _ next: (lock: AppLockViewModel.NowLock, others: Int)?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let next { SelectedAppsIconRow(selection: next.lock.selection, limit: 2) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    Text(next.map { $0.lock.text + ($0.others > 0 ? "（ほか\($0.others)件）" : "") } ?? "今日はもうありません")
                        .font(.appFont(.subheadline, weight: .bold))
                        .foregroundStyle(next?.lock.needsAttention == true ? Color.appDuskText : Color.appInk)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("見る").font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appLeafText)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func scheduledLockNotice(_ frame: ScheduledLockFrame) -> some View {
        TimelineView(.everyMinute) { context in
            if let text = AppLockViewModel.notice(viewModel.nowLocks(at: context.date), for: frame.id) {
                Text(text).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appDuskText)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            }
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
                            AppLockFrameInfoCard(
                                frame: frame,
                                delayBreakdown: viewModel.yesterdayDelayBreakdownByFrameId[frame.id] ?? [],
                                todayAllowance: viewModel.todayAllowance(for: frame),
                                pendingChange: viewModel.pendingChange(for: frame),
                                isRegistered: viewModel.usageLimitErrors[frame.id] == nil,
                                onEdit: { beginEditing(frame) }
                            )
                            .frame(height: AppLockLayoutMetrics.cardHeight)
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
        }
    }

    /// カードの「編集」で編集モーダルを開く（2026-08-05新設）。編集対象はdraft側の同idの枠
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
        return CGFloat(count) * AppLockLayoutMetrics.cardHeight + CGFloat(count - 1) * AppLockLayoutMetrics.frameCardSpacing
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
                addLabel("使える時間を決めるアプリを追加")
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func addLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "plus").accessibilityHidden(true)
            Text(title)
        }
        .font(.appFont(.body, weight: .bold))
        .foregroundStyle(Color.appLeafText)
        .frame(maxWidth: .infinity, minHeight: 32)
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

/// 枠1件ぶんのカード（詳細設計16-5）。上に対象アプリと曜日、中に円と今日の上限、下にボタンを置く。
///
/// 円と残り時間は、`RemainingGaugeListView`（Screen Timeの拡張）がこのカードに重ねて描く。
/// 本体からは残り時間を読めず、拡張はカードの位置を知らないため、高さは`AppLockLayoutMetrics`で固定する。
/// 押す場所は重ねない。重なった場所のタップは、どちらに届くかが決まらない（2026-08-13の不具合）
private struct AppLockFrameInfoCard: View {
    let frame: AppLockFrame
    let delayBreakdown: [DelayBreakdownItem]
    /// 今日の上限。今日が対象の曜日でなければ`nil`
    let todayAllowance: Int?
    let pendingChange: PendingFrameChange?
    /// 監視を登録できているか。できていないときは、拡張が円の代わりに文を出す
    let isRegistered: Bool
    let onEdit: () -> Void

    @State private var showingDelayDetail = false
    private var isActiveToday: Bool { frame.activeWeekdays.contains(Date().weekday) }
    private var subtractsDelay: Bool { frame.mode == .timeLimitWithDelay }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 0)
            allowance
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: AppLockLayoutMetrics.ringDiameter)
                .padding(.leading, AppLockLayoutMetrics.ringDiameter + 20)
                .padding(.bottom, AppLockLayoutMetrics.ringCaptionSpace + AppLockLayoutMetrics.actionsSpacing)
            actions
                .frame(height: AppLockLayoutMetrics.actionsHeight)
        }
        // 高さを拡張と合わせて固定しているため、文字の拡大に上限を付ける。計算の全部は「計算のしかた」で読める
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.appCard))
        .sheet(isPresented: $showingDelayDetail) { detail }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { targets; Spacer(minLength: 8); weekdays }
                VStack(alignment: .leading, spacing: 4) { targets; weekdays }
            }
            if let pendingChange {
                badge(pendingChange == .pendingDeletion ? "明日から削除" : "明日から変更", color: .appInkMuted)
            }
        }
    }

    private var targets: some View {
        HStack(spacing: 10) {
            SelectedAppsIconRow(selection: frame.restrictedSelection, limit: 3)
            if frame.restrictedSelection.hasTargets {
                Text(targetText).font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appInk).lineLimit(1)
            }
        }
    }

    private var weekdays: some View {
        Text(AppLockStatusText.weekdays(frame.activeWeekdays))
            .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted).lineLimit(1)
            .accessibilityLabel("対象の曜日、\(AppLockStatusText.weekdays(frame.activeWeekdays))")
    }

    private var targetText: String {
        let selection = frame.restrictedSelection
        return selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty
            ? "アプリ\(selection.applicationTokens.count)つ" : "\(selection.targetCount)件"
    }

    @ViewBuilder
    private var allowance: some View {
        if isActiveToday, isRegistered, let todayAllowance {
            VStack(alignment: .leading, spacing: 4) {
                Text("今日の上限 \(todayAllowance)分")
                    .font(.appFont(.body, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                if let reduction = AppLockStatusText.reduction(base: frame.baseBudgetMinutes, allowance: todayAllowance, subtractsDelay: subtractsDelay) {
                    Text(reduction).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Color.clear
        }
    }

    private var actions: some View {
        HStack {
            if subtractsDelay { action("計算のしかた") { showingDelayDetail = true } }
            Spacer(minLength: 8)
            action("編集", run: onEdit)
        }
    }

    private func action(_ title: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run)
            .buttonStyle(TextButtonStyle())
            .accessibilityLabel("\(targetText)、\(title)")
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.appFont(.caption, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
    }

    private var detail: some View {
        NavigationStack {
            FrameDelayBreakdownDetailView(breakdown: delayBreakdown, missedPenaltyMinutes: frame.missedPenaltyMinutes ?? 0,
                                          baseMinutes: frame.baseBudgetMinutes, todayAllowance: todayAllowance)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { showingDelayDetail = false }
                            .foregroundStyle(Color.appInkMuted)
                    }
                }
        }
    }
}

/// 今日の上限の計算と、前日の遅れの内訳（「計算のしかた」）
private struct FrameDelayBreakdownDetailView: View {
    let breakdown: [DelayBreakdownItem]
    let missedPenaltyMinutes: Int
    let baseMinutes: Int
    let todayAllowance: Int?

    private var raisedPenalty: Int? {
        breakdown.first { $0.kind == .missed && $0.delayMinutes > missedPenaltyMinutes }?.delayMinutes
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    if let todayAllowance {
                        Text("今日の上限 \(todayAllowance)分").font(.appFont(.title2, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                        Text(AppLockStatusText.formula(base: baseMinutes, delay: breakdown.reduce(0) { $0 + $1.delayMinutes }, allowance: todayAllowance))
                            .foregroundStyle(Color.appInkMuted)
                    } else {
                        Text("今日は対象の曜日ではありません").foregroundStyle(Color.appInkMuted)
                    }
                    if breakdown.isEmpty {
                        Text("前日に約束の時間はありませんでした").foregroundStyle(Color.appInkMuted)
                    }
                }
                .font(.appFont(.subheadline, weight: .regular))
            }
            .listRowBackground(Color.appCard)
            ForEach(breakdown) { item in
                HStack {
                    Text(item.title)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInk)
                    Spacer()
                    delayBadge(for: item)
                }
                .listRowBackground(Color.appCard)
            }
            if let raisedPenalty {
                Text("できなかった予定は、この日の一番大きい遅れ（\(raisedPenalty)分）に合わせています")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("計算のしかた")
        .navigationBarTitleDisplayMode(.inline)
    }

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
    /// 出す数の上限。付けたときは横に送れる形にしない
    var limit: Int?

    var body: some View {
        let maximum = limit ?? .max
        let appTokens = Array(selection.applicationTokens.prefix(maximum))
        let categoryTokens = Array(selection.categoryTokens.prefix(max(0, maximum - appTokens.count)))
        let webDomainTokens = Array(selection.webDomainTokens.prefix(max(0, maximum - appTokens.count - categoryTokens.count)))
        if !selection.hasTargets {
            Text("対象が選択されていません")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appDuskText)
        } else {
            let icons = HStack(spacing: 8) {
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
            if limit == nil {
                ScrollView(.horizontal, showsIndicators: false) { icons }
            } else {
                icons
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
            .navigationTitle(viewModel.isSelectingModeForNewFrame ? "使える時間を追加" : "使える時間を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { viewModel.closeEditSheet() }
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !viewModel.isSelectingModeForNewFrame {
                    SaveBar(isDisabled: !viewModel.canConfirmEditingFrame) {
                        // 既存の枠は明日から変わるので、保存の前に確かめる。新しい枠はすぐ効くので、そのまま保存する
                        if let frame = viewModel.editingFrame, isEditingExistingFrame(frame) {
                            pendingConfirmAction = .save
                        } else {
                            viewModel.confirmEditingFrame()
                        }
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
                Button("やめる", role: .cancel) { pendingConfirmAction = nil }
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
            Section(titled: "モードを選択") {
                Button {
                    viewModel.selectMode(.timeLimitOnly)
                } label: {
                    modeOptionLabel(title: "時間だけで止める", description: "1日に使える時間だけで止めます")
                }
                Button {
                    viewModel.selectMode(.timeLimitWithDelay)
                } label: {
                    modeOptionLabel(title: "遅れた分を引く", description: "きのうの約束の時間の遅れと、できなかった分を、使える時間から引きます")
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
            Section(titled: "モード") {
                Picker("モード", selection: modeBinding) {
                    Text("時間だけで止める").tag(AppLockMode.timeLimitOnly)
                    Text("遅れた分を引く").tag(AppLockMode.timeLimitWithDelay)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.appCard)

            Section(titled: "対象アプリ") {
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
                        Text("1日に使える時間")
                            .font(.appFont(.footnote, weight: .regular))
                            .foregroundStyle(Color.appInkMuted)
                        Picker("1日に使える時間", selection: budgetBinding) {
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
                            Text("できなかったら引く分")
                                .font(.appFont(.footnote, weight: .regular))
                                .foregroundStyle(Color.appInkMuted)
                            Picker("できなかったら引く分", selection: penaltyBinding) {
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
            Section(titled: "対象曜日") {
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
                    .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                }
                .listRowBackground(Color.appCard)
            }

            Section {
            } footer: {
                // 2026-08-07：新規追加は即座に反映されるため文言を分岐する（既存枠の編集・削除は
                // 引き続き翌日0:00から反映。requirements.md FR-22 Step2.3/Step3参照）
                Text(isEditingExistingFrame(frame) ? "変更は、明日アプリを最初に開いたときから効きます" : "今すぐ反映されます")
                    .font(.appFont(.footnote, weight: .regular))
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
                    Text("\(frame.startTime)〜\(frame.endTime < frame.startTime ? "翌" : "")\(frame.endTime)")
                        .font(.appFont(.title3, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.appInk)
                    Spacer()
                    if let pendingChange {
                        Text(pendingChange == .pendingDeletion ? "明日から削除" : "明日から変更")
                            .font(.appFont(.caption, weight: .bold))
                            .foregroundStyle(Color.appInkMuted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.appInkMuted.opacity(0.15)))
                    }
                }

                Text(AppLockStatusText.weekdays(frame.activeWeekdays))
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                HStack {
                    SelectedAppsIconRow(selection: frame.restrictedSelection)
                    Text("編集").font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appLeafText)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                Button(role: .destructive, action: onCancel) {
                    Text("削除").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                    .foregroundStyle(Color.appDestructive)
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
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }

                    if let error = viewModel.scheduledLockValidationError,
                       frame.dateRange != nil ? error == .maximumFrames : frame.validationError == nil {
                        Section {
                            Text(error.message)
                                .font(.appFont(.caption, weight: .regular))
                                .foregroundStyle(Color.appDuskText)
                        }
                        .listRowBackground(Color.appCard)
                    }

                    if isExisting(frame) {
                        Section {
                            Button("この枠を削除", role: .destructive) { isConfirmingDeletion = true }
                                .buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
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
                                .font(.appFont(.footnote, weight: .regular))
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(isNew ? "時間帯ロックを追加" : "時間帯ロックを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { viewModel.closeScheduledLockEditor() }
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .safeAreaInset(edge: .bottom) {
                SaveBar(isDisabled: !viewModel.canConfirmScheduledLockFrame) {
                    didSubmit = true
                    Task { await viewModel.confirmScheduledLockFrame() }
                }
            }
            .familyActivityPicker(
                isPresented: $viewModel.isScheduledLockPickerPresented,
                selection: selectionBinding
            )
        }
    }

    private func targetSection(_ frame: ScheduledLockFrame) -> some View {
        Section(titled: "対象アプリ・カテゴリ") {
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
        Section(titled: "時間帯") {
            DatePicker("開始時刻", selection: startTimeBinding, displayedComponents: .hourAndMinute)
            DatePicker("終了時刻", selection: endTimeBinding, displayedComponents: .hourAndMinute)
            if frame.validationError == .invalidInterval {
                validationText(ScheduledLockValidationError.invalidInterval.message)
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func weekdaySection(_ frame: ScheduledLockFrame) -> some View {
        Section(titled: "対象曜日") {
            WeekdaySelector(selectedDays: weekdayBinding)
                .padding(.vertical, 4)
            if frame.validationError == .missingWeekdays {
                validationText(ScheduledLockValidationError.missingWeekdays.message)
            }
        }
        .listRowBackground(Color.appCard)
    }

    private func validationText(_ message: String) -> some View {
        FormErrorText(message: message)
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
