import SwiftUI
import UIKit

/// SCR-05 カレンダー画面（FR-05）。
/// デザイン：「絵日記帳」— 月間ページ。予定がある日は時間帯色の小さな点で示す。
struct CalendarView: View {
    @StateObject private var viewModel: CalendarViewModel
    private let allowsScheduleEditing: Bool
    private let resetRequest: Int
    @StateObject private var interactionGate = ScheduleInteractionGate()
    @State private var monthTransition = UUID()
    @State private var flipAngle: Double = 0
    @State private var isFlipping = false
    @StateObject private var returnScroll = ScheduleReturnScroll()
    @State private var returnFlow = CalendarReturnFlow()
    @State private var returnTarget = Date()
    @State private var returnRouteRevision = 0
    @State private var returnDateRevision = 0
    @State private var returnVisible = false
    @State private var oldMonthDate: Date?
    @State private var monthProgress = 1.0
    @State private var monthWidth: CGFloat = 0
    @State private var monthAnimationStarted = false
    @Environment(\.scheduleReturnContext) private var returnContext
    /// 日表示見出しの「＋」からのスケジュール新規登録（2026-08-04追加）
    @State private var showScheduleForm = false
    @State private var savedScheduleSnapshot: SavedScheduleSnapshot?
    @State private var savedScheduleApply: SavedScheduleApplyViewModel?
    @State private var privateEditor: PrivateEventEditor?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(viewModel: CalendarViewModel? = nil, allowsScheduleEditing: Bool = true, resetRequest: Int = 0) {
        self.allowsScheduleEditing = allowsScheduleEditing
        self.resetRequest = resetRequest
        _viewModel = StateObject(wrappedValue: viewModel ?? CalendarViewModel())
    }

