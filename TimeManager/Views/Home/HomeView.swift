import SwiftUI

/// SCR-03 ホーム画面（FR-04一覧・FR-09実施記録・FR-14ストリーク表示）。タブバーの起点画面。
/// 一番上は、約束の進み具合で動く絵（`HomeSceneView`、FR-33）。
struct HomeView: View {
    @StateObject private var viewModel: HomeViewModel
    private static let margin: CGFloat = 20
    private let allowsScheduleEditing: Bool
    private let resetRequest: Int
    /// 外から出した画面（理由の記録、バーコードの読み取り）に隠れているか
    private let isCovered: Bool
    @State private var isShowingOverlaps = false
    @StateObject private var interactionGate = ScheduleInteractionGate()
    @State private var retainedContentHeight: CGFloat = 0
    @State private var naturalContentHeight: CGFloat = 0
    @StateObject private var returnScroll = ScheduleReturnScroll()
    @State private var returnRevision = 0
    @State private var returnPending = false
    @State private var returnVisible = false
    @State private var returnRouteRevision = 0
    @State private var returnDate = Date.distantPast
    @Environment(\.scheduleReturnContext) private var returnContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showScheduleForm = false
    @State private var privateEditor: PrivateEventEditor?
    @State private var savedScheduleSnapshot: SavedScheduleSnapshot?
    @State private var savedScheduleApply: SavedScheduleApplyViewModel?
    @Environment(\.scenePhase) private var scenePhase
    @State private var timelineFocus = 0
    @State private var leftAt: Date?

    @MainActor
    init(viewModel: HomeViewModel? = nil, allowsScheduleEditing: Bool = true, resetRequest: Int = 0, isCovered: Bool = false) {
        self.isCovered = isCovered
        self.allowsScheduleEditing = allowsScheduleEditing
        self.resetRequest = resetRequest
        _viewModel = StateObject(wrappedValue: viewModel ?? HomeViewModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isOffline {
                banner(text: "オフラインです。復旧後に同期されます")
            }
            if viewModel.notificationPermissionDenied {
                banner(text: "通知が許可されていないため、リマインドは届きません。設定アプリから許可してください")
            }

            if viewModel.loadError {
                OperationResultBanner(message: "読み込みに失敗しました", isError: true, retry: { viewModel.retryLoading() }, retryTitle: "再読み込み")
                    .padding(.horizontal).padding(.vertical, 8)
            }
            journal
        }
        .onChange(of: scenePhase) { phase in
            viewModel.objectWillChange.send()
            if phase == .background { leftAt = Date() }
            // しばらく離れて戻ったときは、時間軸を今の時刻に合わせ直す
            if phase == .active, let left = leftAt {
                leftAt = nil
                if Date().timeIntervalSince(left) > 600 { timelineFocus += 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in viewModel.objectWillChange.send() }
        .sheet(item: $privateEditor) { editor in
            PrivateEventFormSheet(event: editor.event, occurrence: editor.occurrence, initialDate: editor.date, service: viewModel.firestoreService)
        }
        .sheet(item: $savedScheduleSnapshot) { snapshot in
            SaveScheduleSheet(service: viewModel.firestoreService, snapshot: snapshot, onSuccess: OperationBanner.success)
        }
        .sheet(item: $savedScheduleApply) { model in
            ApplySavedScheduleSheet(service: viewModel.firestoreService, model: model, onSuccess: OperationBanner.success)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence, service: viewModel.firestoreService, allowsAppliedPersonalization: true)
        }
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination(initialDate: viewModel.homeDate, service: viewModel.firestoreService) {
                showScheduleForm = false
            }
        }
    }

    // MARK: - 日記帳（今日のページ）

