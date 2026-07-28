import SwiftUI

/// SCR-05 カレンダー画面（FR-05）。
/// デザイン：「絵日記帳」— 月間ページ。予定がある日は時間帯色の小さな点で示す。
struct CalendarView: View {
    @StateObject private var viewModel: CalendarViewModel
    @State private var flipAngle: Double = 0
    @State private var isFlipping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(viewModel: CalendarViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? CalendarViewModel())
    }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 12) {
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

            DayListView(viewModel: viewModel)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("カレンダー")
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence)
        }
    }

    // MARK: - 月見出し（前月／翌月・月間達成率のミニ円相）

    private var monthHeader: some View {
        HStack(spacing: 12) {
            Button {
                changeMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Color.appInkMuted)

            Text(Self.monthFormatter.string(from: viewModel.targetDate))
                .font(.appFont(.title3, weight: .bold))
                .foregroundStyle(Color.appInk)
                .frame(minWidth: 110)

            Button {
                changeMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Color.appInkMuted)

            Spacer()

            // 今月の「誓いの時間」達成率をミニ円相で表示（2026-07-22追加）
            EnsoRateView(rate: viewModel.monthlyProtectedRate, diameter: 40)
                .id(viewModel.monthlyProtectedRate ?? -1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.monthlyProtectedRate.map { "今月の達成率\($0)パーセント" } ?? "今月の達成率データなし")
        }
        .padding(.horizontal)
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
}

private struct MonthGridView: View {
    @ObservedObject var viewModel: CalendarViewModel

    private let calendar = Calendar(identifier: .gregorian)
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

    /// その日の予定に登場する時間帯（重複なし、最大3件）。予定がある日の下に小さな色点として示す。
    private func phases(on date: Date) -> [DayPhase] {
        var seen: [DayPhase] = []
        for schedule in viewModel.schedules(on: date) {
            let phase = DayPhase.from(timeString: schedule.startTime)
            if !seen.contains(phase) { seen.append(phase) }
            if seen.count == 3 { break }
        }
        return seen
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(["月", "火", "水", "木", "金", "土", "日"], id: \.self) { label in
                Text(label)
                    .font(.appFont(.caption, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
            ForEach(daysInMonth, id: \.self) { date in
                let isCurrentMonth = calendar.isDate(date, equalTo: viewModel.targetDate, toGranularity: .month)
                let isToday = calendar.isDateInToday(date)
                let isSelected = calendar.isDate(date, inSameDayAs: viewModel.targetDate)
                let isFullyCompleted = viewModel.isFullyCompleted(on: date)
                VStack(spacing: 5) {
                    ZStack(alignment: .topTrailing) {
                        Text("\(calendar.component(.day, from: date))")
                            .font(.appFont(.subheadline, weight: isSelected ? .bold : .regular).monospacedDigit())
                            .foregroundStyle(
                                isSelected ? Color.white : (isCurrentMonth ? Color.appInk : Color.appInkFaint)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [.appLeaf, .appLeafDeep],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .appShadow(.raised)
                                } else if isToday {
                                    Circle().stroke(Color.appLeaf, lineWidth: 1.5)
                                }
                            }
                            .overlay {
                                // 選択中の日はマスキングテープ風の飾りを添える（他画面と統一。2026-07-22追加）
                                if isSelected {
                                    MiniTapeCorner()
                                }
                            }

                        // 「誓いの時間」を全達成した日には小さな「済」印を重ねる（2026-07-22追加）
                        if isFullyCompleted {
                            Text("済")
                                .font(.system(size: 8, weight: .bold, design: .serif))
                                .foregroundStyle(Color.appSeal)
                                .padding(1.5)
                                .background(Circle().fill(Color.appCard))
                                .overlay(Circle().stroke(Color.appSeal.opacity(0.7), lineWidth: 0.8))
                                .offset(x: 4, y: -4)
                        }
                    }
                    HStack(spacing: 2) {
                        ForEach(phases(on: date), id: \.self) { phase in
                            Circle()
                                .fill(phase.shapeColor)
                                .frame(width: 4.5, height: 4.5)
                        }
                    }
                    .frame(height: 5)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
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

/// 選択中の日付マーカーに添える、マスキングテープ風の小さな飾り（他画面の`TapedPicture`と
/// 世界観を統一する。日付セルが小さいため専用の縮小版として実装する。2026-07-22追加）
private struct MiniTapeCorner: View {
    var body: some View {
        Rectangle()
            .fill(Color.appTeal.opacity(0.6))
            .frame(width: 14, height: 5)
            .rotationEffect(.degrees(-35))
            .offset(x: -8, y: -12)
    }
}

private struct DayListView: View {
    @ObservedObject var viewModel: CalendarViewModel

    private var schedulesForDay: [Schedule] {
        viewModel.schedules(on: viewModel.targetDate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacingS) {
            Text(
                viewModel.targetDate.formatted(
                    .dateTime.month().day().weekday(.wide).locale(Locale(identifier: "ja_JP"))
                )
            )
            .font(.appFont(.title3, weight: .bold))
            .foregroundStyle(Color.appInk)
            .padding(.horizontal)

            InkRule()
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal)

            if schedulesForDay.isEmpty {
                Spacer()
                VStack(spacing: DesignTokens.spacingS) {
                    EmptyScheduleIllustration(size: 96)
                    Text("この日の予定はありません")
                        .font(.appFont(.subheadline, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(schedulesForDay) { schedule in
                    NavigationLink(value: ScheduleOccurrence(schedule: schedule, date: viewModel.targetDate)) {
                        CalendarDayRow(schedule: schedule)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            }
        }
        .background(Color.appPaper)
    }
}

/// 日表示の1行。SCR-03の`JournalEntryRow`と同じ視覚言語（時刻・時間帯アイコン・「誓」印）を用いるが、
/// `CalendarViewModel`は日付別の実施状態を持たないため朱印スタンプは表示しない（閲覧専用の行）。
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

            HStack(spacing: 6) {
                if schedule.isProtectedTime {
                    OathMark()
                }
                Text(schedule.title)
                    .font(.appFont(.title3))
                    .foregroundStyle(Color.appInk)
            }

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
