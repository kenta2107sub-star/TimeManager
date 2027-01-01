import SwiftUI

/// 設定の「この1週間」（基本設計14-5）。できた日と、直したほうがいい約束を1つだけ出す
struct WeekReviewSheet: View {
    @ObservedObject var service: FirestoreService
    @ObservedObject private var screenTime = ScreenTimeService.shared
    @Environment(\.dismiss) private var dismiss
    /// 直すために開いた、次の回。`shift`は、始まりを何分遅くして開くか
    private struct Fix: Hashable {
        let occurrence: ScheduleOccurrence
        let shift: Int
    }
    @State private var path: [Fix] = []

    init(service: FirestoreService) { self.service = service }

    var body: some View {
        let now = Date(), lookup = service.scheduleLookup(calendar: .current)
        // いつもの日から毎週で入れた約束は、曜日ごとにIDが違う。元の行が同じなら、同じ約束とみなす
        let origins = Dictionary(service.appliedScheduleRows.map { ($0.id, $0.sourceID + "_" + $0.rowID) }, uniquingKeysWith: { first, _ in first })
        let review = WeekReview(now: now, schedules: lookup, record: { service.record(scheduleId: $0, date: $1) }, group: { origins[$0.id] ?? $0.id })
        // もう次の回がない約束は、直しようがないので出さない
        let fixable = review.suggestions.lazy.compactMap { suggestion in next(of: suggestion.scheduleIDs, after: now, in: lookup).map { (suggestion, $0) } }.first
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if service.loadError {
                        OperationResultBanner(message: "読み込みに失敗しました", isError: true, retry: { service.retryListening() }, retryTitle: "再読み込み")
                    }
                    week(review.days)
                    if let (suggestion, next) = fixable { card(suggestion, next: next) }
                    if let text = revocationText(review.days) {
                        Text(text).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appDuskText).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).settingCard()
                    }
                }
                .padding(16)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("この1週間")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("閉じる")
                }
            }
            .navigationDestination(for: Fix.self) {
                ScheduleEditDestination(occurrence: $0.occurrence, service: service, allowsAppliedPersonalization: true, movesStartBy: $0.shift)
            }
        }
        .tint(Color.appLeafText)
    }

    // MARK: - 7日

    private func week(_ days: [WeekReview.Day]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(days) { day in
                    VStack(spacing: 6) {
                        Text(day.date.weekday.shortLabel).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                        mark(day).frame(maxWidth: .infinity, minHeight: 40)
                            .background(day.isPerfect ? Color.appLeafFaint : .appPaper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.date.weekday.shortLabel)曜、" + (day.isToday ? "今日、" : "") + (day.total == 0 ? "約束なし" : day.isPerfect ? "全部できた" : "\(day.total)件のうち\(day.done)件"))
                }
            }
            Text("印は、その日の約束が全部できた日です。").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .settingCard()
    }

    @ViewBuilder
    private func mark(_ day: WeekReview.Day) -> some View {
        if day.isPerfect {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.appLeafText)
        } else if day.isToday {
            Text("今日").font(.appFont(.footnote)).foregroundStyle(Color.appInk).lineLimit(1).minimumScaleFactor(0.7)
        } else if day.total == 0 {
            Text("–").font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
        } else {
            // 昨日の夜から続く約束がある間は、できなかった色にしない
            Text("\(day.done)/\(day.total)").font(.appFont(.footnote).monospacedDigit()).foregroundStyle(day.isOpen ? Color.appInk : .appDuskText)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    // MARK: - 直したほうがいい約束

    private func card(_ suggestion: WeekReview.Suggestion, next: ScheduleOccurrence) -> some View {
        // もう時刻を直してあれば、同じことを重ねて勧めない
        let isFixed = next.schedule.startTime != suggestion.start
        return VStack(alignment: .leading, spacing: 8) {
            Text("直したほうがいい約束").font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
            HStack(spacing: 6) {
                Image(systemName: AppSymbol.promise).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.appLeafText).accessibilityHidden(true)
                Text(suggestion.title).font(.appFont(.headline)).foregroundStyle(Color.appInk)
            }
            Text(suggestion.message).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInk).fixedSize(horizontal: false, vertical: true)
            if isFixed {
                Text("次の回は、\(ClockText.short(next.schedule.startTime))に始まります。").font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText).fixedSize(horizontal: false, vertical: true)
            } else if suggestion.scheduleIDs.count > 1 {
                Text("曜日ごとに直せます。開くのは、次の\(next.date.weekday.shortLabel)曜の分です。").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons(shift: isFixed ? nil : suggestion.shift, next) }
                VStack(alignment: .leading, spacing: 4) { buttons(shift: isFixed ? nil : suggestion.shift, next) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
    }

    /// どちらも予定の設定を開く。時刻を入れておくだけで、保存するまでは変わらない
    @ViewBuilder
    private func buttons(shift: Int?, _ next: ScheduleOccurrence) -> some View {
        if let shift {
            Button("\(ClockText.length(shift))遅くする") { path = [Fix(occurrence: next, shift: shift)] }.buttonStyle(CapsuleButtonStyle())
                .accessibilityHint("新しい時刻を入れて、予定の設定を開きます。保存するまで変わりません")
        }
        Button("自分で直す") { path = [Fix(occurrence: next, shift: 0)] }.buttonStyle(TextButtonStyle())
    }

    /// この先60日の中で、まだ始まっていない最初の回。早めに始めた回は飛ばす
    private func next(of ids: Set<String>, after now: Date, in lookup: (Date) -> [Schedule]) -> ScheduleOccurrence? {
        for offset in 0..<60 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: now)) else { continue }
            for schedule in lookup(day) where ids.contains(schedule.id) {
                guard let occurrence = ScheduleOccurrence(schedule: schedule, startDate: day), occurrence.interval.start > now,
                      (service.record(scheduleId: schedule.id, date: occurrence.startDateKey)?.status ?? .notStarted) == .notStarted else { continue }
                return occurrence
            }
        }
        return nil
    }

    /// スクリーンタイムの許可を外した日（FR-22。詳細設計14-5）
    private func revocationText(_ days: [WeekReview.Day]) -> String? {
        let keys = Set(days.map(\.id)), dates = screenTime.revocationLog.days.filter(keys.contains).sorted().compactMap { Date.mockDateFormatter.date(from: $0) }
        guard !dates.isEmpty else { return nil }
        return "スクリーンタイムの許可を外した日：" + dates.map { SavedScheduleApplyViewModel.dateLabel($0, includeWeekday: true) }.joined(separator: "、")
    }
}