    private var journal: some View {
        let service = viewModel.firestoreService
        let privateDisplay = viewModel.todayPrivateEventDisplay
        let holidayUnresolved = privateDisplay.hasUnresolvedHoliday || service.scheduleHolidayStatusUnresolved(on: viewModel.homeDate)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).id("home-top")
                AppLockAccessNotice().padding(.top, 12)
                header
                    .padding(.bottom, 20)
                if holidayUnresolved {
                    Text(WeeklyDayCondition.unavailableHolidayMessage)
                        .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).padding(.bottom, 12)
                }
                PrivateEventCard(display: privateDisplay,
                    hasSeries: viewModel.firestoreService.privateEvents.contains { $0.privateRecurrence != nil },
                    series: { viewModel.firestoreService.privateSeriesForEditing() },
                    onAdd: { if privateEditor == nil && !showScheduleForm && savedScheduleSnapshot == nil { privateEditor = PrivateEventEditor(date: viewModel.homeDate) } },
                    onEdit: { occurrence in
                        guard privateEditor == nil && !showScheduleForm && savedScheduleSnapshot == nil else { return }
                        privateEditor = PrivateEventEditor(occurrence: occurrence, date: viewModel.homeDate)
                    })
                    .padding(.bottom, 20)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("時間の予定").font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appInk)
                        Spacer()
                        if allowsScheduleEditing {
                            SavedScheduleMenu(date: viewModel.homeDate, save: {
                                guard let ownerID = service.privateEventOwnerID else { return }
                                cancelHomeMotion()
                                savedScheduleSnapshot = SavedScheduleSnapshot(ownerID: ownerID, rows: service.savedScheduleRows(on: viewModel.homeDate, calendar: .current), date: viewModel.homeDate)
                            }, apply: {
                                guard let ownerID = service.privateEventOwnerID else { return }
                                cancelHomeMotion()
                                savedScheduleApply = SavedScheduleApplyViewModel(service: service, ownerID: ownerID, fixedDate: viewModel.homeDate)
                            })
                            .disabled(service.privateEventOwnerID == nil || interactionGate.isSuppressed || returnScroll.isHomeDaySliding)
                            Button { showScheduleForm = true } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                                .tint(Color.appLeafText).disabled(interactionGate.isSuppressed || returnScroll.isHomeDaySliding)
                                .accessibilityLabel("時間の予定を追加")
                        }
                    }
                    ScheduleTimelineView(displayDate: viewModel.homeDate, segments: viewModel.daySegments,
                                         category: viewModel.category, status: viewModel.status(for:), editDestination: { occurrence in
                        AnyView(ScheduleEditDestination(occurrence: occurrence, service: service, allowsAppliedPersonalization: true))
                    }, recordControls: { occurrence in
                        let status = viewModel.status(for: occurrence)
                        // 今日以外の日は、押せない「開始」を並べない
                        guard viewModel.isDisplayingToday || status != .notStarted else { return AnyView(EmptyView()) }
                        return AnyView(RecordStatusControl(status: status, delayText: viewModel.delayText(for: occurrence),
                                                           scheduleTitle: occurrence.schedule.title) { viewModel.startRecord(for: occurrence) }
                            .disabled(!viewModel.isDisplayingToday || viewModel.firestoreService.isMemoryOnly))
                    }, showsRecordControls: viewModel.isDisplayingToday, focusRequest: timelineFocus,
                                         onOverlapList: { isShowingOverlaps = $0 })
                }.padding(16).softCard().padding(.bottom, 16)

            }
            .padding(.horizontal, Self.margin)
            .padding(.bottom, 16)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: ScheduleContentHeightKey.self, value: geometry.size.height)
            })
            .frame(minHeight: retainedContentHeight, alignment: .topLeading)
            .background(ScheduleReturnAnchor(target: .home, key: viewModel.homeDate.dateKey, owner: returnScroll, onLayout: homeContentDidLayout))
        }
        .onPreferenceChange(ScheduleContentHeightKey.self) { height in
            naturalContentHeight = height
            retainedContentHeight = max(retainedContentHeight, height)
        }
        .modifier(SchedulePageSwipe(gate: interactionGate, move: swipeHomeDay, onInteraction: cancelHomeMotion,
                                    isTransitioning: returnScroll.isHomeDaySliding))
        .onChange(of: resetRequest) { _ in
            timelineFocus += 1
            beginHomeReturn()
        }
        .onChange(of: viewModel.homeDate) { date in
            returnScroll.cancelHomeDaySlide(unlessKey: date.dateKey)
            if returnPending && date != returnDate { cancelHomeReturn() }
        }
        .onChange(of: returnContext.renderedRevision) { _ in cancelHomeMotion() }
        .onChange(of: returnContext.isSelected(.home)) { selected in
            if !selected { cancelHomeMotion() }
        }
        .onChange(of: reduceMotion) { _ in
            returnScroll.cancelHomeDaySlide()
            returnScroll.finishImmediately()
        }
        .onChange(of: privateEditor != nil) { _ in cancelHomeMotion() }
        .onChange(of: showScheduleForm) { _ in cancelHomeMotion() }
        .onDisappear { returnVisible = false; cancelHomeMotion(); returnScroll.onManualScroll = nil }
        .onAppear {
            returnVisible = true
            returnScroll.onManualScroll = cancelHomeMotion
            driveHomeReturn()
        }
    }

    private func moveHomeDay(_ offset: Int) { cancelHomeMotion(); viewModel.moveDay(by: offset) }

    private func swipeHomeDay(_ offset: Int) {
        guard let target = Calendar.current.date(byAdding: .day, value: offset, to: viewModel.homeDate) else { return }
        slideHomeDay(to: target, direction: offset)
    }

    private func slideHomeDay(to target: Date, direction: Int) {
        cancelHomeMotion()
        if !reduceMotion {
            returnScroll.prepareHomeDaySlide(targetKey: target.dateKey, direction: direction)
        }
        viewModel.showDay(target)
    }

    private func homeContentDidLayout() {
        returnScroll.layoutHomeDaySlide(key: viewModel.homeDate.dateKey)
        driveHomeReturn()
    }

    private func cancelHomeMotion() {
        returnScroll.cancelHomeDaySlide()
        cancelHomeReturn()
    }

    private func beginHomeReturn() {
        guard returnVisible, returnContext.isSelected(.home),
              returnContext.revision() == returnContext.renderedRevision,
              privateEditor == nil, !showScheduleForm,
              !returnPending, !returnScroll.isAnimating, !returnScroll.isHomeDaySliding else { return }
        returnRevision &+= 1
        returnRouteRevision = returnContext.revision()
        returnDate = viewModel.homeDate
        returnPending = true
        driveHomeReturn()
    }

    private func cancelHomeReturn() {
        guard returnPending || returnScroll.isAnimating else { return }
        returnRevision &+= 1
        returnPending = false
        returnScroll.cancel()
    }

    private func driveHomeReturn() {
        guard returnPending, returnVisible, !returnScroll.isAnimating,
              returnContext.isSelected(.home), returnContext.revision() == returnRouteRevision,
              viewModel.homeDate == returnDate, privateEditor == nil, !showScheduleForm,
              let atTop = returnScroll.isHomeAtTop(key: returnDate.dateKey) else { return }
        let today = viewModel.currentDate
        switch HomeDayReturnAction(atTop: atTop, displayedDate: returnDate, today: today) {
        case .none:
            returnPending = false
            return
        case .showToday(let direction):
            returnPending = false
            slideHomeDay(to: today, direction: direction)
            return
        case .scrollToTop:
            break
        }
        let request = returnRevision
        returnScroll.move(to: .home, key: returnDate.dateKey, centered: false, duration: reduceMotion ? 0 : 0.3) { reached in
            guard request == returnRevision, returnPending else { return }
            guard reached, returnVisible, returnContext.isSelected(.home),
                  returnContext.revision() == returnRouteRevision, viewModel.homeDate == returnDate,
                  privateEditor == nil, !showScheduleForm else { cancelHomeReturn(); return }
            returnPending = false
            retainedContentHeight = naturalContentHeight
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSceneView(date: viewModel.homeDate, promises: viewModel.picturePromises, startedAt: viewModel.pictureStartedAt,
                          days: { viewModel.pictureDays }, isTabSelected: returnVisible && returnContext.isSelected(.home),
                          isCovered: isCovered || isShowingOverlaps || privateEditor != nil || showScheduleForm
                            || savedScheduleSnapshot != nil || savedScheduleApply != nil,
                          now: { viewModel.currentDate }, moveDay: moveHomeDay)
                // 画面の端まで広げる
                .padding(.horizontal, -Self.margin)

            if !viewModel.isDisplayingToday {
                Button {
                    let today = viewModel.currentDate
                    slideHomeDay(to: today, direction: today > viewModel.homeDate ? 1 : -1)
                } label: { Text("今日へ戻る") }
                .buttonStyle(TextButtonStyle(fillsWidth: true))
                .disabled(interactionGate.isSuppressed || returnScroll.isHomeDaySliding)
            }
        }
    }

    /// オフラインバナー（ERR-05）・通知許可バナー（ERR-13）共通のスタイル
    private func banner(text: String) -> some View {
        Text(text)
            .font(.appFont(.footnote, weight: .regular))
            .foregroundStyle(Color.appDuskText)
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(Color.appDusk.opacity(0.12))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.appDusk.opacity(0.5))
                    .frame(height: 1)
            }
    }

    /// 画面下部中央の大きな新規追加ボタン（2026-07-22：ナビゲーションバーの小さいボタンから変更）
    private var addScheduleFAB: some View {
        Button {
            Haptics.impact()
            showScheduleForm = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.appButtonText)
                .frame(width: 64, height: 64)
                .background(
                    Circle().fill(
                        Color.appButton
                    )
                )
                .appShadow(.raised)
        }
        .padding(.bottom, 16)
        .accessibilityLabel("新規追加")
    }

    /// 2026-07-24の3D拡張・3回目：晴れ・曇り・点線の＋マークだった2Dイラストを廃止し、
    /// ミニ3D庭（芝＋じょうろ）に置き換えていたが、2026-08-01：ユーザー要望により3D表現を撤去し
    /// 元の2Dイラスト（`EmptyScheduleIllustration`。SCR-05カレンダー画面の空状態と共通）に戻した。
    /// カード全体をタップすると「予定を追加する」操作になる（FABと同じ導線）。
    private var emptyState: some View {
        VStack(spacing: DesignTokens.spacingM) {
            Text("本日の時間管理の予定はまだありません。＋から追加しましょう")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 24)

            Spacer(minLength: 12)

            Button {
                Haptics.impact()
                showScheduleForm = true
            } label: {
                EmptyScheduleIllustration(size: 180)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("新規追加")

            Spacer(minLength: 80)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// MARK: - 日記帳の1行（時刻｜時間帯アイコン｜予定｜印影）

private struct JournalEntryRow: View {
    let occurrence: ScheduleOccurrence
    private var schedule: Schedule { occurrence.schedule }
    let category: Category?
    let status: RecordStatus
    /// 実際の開始・終了時刻とストップウォッチの色替え判定・遅れ文言（2026-07-29：
    /// 開始・終了2段階記録への全面改訂に伴いdelayBadgeから置き換え）
    let actualStartAt: Date?
    let actualEndAt: Date?
    let scheduledEndDate: Date?
    let delayText: String?
    let allowsRecording: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void

    private var isDone: Bool { status == .done }
    private var isExpanded: Bool { status != .notStarted }
    private var phase: DayPhase { DayPhase.from(timeString: schedule.startTime) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(schedule.startTime)
                        .font(.appFont(.title3).monospacedDigit())
                        .foregroundStyle(phase.textColor)
                    Text(schedule.endTime)
                        .font(.appFont(.footnote, weight: .regular).monospacedDigit())
                        .foregroundStyle(Color.appInkMuted)
                }
                .frame(width: 58, alignment: .trailing)
                .opacity(isDone ? 0.55 : 1)

                // 糸の上に座る時間帯アイコン（朝焼け・昼空・夕暮れ・夜）
                Image(systemName: phase.symbolName)
                    .font(.system(size: 11))
                    .foregroundStyle(phase.shapeColor)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.appPaper))
                    .opacity(isDone ? 0.55 : 1)

                NavigationLink(value: occurrence) {
                    HStack(spacing: 6) {
                        if let category {
                            categoryDot(category)
                        }
                        Text(schedule.title)
                            .font(.appFont(.title3))
                            .foregroundStyle(isDone ? Color.appInkMuted : Color.appInk)
                            .strikethrough(isDone, color: Color.appInkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

            }

            if schedule.isProtectedTime && isExpanded {
                RecordDetailPanel(
                    status: status,
                    actualStartAt: actualStartAt,
                    actualEndAt: actualEndAt,
                    scheduledEndDate: scheduledEndDate,
                    onCancel: onCancel,
                    // 2026-07-30追加：「実績のやり直し」はonStartをそのまま再利用する
                    // （FirestoreService.startRecordがactualEndAtも削除するため、完了済みからの
                    // やり直しでも安全に使い回せる。JournalComponents.swift参照）
                    onRestart: onStart
                )
                .disabled(!allowsRecording)
                .allowsHitTesting(allowsRecording)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .animation(DesignTokens.completionAnimation, value: status)
    }

    /// カテゴリを表す小さな色ドット（2026-07-30改訂：マステ風タグ`categoryTape`から簡略化。
    /// ユーザーが提案案「C. 色ドットのみに簡略化」を選択。色だけでは種類が分からないため
    /// VoiceOver向けにカテゴリ名を`accessibilityLabel`で補う）
    private func categoryDot(_ category: Category) -> some View {
        Circle()
            .fill(Color(hex: category.colorHex))
            .frame(width: 8, height: 8)
            .accessibilityLabel(category.name)
    }
}

#Preview("通常") {
    NavigationStack {
        HomeView()
    }
}

#Preview("空の状態") {
    let emptyStore = FirestoreService(schedules: [], categories: MockData.categories, records: [])
    return NavigationStack {
        HomeView(viewModel: HomeViewModel(firestoreService: emptyStore))
    }
}

#Preview("ダークモード") {
    NavigationStack {
        HomeView()
    }
    .preferredColorScheme(.dark)
}