    /// 2026-08-12新設（見出し刷新。下記`monthHeader`参照。旧`monthFormatter`〔"yyyy年M月"〕は
    /// 見出しを年・月の2要素に分けたことで不要になったため削除した）
    private static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年"
        return formatter
    }()

    private static let monthNumberFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M"
        return formatter
    }()

    var body: some View {
        // 2026-08-01改訂：月間グリッドの縦幅が広がった（カテゴリ色チップ表示）ことで、
        // 画面がスクロールしない`VStack`のままだと下部の予定一覧が画面に収まりきらず、
        // 一部の予定に触れられない不具合があった。画面全体を`ScrollView`にし、下までスライドして
        // 予定一覧の続きが見られるようにした（ユーザー報告により修正）
        ScrollView {
            VStack(spacing: 12) {
                Color.clear.frame(height: 0).id("calendar-top")
                if viewModel.loadError {
                    loadErrorBanner
                }

                monthPages

                DayListView(viewModel: viewModel, onAddTapped: { cancelCalendarReturn(); if allowsScheduleEditing { showScheduleForm = true } },
                    allowsSaving: allowsScheduleEditing, onSaveTapped: openSavedSchedule, onApplyTapped: openApplySchedule,
                    onPrivateAdd: {
                        guard privateEditor == nil && !showScheduleForm && savedScheduleSnapshot == nil else { return }
                        cancelCalendarReturn()
                        privateEditor = PrivateEventEditor(date: viewModel.targetDate)
                    },
                    onPrivateEdit: editPrivateEvent)
            }
        }
        .onChange(of: resetRequest) { _ in beginCalendarReturn() }
        .onChange(of: returnContext.renderedRevision) { _ in cancelCalendarReturn() }
        .onChange(of: reduceMotion) { _ in
            if returnFlow.phase != .idle { beginCalendarReturn() } else { cancelCalendarReturn() }
        }
        .onChange(of: viewModel.dateSelectionRevision) { revision in
            if returnFlow.phase != .idle && revision != returnDateRevision { cancelCalendarReturn() }
            else if isFlipping { invalidateMonthFlip() }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in cancelCalendarReturn() })
        .onAppear { returnVisible = true; returnScroll.onManualScroll = cancelCalendarReturn; driveCalendarReturn() }
        .onDisappear { returnVisible = false; cancelCalendarReturn(); returnScroll.onManualScroll = nil }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence, service: viewModel.firestoreService, allowsAppliedPersonalization: true)
        }
        .sheet(item: $privateEditor) { editor in
            PrivateEventFormSheet(event: editor.event, occurrence: editor.occurrence, initialDate: editor.date, service: viewModel.firestoreService)
        }
        .sheet(item: $savedScheduleSnapshot) { snapshot in
            SaveScheduleSheet(service: viewModel.firestoreService, snapshot: snapshot, onSuccess: OperationBanner.success)
        }
        .sheet(item: $savedScheduleApply) { model in
            ApplySavedScheduleSheet(service: viewModel.firestoreService, model: model, onSuccess: OperationBanner.success)
        }
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination(initialDate: viewModel.targetDate, service: viewModel.firestoreService) {
                showScheduleForm = false
            }
        }
    }

    private func openSavedSchedule() {
        let service = viewModel.firestoreService
        guard let ownerID = service.privateEventOwnerID, privateEditor == nil, !showScheduleForm else { return }
        cancelCalendarReturn()
        savedScheduleSnapshot = SavedScheduleSnapshot(ownerID: ownerID, rows: service.savedScheduleRows(on: viewModel.targetDate, calendar: .current), date: viewModel.targetDate)
    }

    private func openApplySchedule() {
        let service = viewModel.firestoreService
        guard let ownerID = service.privateEventOwnerID, privateEditor == nil, !showScheduleForm else { return }
        cancelCalendarReturn()
        savedScheduleApply = SavedScheduleApplyViewModel(service: service, ownerID: ownerID, fixedDate: viewModel.targetDate)
    }

    private var returnLayoutKey: String { viewModel.targetDate.dateKey + (oldMonthDate == nil ? "-settled" : "-sliding-\(monthWidth)") }

    private var monthPages: some View {
        let request = returnFlow.revision
        return ZStack(alignment: .topLeading) {
            monthPage(for: viewModel.targetDate, active: true)
                .offset(x: oldMonthDate == nil ? 0 : CGFloat(returnFlow.direction) * monthWidth * CGFloat(1 - monthProgress))
            if let oldMonthDate {
                monthPage(for: oldMonthDate, active: false)
                    .offset(x: -CGFloat(returnFlow.direction) * monthWidth * CGFloat(monthProgress))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .clipped()
        .modifier(ScheduleMonthSlideCompletion(progress: monthProgress) { finishMonthSlide(request) })
    }

    private func editPrivateEvent(_ occurrence: PrivateEventOccurrence) {
        guard privateEditor == nil && !showScheduleForm else { return }
        cancelCalendarReturn()
        privateEditor = PrivateEventEditor(occurrence: occurrence, date: viewModel.targetDate)
    }

    private func monthPage(for date: Date, active: Bool) -> some View {
        let canHold = {
            active && returnVisible && returnContext.isSelected(.calendar) && !isFlipping && oldMonthDate == nil
                && Calendar.current.isDate(viewModel.targetDate, equalTo: date, toGranularity: .month)
                && privateEditor == nil && !showScheduleForm && !interactionGate.isSuppressed
        }
        return VStack(spacing: 12) {
            monthHeader(for: date)
            MonthGridView(viewModel: viewModel, displayedDate: date, active: active, canHold: canHold, onHold: { day in
                guard canHold() else { return }
                cancelCalendarReturn()
                interactionGate.suppress()
                privateEditor = PrivateEventEditor(date: day)
            }, onSeriesEdit: editPrivateEvent)
            .modifier(SchedulePageSwipe(gate: interactionGate, move: changeMonth, onInteraction: cancelCalendarReturn))
            .rotation3DEffect(.degrees(reduceMotion || returnFlow.phase != .idle ? 0 : flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .animation(nil, value: returnFlow.phase)
            .opacity(reduceMotion ? 1 : (abs(flipAngle) > 80 ? 0 : 1))
            .padding(.bottom, 10)
        }
        .background {
            if active { ScheduleReturnAnchor(target: .month, key: returnLayoutKey, owner: returnScroll, onLayout: driveCalendarReturn) }
        }
    }

    private func invalidateMonthFlip() {
        monthTransition = UUID()
        isFlipping = false
        flipAngle = 0
    }

    private func cancelCalendarReturn() {
        if returnFlow.phase != .idle || oldMonthDate != nil || returnScroll.isAnimating {
            returnFlow.cancel()
            returnScroll.cancel()
            oldMonthDate = nil
            monthAnimationStarted = false
            monthProgress = 1
        }
        if isFlipping || flipAngle != 0 { invalidateMonthFlip() }
    }

    private func beginCalendarReturn() {
        cancelCalendarReturn()
        guard returnContext.isSelected(.calendar) else { return }
        invalidateMonthFlip()
        let today = Date()
        returnRouteRevision = returnContext.revision()
        returnDateRevision = viewModel.dateSelectionRevision
        let direction = CalendarReturnFlow.direction(from: viewModel.targetDate, to: today)
        returnTarget = direction == 0 ? viewModel.targetDate : today
        let visible = returnScroll.frame(.month, key: returnLayoutKey).flatMap { month in
            returnScroll.viewport.map { ScheduleReturnGeometry.monthIsVisible(month, in: $0) }
        } ?? false
        returnFlow.begin(direction: direction, monthVisible: visible, reduceMotion: reduceMotion)
        if returnFlow.phase == .focusingHeading && direction != 0 { selectReturnDate() }
        driveCalendarReturn()
    }

    private func selectReturnDate() {
        viewModel.selectDate(returnTarget)
        returnDateRevision = viewModel.dateSelectionRevision
    }

    private func returnIsCurrent(_ request: Int) -> Bool {
        request == returnFlow.revision && returnFlow.phase != .idle && returnVisible &&
            returnContext.isSelected(.calendar) && returnContext.revision() == returnRouteRevision &&
            viewModel.dateSelectionRevision == returnDateRevision && privateEditor == nil && !showScheduleForm
    }

    private func driveCalendarReturn() {
        let request = returnFlow.revision
        guard returnIsCurrent(request), !returnScroll.isAnimating else { return }
        switch returnFlow.phase {
        case .idle: break
        case .revealingMonth:
            guard returnScroll.frame(.month, key: returnLayoutKey) != nil else { return }
            returnScroll.move(to: .month, key: returnLayoutKey, centered: false, duration: reduceMotion ? 0 : 0.3) { reached in
                guard returnIsCurrent(request) else { return }
                guard reached else { cancelCalendarReturn(); return }
                if returnFlow.advance(request, from: .revealingMonth) { driveCalendarReturn() }
            }
        case .slidingMonth:
            guard !monthAnimationStarted,
                  let month = returnScroll.frame(.month, key: returnLayoutKey),
                  month.size.width.isFinite, month.size.width > 0 else { return }
            if oldMonthDate == nil {
                monthWidth = month.size.width
                oldMonthDate = viewModel.targetDate
                monthProgress = 0
                monthAnimationStarted = false
                selectReturnDate()
                return
            }
            if monthWidth != month.size.width {
                monthWidth = month.size.width
                return
            }
            monthAnimationStarted = true
            withAnimation(.easeInOut(duration: 0.32)) { monthProgress = 1 }
        case .focusingHeading:
            guard returnScroll.frame(.month, key: returnLayoutKey) != nil else { return }
            returnScroll.move(to: .month, key: returnLayoutKey, centered: false, duration: reduceMotion ? 0 : 0.3) { reached in
                guard returnIsCurrent(request) else { return }
                guard reached else { cancelCalendarReturn(); return }
                _ = returnFlow.advance(request, from: .focusingHeading)
            }
        }
    }

    private func finishMonthSlide(_ request: Int) {
        guard returnIsCurrent(request), monthAnimationStarted,
              returnFlow.advance(request, from: .slidingMonth) else {
            return
        }
        oldMonthDate = nil
        monthAnimationStarted = false
        // The settled layout key must be registered before the captured destination can be scrolled to.
    }

    // MARK: - 月見出し（前月／翌月）

    /// 2026-08-01改訂：月間達成率のミニ円相（`EnsoRateView`）を廃止し、前月／翌月ボタン＋
    /// 年月表示を画面中央に配置するよう変更した（ユーザー要望）。ナビゲーションバーの
    /// 「カレンダー」見出しも不要とのことで`.navigationTitle`ごと削除した
    /// （タブ切替時のタイトルはタブバー側のラベルで分かるため、見出しテキストなしでも問題ない）
    ///
    /// 2026-08-01・2回目の追記：「年月の文字が小さい・上に余白が欲しい」との指摘を受け、
    /// 文字サイズを`.title3`→`.title2`に拡大し、`.navigationTitle`廃止で詰まって見えていた
    /// 画面最上部の余白を`.padding(.top)`で確保した
    ///
    /// 2026-08-12改訂（デザイン刷新）：見出しが簡素すぎるとの指摘を受け、3案のモックアップを
    /// `mcp__visualize`で提示しユーザーが選択（「破り取りカレンダー」案）。年を小さくトラッキング
    /// させた文字で上に添え、月の数字だけを大きくセリフ体で見せる「めくりカレンダー」風の構成に
    /// 全面刷新した。前後月ボタンは数字の下端に揃うよう`alignment: .bottom`にした
    private func monthHeader(for date: Date) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            Spacer()

            monthChevronButton(systemName: "chevron.left", label: "前の月") { changeMonth(by: -1) }

            VStack(spacing: 2) {
                Text(Self.yearFormatter.string(from: date))
                    .font(.appFont(.caption, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(Color.appLeafText)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(Self.monthNumberFormatter.string(from: date))
                        .font(.system(size: 44, weight: .medium, design: .serif))
                        .foregroundStyle(Color.appInk)
                    Text("月")
                        .font(.appFont(.title3, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .frame(minWidth: 100)

            monthChevronButton(systemName: "chevron.right", label: "次の月") { changeMonth(by: 1) }

            Spacer()
        }
        .padding(.horizontal)
        .padding(.top, 16)
    }

    private func monthChevronButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Color.appInkMuted)
        .accessibilityLabel(label)
    }

    /// 月切替時、日記のページがめくれるように一度edge-onまで回転させてから月を切り替え、
    /// 反対側から戻す（2026-07-22追加）。`accessibilityReduceMotion`時は即座に切り替える。
    private func changeMonth(by offset: Int) {
        cancelCalendarReturn()
        guard !isFlipping else { return }
        Haptics.impact()
        guard !reduceMotion else {
            viewModel.moveMonth(by: offset)
            return
        }
        isFlipping = true
        let transition = UUID()
        let selectionRevision = viewModel.dateSelectionRevision
        monthTransition = transition
        withAnimation(.easeIn(duration: 0.18)) {
            flipAngle = offset > 0 ? -90 : 90
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            guard monthTransition == transition, viewModel.dateSelectionRevision == selectionRevision else { return }
            viewModel.moveMonth(by: offset)
            flipAngle = offset > 0 ? 90 : -90
            withAnimation(.easeOut(duration: 0.22)) {
                flipAngle = 0
            }
            isFlipping = false
        }
    }

    /// FR-05 Step5・ERR-07（2026-07-30追加）
    private var loadErrorBanner: some View {
        VStack(spacing: 6) {
            Text("読み込みに失敗しました")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundStyle(Color.appDuskText)
            Button("再読み込み") {
                viewModel.reload()
            }
            .font(.appFont(.footnote, weight: .bold))
            .foregroundStyle(Color.appLeafText)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(Color.appDusk.opacity(0.20))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.appDusk.opacity(0.5))
                .frame(height: 1)
        }
    }
}

private struct MonthGridView: View {
    @ObservedObject var viewModel: CalendarViewModel
    let displayedDate: Date
    let active: Bool
    let canHold: () -> Bool
    let onHold: (Date) -> Void
    let onSeriesEdit: (PrivateEventOccurrence) -> Void
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 文字を大きくする設定では、日付と件数だけを大きく出す（マスの高さは変えない）
    private var showsCountsOnly: Bool { dynamicTypeSize >= .xxLarge }
    @Environment(\.layoutDirection) private var layoutDirection
    private var calendar: Calendar { var value = Calendar.current; value.firstWeekday = 2; return value }
    private var weeks: [[Date]] {
        guard let month = calendar.dateInterval(of: .month, for: displayedDate),
              let first = calendar.dateInterval(of: .weekOfMonth, for: month.start)?.start else { return [] }
        var result: [[Date]] = []
        var start = first
        while start < month.end {
            let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            guard days.count == 7 else { break }
            result.append(days)
            guard let next = calendar.date(byAdding: .day, value: 7, to: start) else { break }
            start = next
        }
        return result
    }
    var body: some View {
        let weeks = weeks
        let displays = weeks.map { viewModel.firestoreService.privateOccurrenceDisplay(from: $0[0], through: $0[6]) }
        var seenSeries = Set<String>()
        let limited = displays.flatMap(\.limited).filter { seenSeries.insert($0.seriesID).inserted }
        return VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(Array(["月", "火", "水", "木", "金", "土", "日"].enumerated()), id: \.offset) { index, label in
                Text(label).font(.caption).foregroundStyle(index == 6 ? Color.appDuskText : index == 5 ? .appSaturdayText : .appInkMuted).frame(maxWidth: .infinity)
            } }.padding(.bottom, 8)
            weekRows(weeks, displays: displays)
                .background {
                    if active {
                        CalendarWeekHold(weeks: layoutDirection == .rightToLeft ? weeks.map { Array($0.reversed()) } : weeks,
                                         canHold: canHold, onHold: onHold)
                            .accessibilityHidden(true)
                    }
                }
            if !limited.isEmpty {
                PrivateSeriesLimitNotice(series: limited, onEdit: onSeriesEdit)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
            }
            if displays.contains(where: \.hasUnresolvedHoliday) {
                Text(WeeklyDayCondition.unavailableHolidayMessage)
                    .font(.footnote).foregroundStyle(Color.appInkMuted)
                    .padding(.horizontal, 8).padding(.top, 8)
            }
        }.padding(.vertical, 10).padding(.horizontal, 2).softCard().padding(.horizontal, 2)
    }

    private func weekRows(_ weeks: [[Date]], displays: [PrivateEventDisplay]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(weeks.enumerated()), id: \.element.first) { index, days in
                let bands = PrivateEventWeekLayout.bands(events: displays[index].occurrences.map(\.event), days: days)
                GeometryReader { geometry in
                    let width = geometry.size.width / 7
                    let isNarrow = width < 56
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) { ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                            let selected = calendar.isDate(day, inSameDayAs: displayedDate)
                            let isToday = calendar.isDateInToday(day)
                            let covering = bands.filter { $0.startColumn <= index && index <= $0.endColumn }
                            let count = covering.filter { $0.lane >= PrivateEventWeekLayout.visibleLaneCount }.count
                            let holiday = JapaneseHolidayProvider.shared.holidayName(on: day)
                            Button { viewModel.selectDate(day) } label: {
                                VStack(spacing: 2) {
                                    dayNumber(day, isToday: isToday, isNarrow: isNarrow)
                                    if showsCountsOnly {
                                        if !covering.isEmpty { Text("\(covering.count)件").font(.system(size: 17)).foregroundStyle(Color.appInkMuted).padding(.top, 4) }
                                        Spacer(minLength: 0)
                                    } else {
                                        if let holiday { Text(JapaneseHolidayProvider.shortName(holiday)).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.9) }
                                        Spacer(minLength: 0)
                                        if count > 0 { Text("＋\(count)件").font(.system(size: 11)).foregroundStyle(Color.appInkMuted).frame(height: 13) }
                                    }
                                }
                                .foregroundStyle(dayColor(day))
                                .padding(.top, 1).padding(.bottom, selected ? 0 : 1)
                                .frame(width: width, height: 100, alignment: .top)
                                .background(selected || isToday ? Color.appLeafFaint : calendar.isDate(day, equalTo: displayedDate, toGranularity: .month) ? .clear : .appPaper)
                                .contentShape(Rectangle())
                                .overlay(alignment: .trailing) { Rectangle().fill(Color.appInkFaint).frame(width: 1) }
                                .overlay { if selected { Rectangle().strokeBorder(Color.appLeaf, lineWidth: 2) } }
                            }.buttonStyle(.plain)
                            .disabled(interactionsSuppressed)
                            .accessibilityLabel(accessibilityLabel(for: day, isToday: isToday, holiday: holiday, count: covering.count))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityAction(named: Text("この日にプライベートの予定を追加")) {
                                onHold(day)
                            }
                        } }
                        ForEach(showsCountsOnly ? [] : bands.filter { $0.lane < PrivateEventWeekLayout.visibleLaneCount }) { band in
                            Text(band.event.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                .padding(.horizontal, 4).frame(width: width * CGFloat(band.endColumn - band.startColumn + 1) - 2, height: 14, alignment: .leading)
                                .foregroundStyle(Color.readableTextColor(onHex: band.event.effectiveColorHex))
                                .background(Color(hex: band.event.effectiveColorHex), in: RoundedRectangle(cornerRadius: 4))
                                .overlay { RoundedRectangle(cornerRadius: 4).stroke(Color.appInk.opacity(0.25), lineWidth: 0.5) }
                                .accessibilityLabel(band.event.title + "、" + band.event.dateRangeText)
                                .allowsHitTesting(false)
                                .offset(x: width * CGFloat(band.startColumn) + 1, y: 42 + CGFloat(band.lane) * 15)
                        }
                    }
                }
                .frame(height: 100)
                .overlay(alignment: .top) { Rectangle().fill(Color.appInkFaint).frame(height: 1).allowsHitTesting(false) }
            }
        }
    }
    private func dayColor(_ day: Date) -> Color {
        switch JapaneseHolidayProvider.shared.dayColor(on: day) {
        case .holiday: return .appDuskText
        case .saturday: return .appSaturdayText
        case .regular: return calendar.isDate(day, equalTo: displayedDate, toGranularity: .month) ? .appInk : .appInkMuted
        }
    }

    /// 今日は、薄い緑の地だけでは選択中と見分けにくいため、丸印を付ける
    private func dayNumber(_ day: Date, isToday: Bool, isNarrow: Bool) -> some View {
        Text("\(calendar.component(.day, from: day))")
            .font(.system(size: showsCountsOnly ? 20 : isNarrow ? 13 : 14, weight: .bold))
            .foregroundStyle(isToday ? Color.appPaper : dayColor(day))
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: showsCountsOnly ? 26 : 18)
            .background { if isToday { Capsule().fill(Color.appLeafText) } }
    }

    private func accessibilityLabel(for day: Date, isToday: Bool, holiday: String?, count: Int) -> String {
        var parts = [day.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ja_JP")))]
        if isToday { parts.append("今日") }
        if let holiday { parts.append(holiday) }
        if count > 0 { parts.append("プライベートの予定\(count)件") }
        return parts.joined(separator: "、")
    }
}

