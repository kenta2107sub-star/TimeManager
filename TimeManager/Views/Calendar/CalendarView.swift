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

                scheduleFilterTabs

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
            ScheduleEditDestination(occurrence: occurrence)
        }
        .sheet(item: $privateEditor) { editor in
            PrivateEventFormSheet(event: editor.event, initialDate: editor.date, service: viewModel.firestoreService)
        }
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination(initialDate: viewModel.targetDate) {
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

    // MARK: - 予定フィルター（2026-08-07新設。FR-05）

    /// 「すべて／約束の時間のみ／約束以外の時間のみ」の3択タブ。
    ///
    /// 2026-08-12改訂（デザイン刷新）：見出しと同時にモックアップで提示した3案からユーザーが
    /// 「朱印スタンプ」案のタブ（緑背景のピル型セグメントコントロール）を選択。SCR-04の
    /// `InkTabSwitcher`（下線タブ）は他画面（繰り返し種別・振り返り期間切替）でそのまま使い続ける
    /// ため見た目は変更せず、この画面専用に新規のピル型タブ`scheduleFilterTabs`を実装した
    /// （汎用コンポーネント化はせず、この画面のみのローカルViewとする。用途が今のところ1箇所
    /// のみのため）。タップで`viewModel.scheduleFilter`が即座に切り替わり、月間グリッド・
    /// 日別一覧の両方に反映される（`CalendarViewModel.schedules(on:)`が唯一の絞り込み経路のため）
    private var scheduleFilterTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
            ForEach(ScheduleFilter.allCases, id: \.self) { filter in
                let isSelected = viewModel.scheduleFilter == filter
                Button {
                    Haptics.impact()
                    withAnimation(DesignTokens.completionAnimation) {
                        viewModel.scheduleFilter = filter
                    }
                } label: {
                    Text(filter.label)
                        .font(.appFont(.footnote, weight: isSelected ? .bold : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color.appInkMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 10)
                        .background {
                            if isSelected {
                                Capsule().fill(Color.appLeaf)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.appCard))
        .padding(.horizontal)
        }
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

    /// 2026-08-08修正：`firstWeekday`未指定（既定は日曜=1）だと、月曜始まりの曜日ヘッダーと
    /// 週の開始日がズレて日付グリッド全体が1列シフトして表示される不具合があった。
    /// `GardenViewModel`の週次集計と同じ「月曜始まり」の規則に揃えて明示する
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }()
    private let columns = Array(repeating: GridItem(.flexible()), count: 7)

    private var daysInMonth: [Date] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: viewModel.targetDate),
              let firstWeekInterval = calendar.dateInterval(of: .weekOfMonth, for: monthInterval.start) else {
            return []
        }
        var days: [Date] = []
        var current = firstWeekInterval.start
        while current < monthInterval.end || days.count % 7 != 0 {
            days.append(current)
            current = calendar.date(byAdding: .day, value: 1, to: current) ?? current
            if days.count > 42 { break }
        }
        return days
    }

    /// 1日のセルに表示するチップの最大件数。フォンの狭いセル幅では読めるタイトルが限られるため、
    /// 超過分は「+N」でまとめる（2026-08-01追加。他カレンダーアプリのスクショを参考に、
    /// 時間帯の色点だけの表示からタイトル入りのチップ表示に変更した）
    private static let maxVisibleChips = 2

    private func visibleSchedules(on date: Date) -> [CalendarEntry] {
        Array(viewModel.entries(on: date).prefix(Self.maxVisibleChips))
    }

    private func overflowCount(on date: Date) -> Int {
        max(0, viewModel.entries(on: date).count - Self.maxVisibleChips)
    }

    /// 曜日ヘッダーの文字色（2026-08-08追加）。土曜は青、日曜は赤、それ以外は既存の`appInkMuted`
    private func weekdayHeaderColor(for label: String) -> Color {
        switch label {
        case "土": return Color.appDayText
        case "日": return Color.appSeal
        default: return Color.appInkMuted
        }
    }

    /// 予定1件を表すカテゴリ色のチップ。セル幅が狭いため1行・末尾省略で詰め込む。
    /// 文字色はカテゴリ色の明るさに応じて白/黒を自動選択する（`Color.readableTextColor`）
    @ViewBuilder
    private func scheduleChip(for entry: CalendarEntry) -> some View {
        let hex: String = {
            switch entry {
            case .schedule(let schedule): return viewModel.category(for: schedule)?.colorHex ?? "#CED4DA"
            case .privateEvent: return "#f3eaf2"
            }
        }()
        Text(entry.title)
            .font(.system(size: 9, weight: .bold))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(Color.readableTextColor(onHex: hex))
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: hex)))
    }

    private func dayColor(on date: Date, isCurrentMonth: Bool) -> Color {
        switch JapaneseHolidayProvider.shared.dayColor(on: date) {
        case .holiday: return .appSeal
        case .saturday: return .appDayText
        case .regular: return isCurrentMonth ? .appInk : .appInkFaint
        }
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(["月", "火", "水", "木", "金", "土", "日"], id: \.self) { label in
                Text(label)
                    .font(.appFont(.caption, weight: .regular))
                    .foregroundStyle(weekdayHeaderColor(for: label))
            }
            ForEach(daysInMonth, id: \.self) { date in
                let isCurrentMonth = calendar.isDate(date, equalTo: viewModel.targetDate, toGranularity: .month)
                let isToday = calendar.isDateInToday(date)
                let isSelected = calendar.isDate(date, inSameDayAs: viewModel.targetDate)
                VStack(spacing: 5) {
                    // 2026-08-01改訂：達成日の「済」印を廃止したため`ZStack`（重ね合わせ）は不要になり、
                    // 日付の数字のみを表示するシンプルな構成に戻した（ユーザー要望）
                    Text("\(calendar.component(.day, from: date))")
                        .font(.appFont(.subheadline, weight: isSelected ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(
                            dayColor(on: date, isCurrentMonth: isCurrentMonth)
                        )
                        .frame(width: 28, height: 28)
                    if let holiday = JapaneseHolidayProvider.shared.holidayName(on: date) {
                        Text(holiday).font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Color.appSeal).lineLimit(1)
                            .accessibilityLabel(holiday)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleSchedules(on: date)) { schedule in
                            scheduleChip(for: schedule)
                        }
                        let overflow = overflowCount(on: date)
                        if overflow > 0 {
                            Text("+\(overflow)")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 94, alignment: .top)
                .background {
                    // 2026-08-04・10回目：今日の目印を「数字の丸い輪郭線」からセル全体の薄緑塗りつぶし
                    // に変更した（ユーザー要望）
                    if isToday {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.appLeafFaint)
                    }
                }
                .overlay {
                    // 2026-08-04・9回目：選択中の日はセル全体（数字＋チップを含む枠）を緑の角丸枠線で
                    // 囲む方式に変更した（ユーザー要望。旧：数字だけを丸で塗りつぶす方式）
                    if isSelected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.appLeaf, lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    Haptics.impact()
                    viewModel.selectDate(date)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .softCard()
        .padding(.horizontal, 12)
    }
}

private struct DayListView: View {
    @ObservedObject var viewModel: CalendarViewModel
    /// 見出し右端の「＋」タップ時に呼ばれる（2026-08-04追加。SCR-04を選択中の日付で開く）
    let onAddTapped: () -> Void
    let onPrivateAdd: () -> Void
    let onPrivateEdit: (PrivateEvent) -> Void

    private var schedulesForDay: [CalendarEntry] {
        viewModel.entries(on: viewModel.targetDate)
    }

    /// 2026-08-07新設：`scheduleFilter`の絞り込みにより0件になった場合の空状態文言を分岐する
    private var emptyStateText: String {
        switch viewModel.scheduleFilter {
        case .all: return "この日の予定はありません"
        case .protectedOnly: return "この日の約束の時間はありません"
        case .nonProtectedOnly: return "この日は約束の時間のみです"
        case .privateOnly: return "この日のプライベート予定はありません"
        }
    }

    var body: some View {
        let holiday = JapaneseHolidayProvider.shared.holidayName(on: viewModel.targetDate)
        VStack(alignment: .leading, spacing: DesignTokens.spacingS) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: holiday == nil ? 4 : 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            viewModel.targetDate.formatted(
                                .dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ja_JP"))
                            )
                        )
                        .font(.appFont(.title3, weight: .bold))
                        .foregroundStyle(Color.appInk)

                        if let holiday {
                            Text(holiday).font(.footnote).foregroundStyle(Color.appSeal)
                        }
                    }

                    Button(action: onPrivateAdd) {
                        Text("＋ プライベート予定")
                            .font(.appFont(.subheadline, weight: .bold))
                            .foregroundStyle(Color.privateEventText)
                            .frame(minWidth: 44, minHeight: 44, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                }

                Spacer()

                Button(action: onAddTapped) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.appLeafText)
                        .padding(6)
                        .frame(minWidth: 44, minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)

            InkRule()
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal)

            if schedulesForDay.isEmpty {
                VStack(spacing: DesignTokens.spacingS) {
                    EmptyScheduleIllustration(size: 96)
                    Text(emptyStateText)
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                // 2026-08-01改訂：画面全体を`ScrollView`にしたことに伴い、内部に独自のスクロールを
                // 持つ`List`から、外側のスクロールにそのまま乗る`LazyVStack`に変更した
                // （`List`を`ScrollView`にネストすると、`List`側が必要な高さを確保できず
                // 予定が見えなくなる／触れなくなる不具合があったため）
                LazyVStack(spacing: 8) {
                    ForEach(schedulesForDay) { entry in
                        switch entry {
                        case .schedule(let schedule):
                            NavigationLink(value: ScheduleOccurrence(schedule: schedule, date: viewModel.targetDate)) {
                                CalendarDayRow(schedule: schedule)
                            }.buttonStyle(.plain)
                        case .privateEvent(let event):
                            Button { onPrivateEdit(event) } label: {
                                PrivateEventRow(event: event).padding(12).softCard()
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .background(Color.appPaper)
    }
}

/// 日表示の1行。SCR-03の`JournalEntryRow`と同じ視覚言語（時刻・時間帯アイコン）を用いるが、
/// `CalendarViewModel`は日付別の実施状態を持たないため朱印スタンプは表示しない（閲覧専用の行）。
/// 2026-07-30：「誓」印（`OathMark`）は廃止した（SCR-03と統一）。
private struct CalendarDayRow: View {
    let schedule: Schedule

    private var phase: DayPhase { DayPhase.from(timeString: schedule.startTime) }

    var body: some View {
        HStack(spacing: 12) {
            Text(schedule.startTime)
                .font(.appFont(.title3).monospacedDigit())
                .foregroundStyle(phase.textColor)
                .frame(width: 58, alignment: .trailing)

            Image(systemName: phase.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(phase.shapeColor)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.appPaper))

            Text(schedule.title)
                .font(.appFont(.title3))
                .foregroundStyle(Color.appInk)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .softCard()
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
