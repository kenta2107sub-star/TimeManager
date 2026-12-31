import SwiftUI
import FamilyControls
import DeviceActivity
import ManagedSettings  // `ApplicationToken`/`ActivityCategoryToken`は`ManagedSettings`のtypealiasのため、型名を書く`makeFilter(now:)`で要る

/// SCR-12 アプリ休み（FR-22・FR-25・FR-31。基本設計12-1）。いま使えるかを一番上に、今日の休みを1日の帯で見せ、
/// 1日の上限・約束・時間帯の枠を1つの画面に並べる。足すときは3つの絵から選ぶ。
///
/// 残り時間の円は、1つの`DeviceActivityReport`をカードの一覧に重ねて描く。Appleが、1つの画面に複数の
/// `DeviceActivityReport`を置くことを勧めていないため（詳細設計7-5）。カードと拡張の行の高さは
/// `AppLockLayoutMetrics`でそろえる
struct AppLockView: View {
    @StateObject private var viewModel: AppLockViewModel
    @State private var reservationToCancel: ScheduledLockFrame?
    /// 約束の枠から開いた予定
    @State private var editingPromise: ScheduleOccurrence?
    @State private var isChoosingKind = false
    /// 選んだ種類。選ぶ画面が閉じ終わってから、次の画面を開く
    @State private var chosenKind: LockKind?
    @State private var isAddingPromise = false