private enum CalendarWeekCell {
    static func day(at point: CGPoint, in bounds: CGRect, weeks: [[Date]]) -> Date? {
        guard !weeks.isEmpty, bounds.width > 0, bounds.height > 0,
              bounds.width.isFinite, bounds.height.isFinite,
              point.x >= bounds.minX, point.x < bounds.maxX,
              point.y >= bounds.minY, point.y < bounds.maxY else { return nil }
        let row = Int((point.y - bounds.minY) / (bounds.height / CGFloat(weeks.count)))
        let column = Int((point.x - bounds.minX) / (bounds.width / 7))
        guard weeks.indices.contains(row), weeks[row].indices.contains(column) else { return nil }
        return weeks[row][column]
    }
}

private struct CalendarWeekHold: UIViewRepresentable {
    let weeks: [[Date]]
    let canHold: () -> Bool
    let onHold: (Date) -> Void

    func makeUIView(context: Context) -> CalendarWeekHoldView { CalendarWeekHoldView() }

    func updateUIView(_ view: CalendarWeekHoldView, context: Context) {
        view.update(weeks: weeks, canHold: canHold, onHold: onHold)
    }

    static func dismantleUIView(_ view: CalendarWeekHoldView, coordinator: ()) { view.invalidate() }
}

private final class CalendarWeekHoldView: UIView, UIGestureRecognizerDelegate {
    private weak var scrollView: UIScrollView?
    private var weeks: [[Date]] = []
    private var canHold: () -> Bool = { false }
    private var onHold: (Date) -> Void = { _ in }
    private var pendingDay: Date?
    private var isActive = true
    private lazy var hold: UILongPressGestureRecognizer = {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(didHold(_:)))
        recognizer.minimumPressDuration = 0.5
        recognizer.allowableMovement = 10
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.cancelsTouchesInView = true
        recognizer.delegate = self
        return recognizer
    }()

    func update(weeks: [[Date]], canHold: @escaping () -> Bool, onHold: @escaping (Date) -> Void) {
        if self.weeks != weeks || !canHold() { cancelPendingHold() }
        self.weeks = weeks
        self.canHold = canHold
        self.onHold = onHold
        isUserInteractionEnabled = false
        attachToScrollView()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attachToScrollView()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attachToScrollView()
    }

    func invalidate() {
        isActive = false
        detach()
        canHold = { false }
        onHold = { _ in }
    }

    private func attachToScrollView() {
        guard isActive, let window else { detach(); return }
        var ancestor = superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView, scroll.window === window {
                if scrollView !== scroll {
                    detach()
                    scrollView = scroll
                    scroll.addGestureRecognizer(hold)
                    scroll.panGestureRecognizer.addTarget(self, action: #selector(scrollDidPan(_:)))
                }
                return
            }
            ancestor = current.superview
        }
        detach()
    }

    private func detach() {
        cancelPendingHold()
        scrollView?.removeGestureRecognizer(hold)
        scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(scrollDidPan(_:)))
        scrollView = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let scrollView, canHold(), !scrollView.isDragging, !scrollView.isDecelerating,
              let day = CalendarWeekCell.day(at: touch.location(in: self), in: bounds, weeks: weeks) else { return false }
        pendingDay = day
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === scrollView?.panGestureRecognizer
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard pendingDay != nil, canHold(), let scrollView else { return false }
        let panState = scrollView.panGestureRecognizer.state
        return panState != .began && panState != .changed && !scrollView.isDragging
    }

    @objc private func didHold(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let day = pendingDay else { return }
        pendingDay = nil
        onHold(day)
    }

    @objc private func scrollDidPan(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { cancelPendingHold() }
    }

    private func cancelPendingHold() {
        guard pendingDay != nil else { return }
        pendingDay = nil
        hold.isEnabled = false
        hold.isEnabled = true
    }
}

