import SwiftUI

/// SCR-03 ホーム画面（FR-04一覧・FR-09実施記録・FR-14ストリーク表示）。タブバーの起点画面。
/// デザイン：「絵日記帳」— 今の空の挿絵をマスキングテープで貼り、行は完了すると遅れ状況の
/// バッジに切り替わる（2026-07-30：朱印「済」演出は廃止。ユーザー要望）。
struct HomeView: View {
    @StateObject private var viewModel: HomeViewModel
    private let allowsScheduleEditing: Bool
    private let resetRequest: Int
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
    @State private var underlineProgress: CGFloat = 0

    @MainActor
    init(viewModel: HomeViewModel? = nil, allowsScheduleEditing: Bool = true, resetRequest: Int = 0) {
        self.allowsScheduleEditing = allowsScheduleEditing
        self.resetRequest = resetRequest
        _viewModel = StateObject(wrappedValue: viewModel ?? HomeViewModel())
    }

    /// 2026-07-30改訂：日付の見せ方を「日」を大きく・「月」「曜日」を添える形に分割した
    /// （単調な1行表示から、日記の見出しらしい強弱のあるレイアウトへ変更。ユーザー要望）
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "d"
        return formatter
    }()
    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月"
        return formatter
    }()
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "EEEE"
        return formatter
    }()

    private var currentPhase: DayPhase {
        DayPhase.from(hour: Calendar.current.component(.hour, from: Date()))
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
                Button("読み込みに失敗しました。再読み込み") { viewModel.retryLoading() }
                    .font(.footnote).padding(8)
            }
            journal
        }
        .onChange(of: scenePhase) { _ in viewModel.objectWillChange.send() }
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

    // MARK: - いま／次の約束（詳細設計14-3）

    @ViewBuilder
    private var nextPromise: some View {
        if viewModel.isDisplayingToday {
            TimelineView(.everyMinute) { context in
                if let promise = NextPromise.find(in: viewModel.daySegments.map(\.occurrence), now: context.date, status: { viewModel.status(for: $0) }) {
                    let schedule = promise.occurrence.schedule
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(promiseLabel(promise.phase)).font(.appFont(.caption, weight: .bold)).foregroundStyle(Color.appLeafText)
                            Text("\(schedule.startTime) \(schedule.title)").font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appInk).lineLimit(2)
                            Text(promiseDetail(promise)).font(.appFont(.caption, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 0)
                        if promise.phase != .running {
                            Button {
                                Haptics.impact(.medium)
                                viewModel.startRecord(for: promise.occurrence)
                            } label: {
                                Text("開始").font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.white)
                                    .padding(.horizontal, 18).frame(minWidth: 64, minHeight: 44)
                                    .background(Capsule().fill(Color.appButton))
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.firestoreService.isMemoryOnly || interactionGate.isSuppressed)
                            .accessibilityLabel("\(schedule.title)、開始")
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
                    .background(Color.appCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.appLeaf, lineWidth: 1.5) }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func promiseLabel(_ phase: NextPromise.Phase) -> String {
        if case .next = phase { return "次の約束" }
        return "いま"
    }

    private func promiseDetail(_ promise: NextPromise) -> String {
        if case .next(let minutes) = promise.phase { return "あと\(RemainingTime.duration(minutes: minutes))で始まります" }
        return "\(promise.occurrence.schedule.endTime)まで"
    }

    // MARK: - 日記帳（今日のページ）

    private var journal: some View {
        let service = viewModel.firestoreService
        let privateDisplay = viewModel.todayPrivateEventDisplay
        let holidayUnresolved = privateDisplay.hasUnresolvedHoliday || service.scheduleHolidayStatusUnresolved(on: viewModel.homeDate)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).id("home-top")
                AppLockAccessNotice()
                header
                    .padding(.bottom, 20)
                nextPromise

                if holidayUnresolved {
                    Text(WeeklyDayCondition.unavailableHolidayMessage)
                        .font(.footnote).foregroundStyle(Color.appInkMuted).padding(.bottom, 12)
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
                        Label("時間の予定", systemImage: "clock").font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appInk)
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
                                         category: viewModel.category, editDestination: { occurrence in
                        AnyView(ScheduleEditDestination(occurrence: occurrence, service: service, allowsAppliedPersonalization: true))
                    }, recordControls: { occurrence in
                        AnyView(StartStopButton(status: viewModel.status(for: occurrence), delayText: viewModel.delayText(for: occurrence),
                            onStart: { viewModel.startRecord(for: occurrence) }, onStop: { viewModel.stopRecord(for: occurrence) },
                            scheduleTitle: occurrence.schedule.title,
                            bandColorHex: viewModel.category(for: occurrence.schedule)?.colorHex ?? "#CED4DA")
                            .frame(minHeight: 44)
                            .disabled(!viewModel.isDisplayingToday || viewModel.firestoreService.isMemoryOnly))
                    })
                }.padding(16).softCard().padding(.bottom, 16)

            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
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
        .onChange(of: resetRequest) { _ in beginHomeReturn() }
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
            withAnimation(.easeOut(duration: 0.7).delay(0.3)) {
                underlineProgress = 1
            }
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
            // 2026-08-01改訂：完了ごとに花が咲く演出（`IllustrationBloomOverlay`）を一旦廃止し、
            // 独立していた日付欄（旧「巨大な数字＋縦アクセントバー」ブロック）を挿絵の中に統合した
            // （ユーザー要望。花の演出は再検討まで保留のため`IllustrationBloomOverlay.swift`自体は
            // 削除しない）
            // 2026-08-01・4回目の追記：`dateOverlay`を`SkyScene`と同じZStack内（＝`TapedPicture`が
            // 貼り絵演出のために掛けている`rotationEffect`の内側）に置いていたため、日付欄も挿絵ごと
            // 斜めに傾いて見えていた（「斜めになっているので横並びにしてほしい」との指摘）。
            // `TapedPicture`の外側に`overlay`として重ねる形に変更し、挿絵は傾いたまま日付欄だけ
            // 水平を保つようにした
            TapedPicture(tapeColor: currentPhase.shapeColor) {
                SkyScene(phase: currentPhase)
            }
            .frame(height: 104)
            .overlay { dateOverlay }
            .overlay {
                HStack {
                    Button { moveHomeDay(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("前日")
                    Spacer()
                    Button { moveHomeDay(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("翌日")
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 6)

            // 見出しの罫線は左から右へ筆が走るように引かれる
            InkRule()
                .trim(from: 0, to: underlineProgress)
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(height: 4)
        }
    }

    /// 挿絵（`SkyScene`）の中央に重ねる日付欄（2026-08-01新設。2026-08-01・4回目の追記：
    /// ①`TapedPicture`の傾きの影響を受けないよう挿絵の外側に重ねる構成に変更（`header`参照）、
    /// ②日付と月/曜日の間の仕切り線（`Capsule`）を復活、③土曜日は青系・日曜日は赤系に曜日の
    /// 文字色を変える（それ以外の曜日は白のまま）。
    /// - 台紙：うっすら透ける白（0.16opacity）の角丸（3回目で追加した実験的な構成のまま）
    /// - 日付の数字：`currentPhase.shapeColor`（時間帯の差し色。3回目で「元の色」に戻したまま）
    ///
    /// 2026-08-04・5回目の追記：4回目の対策（挿絵の傾きの外側に配置）を実機で確認しても
    /// まだ「斜めに見える」との指摘。真の原因は`rotationEffect`ではなく、`HStack`の
    /// `.firstTextBaseline`揃えだったと判明：「4」（`.largeTitle`、約34pt）と「8月／火曜日」の
    /// 2行スタック（`.footnote`＋`.caption2`、13pt前後）の文字サイズ差が大きく、両者の
    /// ベースラインを揃えると「4」の上端だけが大きく突き出た非対称な台形状のシルエットになり、
    /// これが背後の挿絵自体の傾きと重なって余計に「斜め」に見えていた（挿絵の傾きが直接
    /// 台紙に伝わっていたわけではない）。`.firstTextBaseline`→`.center`に変更し、「4」と
    /// 「月／曜日」ブロックの中心を横一直線に揃えることで解消した
    private var dateOverlay: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(Self.dayFormatter.string(from: viewModel.homeDate))
                .font(.appFont(.largeTitle, weight: .black))
                .tracking(-1.5)
                .foregroundStyle(currentPhase.textColor)

            Capsule()
                .fill(Color.appInkFaint)
                .frame(width: 2.5, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(Self.monthFormatter.string(from: viewModel.homeDate))
                    .font(.appFont(.footnote, weight: .bold))
                    .foregroundStyle(Color.appInk)
                Text(Self.weekdayFormatter.string(from: viewModel.homeDate))
                    .font(.appFont(.caption2, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(weekdayAccentColor)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.appCard)
        )
        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
        .accessibilityElement(children: .combine)
    }

    /// 曜日文字の色（2026-08-01・4回目追加）。土曜＝青系（`appDayText`）、日曜＝赤系
    /// （`appDuskText`。既存パレットに純粋な赤トークンがないため最も近いコーラル系を採用）、
    /// それ以外は本文の色（2026-12-26：空の絵に白文字では読めないため、台紙を不透明にした）
    private var weekdayAccentColor: Color {
        switch Calendar.current.component(.weekday, from: viewModel.homeDate) {
        case 1: return Color.appDuskText
        case 7: return Color.appDayText
        default: return .appInk
        }
    }

    /// オフラインバナー（ERR-05）・通知許可バナー（ERR-13）共通のスタイル
    private func banner(text: String) -> some View {
        Text(text)
            .font(.appFont(.footnote, weight: .regular))
            .foregroundStyle(Color.appDuskText)
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(Color.appDusk.opacity(0.20))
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
                .foregroundStyle(Color.white)
                .frame(width: 64, height: 64)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [.appButton, .appButtonDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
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
