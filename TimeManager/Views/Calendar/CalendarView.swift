import SwiftUI

/// SCR-05 カレンダー画面（FR-05）。
/// デザイン：「絵日記帳」— 月間ページ。予定がある日は時間帯色の小さな点で示す。
struct CalendarView: View {
    @StateObject private var viewModel: CalendarViewModel
    private let allowsScheduleEditing: Bool
    @State private var flipAngle: Double = 0
    @State private var isFlipping = false
    /// 日表示見出しの「＋」からのスケジュール新規登録（2026-08-04追加）
    @State private var showScheduleForm = false
    @State private var privateEditor: PrivateEventEditor?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(viewModel: CalendarViewModel? = nil, allowsScheduleEditing: Bool = true) {
        self.allowsScheduleEditing = allowsScheduleEditing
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
                if viewModel.loadError {
                    loadErrorBanner
                }

                monthHeader


                MonthGridView(viewModel: viewModel)
                    .rotation3DEffect(
                        .degrees(reduceMotion ? 0 : flipAngle),
                        axis: (x: 0, y: 1, z: 0),
                        anchor: .center,
                        perspective: 0.4
                    )
                    .opacity(reduceMotion ? 1 : (abs(flipAngle) > 80 ? 0 : 1))
                    .padding(.bottom, 10)

                DayListView(viewModel: viewModel, onAddTapped: { if allowsScheduleEditing { showScheduleForm = true } },
                    onPrivateAdd: { privateEditor = PrivateEventEditor(date: viewModel.targetDate) },
                    onPrivateEdit: { privateEditor = PrivateEventEditor(event: $0, date: viewModel.targetDate) })
            }
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence, service: viewModel.firestoreService)
        }
        .sheet(item: $privateEditor) { editor in
            PrivateEventFormSheet(event: editor.event, initialDate: editor.date, service: viewModel.firestoreService)
        }
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination(initialDate: viewModel.targetDate, service: viewModel.firestoreService) {
                showScheduleForm = false
            }
        }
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
    private var monthHeader: some View {
        HStack(alignment: .bottom, spacing: 14) {
            Spacer()

            monthChevronButton(systemName: "chevron.left") { changeMonth(by: -1) }

            VStack(spacing: 2) {
                Text(Self.yearFormatter.string(from: viewModel.targetDate))
                    .font(.appFont(.caption, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(Color.appLeafText)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(Self.monthNumberFormatter.string(from: viewModel.targetDate))
                        .font(.system(size: 44, weight: .medium, design: .serif))
                        .foregroundStyle(Color.appInk)
                    Text("月")
                        .font(.appFont(.title3, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .frame(minWidth: 100)

            monthChevronButton(systemName: "chevron.right") { changeMonth(by: 1) }

            Spacer()
        }
        .padding(.horizontal)
        .padding(.top, 16)
    }

    private func monthChevronButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
        }
        .foregroundStyle(Color.appInkMuted)
        .padding(.bottom, 6)
    }

    /// 月切替時、日記のページがめくれるように一度edge-onまで回転させてから月を切り替え、
    /// 反対側から戻す（2026-07-22追加）。`accessibilityReduceMotion`時は即座に切り替える。
    private func changeMonth(by offset: Int) {
        guard !isFlipping else { return }
        Haptics.impact()
        guard !reduceMotion else {
            viewModel.moveMonth(by: offset)
            return
        }
        isFlipping = true
        withAnimation(.easeIn(duration: 0.18)) {
            flipAngle = offset > 0 ? -90 : 90
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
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
    private var calendar: Calendar { var value = Calendar.current; value.firstWeekday = 2; return value }
    private var weeks: [[Date]] {
        guard let month = calendar.dateInterval(of: .month, for: viewModel.targetDate),
              let first = calendar.dateInterval(of: .weekOfMonth, for: month.start)?.start else { return [] }
        var result: [[Date]] = []
        var start = first
        while start < month.end {
            result.append((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) })
            guard let next = calendar.date(byAdding: .day, value: 7, to: start) else { break }
            start = next
        }
        return result
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(Array(["月", "火", "水", "木", "金", "土", "日"].enumerated()), id: \.offset) { index, label in
                Text(label).font(.caption).foregroundStyle(index == 6 ? Color.appSeal : index == 5 ? .appDayText : .appInkMuted).frame(maxWidth: .infinity)
            } }.padding(.bottom, 8)
            ForEach(weeks, id: \.first) { days in
                let bands = PrivateEventWeekLayout.bands(events: viewModel.firestoreService.privateEvents, days: days)
                GeometryReader { geometry in
                    let width = geometry.size.width / 7
                    let isNarrow = width < 56
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) { ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                            let selected = calendar.isDate(day, inSameDayAs: viewModel.targetDate)
                            let count = bands.filter { $0.lane >= 3 && $0.startColumn <= index && index <= $0.endColumn }.count
                            Button { viewModel.selectDate(day) } label: {
                                VStack(spacing: 2) {
                                    Text("\(calendar.component(.day, from: day))").font(.system(size: isNarrow ? 13 : 14, weight: .bold)).frame(height: 16)
                                    if let holiday = JapaneseHolidayProvider.shared.holidayName(on: day) { Text(holiday).font(.system(size: 9)).lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true) }
                                    Spacer(minLength: 0)
                                    if count > 0 { Text("＋\(count)件").font(.system(size: 10)).foregroundStyle(Color.appInkMuted).frame(height: 12) }
                                }
                                .foregroundStyle(dayColor(day))
                                .padding(.top, 1).padding(.bottom, selected ? 0 : 1)
                                .frame(width: width, height: 100, alignment: .top)
                                .background(selected || calendar.isDateInToday(day) ? Color.appLeafFaint : calendar.isDate(day, equalTo: viewModel.targetDate, toGranularity: .month) ? .clear : .appPaper)
                                .contentShape(Rectangle())
                                .overlay(alignment: .trailing) { Rectangle().fill(Color.appInkFaint).frame(width: 1) }
                                .overlay { if selected { Rectangle().strokeBorder(Color.appLeaf, lineWidth: 2) } }
                            }.buttonStyle(.plain)
                        } }
                        ForEach(bands.filter { $0.lane < 3 }) { band in
                            Text(band.event.title).font(.system(size: isNarrow ? 10 : 11, weight: .semibold)).lineLimit(1)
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
        }.padding(.vertical, 10).padding(.horizontal, 2).softCard().padding(.horizontal, 2)
    }
    private func dayColor(_ day: Date) -> Color {
        switch JapaneseHolidayProvider.shared.dayColor(on: day) {
        case .holiday: return .appSeal
        case .saturday: return .appDayText
        case .regular: return calendar.isDate(day, equalTo: viewModel.targetDate, toGranularity: .month) ? .appInk : .appInkFaint
        }
    }
}

private struct DayListView: View {
    @ObservedObject var viewModel: CalendarViewModel
    let onAddTapped: () -> Void
    let onPrivateAdd: () -> Void
    let onPrivateEdit: (PrivateEvent) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(viewModel.targetDate.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ja_JP")))).font(.title3.bold())
            if let holiday = JapaneseHolidayProvider.shared.holidayName(on: viewModel.targetDate) { Text(holiday).foregroundStyle(Color.appSeal) }
            PrivateEventCard(today: viewModel.firestoreService.privateEvents(on: viewModel.targetDate), onAdd: onPrivateAdd, onEdit: onPrivateEdit)
            VStack(alignment: .leading) {
                HStack {
                    Text("時間の予定").font(.headline)
                    Spacer()
                    Button(action: onAddTapped) { Image(systemName: "plus").frame(width: 44, height: 44) }.accessibilityLabel("時間の予定を追加")
                }
                ScheduleTimelineView(segments: viewModel.daySegments, category: viewModel.category, editDestination: { occurrence in
                    AnyView(ScheduleEditDestination(occurrence: occurrence, service: viewModel.firestoreService))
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