private struct DayListView: View {
    @ObservedObject var viewModel: CalendarViewModel
    let onAddTapped: () -> Void
    let allowsSaving: Bool
    let onSaveTapped: () -> Void
    let onApplyTapped: () -> Void
    let onPrivateAdd: () -> Void
    let onPrivateEdit: (PrivateEventOccurrence) -> Void
    var body: some View {
        let service = viewModel.firestoreService
        let date = viewModel.targetDate
        let privateDisplay = service.privateOccurrenceDisplay(from: date, through: date)
        VStack(alignment: .leading, spacing: 16) {
            Text(viewModel.targetDate.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ja_JP")))).font(.title3.bold())
            if let holiday = JapaneseHolidayProvider.shared.holidayName(on: viewModel.targetDate) { Text(holiday).foregroundStyle(Color.appDuskText) }
            if privateDisplay.hasUnresolvedHoliday || service.scheduleHolidayStatusUnresolved(on: date) {
                Text(WeeklyDayCondition.unavailableHolidayMessage)
                    .font(.footnote).foregroundStyle(Color.appInkMuted)
            }
            PrivateEventCard(display: privateDisplay,
                             hasSeries: service.privateEvents.contains { $0.privateRecurrence != nil },
                             series: { service.privateSeriesForEditing() }, onAdd: onPrivateAdd, onEdit: onPrivateEdit)
            VStack(alignment: .leading) {
                HStack {
                    Label("時間の予定", systemImage: "clock").font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appInk)
                    Spacer()
                    if allowsSaving {
                        SavedScheduleMenu(date: date, save: onSaveTapped, apply: onApplyTapped)
                            .disabled(service.privateEventOwnerID == nil)
                    }
                    Button(action: onAddTapped) { Image(systemName: "plus").frame(width: 44, height: 44) }.tint(Color.appLeafText).accessibilityLabel("時間の予定を追加")
                }
                ScheduleTimelineView(displayDate: date, segments: viewModel.daySegments,
                                     category: viewModel.category, editDestination: { occurrence in
                    AnyView(ScheduleEditDestination(occurrence: occurrence, service: viewModel.firestoreService, allowsAppliedPersonalization: true))
                })
            }.padding(16).softCard()
        }.padding(.horizontal)
    }
}

#Preview("通常") {
    NavigationStack {
        CalendarView()
    }
}

#Preview("選択日：空の状態") {
    let viewModel = CalendarViewModel(firestoreService: FirestoreService(schedules: [], categories: MockData.categories, records: []))
    return NavigationStack {
        CalendarView(viewModel: viewModel)
    }
}

#Preview("ダークモード") {
    NavigationStack {
        CalendarView()
    }
    .preferredColorScheme(.dark)
}