    @MainActor
    init(viewModel: AppLockViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? AppLockViewModel())
    }

    var body: some View {
        content
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("アプリ休み")
            .sheet(isPresented: Binding(get: { viewModel.editingFrame != nil }, set: { if !$0 { viewModel.closeEditSheet() } })) {
                UsageLimitEditSheet(viewModel: viewModel)
            }
            .sheet(isPresented: Binding(get: { viewModel.isScheduledLockEditorPresented }, set: { if !$0 { viewModel.closeScheduledLockEditor() } })) {
                TimeLockEditSheet(viewModel: viewModel)
            }
            .sheet(item: $editingPromise) { occurrence in
                NavigationStack { ScheduleEditDestination(occurrence: occurrence) }
            }
            .sheet(isPresented: $isAddingPromise) { ScheduleNewDestination(startsWithLock: true) { isAddingPromise = false } }
            .sheet(isPresented: $isChoosingKind, onDismiss: openChosenKind) {
                LockKindSheet(viewModel: viewModel) { kind in
                    chosenKind = kind
                    isChoosingKind = false
                }
            }
            .confirmationDialog(
                "この休みを削除しますか？",
                isPresented: Binding(get: { reservationToCancel != nil }, set: { if !$0 { reservationToCancel = nil } }),
                titleVisibility: .visible,
                presenting: reservationToCancel
            ) { frame in
                Button("削除", role: .destructive) { viewModel.cancelScheduledLockReservation(frame) }
                Button("やめる", role: .cancel) {}
            } message: { frame in
                if let range = frame.dateRange { Text(range.displayText) }
            }
    }

    private func openChosenKind() {
        defer { chosenKind = nil }
        switch chosenKind {
        case .usageLimit: viewModel.beginAddingFrame()
        case .timeBand: viewModel.beginAddingScheduledLockFrame()
        case .promise: isAddingPromise = true
        case nil: break
        }
    }

    @ViewBuilder
    private var content: some View {
        // 許可を外した後も、決めた枠は見えるようにする。消えたと誤解させないため
        switch viewModel.authorizationStatus {
        case .denied, .approved: list
        default: notDeterminedView
        }
    }

    // MARK: - 許可をまだ聞いていない

    private var notDeterminedView: some View {
        VStack(spacing: 20) {
            Text("選んだアプリの使いすぎを、時間で止めます。使うには、スクリーンタイムの許可が必要です")
                .font(.appFont(.body, weight: .regular))
                .foregroundStyle(Color.appInk)
                .multilineTextAlignment(.center)
            Button("許可に進む") { viewModel.requestAuthorization() }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 枠の一覧

    private var list: some View {
        let nextReservationEnd = viewModel.nextScheduledLockReservationEnd
        return ScrollView {
            VStack(spacing: 10) {
                TimelineView(.everyMinute) { context in statusCard(at: context.date) }
                if let message = viewModel.usageLimitErrorMessage {
                    OperationResultBanner(message: message, isError: true, retry: { viewModel.retryUsageLimitRegistration() })
                }
                if !viewModel.isScheduledLockEditorPresented, let error = viewModel.scheduledLockRegistrationError {
                    OperationResultBanner(message: error.message, isError: true, dismiss: { viewModel.clearScheduledLockRegistrationError() })
                }
                if !viewModel.activeFrames.isEmpty { usageLimits }
                if !viewModel.promiseLocks.isEmpty || !viewModel.scheduledLockActiveFrames.isEmpty {
                    TimelineView(.everyMinute) { context in timeLocks(at: context.date) }
                }
                if viewModel.isAuthorized { addButton }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .task(id: nextReservationEnd) {
            guard let nextReservationEnd else { return }
            await viewModel.reconcileWhenScheduledLockReservationEnds(at: nextReservationEnd)
        }
    }

    // MARK: - いま使えるか

    private func statusCard(at now: Date) -> some View {
        let state = viewModel.isAuthorized ? AppLockViewModel.status(viewModel.nowLocks(at: now))
            : (.stopped, "スクリーンタイムの許可がオフのため、休みが効きません。開いた画面で、スクリーンタイムの項目をオンにしてください")
        let look: (symbol: String, title: String, color: Color)
        switch state.status {
        case .available: look = ("checkmark", "使用できます", .appButton)
        case .locked: look = ("lock", "休み中", .appNightText)
        case .stopped: look = ("exclamationmark", "停止中", .appDuskText)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: look.symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Color.appButtonText)
                    .frame(width: 44, height: 44)
                    .background(look.color, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
                    .accessibilityHidden(true)
                Text(look.title).font(.appFont(.title3)).foregroundStyle(state.status == .stopped ? Color.appDuskText : .appInk)
                Spacer(minLength: 0)
                if !viewModel.isAuthorized { Button("再開") { CameraSettings.open() }.buttonStyle(CapsuleButtonStyle()).accessibilityHint("iPhoneの設定を開きます") }
            }
            if let reason = state.reason {
                Text(reason).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(state.status == .stopped ? Color.appDuskText : .appInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if viewModel.isAuthorized {
                LockBandBar(bands: viewModel.bands(on: now), now: ScheduleTiming.currentMinute(on: now, at: now))
            }
        }
        .settingCard()
    }

    // MARK: - 1日の上限

    /// 後ろにカード、手前に残り時間の円。逆にすると、カードの不透明な地に円が隠れる（2026-08-07）。
    /// 円の側は押せないようにし、押した所はすべてカードに届ける
    private var usageLimits: some View {
        ZStack(alignment: .top) {
            VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
                ForEach(viewModel.activeFrames) { frame in
                    UsageLimitCard(
                        frame: frame,
                        delayBreakdown: viewModel.yesterdayDelayBreakdownByFrameId[frame.id] ?? [],
                        todayAllowance: viewModel.todayAllowance(for: frame),
                        pendingChange: viewModel.pendingChange(for: frame),
                        isAuthorized: viewModel.isAuthorized,
                        onEdit: { beginEditing(frame) }
                    )
                }
            }
            if viewModel.isAuthorized { remainingGauges.allowsHitTesting(false) }
        }
    }

    /// 明日からの変更があれば、その内容から編集を続ける
    private func beginEditing(_ frame: AppLockFrame) {
        Haptics.impact(.light)
        viewModel.beginEditing(viewModel.draftFrames.first { $0.id == frame.id } ?? frame)
    }

    /// 今日使った時間を引いた残り。`DeviceActivityReport`は自分では更新されないので、1分ごとに条件を作り直す。
    /// 大きさを決めないと0になって見えないため、カードの一覧と同じ高さを渡す（2026-08-07）
    private var remainingGauges: some View {
        let count = CGFloat(viewModel.activeFrames.count)
        return TimelineView(.periodic(from: .now, by: 60)) { context in
            DeviceActivityReport(.remainingScreenTime, filter: makeFilter(now: context.date))
        }
        .id(viewModel.usageLimitErrors.keys.map(\.uuidString).sorted())
        .frame(maxWidth: .infinity)
        .frame(height: count * AppLockLayoutMetrics.cardHeight + (count - 1) * AppLockLayoutMetrics.frameCardSpacing)
    }

    /// すべての枠の対象を合わせた条件。枠ごとの集計は拡張が行う
    private func makeFilter(now: Date) -> DeviceActivityFilter {
        let apps = viewModel.activeFrames.reduce(into: Set<ApplicationToken>()) { $0.formUnion($1.restrictedSelection.applicationTokens) }
        let categories = viewModel.activeFrames.reduce(into: Set<ActivityCategoryToken>()) { $0.formUnion($1.restrictedSelection.categoryTokens) }
        let websites = viewModel.activeFrames.reduce(into: Set<WebDomainToken>()) { $0.formUnion($1.restrictedSelection.webDomainTokens) }
        return DeviceActivityFilter(
            segment: .daily(during: DateInterval(start: Calendar.current.startOfDay(for: now), end: now)),
            users: .all,
            devices: .init([.iPhone]),
            applications: apps,
            categories: categories,
            webDomains: websites
        )
    }

    /// 約束の休みと時間帯。いまの状態は、枠ごとではなく1回だけ計算する
    private func timeLocks(at now: Date) -> some View {
        let locks = viewModel.nowLocks(at: now)
        return VStack(spacing: 10) {
            ForEach(viewModel.promiseLocks) { promiseCard($0, at: now) }
            ForEach(viewModel.orderedScheduledLockFrames) { timeCard($0, notice: AppLockViewModel.notice(locks, for: $0.id)) }
        }
    }

    // MARK: - 約束の休み

    /// 時刻は予定に合わせて動くので、変えるときは予定の設定を開く（FR-31）
    private func promiseCard(_ entry: PromiseLockService.Entry, at now: Date) -> some View {
        // 休みの最中は、その次の回を出す。次の回がなければ、最中の回の予定を開けるようにする
        let upcoming = entry.group.upcomingDay(after: now), running = entry.group.runningDay(at: now)
        let day = (upcoming ?? running).flatMap(Date.mockDateFormatter.date(from:))
        let next = upcoming.flatMap(Date.mockDateFormatter.date(from:))
        let schedule = day.flatMap { day in FirestoreService.shared.schedules(on: day).first { $0.id == entry.group.scheduleID } }
        return Button {
            if let schedule, let day { editingPromise = ScheduleOccurrence(schedule: schedule, startDate: day) }
        } label: {
            TimeLockCard(time: Self.text(entry.group.startTime, entry.group.endTime), selection: viewModel.promiseLockSelection(entry),
                         notice: entry.problem?.message ?? (running != nil && viewModel.isAuthorized ? entry.group.statusText(at: now) : nil)) {
                HStack(spacing: 8) {
                    LockBadge(text: "約束", color: .appLeafText)
                    Text([schedule?.title, next.map { "次は" + $0.formatted(.dateTime.month().day().weekday().locale(Locale(identifier: "ja_JP"))) }]
                        .compactMap { $0 }.joined(separator: "　"))
                        .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(schedule == nil)
        .accessibilityHint("予定の設定を開きます")
    }

    // MARK: - 時間帯

    @ViewBuilder
    private func timeCard(_ frame: ScheduledLockFrame, notice: String?) -> some View {
        if let range = frame.dateRange {
            TimeLockCard(time: range.displayText, selection: frame.restrictedSelection, notice: notice) {
                // 編集の画面を開けないので、4つ以上のときはここで横に送って全部を見られるようにする
                if frame.restrictedSelection.targetCount > 3 { SelectedAppsIconRow(selection: frame.restrictedSelection) }
                HStack {
                    LockBadge(text: "1回だけ", color: .appInkMuted)
                    Spacer()
                    Button("削除", role: .destructive) { reservationToCancel = frame }.buttonStyle(TextButtonStyle(color: .appDestructive))
                        .accessibilityLabel("\(range.displayText)の休みを削除")
                }
            }
        } else {
            let change = viewModel.scheduledLockPendingChange(for: frame)
            VStack(spacing: 0) {
                Button { viewModel.beginEditingScheduledLockFrame(frame) } label: {
                    TimeLockCard(time: Self.text(frame.startTime, frame.endTime), selection: frame.restrictedSelection, notice: notice) {
                        HStack(spacing: 8) {
                            WeekdayDots(days: frame.activeWeekdays)
                            Spacer(minLength: 0)
                            if let change { PendingChangeBadge(change: change) }
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("編集の画面を開きます")
                if change == .pendingDeletion {
                    Button("削除をやめる") { viewModel.restoreScheduledLockFrame(frame) }.buttonStyle(TextButtonStyle())
                        .accessibilityLabel("\(ClockText.short(frame.startTime))からの枠の削除をやめる")
                }
            }
        }
    }

    private static func text(_ start: String, _ end: String) -> String {
        "\(ClockText.short(start)) → \(end <= start ? "翌" : "")\(ClockText.short(end))"
    }

    private var addButton: some View {
        Button {
            Haptics.impact(.light)
            isChoosingKind = true
        } label: {
            HStack(spacing: 8) { Image(systemName: "plus").accessibilityHidden(true); Text("追加") }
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
