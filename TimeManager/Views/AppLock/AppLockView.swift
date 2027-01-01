import SwiftUI
import FamilyControls
import DeviceActivity
import ManagedSettings  // `ApplicationToken`/`ActivityCategoryToken`は`ManagedSettings`のtypealiasのため、型名を書く`makeFilter(now:)`で要る

/// SCR-12 アプリ休み（FR-22・FR-25・FR-31。基本設計12-1）。一番上に休み中のアプリと次に使える時刻、
/// その下に「時間の上限」と「時刻で休み」の2つの一覧を、同じ形の行で出す。
///
/// 残り時間は、1つの`DeviceActivityReport`を「時間の上限」の一覧に重ねて描く。Appleが、1つの画面に複数の
/// `DeviceActivityReport`を置くことを勧めていないため（詳細設計7-5）。行の高さは`AppLockLayoutMetrics`で、
/// 行の順番は`AppLockViewModel.arrangeLimits`で、拡張とそろえる
struct AppLockView: View {
    private enum Tab { case limit, time }

    @StateObject private var viewModel: AppLockViewModel
    @State private var tab = Tab.limit
    @AppStorage("appLockSort") private var sort = LockSort.soon
    @State private var openedReservation: ScheduledLockFrame?
    /// 約束の行から開いた予定
    @State private var editingPromise: ScheduleOccurrence?
    @State private var isChoosingKind = false
    /// 選んだ種類。選ぶ画面が閉じ終わってから、次の画面を開く
    @State private var chosenKind: TimeLockKind?
    @State private var isAddingPromise = false
    @State private var isShowingLimitFull = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
                TimeLockKindSheet(canAddTimeBand: viewModel.canAddScheduledLockFrame) { kind in
                    chosenKind = kind
                    isChoosingKind = false
                }
            }
            .sheet(item: $openedReservation) { frame in
                ReservationSheet(frame: frame) {
                    viewModel.cancelScheduledLockReservation(frame)
                    openedReservation = nil
                }
            }
            .alert("これ以上足せません", isPresented: $isShowingLimitFull) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text("時間の上限は、\(lockLimitMessage)。")
            }
    }

    private func openChosenKind() {
        defer { chosenKind = nil }
        switch chosenKind {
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

    // MARK: - 全体の並び

    private var list: some View {
        let nextReservationEnd = viewModel.nextScheduledLockReservationEnd
        return ScrollView {
            VStack(spacing: 10) {
                TimelineView(.everyMinute) { context in
                    status(at: context.date)
                        // 使い切った知らせは監視の拡張が書く。1分ごとに見て、並びを直す
                        .onChange(of: context.date) { viewModel.arrangeLimits(sort, at: $0) }
                }
                if let message = viewModel.usageLimitErrorMessage {
                    OperationResultBanner(message: message, isError: true, retry: { viewModel.retryUsageLimitRegistration() })
                }
                if !viewModel.isScheduledLockEditorPresented, let error = viewModel.scheduledLockRegistrationError {
                    OperationResultBanner(message: error.message, isError: true, dismiss: { viewModel.clearScheduledLockRegistrationError() })
                }
                bar
                switch tab {
                case .limit:
                    if viewModel.activeFrames.isEmpty { empty } else { usageLimits }
                case .time:
                    if viewModel.promiseLocks.isEmpty && viewModel.scheduledLockActiveFrames.isEmpty {
                        empty
                    } else {
                        TimelineView(.everyMinute) { context in timeLocks(at: context.date) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onAppear { viewModel.arrangeLimits(sort) }
        .onChange(of: sort) { viewModel.arrangeLimits($0) }
        .onReceive(viewModel.$settings.receive(on: DispatchQueue.main)) { _ in viewModel.arrangeLimits(sort) }
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerDataRefreshed)) { _ in viewModel.arrangeLimits(sort) }
        .task(id: nextReservationEnd) {
            guard let nextReservationEnd else { return }
            await viewModel.reconcileWhenScheduledLockReservationEnds(at: nextReservationEnd)
        }
    }

    // MARK: - 一番上

    /// 止まっている知らせと、休み中のアプリ
    @ViewBuilder
    private func status(at now: Date) -> some View {
        let state = viewModel.isAuthorized ? AppLockViewModel.status(viewModel.nowLocks(at: now))
            : (.stopped, "スクリーンタイムの許可がオフのため、休みが効きません。開いた画面で、スクリーンタイムの項目をオンにしてください")
        let resting = viewModel.resting(at: now)
        VStack(spacing: 10) {
            if state.status == .stopped { message("停止中", symbol: "exclamationmark", color: .appDuskText, reason: state.reason) }
            if !resting.isEmpty {
                RestingCard(entries: resting, now: now)
            } else if state.status != .stopped {
                message("休み中のアプリなし", symbol: "checkmark", color: .appLeafText, reason: state.reason)
            }
        }
    }

    private func message(_ title: String, symbol: String, color: Color, reason: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(color).frame(width: 26).accessibilityHidden(true)
                Text(title).font(.appFont(.body)).foregroundStyle(color == .appDuskText ? color : .appInk)
                Spacer(minLength: 0)
                if !viewModel.isAuthorized { Button("再開") { CameraSettings.open() }.buttonStyle(CapsuleButtonStyle()).accessibilityHint("iPhoneの設定を開きます") }
            }
            .frame(minHeight: 44)
            if let reason {
                Text(reason).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(color == .appDuskText ? color : .appInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
    }

    // MARK: - タブと、右上の2つのボタン

    private var bar: some View {
        // 大きい文字では、タブの名前が切れないように2段にする
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            SegmentTabs(options: [(.limit, "時間の上限"), (.time, "時刻で休み")], selection: $tab)
            tools
        }
        .tint(Color.appLeafText)
        .padding(.top, 6)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            Menu {
                Picker("並べ替え", selection: $sort) {
                    Text(tab == .limit ? "使い切ったもの・短い順" : "早い順").tag(LockSort.soon)
                    Text("作った順").tag(LockSort.made)
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("並べ替え")
            Button(action: add) {
                Image(systemName: "plus").font(.system(size: 21, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(tab == .limit ? "時間の上限を足す" : "休みを足す")
            .disabled(!viewModel.isAuthorized)
        }
    }

    private func add() {
        Haptics.impact(.light)
        switch tab {
        case .limit:
            if viewModel.canAddFrame { viewModel.beginAddingFrame() } else { isShowingLimitFull = true }
        case .time:
            isChoosingKind = true
        }
    }

    private var empty: some View {
        Text(viewModel.isAuthorized ? "まだありません。右上の「＋」で足せます" : "まだありません").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
            .frame(maxWidth: .infinity, minHeight: 88)
    }

    // MARK: - 時間の上限

    /// 後ろに行、手前に残り時間。逆にすると、行の不透明な地に隠れる（2026-08-07）。
    /// 残り時間の側は押せないようにし、押した所はすべて行に届ける
    private var usageLimits: some View {
        ZStack(alignment: .top) {
            VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
                ForEach(viewModel.arrangedFrames) { frame in
                    Button { beginEditing(frame) } label: {
                        UsageLimitRow(frame: frame, todayAllowance: viewModel.todayAllowance(for: frame), pendingChange: viewModel.pendingChange(for: frame),
                                      isAuthorized: viewModel.isAuthorized, isToday: viewModel.isActiveToday(frame))
                    }
                    .buttonStyle(.plain)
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
    /// 大きさを決めないと0になって見えないため、行の一覧と同じ高さを渡す（2026-08-07）
    private var remainingGauges: some View {
        let count = CGFloat(viewModel.activeFrames.count)
        return TimelineView(.periodic(from: .now, by: 60)) { context in
            DeviceActivityReport(.remainingScreenTime, filter: makeFilter(now: context.date))
        }
        // 順番・今日の上限・登録の状態が変わったら、前の絵を残さずに描き直す
        .id(viewModel.arrangedFrames.map { "\($0.id)_\(viewModel.todayAllowance(for: $0) ?? -1)" } + viewModel.usageLimitErrors.keys.map(\.uuidString).sorted())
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

    // MARK: - 時刻で休み

    private func timeLocks(at now: Date) -> some View {
        VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
            ForEach(viewModel.timeRows(at: now, sort: sort)) { row in
                VStack(alignment: .leading, spacing: 4) {
                    switch row.lock {
                    case .frame(let frame): frameRow(frame, row)
                    case .promise(let entry): promiseRow(entry, row, at: now)
                    }
                    if let reason = row.brokenReason { FormErrorText(message: reason).padding(.horizontal, 4) }
                }
            }
        }
    }

    /// 曜日でくり返す休みと、1回だけの休み
    private func frameRow(_ frame: ScheduledLockFrame, _ row: AppLockViewModel.TimeRow) -> some View {
        let change = frame.dateRange == nil ? viewModel.scheduledLockPendingChange(for: frame) : nil
        return VStack(spacing: 0) {
            Button {
                if frame.dateRange == nil { viewModel.beginEditingScheduledLockFrame(frame) } else { openedReservation = frame }
            } label: {
                timeRow(frame.dateRange?.timeText ?? Self.text(frame.startTime, frame.endTime), selection: frame.restrictedSelection, row) {
                    if let change { PendingChangeBadge(change: change) }
                    Text(frame.dateRange?.dayText ?? AppLockStatusText.weekdays(frame.activeWeekdays))
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint(frame.dateRange == nil ? "編集の画面を開きます" : "削除できる画面を開きます")
            if change == .pendingDeletion {
                Button("削除をやめる") { viewModel.restoreScheduledLockFrame(frame) }.buttonStyle(TextButtonStyle())
                    .accessibilityLabel("\(ClockText.short(frame.startTime))からの枠の削除をやめる")
            }
        }
    }

    /// 約束に合わせた休み。時刻は予定に合わせて動くので、変えるときは予定の設定を開く（FR-31）
    private func promiseRow(_ entry: PromiseLockService.Entry, _ row: AppLockViewModel.TimeRow, at now: Date) -> some View {
        // 休みの最中は、その次の回を開く。次の回がなければ、最中の回の予定を開けるようにする
        let day = (entry.group.upcomingDay(after: now) ?? entry.group.runningDay(at: now)).flatMap(Date.mockDateFormatter.date(from:))
        let schedule = day.flatMap { day in FirestoreService.shared.schedules(on: day).first { $0.id == entry.group.scheduleID } }
        return Button {
            if let schedule, let day { editingPromise = ScheduleOccurrence(schedule: schedule, startDate: day) }
        } label: {
            timeRow(Self.text(entry.group.startTime, entry.group.endTime), selection: viewModel.promiseLockSelection(entry), row) {
                Image(systemName: AppSymbol.promise).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.appLeafText).accessibilityLabel("約束")
                Text(schedule?.title ?? "約束")
                if row.state.phase == .notToday, let day { Text(day.formatted(.dateTime.month(.defaultDigits).day().weekday().locale(Locale(identifier: "ja_JP")))) }
            }
        }
        .buttonStyle(.plain)
        .disabled(schedule == nil)
        .accessibilityHint("予定の設定を開きます")
    }

    private func timeRow<Caption: View>(_ time: String, selection: FamilyActivitySelection, _ row: AppLockViewModel.TimeRow,
                                        @ViewBuilder caption: @escaping () -> Caption) -> some View {
        let isStopped = !viewModel.isAuthorized || row.brokenReason != nil, isRunning = row.state.phase == .running && !isStopped
        return LockRow(selection: selection, isDimmed: row.state.isDimmed,
                       bar: LockProgressBar(fraction: isStopped ? 0 : row.state.fraction, isResting: isRunning)) {
            Text(time).font(.appFont(.title2).monospacedDigit()).foregroundStyle(Color.appInk)
        } caption: {
            if isStopped { LockBadge(text: "停止中", color: .appDuskText) }
            caption()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isRunning ? "休み中" : row.state.phase == .finished ? "今日は終わりました" : row.state.phase == .notToday ? "今日はありません" : "")
    }

    private static func text(_ start: String, _ end: String) -> String { "\(ClockText.short(start))–\(ClockText.short(end))" }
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
